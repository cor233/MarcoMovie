package com.pilipala.marcomovie;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.LayerDrawable;
import android.view.View;

/** Programme progress, independent of the measured width of the slot. */
final class TvLiveProgressView extends View {
    private final Drawable fill;

    TvLiveProgressView(MainActivity a) {
        super(a);
        LayerDrawable layers = TvLiveStyle.progressDrawable(a);
        fill = layers.getDrawable(1);
        setBackground(layers);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    void bind(int progress, boolean available) {
        fill.setLevel(Math.max(0, Math.min(1000, progress)) * 10);
        setVisibility(available ? VISIBLE : INVISIBLE);
    }

    void setFocusedPalette(boolean focused) {
        setSelected(focused);
    }
}
