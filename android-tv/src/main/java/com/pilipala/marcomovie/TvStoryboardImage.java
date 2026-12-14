// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapRegionDecoder;
import android.graphics.Rect;

/** Decode only the declared image cue with the same size limits in the timeline and episode cards. */
final class TvStoryboardImage {
    private TvStoryboardImage() {}

    static Bitmap decode(
            TvSeekStoryboard storyboard,
            TvSeekStoryboard.Cue cue,
            TvPreviewRangeFile.Budget currentBudget) {
        BitmapRegionDecoder decoder = null;
        try {
            byte[] bytes = storyboard.sheet(cue, currentBudget);
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
            int w = bounds.outWidth, h = bounds.outHeight;
            if (w <= 0 || h <= 0 || w > 8192 || h > 8192 || (long) w * h > 8_388_608L) return null;
            int right = cue.w == 0 ? w : cue.x + cue.w;
            int bottom = cue.h == 0 ? h : cue.y + cue.h;
            if (right > w || bottom > h) return null;
            Rect crop = new Rect(cue.x, cue.y, right, bottom);
            BitmapFactory.Options sample = new BitmapFactory.Options();
            sample.inSampleSize = 1;
            while (crop.width() / sample.inSampleSize > 512
                    || crop.height() / sample.inSampleSize > 288) {
                sample.inSampleSize *= 2;
            }
            decoder = BitmapRegionDecoder.newInstance(bytes, 0, bytes.length, false);
            return decoder == null ? null : decoder.decodeRegion(crop, sample);
        } catch (Exception | OutOfMemoryError unavailable) {
            return null;
        } finally {
            if (decoder != null) decoder.recycle();
        }
    }
}
