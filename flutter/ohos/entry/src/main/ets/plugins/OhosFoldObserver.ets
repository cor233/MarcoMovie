// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import { common } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';

// All rectangles in this payload use physical display pixels. Flutter applies
// its actual view DPR, which can differ from the display's default density.
export class OhosFoldObserver {
  private mainWindow: window.Window | null = null;
  private readonly notify: (value: Record<string, Object> | null) => void;

  constructor(notify: (value: Record<string, Object> | null) => void) {
    this.notify = notify;
  }

  private readonly changed = (): void => {
    this.notify(this.snapshot());
  };

  bind(context: common.UIAbilityContext | null): void {
    if (this.mainWindow !== null || context === null) return;
    try {
      if (!canIUse('SystemCapability.Window.SessionManager')) return;
      // SDK 26 documents that a clamshell with an auxiliary outer screen may
      // report isFoldable() == false. Accept the OS posture/crease on those
      // devices too; an ordinary phone has neither.
      if (!display.isFoldable() && display.getFoldStatus() === display.FoldStatus.FOLD_STATUS_UNKNOWN &&
          !display.getCurrentFoldCreaseRegion()?.creaseRects?.length) return;
      this.mainWindow = context.windowStage.getMainWindowSync();
    } catch (_) { return; }
    try { display.on('foldStatusChange', this.changed); } catch (_) {}
    try { display.on('foldDisplayModeChange', this.changed); } catch (_) {}
    try { display.on('change', this.changed); } catch (_) {}
    try { this.mainWindow.on('windowRectChange', this.changed); } catch (_) {}
    if (deviceInfo.sdkApiVersion >= 14) {
      try { this.mainWindow.on('displayIdChange', this.changed); } catch (_) {}
    }
  }

  detach(): void {
    const win = this.mainWindow;
    if (win === null) return;
    this.mainWindow = null;
    try { display.off('foldStatusChange', this.changed); } catch (_) {}
    try { display.off('foldDisplayModeChange', this.changed); } catch (_) {}
    try { display.off('change', this.changed); } catch (_) {}
    try { win.off('windowRectChange', this.changed); } catch (_) {}
    if (deviceInfo.sdkApiVersion >= 14) {
      try { win.off('displayIdChange', this.changed); } catch (_) {}
    }
    this.notify(null);
  }

  snapshot(): Record<string, Object> | null {
    const win = this.mainWindow;
    if (win === null) return null;
    try {
      const properties = win.getWindowProperties();
      const id = properties.displayId;
      if (id === undefined) return null;
      const screen = display.getDisplayByIdSync(id);
      const status = display.getFoldStatus();
      if (status === display.FoldStatus.FOLD_STATUS_FOLDED) return null;

      let region: display.FoldCreaseRegion | undefined;
      if (deviceInfo.sdkApiVersion >= 20) {
        try { region = screen.getLiveCreaseRegion(); } catch (_) {}
      }
      if (region === undefined) {
        // The legacy default-display query does not promise orientation-aware
        // coordinates. Accept it only on that display at its natural rotation.
        if (display.getDefaultDisplaySync().id !== id || screen.rotation !== 0) return null;
        region = display.getCurrentFoldCreaseRegion();
      }
      if (!region || region.displayId !== id || region.creaseRects.length === 0) return null;
      const frame = properties.windowRect;
      const draw = properties.drawableRect;
      if (draw.width <= 0 || draw.height <= 0) return null;
      const rects: Array<Array<number>> = [];
      region.creaseRects.forEach((rect: display.Rect): void => {
        rects.push([rect.left, rect.top, rect.width, rect.height]);
      });
      const result: Record<string, Object> = {
        'viewport': [frame.left + draw.left, frame.top + draw.top, draw.width, draw.height],
        'creases': rects,
        'posture': status === display.FoldStatus.FOLD_STATUS_EXPANDED ? 'flat' :
            (status === display.FoldStatus.FOLD_STATUS_HALF_FOLDED ? 'half' : 'unknown')
      };
      return result;
    } catch (_) {
      // No geometry is preferable to covering an unrelated area or monitor.
      return null;
    }
  }
}
