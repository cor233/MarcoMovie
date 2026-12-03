// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import { UIContext } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';

// Only the independent preview host imports this module. The ID identifies a
// live ArkUI Row surrounding the production Dock, so its size comes from layout.
export async function emitDockSnapshot(context: UIContext, selected: number, id: number): Promise<void> {
  const pixels: image.PixelMap = await context.getComponentSnapshot().get('marco-preview-selection-' + selected);
  try {
    const info: image.ImageInfo = await pixels.getImageInfo();
    const packer: image.ImagePacker = image.createImagePacker();
    try {
      const png = await packer.packToData(pixels, { format: 'image/png', quality: 100 });
      const encoded: string = new util.Base64Helper().encodeToStringSync(new Uint8Array(png));
      const chunkLength: number = 512;
      const count: number = Math.ceil(encoded.length / chunkLength);
      console.info(`MARCO_SNAP_BEGIN ${id} ${selected} ${info.size.width} ${info.size.height} ${png.byteLength} ${count}`);
      for (let i = 0; i < count; ++i) {
        const chunk: string = encoded.slice(i * chunkLength, (i + 1) * chunkLength);
        console.info(`MARCO_SNAP_PART ${id} ${i} ${chunk}`);
      }
      console.info(`MARCO_SNAP_END ${id} ${count} ${png.byteLength}`);
    } finally {
      await packer.release();
    }
  } finally {
    await pixels.release();
  }
}
