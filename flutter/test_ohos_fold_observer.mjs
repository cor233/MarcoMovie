// Exercise the production observer with a simulated display/window service on Node 24.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import test from 'node:test';

const source = readFileSync(new URL('./ohos/entry/src/main/ets/plugins/OhosFoldObserver.ets', import.meta.url), 'utf8');
const script = stripTypeScriptTypes(source.replace(/^import .*;$/gm, '').replace('export class', 'class')) +
  '\nOhosFoldObserver';

function fixture(api = 26) {
  const events = new Map();
  const on = (name, handler) => events.set(name, handler);
  const off = (name, handler) => {
    assert.equal(events.get(name), handler);
    events.delete(name);
  };
  const region = { displayId: 4, creaseRects: [{ left: 590, top: 0, width: 18, height: 1600 }] };
  const screen = { id: 4, rotation: 0, getLiveCreaseRegion: () => region };
  const viewport = { displayId: 4, windowRect: { left: 80, top: 100 },
    drawableRect: { left: 12, top: 40, width: 1000, height: 800 } };
  const win = { on, off, getWindowProperties: () => viewport };
  const context = { windowStage: { getMainWindowSync: () => win } };
  const display = {
    on, off, isFoldable: () => true, getDisplayByIdSync: () => screen,
    getDefaultDisplaySync: () => screen, getCurrentFoldCreaseRegion: () => region,
    FoldStatus: { FOLD_STATUS_UNKNOWN: 0, FOLD_STATUS_EXPANDED: 1,
      FOLD_STATUS_FOLDED: 2, FOLD_STATUS_HALF_FOLDED: 3 }, getFoldStatus: () => 3,
  };
  const Observer = runInNewContext(script, { display, deviceInfo: { sdkApiVersion: api }, canIUse: () => true });
  const changes = [];
  const observer = new Observer((value) => changes.push(value));
  return { events, region, screen, viewport, display, context, observer, changes };
}

test('subscribes once, remaps moves, updates displays and releases each callback on detach', () => {
  const f = fixture();
  f.observer.bind(f.context);
  f.observer.bind(f.context);
  assert.equal(f.events.size, 5);
  assert.deepEqual(Array.from(f.observer.snapshot().viewport), [92, 140, 1000, 800]);
  f.viewport.windowRect.left = 150;
  f.events.get('windowRectChange')();
  assert.equal(f.changes.at(-1).viewport[0], 162);
  f.display.getFoldStatus = () => 1;
  f.events.get('foldStatusChange')();
  assert.equal(f.changes.at(-1).posture, 'flat');
  f.viewport.displayId = 8;
  f.events.get('displayIdChange')();
  assert.equal(f.changes.at(-1), null);
  f.viewport.displayId = 4;
  f.display.getFoldStatus = () => 2;
  f.events.get('foldDisplayModeChange')();
  assert.equal(f.changes.at(-1), null);
  f.observer.detach();
  assert.equal(f.events.size, 0);
  assert.equal(f.changes.at(-1), null);
});

test('API 12 uses only native rectangles at known orientation and on the correct display', () => {
  const f = fixture(12);
  f.observer.bind(f.context);
  assert.equal(f.events.has('displayIdChange'), false);
  assert.equal(f.observer.snapshot().creases.length, 1);
  f.screen.rotation = 1;
  f.events.get('change')();
  assert.equal(f.changes.at(-1), null);
  f.screen.rotation = 0;
  f.region.creaseRects = [];
  assert.equal(f.observer.snapshot(), null);
  f.observer.detach();
  f.display.isFoldable = () => false;
  f.display.getFoldStatus = () => 0;
  f.observer.bind(f.context);
  assert.equal(f.events.size, 0);
  assert.equal(f.observer.snapshot(), null);
});

test('auxiliary outer displays do not hide a real crease on a clamshell', () => {
  const f = fixture();
  f.display.isFoldable = () => false;
  f.display.getFoldStatus = () => 0;
  f.observer.bind(f.context);
  assert.equal(f.observer.snapshot().creases.length, 1);
  assert.equal(f.observer.snapshot().posture, 'unknown');
});
