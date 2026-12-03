// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import assert from 'node:assert/strict';
import test from 'node:test';
import { OhosNativeDockController } from './ohos/entry/src/main/ets/plugins/OhosNativeDockModel.ts';

async function setup() {
  const paints = [], actions = [], availability = [];
  const controller = new OhosNativeDockController(
    () => availability.push(true), (...action) => actions.push(action));
  const surface = { render: async state => { paints.push(state); return true; } };
  controller.attach(surface, 1080, 2000, 2.5);
  const session = await controller.connect();
  const update = (revision, overrides = {}) => controller.update({
    session, revision, visible: true, selected: 2,
    xPx: 140, yPx: 1750, widthPx: 800, heightPx: 140,
    viewportWidthPx: 1080, viewportHeightPx: 2000,
    labels: ['首页','直播','片库','设置'], textScale: 1.3, dark: true,
    highContrast: true, reduceMotion: true, ...overrides,
  }, true);
  return { controller, session, actions, paints, availability, surface, update };
}

test('reports native actions for the displayed rectangle and relevant session/revision only', async () => {
  const f = await setup();
  assert.equal(await f.update(1), true);
  const state = f.paints.at(-1);
  assert.deepEqual([state.dockWidth, state.dockHeight, state.xPx, state.yPx], [320,56,140,1750]);
  assert.deepEqual(state.labels, ['首页','直播','片库','设置']);
  f.controller.action(state, 3, 'longPress');
  assert.deepEqual(f.actions, [[f.session, 1, 3, 'longPress']]);
  assert.equal(await f.update(2, {selected: 3}), true);
  assert.equal(await f.update(1, {visible: false}), false);
  f.controller.action(state, 3, 'select');
  assert.equal(f.actions.length, 1);
  const previous = f.paints.at(-1);
  const next = await f.controller.connect();
  assert.notEqual(next, f.session);
  assert.equal(f.paints.at(-1), null);
  assert.equal(await f.update(999), false);
  f.controller.action(previous, 1, 'select');
  assert.equal(f.actions.length, 1);
  const replacement = await setup();
  await replacement.update(1);
  replacement.controller.action(state, 1, 'select');
  assert.equal(replacement.actions.length, 0);
  assert.notEqual(replacement.session, state.session);
});

test('clears on invalid geometry, resize, route hide and parent replacement', async () => {
  const f = await setup();
  assert.equal(await f.update(1), true);
  assert.equal(await f.update(2, {xPx: 900}), false);
  assert.equal(f.paints.at(-1), null);
  assert.equal(await f.update(3), true);
  f.controller.resize(f.surface, 2000, 1080, 2.5);
  assert.equal(f.paints.at(-1), null);
  assert.equal(await f.update(4), false);
  assert.equal(await f.update(5, {visible: false}), true);
  const second = {render: async state => { f.paints.push(state); return true; }};
  f.controller.attach(second, 1080, 2000, 2.5);
  f.controller.detach(f.surface);
  assert.equal(await f.update(6), true);
  f.controller.detach(second);
  assert.equal(await f.update(7), false);
});

test('a late ArkUI frame cannot resurrect a removed native dock', async () => {
  const f = await setup();
  let complete;
  const slow = { render: model => model ? new Promise(resolve => { complete = resolve; }) : Promise.resolve(true) };
  f.controller.attach(slow, 1080, 2000, 2.5);
  const showing = f.update(8);
  assert.equal(await f.update(9, {visible: false}), true);
  complete(true);
  assert.equal(await showing, false);
  const failing = { render: async model => { f.paints.push(model); return model === null; } };
  f.controller.attach(failing, 1080, 2000, 2.5);
  assert.equal(await f.update(10), false);
  assert.equal(f.paints.at(-1), null);
});

test('first show remeasures a surface not yet ready when the page attached', async () => {
  const f = await setup();
  const late = {
    measure() { f.controller.resize(late, 1080, 2000, 2.5); },
    render: async state => { f.paints.push(state); return true; },
  };
  f.controller.attach(late, 0, 0, 0);
  assert.equal(await f.update(1), true);
  assert.equal(f.paints.at(-1).dockWidth, 320);
});

test('a mounted dock forwards each new rendered owner across three selections and a long press', async () => {
  const f = await setup();
  const seen = [];
  // ArkUI updates @Prop model while retaining the original onAction function.
  const onAction = (index, kind, renderedOwner) => f.controller.action(renderedOwner, index, kind);
  for (const [revision, previousIndex, nextIndex, kind] of [
    [1, 0, 1, 'select'], [2, 1, 2, 'select'], [3, 2, 3, 'select'], [4, 3, 0, 'longPress'],
  ]) {
    assert.equal(await f.update(revision, {selected: previousIndex}), true);
    const owner = f.paints.at(-1);
    if (seen.length) onAction(nextIndex, 'select', seen.at(-1));
    onAction(nextIndex, kind, owner);
    seen.push(owner);
  }
  assert.deepEqual(f.actions, [
    [f.session, 1, 1, 'select'], [f.session, 2, 2, 'select'],
    [f.session, 3, 3, 'select'], [f.session, 4, 0, 'longPress'],
  ]);
});
