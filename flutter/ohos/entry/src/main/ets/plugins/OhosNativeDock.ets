// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import deviceInfo from '@ohos.deviceInfo';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import type uiMaterial from '@ohos.arkui.uiMaterial';
import { OhosNativeDockState } from './OhosNativeDockModel';

const SYMBOLS: Resource[] = [
  $r('sys.symbol.house'), $r('sys.symbol.dot_radiowaves_left_and_right'),
  $r('sys.symbol.rectangle_stack'), $r('sys.symbol.gearshape')
];
const TABS: number[] = [0, 1, 2, 3];

// A union of one-vp horizontal bands excludes the four corners from input as
// well as paint. Coordinates are local to the host's exact dock rectangle.
export function dockResponseRegion(width: number, height: number): Rectangle[] {
  if (width <= 0 || height <= 0) return [];
  const radius: number = Math.min(width, height) / 2;
  const regions: Rectangle[] = [];
  for (let y: number = 0; y < height; y += 1) {
    const strip: number = Math.min(1, height - y);
    const dy: number = Math.max(0, radius - Math.min(y, height - y - strip));
    const inset: number = radius - Math.sqrt(Math.max(0, radius * radius - dy * dy));
    regions.push({ x: inset, y: y, width: width - 2 * inset, height: strip });
  }
  return regions;
}

@Component
export struct OhosNativeDock {
  @Prop @Watch('dockChanged') model: OhosNativeDockState = new OhosNativeDockState();
  onAction: (index: number, kind: string, owner: OhosNativeDockState) => void =
    (_index: number, _kind: string, _owner: OhosNativeDockState): void => {};
  @State private materialVersion: number = 0;
  private material?: uiMaterial.ImmersiveMaterial;
  private materialDark?: boolean;
  private materialRequest: number = 0;
  private controller: TabsController = new TabsController();
  private tabsMounted: boolean = false;
  private touchSession: number = -1;
  private touchRevision: number = -1;
  private touchSerial: number = 0;
  private held: boolean = false;
  private delivered: number = -1;
  private selected: number = -1;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.selected = this.model.selected;
    this.updateMaterial();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.materialRequest++;
    this.touchSerial++;
  }

  private floating(): boolean {
    return deviceInfo.sdkApiVersion >= 26 && deviceInfo.apiAvailable('26.0.0') &&
      !this.model.highContrast && !this.model.reduceMotion;
  }

  private dockChanged(): void {
    if (!this.active) return;
    this.updateMaterial();
    if (this.selected !== this.model.selected) {
      this.selected = this.model.selected;
      if (this.tabsMounted && this.floating()) this.controller.changeIndex(this.selected);
    }
  }

  private async updateMaterial(): Promise<void> {
    if (!this.floating() || !this.model.interactiveMaterials) {
      this.materialRequest++;
      this.material = undefined;
      this.materialDark = undefined;
      this.materialVersion = 0;
      return;
    }
    if (this.materialDark === this.model.dark) return;
    const dark: boolean = this.model.dark;
    this.materialDark = dark;
    const request: number = ++this.materialRequest;
    // The API 26 material module must never be resolved on an API 12 device.
    try {
      const module = await import('@ohos.arkui.uiMaterial');
      if (!this.active || request !== this.materialRequest || !this.floating() || !this.model.interactiveMaterials) return;
      this.material = new module.default.ImmersiveMaterial({
        style: module.default.ImmersiveStyle.REGULAR,
        materialColor: dark ? '#BE1C242C' : '#CDF5F7FA',
        interactive: true, applyShadow: true
      });
      this.materialVersion++;
    } catch (_) {
      if (!this.active || request !== this.materialRequest) return;
      this.material = undefined;
      this.materialVersion = 0;
    }
  }

  private ink(selected: boolean): ResourceColor {
    if (this.model.highContrast) {
      if (selected) return this.model.dark ? '#000000' : '#FFFFFF';
      return this.model.dark ? '#FFFFFF' : '#000000';
    }
    return selected ? $r('sys.color.font_emphasize') : $r('sys.color.font_primary');
  }

  private touch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.touchSerial++;
      this.touchSession = this.model.session;
      this.touchRevision = this.model.revision;
      this.held = false;
      this.delivered = -1;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      // Keep this pointer's held flag through the native click dispatcher.
      // Accessibility and keyboard activation afterwards have no touch prefix.
      const serial: number = this.touchSerial;
      setTimeout((): void => {
        if (!this.active || serial !== this.touchSerial) return;
        this.touchRevision = -1;
        this.held = false;
        this.delivered = -1;
      }, 0);
    }
  }

  private emit(index: number, kind: string): void {
    if (!this.active || this.held ||
      (this.touchRevision !== -1 &&
        (this.touchSession !== this.model.session || this.touchRevision !== this.model.revision))) return;
    if (this.delivered === index) return;
    this.delivered = index;
    this.held = kind === 'longPress' && this.touchRevision !== -1;
    if (this.touchRevision === -1) {
      // A keyboard or accessibility command has no matching pointer release.
      const serial: number = this.touchSerial;
      setTimeout((): void => {
        if (this.active && serial === this.touchSerial) this.delivered = -1;
      }, 0);
    }
    // V1 retains constructor callbacks when @Prop changes. Supply the actual
    // rendered owner so the host validates this tap against its current revision.
    this.onAction(index, kind, this.model);
  }

  private symbol(index: number): TabBarSymbol {
    return {
      normal: new SymbolGlyphModifier(SYMBOLS[index]).fontColor([this.ink(false)]).fontSize('22vp'),
      selected: new SymbolGlyphModifier(SYMBOLS[index]).fontColor([this.ink(true)]).fontSize('22vp')
    };
  }

  private holdTab(event: GestureEvent): void {
    if (event.fingerList.length === 0 || this.model.dockWidth <= 0) return;
    const x: number = event.fingerList[0].localX;
    if (x >= 0 && x < this.model.dockWidth) {
      this.emit(Math.min(3, Math.floor(x * 4 / this.model.dockWidth)), 'longPress');
    }
  }

  @Builder
  private floatingTabs() {
    // Only the system tab bar is mounted here. Its four zero-content slots
    // leave the actual Flutter routes, playback and scroll state in their host.
    if (deviceInfo.apiAvailable('26.0.0')) {
      Tabs({ barPosition: BarPosition.End, index: this.model.selected, controller: this.controller }) {
        ForEach(TABS, (index: number) => {
          TabContent() {}
            .tabBar(BottomTabBarStyle.of(this.symbol(index), this.model.labels[index])
              .labelStyle({ font: { size: 12 }, maxLines: 1,
                selectedColor: this.ink(true), unselectedColor: this.ink(false) }))
        }, (index: number): string => index.toString())
      }
      .id('marco-native-dock-tabs')
      .onAppear((): void => { this.tabsMounted = true; })
      .onDisAppear((): void => { this.tabsMounted = false; })
      .width('100%').height('100%')
      .barHeight(this.model.dockHeight)
      .barMode(BarMode.Fixed)
      .scrollable(false)
      .barOverlap(true)
      .barBackgroundColor(this.materialVersion > 0 ? Color.Transparent : $r('sys.color.background_secondary'))
      .divider(null)
      .barFloatingStyle({
        barWidth: { smallBarWidth: this.model.dockWidth, mediumBarWidth: this.model.dockWidth,
          largeBarWidth: this.model.dockWidth },
        barSideMargin: 0, barBottomMargin: 0, maskHeight: 0,
        systemMaterial: this.materialVersion > 0 ? this.material : undefined
      })
      .onTabBarClick((index: number): void => {
        if (index === this.model.selected) this.emit(index, 'select');
      })
      .onContentWillChange((_old: number, next: number): boolean => {
        // Touch, keyboard and assistive activation share this path. A model
        // update from Flutter authorizes the same native Tabs switch once.
        if (next === this.model.selected) return true;
        this.emit(next, 'select');
        return false;
      })
      .priorityGesture(LongPressGesture({ repeat: false })
        .onAction((event: GestureEvent): void => this.holdTab(event)))
    }
  }

  @Builder
  private quietButton(index: number) {
    Button({ type: ButtonType.Capsule, stateEffect: true }) {
      Column({ space: 2 }) {
        SymbolGlyph(SYMBOLS[index]).fontSize('22vp').fontColor([this.ink(index === this.model.selected)])
        Text(this.model.labels[index]).fontSize(12).maxLines(1)
          .fontColor(this.ink(index === this.model.selected))
          .fontWeight(index === this.model.selected ? FontWeight.Bold : FontWeight.Medium)
      }
      .accessibilityLevel('no-hide-descendants')
    }
    .id('marco-native-dock-tab-' + index.toString())
    .layoutWeight(1).height('100%').padding(0)
    .backgroundColor(index !== this.model.selected ? Color.Transparent :
      this.model.highContrast ? (this.model.dark ? '#FFFFFF' : '#142437') :
      $r('sys.color.interactive_select'))
    .accessibilityText(this.model.labels[index] + (index === this.model.selected ? '，已选中' : ''))
    .onClick((): void => this.emit(index, 'select'))
    .priorityGesture(LongPressGesture({ repeat: false })
      .onAction((): void => this.emit(index, 'longPress')))
  }

  build() {
    WithTheme({ colorMode: this.model.dark ? ThemeColorMode.DARK : ThemeColorMode.LIGHT }) {
      Stack() {
        if (this.floating()) {
          this.floatingTabs()
        } else {
          Row() {
            ForEach(TABS, (index: number) => { this.quietButton(index) },
              (index: number): string => index.toString())
          }
          .id('marco-native-dock-solid').width('100%').height('100%')
          .padding({ left: Math.min(6, Math.max(0, (this.model.dockWidth - 192) / 2)),
            right: Math.min(6, Math.max(0, (this.model.dockWidth - 192) / 2)), top: 3, bottom: 3 })
          .borderRadius(this.model.dockHeight / 2).clip(true)
          .border({ width: this.model.highContrast ? 1.5 : 0.75,
            color: this.model.highContrast ? (this.model.dark ? '#FFFFFF' : '#000000') : $r('sys.color.comp_divider') })
          .backgroundColor($r('sys.color.background_secondary'))
        }
      }
      .width('100%').height('100%')
      .responseRegion(dockResponseRegion(this.model.dockWidth, this.model.dockHeight))
      .mouseResponseRegion(dockResponseRegion(this.model.dockWidth, this.model.dockHeight))
      .onTouch((event: TouchEvent): void => this.touch(event))
    }
  }
}
