import { uiMaterial } from '@kit.ArkUI';

export function supportsInteractiveMaterials(): boolean {
  return uiMaterial.isImmersiveMaterialSupported() &&
    uiMaterial.getMaterialInfo().state !== uiMaterial.MaterialState.DISABLE &&
    uiMaterial.getGlobalMaterialLevel() !== uiMaterial.MaterialLevel.SMOOTH;
}
