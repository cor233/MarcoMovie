package com.pilipala.marcomovie;

import android.animation.ValueAnimator;
import android.graphics.LightingColorFilter;
import android.view.Gravity;
import android.widget.FrameLayout;
import android.widget.ImageView;

/** Optional branded intro while startup data is loading. */
final class StartupIntro extends FrameLayout {
    private final MainActivity host;
    final ImageView artwork;
    private ValueAnimator highlight;

    static void show(MainActivity host) {
        if (host.layoutReady || host.startupIntro != null
                || !host.prefs.getBoolean(Prefs.STARTUP_ANIMATION, true)) return;
        StartupIntro intro = new StartupIntro(host);
        host.startupIntro = intro;
        host.root.addView(intro, new FrameLayout.LayoutParams(-1, -1));
    }

    private StartupIntro(MainActivity host) {
        super(host);
        this.host = host;
        setTag("startup-intro");
        setBackgroundColor(getResources().getColor(R.color.window_background));
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        setFocusable(false);
        setClickable(false);
        artwork = new ImageView(host);
        artwork.setScaleType(ImageView.ScaleType.FIT_XY);
        // MarcoMovie Brand Kit, For-Dark / Hybrid-Original-Texture, vertical lockup.
        artwork.setImageResource(R.drawable.tv_start_brand);
        int width = getResources().getDimensionPixelSize(R.dimen.tv_start_brand_width);
        int height = getResources().getDimensionPixelSize(R.dimen.tv_start_brand_height);
        addView(artwork, new FrameLayout.LayoutParams(width, height, Gravity.CENTER));
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (host.layoutIntro
                && !host.reduced
                && host.prefs.getBoolean(Prefs.STARTUP_ANIMATION, true)) {
            // A short lift in the silver highlights keeps the film perforations and lettering
            // still.
            highlight = ValueAnimator.ofInt(0, 30, 0);
            highlight.setDuration(410);
            highlight.addUpdateListener(
                    animation -> {
                        int light = (int) animation.getAnimatedValue();
                        if (light == 0) artwork.clearColorFilter();
                        else
                            artwork.setColorFilter(
                                    new LightingColorFilter(
                                            0xffffffff,
                                            android.graphics.Color.rgb(light, light, light)));
                    });
            highlight.start();
        }
    }

    void stopMotion() {
        if (highlight != null) {
            highlight.cancel();
            highlight = null;
        }
        artwork.clearColorFilter();
    }

    void cancel() {
        stopMotion();
        if (getParent() instanceof FrameLayout) ((FrameLayout) getParent()).removeView(this);
        if (host.startupIntro == this) host.startupIntro = null;
    }

    @Override
    protected void onDetachedFromWindow() {
        stopMotion();
        if (host.startupIntro == this) host.startupIntro = null;
        super.onDetachedFromWindow();
    }
}
