import { common } from '@kit.AbilityKit';
import { FrameCallback } from '@ohos.arkui.UIContext';
import { OhosNativeDock, dockResponseRegion } from '../plugins/OhosNativeDock';
import { OhosDockSurface, OhosNativeDockController, OhosNativeDockState,
  OHOS_DOCK_REQUEST, OHOS_DOCK_CONTROLLER } from '../plugins/OhosNativeDockModel';
import { KeyCode } from '@kit.InputKit';
import { FlutterPage } from '@ohos/flutter_ohos';
import { OHOS_REMOTE_KEY_EVENT } from '../entryability/EntryAbility';

let storage: LocalStorage = LocalStorage.getShared();
const EVENT_BACK_PRESS: string = 'EVENT_BACK_PRESS';
const DOCK_HOST_ID: string = 'marco-native-dock-host';

class DockFrame extends FrameCallback {
  private readonly finished: () => void;
  constructor(finished: () => void) { super(); this.finished = finished; }
  onIdle(_timeLeftInNano: number): void { this.finished(); }
}

@Entry(storage)
@Component
struct Index {
  private context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
  @LocalStorageLink('viewId') @Watch('scheduleMeasure') viewId: string = '';

  @State private dock: OhosNativeDockState | null = null;
  private controller: OhosNativeDockController | null = null;
  private observing: boolean = false;
  private pendingRender: Promise<boolean> | null = null;
  @State private dockLeftVp: number = 0;
  @State private dockTopVp: number = 0;
  private measuring: boolean = false;
  private measureTimer: number = -1;
  private retryDelayMs: number = 80;
  private originX: number = 0;
  private originY: number = 0;
  private widthPx: number = 0;
  private heightPx: number = 0;
  private density: number = 0;
  private readonly surface: OhosDockSurface = {
    measure: (): void => { this.measure(); },
    render: (state: OhosNativeDockState | null): Promise<boolean> => this.renderDock(state)
  };
  private readonly acceptController = (controller: OhosNativeDockController): void => {
    if (!this.observing) return;
    if (this.controller !== controller) this.controller?.detach(this.surface);
    this.controller = controller;
    this.measure();
    controller.attach(this.surface, this.widthPx, this.heightPx, this.density);
    this.scheduleMeasure();
  };

  private observe(): void {
    if (this.observing) return;
    this.observing = true;
    this.context.eventHub.on(OHOS_DOCK_CONTROLLER, this.acceptController);
    this.context.eventHub.emit(OHOS_DOCK_REQUEST);
  }

  private stop(): void {
    if (!this.observing) return;
    this.observing = false;
    this.measuring = false;
    clearTimeout(this.measureTimer);
    this.measureTimer = -1;
    this.retryDelayMs = 80;
    this.context.eventHub.off(OHOS_DOCK_CONTROLLER, this.acceptController);
    this.controller?.detach(this.surface);
    this.controller = null;
    this.dock = null;
  }

  aboutToAppear(): void { this.observe(); }
  aboutToDisappear(): void { this.stop(); }
  onPageShow(): void { this.observe(); }
  onPageHide(): void { this.stop(); }

  private renderDock(state: OhosNativeDockState | null): Promise<boolean> {
    if (!this.observing) return Promise.resolve(state === null);
    if (state === null && this.dock === null) return this.pendingRender ?? Promise.resolve(true);
    if (state !== null) {
      if (this.widthPx <= 0 || this.heightPx <= 0 ||
          Math.abs(state.viewportWidthPx - this.widthPx) > 1 ||
          Math.abs(state.viewportHeightPx - this.heightPx) > 1) return Promise.resolve(false);
      const ui = this.getUIContext();
      this.dockLeftVp = ui.px2vp(this.originX + state.xPx);
      this.dockTopVp = ui.px2vp(this.originY + state.yPx);
    }
    this.dock = state;
    // The renderer acknowledges after ArkUI's frame; losing the page while a
    // frame is pending revokes its action token immediately in the controller.
    const frame = new Promise<boolean>((resolve: (value: boolean) => void): void => {
      const timer: number = setTimeout((): void => { resolve(false); }, 400);
      try {
        this.getUIContext().postFrameCallback(new DockFrame((): void => {
          clearTimeout(timer);
          resolve(this.observing);
        }));
      } catch (_) {
        clearTimeout(timer);
        resolve(false);
      }
    });
    this.pendingRender = frame;
    frame.then((): void => { if (this.pendingRender === frame) this.pendingRender = null; });
    return frame;
  }

  private scheduleMeasure(): void {
    if (!this.observing || this.measuring) return;
    this.measuring = true;
    try {
      this.getUIContext().postFrameCallback(new DockFrame((): void => {
        this.measuring = false;
        if (this.observing) this.measure();
      }));
    } catch (_) { this.measuring = false; }
  }

  private measure(): void {
    if (!this.observing) return;
    let width: number = 0;
    let height: number = 0;
    let density: number = 0;
    let x: number = 0;
    let y: number = 0;
    try {
      if (this.viewId.length > 0) {
        const ui = this.getUIContext();
        const utils = ui.getComponentUtils();
        // FlutterPage explicitly assigns .id(viewId) to its XComponent. Both
        // offsets and sizes below are post-layout physical window pixels.
        const flutter = utils.getRectangleById(this.viewId);
        const host = utils.getRectangleById(DOCK_HOST_ID);
        if (flutter.size.width > 0 && flutter.size.height > 0 &&
            host.size.width > 0 && host.size.height > 0) {
          width = Math.round(flutter.size.width);
          height = Math.round(flutter.size.height);
          density = ui.vp2px(1);
          x = flutter.windowOffset.x - host.windowOffset.x;
          y = flutter.windowOffset.y - host.windowOffset.y;
        }
      }
    } catch (_) {}
    if (width > 0 && height > 0) {
      clearTimeout(this.measureTimer);
      this.measureTimer = -1;
      this.retryDelayMs = 80;
    } else if (this.measureTimer < 0) {
      // XComponent may be created after the first Flutter frame or may be
      // recreated with the same size. Reprobe while the page is visible.
      this.measureTimer = setTimeout((): void => {
        this.measureTimer = -1;
        this.measure();
      }, this.retryDelayMs);
      this.retryDelayMs = Math.min(2000, this.retryDelayMs * 2);
    }
    const moved = this.originX !== x || this.originY !== y;
    const resized = this.widthPx !== width || this.heightPx !== height || this.density !== density;
    this.widthPx = width;
    this.heightPx = height;
    this.density = density;
    this.originX = x;
    this.originY = y;
    if (resized) this.controller?.resize(this.surface, width, height, density);
    if (moved && this.dock !== null && density > 0) {
      this.dockLeftVp = (x + this.dock.xPx) / density;
      this.dockTopVp = (y + this.dock.yPx) / density;
    }
  }

  // ArkUI retains this handler when @Prop model changes in the mounted child.
  // The component supplies the model that owns the actual touch/accessibility event.
  private readonly activateDock = (index: number, kind: string, owner: OhosNativeDockState): void => {
    this.controller?.action(owner, index, kind);
  };

  @Builder
  private dockLayer(model: OhosNativeDockState) {
    // Only the dock rectangle participates in native hit testing. FlutterPage
    // remains the top hit everywhere outside it, including the system inset.
    Stack() {
      OhosNativeDock({
        model: model,
        onAction: this.activateDock
      })
    }
    .width(model.dockWidth)
    .height(model.dockHeight)
    .position({ x: this.dockLeftVp, y: this.dockTopVp })
    .responseRegion(dockResponseRegion(model.dockWidth, model.dockHeight))
    .hitTestBehavior(HitTestMode.Default)
    .zIndex(1)
  }

  private mapRemoteKeyAction(keyCode: number): string {
    switch (keyCode) {
      case KeyCode.KEYCODE_DPAD_UP:
        return 'dpad_up';
      case KeyCode.KEYCODE_DPAD_DOWN:
        return 'dpad_down';
      case KeyCode.KEYCODE_DPAD_LEFT:
        return 'dpad_left';
      case KeyCode.KEYCODE_DPAD_RIGHT:
        return 'dpad_right';
      case KeyCode.KEYCODE_DPAD_CENTER:
      case KeyCode.KEYCODE_ENTER:
      case KeyCode.KEYCODE_NUMPAD_ENTER:
        return 'select';
      case KeyCode.KEYCODE_MENU:
        return 'menu';
      case KeyCode.KEYCODE_MEDIA_PLAY_PAUSE:
        return 'play_pause';
      case KeyCode.KEYCODE_MEDIA_PLAY:
        return 'play';
      case KeyCode.KEYCODE_MEDIA_PAUSE:
        return 'pause';
      case KeyCode.KEYCODE_BACK:
      case KeyCode.KEYCODE_ESCAPE:
        return 'back';
      default:
        return 'other';
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      FlutterPage({
        viewId: this.viewId,
        safeAreaTypes: [SafeAreaType.SYSTEM, SafeAreaType.CUTOUT],
        safeAreaEdges: [SafeAreaEdge.TOP]
      })
      .width('100%')
      .height('100%')
      .onAreaChange((): void => { this.scheduleMeasure(); })
      if (this.dock !== null) {
        this.dockLayer(this.dock)
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP])
    .id(DOCK_HOST_ID)
    .onAreaChange((): void => { this.scheduleMeasure(); })
    .backgroundColor('#0E1015')
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((event: KeyEvent): boolean => {
      const payload: Record<string, Object> = {
        'keyCode': Math.trunc(Number(event.keyCode)),
        'type': Math.trunc(Number(event.type)),
        'logicalAction': this.mapRemoteKeyAction(event.keyCode)
      };
      this.context.eventHub.emit(OHOS_REMOTE_KEY_EVENT, payload);
      // Return false so FlutterPage/XComponent continues receiving native KeyEventChannel events.
      return false;
    })
  }

  onBackPress(): boolean {
    this.context.eventHub.emit(EVENT_BACK_PRESS);
    return true;
  }
}
