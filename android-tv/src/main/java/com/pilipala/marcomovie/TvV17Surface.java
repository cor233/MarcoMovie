package com.pilipala.marcomovie;

import android.graphics.drawable.GradientDrawable;

/** Lightweight tinted surfaces; no video capture, blur, or output-surface replacement. */
final class TvV17Surface {
    static GradientDrawable rounded(int color, float radiusPx, int strokeColor, int strokePx) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(radiusPx);
        if (strokePx > 0) shape.setStroke(strokePx, strokeColor);
        return shape;
    }

    static GradientDrawable panel(TvV17Theme theme, float radiusPx) {
        return rounded(
                theme.reducedTransparency ? TvV17Theme.OPAQUE_SURFACE : TvV17Theme.SURFACE,
                radiusPx,
                0x1affffff,
                1);
    }

    /** L1 frameless translucent section container (no outer border). */
    static GradientDrawable sectionContainer(TvV17Theme theme, float radiusPx) {
        boolean opaque = theme != null && theme.reducedTransparency;
        return rounded(
                opaque ? TvV17Theme.OPAQUE_SURFACE : TvV17Theme.SURFACE_GROUP,
                radiusPx,
                0,
                0);
    }

    /** L2 elevated card surface with optional subtle hairline edge. */
    static GradientDrawable cardSurface(TvV17Theme theme, float radiusPx) {
        boolean opaque = theme != null && theme.reducedTransparency;
        return rounded(
                opaque ? TvV17Theme.OPAQUE_SURFACE : TvV17Theme.SURFACE_CARD,
                radiusPx,
                0x14ffffff,
                1);
    }

    /** L3 high-contrast white-jade active focus pill. */
    static GradientDrawable focusPill(float radiusPx) {
        return rounded(TvV17Theme.FOCUS, radiusPx, 0, 0);
    }

    static android.graphics.drawable.Drawable liquidPanel(MainActivity a, float radiusPx) {
        return TvGlassTier.createLiquidPanel(a, radiusPx, TvGlassTier.currentTier(a));
    }

    /** Readable TV overlay. No backdrop capture; reduced transparency is fully opaque. */
    static GradientDrawable navigationEdge(TvV17Theme theme) {
        return navigationEdge(theme, false);
    }

    /** Static frosted tint: no blur passes, video readback or continuous repaint. */
    static GradientDrawable navigationEdge(TvV17Theme theme, boolean expanded) {
        if (theme.reducedTransparency) {
            return new GradientDrawable(
                    GradientDrawable.Orientation.LEFT_RIGHT,
                    new int[] {0xff161c26, 0xff161c26, 0xff161c26, 0x00161c26});
        }
        return new GradientDrawable(
                GradientDrawable.Orientation.LEFT_RIGHT,
                expanded
                        ? new int[] {0xf40d0f14, 0xde0d0f14, 0x990d0f14, 0x000d0f14}
                        : new int[] {0x880d0f14, 0x380d0f14, 0x000d0f14});
    }
}
