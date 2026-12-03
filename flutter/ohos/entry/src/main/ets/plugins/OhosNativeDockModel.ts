// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
export class OhosNativeDockState {
  session: number = 0;
  revision: number = 0;
  selected: number = 0;
  xPx: number = 0;
  yPx: number = 0;
  widthPx: number = 0;
  heightPx: number = 0;
  viewportWidthPx: number = 0;
  viewportHeightPx: number = 0;
  dockWidth: number = 0;
  dockHeight: number = 0;
  textScale: number = 1;
  dark: boolean = true;
  highContrast: boolean = false;
  reduceMotion: boolean = false;
  interactiveMaterials: boolean = false;
  labels: Array<string> = [];
}

export interface OhosDockSurface {
  measure?(): void;
  render(state: OhosNativeDockState | null): Promise<boolean>;
}

export const OHOS_DOCK_REQUEST: string = 'MARCO_OHOS_DOCK_REQUEST';
export const OHOS_DOCK_CONTROLLER: string = 'MARCO_OHOS_DOCK_CONTROLLER';

// An ability can replace its engine while ArkUI is still removing old children.
let nextDockSession: number = 0;

export class OhosNativeDockController {
  private session: number = 0;
  private revision: number = 0;
  private model: OhosNativeDockState | null = null;
  private surface: OhosDockSurface | null = null;
  private widthPx: number = 0;
  private heightPx: number = 0;
  private density: number = 0;
  private readonly availabilityChanged: () => void;
  private readonly activate: (session: number, revision: number, index: number, kind: string) => void;

  constructor(availabilityChanged: () => void,
      activate: (session: number, revision: number, index: number, kind: string) => void) {
    this.availabilityChanged = availabilityChanged;
    this.activate = activate;
  }

  async connect(): Promise<number> {
    const session = ++nextDockSession;
    this.session = session;
    this.revision = 0;
    await this.clear();
    return session;
  }

  attach(surface: OhosDockSurface, widthPx: number, heightPx: number, density: number): void {
    if (surface !== this.surface) {
      this.clear();
      this.surface = surface;
      this.widthPx = 0;
      this.heightPx = 0;
      this.density = 0;
    }
    this.resize(surface, widthPx, heightPx, density);
  }

  resize(surface: OhosDockSurface, widthPx: number, heightPx: number, density: number): void {
    if (surface !== this.surface || (widthPx === this.widthPx &&
        heightPx === this.heightPx && density === this.density)) return;
    this.widthPx = widthPx;
    this.heightPx = heightPx;
    this.density = density;
    this.clear();
    this.availabilityChanged();
  }

  detach(surface: OhosDockSurface | null = this.surface): void {
    if (surface === null || surface !== this.surface) return;
    this.clear();
    this.surface = null;
    this.availabilityChanged();
  }

  private async render(surface: OhosDockSurface, state: OhosNativeDockState | null): Promise<boolean> {
    try {
      return await surface.render(state);
    } catch (_) {
      return false;
    }
  }

  private clear(): Promise<boolean> {
    this.model = null;
    return this.surface === null ? Promise.resolve(true) : this.render(this.surface, null);
  }

  async update(args: Record<string, Object>, material: boolean): Promise<boolean> {
    const session = args['session'];
    const revision = args['revision'];
    if (session !== this.session || this.session === 0 || typeof revision !== 'number' ||
        !Number.isSafeInteger(revision) || revision <= this.revision) return false;
    this.revision = revision;
    if (args['visible'] !== true || this.surface === null) {
      await this.clear();
      return args['visible'] === false;
    }

    this.surface.measure?.();
    const fields = ['xPx', 'yPx', 'widthPx', 'heightPx', 'viewportWidthPx', 'viewportHeightPx', 'selected'];
    const validNumbers = fields.every((k: string): boolean => {
      const value = args[k];
      return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0;
    });
    const state = new OhosNativeDockState();
    state.xPx = Number(args['xPx']);
    state.yPx = Number(args['yPx']);
    state.widthPx = Number(args['widthPx']);
    state.heightPx = Number(args['heightPx']);
    state.viewportWidthPx = Number(args['viewportWidthPx']);
    state.viewportHeightPx = Number(args['viewportHeightPx']);
    state.selected = Number(args['selected']);
    const labels = args['labels'];
    if (!validNumbers || state.selected >= 4 || !Array.isArray(labels) ||
        labels.length !== 4 || !labels.every((label: Object): boolean =>
          typeof label === 'string' && label.trim().length > 0) ||
        !Number.isFinite(this.density) || this.density <= 0 ||
        this.widthPx <= 0 || this.heightPx <= 0 ||
        Math.abs(state.viewportWidthPx - this.widthPx) > 1 ||
        Math.abs(state.viewportHeightPx - this.heightPx) > 1 ||
        state.widthPx < 1 || state.heightPx < 1 ||
        state.xPx + state.widthPx > this.widthPx + 1 ||
        state.yPx + state.heightPx > this.heightPx + 1) {
      await this.clear();
      return false;
    }

    state.session = this.session;
    state.revision = revision;
    state.dockWidth = state.widthPx / this.density;
    state.dockHeight = state.heightPx / this.density;
    state.dark = args['dark'] === true;
    state.highContrast = args['highContrast'] === true;
    state.reduceMotion = args['reduceMotion'] === true;
    state.interactiveMaterials = material;
    state.labels = (labels as Array<string>).slice();
    const scale = args['textScale'];
    if (typeof scale === 'number' && Number.isFinite(scale) && scale > 0) state.textScale = scale;
    this.model = state;
    const rendered = await this.render(this.surface, state);
    if (this.model !== state) return false;
    if (!rendered) await this.clear();
    return rendered;
  }

  action(state: OhosNativeDockState, index: number, kind: string): void {
    if (this.surface === null || this.model === null ||
        state.session !== this.session || state.revision !== this.model.revision ||
        !Number.isInteger(index) || index < 0 || index >= 4 ||
        (kind !== 'select' && kind !== 'longPress')) return;
    this.activate(state.session, state.revision, index, kind);
  }
}
