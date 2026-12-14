// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.graphics.Color;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.os.Build;

/**
 * Tiered Apple TV (tvOS) Liquid Glass surface & frameless loading scrim factory tailored for Android
 * 6.0+ TVs (API 23+). Never forces expensive per-frame backdrop capture on low-RAM boxes or during
 * fullscreen video playback.
 */
final class TvGlassTier {
    static final int PREF_AUTO = 0;
    static final int PREF_CINEMA = 1;
    static final int PREF_BALANCED = 2;
    static final int PREF_MINIMAL = 3;

    static final int TIER_MINIMAL = 0;
    static final int TIER_BALANCED = 1;
    static final int TIER_CINEMA = 2;

    private TvGlassTier() {}

    static int clampPref(int pref) {
        return Math.max(PREF_AUTO, Math.min(PREF_MINIMAL, pref));
    }

    /** Pure-JVM glass tier resolver deterministic across API levels, RAM classes, and prefs. */
    static int resolveEffectiveTier(
            int savedPref, boolean reduceTransparency, boolean isLowRam, int sdkInt) {
        if (reduceTransparency) return TIER_MINIMAL;
        int pref = clampPref(savedPref);
        if (pref == PREF_MINIMAL) return TIER_MINIMAL;
        if (pref == PREF_CINEMA) return isLowRam ? TIER_BALANCED : TIER_CINEMA;
        if (pref == PREF_BALANCED) return TIER_BALANCED;
        if (isLowRam) return TIER_MINIMAL;
        return sdkInt >= 31 ? TIER_CINEMA : TIER_BALANCED;
    }

    static String tierSummaryLabel(int savedPref, int effectiveTier) {
        int pref = clampPref(savedPref);
        String activeName =
                effectiveTier == TIER_CINEMA
                        ? "影院通透"
                        : (effectiveTier == TIER_BALANCED ? "平衡柔光" : "极简省电");
        switch (pref) {
            case PREF_CINEMA:
                return "影院通透玻璃 · 多层镜面高光";
            case PREF_BALANCED:
                return "平衡柔光玻璃 · 60fps 流畅";
            case PREF_MINIMAL:
                return "极简高对比 · 省电低占用";
            default:
                return "自动推荐（当前：" + activeName + "）";
        }
    }

    static int currentTier(MainActivity a) {
        if (a == null || a.prefs == null) return TIER_BALANCED;
        int pref = a.prefs.getInt(Prefs.TV_GLASS_TIER, PREF_AUTO);
        boolean reduceTrans = a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        return resolveEffectiveTier(pref, reduceTrans, a.isLowRamTv(), Build.VERSION.SDK_INT);
    }

    /**
     * Multi-layer specular Liquid Glass capsule drawable for TV top nav, player HUD dock, and
     * floating action pills. Layer 1 adds a crisp top specular rim over the tinted glass body.
     */
    static Drawable createLiquidCapsule(
            MainActivity a, float radiusPx, int tier, boolean elevated) {
        int[] baseColors;
        int rimColor;
        int specularTop;
        if (tier == TIER_MINIMAL) {
            baseColors = new int[] {0xf41a1e28, 0xf4131720};
            rimColor = 0x44ffffff;
            specularTop = 0;
        } else if (tier == TIER_CINEMA) {
            baseColors =
                    elevated
                            ? new int[] {0xc41a2130, 0xae101520}
                            : new int[] {0xb0171e2c, 0x9c0f1520};
            rimColor = 0x4aeef6ff;
            specularTop = 0x26ffffff;
        } else {
            baseColors =
                    elevated
                            ? new int[] {0xd8181d29, 0xca10141e}
                            : new int[] {0xc4161c28, 0xb60f141e};
            rimColor = 0x34ffffff;
            specularTop = 0x18ffffff;
        }

        GradientDrawable base =
                new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, baseColors);
        base.setCornerRadius(radiusPx);
        int strokePx = Math.max(1, a != null ? a.dp(0.95f) : 1);
        base.setStroke(strokePx, rimColor);

        if (specularTop == 0) {
            return base;
        }

        GradientDrawable highlight =
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {specularTop, 0x06ffffff, Color.TRANSPARENT});
        highlight.setCornerRadius(Math.max(0f, radiusPx - strokePx));

        LayerDrawable layered = new LayerDrawable(new Drawable[] {base, highlight});
        int inset = Math.max(1, strokePx);
        layered.setLayerInset(1, inset, inset, inset, inset);
        return layered;
    }

    static void frostWindow(MainActivity a, android.view.Window window) {
        if (window == null
                || !a.isTvDevice()
                || Build.VERSION.SDK_INT < 31
                || currentTier(a) != TIER_CINEMA) return;
        FrostApi31.apply(a, window);
    }

    private static final class FrostApi31 {
        static void apply(MainActivity a, android.view.Window window) {
            if (!a.getWindowManager().isCrossWindowBlurEnabled()) return;
            android.view.WindowManager.LayoutParams attrs = window.getAttributes();
            attrs.setBlurBehindRadius(a.dp(16));
            attrs.flags |= android.view.WindowManager.LayoutParams.FLAG_BLUR_BEHIND;
            window.setAttributes(attrs);
        }
    }

    /** Liquid Glass surface for modal dialogs, playback error panels, and guide cards. */
    static Drawable createLiquidPanel(MainActivity a, float radiusPx, int tier) {
        int[] baseColors;
        int rimColor;
        int specularTop;
        if (tier == TIER_MINIMAL) {
            baseColors = new int[] {0xf7181c24, 0xf7131720};
            rimColor = 0x48ffffff;
            specularTop = 0;
        } else if (tier == TIER_CINEMA) {
            baseColors = new int[] {0xe0171f2e, 0xd4101622};
            rimColor = 0x42eaf3ff;
            specularTop = 0x1effffff;
        } else {
            baseColors = new int[] {0xec171d29, 0xe411151f};
            rimColor = 0x36ffffff;
            specularTop = 0x14ffffff;
        }

        GradientDrawable base =
                new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, baseColors);
        base.setCornerRadius(radiusPx);
        int strokePx = Math.max(1, a != null ? a.dp(1) : 1);
        base.setStroke(strokePx, rimColor);
        if (specularTop == 0) {
            return base;
        }

        GradientDrawable highlight =
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {specularTop, 0x05ffffff, Color.TRANSPARENT});
        highlight.setCornerRadius(Math.max(0f, radiusPx - strokePx));
        LayerDrawable layered = new LayerDrawable(new Drawable[] {base, highlight});
        layered.setLayerInset(1, strokePx, strokePx, strokePx, strokePx);
        return layered;
    }

    /**
     * Borderless soft radial vignette behind the centered playback loader — removes the awkward
     * rectangular outline while preserving speed text readability on bright frames.
     */
    static GradientDrawable framelessLoadingScrim(MainActivity a) {
        GradientDrawable radial = new GradientDrawable();
        radial.setGradientType(GradientDrawable.RADIAL_GRADIENT);
        radial.setGradientCenter(0.5f, 0.5f);
        radial.setGradientRadius(a != null ? a.dp(84) : 168);
        radial.setColors(new int[] {0x74080a10, 0x38080a10, Color.TRANSPARENT});
        return radial;
    }
}
