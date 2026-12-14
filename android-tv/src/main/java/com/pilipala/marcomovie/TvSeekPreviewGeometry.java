// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

final class TvSeekPreviewGeometry {
    private TvSeekPreviewGeometry() {}

    /** Leave room for the timestamp, the node and its gap; retain the 16:9 image aspect ratio. */
    static int width(int preferred, int safeWidth, int safeTop, int nodeTop, int gap, int caption) {
        int above = Math.max(0, nodeTop - gap - safeTop - caption);
        return Math.max(0, Math.min(Math.min(preferred, safeWidth), (int) (above * 16L / 9)));
    }

    static int left(int center, int width, int safeLeft, int safeRight) {
        return Math.max(safeLeft, Math.min(center - width / 2, safeRight - width));
    }
}
