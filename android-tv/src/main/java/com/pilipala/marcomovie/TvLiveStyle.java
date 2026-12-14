package com.pilipala.marcomovie;

import android.content.res.ColorStateList;
import android.graphics.drawable.ClipDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.graphics.drawable.StateListDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.TextView;

/** Shared TV live guide, drawer, and playback tokens. */
final class TvLiveStyle {
    static final int BG = TvV17Theme.BACKGROUND;
    static final int RAIL = 0x66161c26;
    static final int ROW = 0x00000000;
    static final int ROW_SELECTED = 0x1affffff;
    static final int PANEL = TvV17Theme.SURFACE;
    static final int PANEL_OPAQUE = 0xff161c26;
    static final int SCRIM_CLEAR = 0x000d0f14;
    static final int SCRIM_DARK = 0xf20d0f14;
    static final int DRAWER_CLEAR = 0x000a1222;
    static final int PANEL_HAIRLINE = 0x14ffffff;
    static final int VIDEO_SHADOW = 0xaa000000;
    static final int TEXT = TvV17Theme.TEXT;
    static final int MUTED = TvV17Theme.MUTED;
    static final int FAINT = 0x8ca9b2be;
    static final int FOCUS = TvV17Theme.FOCUS;
    static final int FOCUS_TEXT = TvV17Theme.FOCUS_TEXT;
    static final int LIVE = 0xffff4d5e;
    static final int PLAYING = 0xff34d399;
    static final int FAV = 0xfff5c451;
    static final int CATCHUP = 0xff7dd3fc;
    static final int PROGRESS_TRACK = 0x33ffffff;
    static final int PROGRESS_FILL = 0xe6f5f5f7;
    static final int FOCUS_PROGRESS_TRACK = 0x330d0f14;
    static final int FOCUS_PROGRESS_FILL = FOCUS_TEXT;

    static final float T_DISPLAY = 44f;
    static final int PILL_HEIGHT = 40;
    static final int PILL_PADDING = 12;
    static final float T_TITLE = 26f;
    static final float T_H1 = 22f;
    static final float T_H2 = 17f;
    static final float T_BODY = 16f;
    static final float T_SUB = 13f;
    static final float T_CAP = 11.5f;

    static final int GRID = 8;
    static final int PAGE_X = 48;
    static final int PAGE_TOP = 32;
    static final int ROW_RADIUS = 12;
    static final int PANEL_RADIUS = 20;
    static final int BANNER_RADIUS = 24;
    static final int BADGE_RADIUS = 6;
    static final int ROW_HEIGHT = 64;
    static final int COMPACT_ROW_HEIGHT = 56;
    static final int GROUP_HEIGHT = 44;
    static final int GLYPH_SMALL = 16;
    static final int GLYPH_LARGE = 20;
    static final long GROUP_SETTLE_MS = 150;
    static final long INSPECTOR_SETTLE_MS = 120;
    static final long DRAWER_ENTER_MS = 180;
    static final long DRAWER_EXIT_MS = 140;
    static final long BANNER_ENTER_MS = 200;
    static final long BANNER_EXIT_MS = 160;
    static final long BANNER_CROSSFADE_MS = 90;

    private static final int[] SELECTED = {android.R.attr.state_selected};
    private static final int[] DEFAULT = {};

    private TvLiveStyle() {}

    static void applyBackdrop(MainActivity a, View root) {
        TvPageSurface.applyBackdrop(a, root, Prefs.BG_MODE_GRADIENT);
    }

    static GradientDrawable drawerBackdrop(MainActivity a) {
        if (reducedTransparency(a)) return rounded(a, PANEL_OPAQUE, 0);
        return new GradientDrawable(
                GradientDrawable.Orientation.LEFT_RIGHT, new int[] {SCRIM_DARK, DRAWER_CLEAR});
    }

    static GradientDrawable bottomScrim() {
        return new GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM, new int[] {SCRIM_CLEAR, SCRIM_DARK});
    }

    static boolean reducedTransparency(MainActivity a) {
        return a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
    }

    static GradientDrawable rounded(MainActivity a, int color, int radius) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setColor(color);
        drawable.setCornerRadius(a.dp(radius));
        return drawable;
    }

    static GradientDrawable panel(MainActivity a, int radius) {
        return rounded(a, reducedTransparency(a) ? PANEL_OPAQUE : PANEL, radius);
    }

    static GradientDrawable badge(MainActivity a, int color) {
        return rounded(a, color, BADGE_RADIUS);
    }

    static int rowBackground(boolean selected) {
        return selected ? ROW_SELECTED : ROW;
    }

    static int focusFill() {
        return FOCUS;
    }

    static void styleRow(MainActivity a, View row, boolean focused, boolean selected) {
        FocusMotion.style(
                a, row, focused, rowBackground(selected), focusFill(), ROW_RADIUS,
                TEXT, FOCUS_TEXT, false, 1f);
    }

    static void styleControl(MainActivity a, View view, boolean focused, int idle) {
        FocusMotion.style(
                a, view, focused, idle, focusFill(), ROW_RADIUS,
                TEXT, FOCUS_TEXT, false, MotionTokens.TV_FOCUS_PILL_SCALE);
    }

    static ColorStateList rowTextColors(int idleColor) {
        return new ColorStateList(new int[][] {SELECTED, DEFAULT},
                new int[] {FOCUS_TEXT, idleColor});
    }

    static void videoShadow(MainActivity a, TextView text) {
        UiCompat.setShadowLayer(text, a.dp(2), 0, a.dp(1), VIDEO_SHADOW);
    }

    static LayerDrawable progressDrawable(MainActivity a) {
        StateListDrawable track = new StateListDrawable();
        track.addState(SELECTED, rounded(a, FOCUS_PROGRESS_TRACK, 2));
        track.addState(DEFAULT, rounded(a, PROGRESS_TRACK, 2));
        StateListDrawable fill = new StateListDrawable();
        fill.addState(SELECTED, rounded(a, FOCUS_PROGRESS_FILL, 2));
        fill.addState(DEFAULT, rounded(a, PROGRESS_FILL, 2));
        return new LayerDrawable(new Drawable[] {
            track, new ClipDrawable(fill, Gravity.LEFT, ClipDrawable.HORIZONTAL)
        });
    }
    /** Compatibility palette for callers of the former channel monogram helper. */
    static int channelMonogramBgColor(String channelName) {
        if (channelName == null || channelName.trim().isEmpty()) return 0x26ffffff;
        int hash = channelName.trim().toUpperCase(java.util.Locale.ROOT).hashCode() * 0x9e3779b9;
        return android.graphics.Color.HSVToColor(new float[] {(hash >>> 1) % 360, .40f, .42f});
    }

    static void bindMonogram(TextView monogram, String name) {
        monogram.setText(LivePreferences.channelMonogram(name));
        ((GradientDrawable) monogram.getBackground()).setColor(
                TvLiveChannelDrawer.channelMonogramBgColor(name));
    }
}
