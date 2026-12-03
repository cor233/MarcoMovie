// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import { AbilityAware, AbilityPluginBinding, FlutterPlugin, FlutterPluginBinding,
  MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { recordFromDynamicObject } from './OhosDynamicBridge';
import { OHOS_DOCK_CONTROLLER, OHOS_DOCK_REQUEST, OhosNativeDockController } from './OhosNativeDockModel';

export class OhosNativeDockPlugin implements FlutterPlugin, AbilityAware, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;
  private listening: boolean = false;
  private readonly controller: OhosNativeDockController = new OhosNativeDockController(
    (): void => { this.channel?.invokeMethod('availabilityChanged', null); },
    (session: number, revision: number, index: number, kind: string): void => {
      const action: Record<string, Object> = { 'session': session, 'revision': revision, 'index': index, 'kind': kind };
      this.channel?.invokeMethod('action', action);
    });
  private readonly offerController = (): void => {
    this.context?.eventHub.emit(OHOS_DOCK_CONTROLLER, this.controller);
  };

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  getUniqueClassName(): string { return 'OhosNativeDockPlugin'; }

  private bind(): void {
    if (this.listening || this.context === null || this.channel === null) return;
    this.context.eventHub.on(OHOS_DOCK_REQUEST, this.offerController);
    this.listening = true;
    this.offerController();
  }

  private unbind(): void {
    if (this.listening && this.context !== null) {
      this.context.eventHub.off(OHOS_DOCK_REQUEST, this.offerController);
    }
    this.listening = false;
    this.controller.detach();
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.pilipala.marcomovie/ohos_dock');
    this.channel.setMethodCallHandler(this);
    this.bind();
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.unbind();
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    this.unbind();
    this.context = binding.getAbility().context as common.UIAbilityContext;
    this.bind();
  }

  onDetachedFromAbility(): void {
    this.unbind();
    this.context = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'connect') {
      this.controller.connect().then((session: number): void => { result.success(session); })
        .catch((): void => { result.success(null); });
    } else if (call.method === 'update') {
      this.update(call, result);
    } else {
      result.notImplemented();
    }
  }

  private async update(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      const args = recordFromDynamicObject(call.args);
      const device = String(deviceInfo.deviceType).toLowerCase();
      if (device === 'tv' || device === 'smartvision') {
        this.controller.detach();
        result.success(false);
        return;
      }
      let material: boolean = false;
      if (args['visible'] === true && deviceInfo.sdkApiVersion >= 26 &&
          canIUse('SystemCapability.ArkUI.ArkUI.Full')) {
        try {
          const capability = await import('./OhosImmersiveMaterial');
          material = capability.supportsInteractiveMaterials();
        } catch (_) {}
      }
      result.success(await this.controller.update(args, material));
    } catch (_) {
      result.success(false);
    }
  }
}
