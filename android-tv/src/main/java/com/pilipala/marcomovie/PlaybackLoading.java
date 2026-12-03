package com.pilipala.marcomovie;

import android.graphics.*;
import android.view.*;
import android.widget.*;

/** Current-page playback feedback; never creates a navigation destination. */
final class PlaybackLoading extends FrameLayout {
    private final BrandLogoLoaderView loader;
    private final TextView speedView;
    private final NetworkSpeedMonitor speedMonitor;

    PlaybackLoading(MainActivity a) {
        super(a);
        setTag("playback-loading");
        setContentDescription("正在加载播放");
        UiCompat.setBackground(this, UiCompat.createFocusSafeColorBackground(0x66000000));
        UiCompat.setDefaultFocusHighlightEnabled(this, false);
        setFocusable(true);
        setFocusableInTouchMode(true);
        setClickable(true);

        LinearLayout pill = new LinearLayout(a);
        pill.setOrientation(LinearLayout.VERTICAL);
        pill.setGravity(Gravity.CENTER_HORIZONTAL);
        pill.setPadding(a.dp(28), a.dp(22), a.dp(28), a.dp(20));
        pill.setBackground(TvGlassTier.framelessLoadingScrim(a));
        UiCompat.setElevation(pill, 0);

        int logoSize = a.dp(a.isTvDevice() ? 42 : 34);
        loader = new BrandLogoLoaderView(a);
        loader.setTag("playback-loading-logo");
        loader.setReducedMotion(a.reduced);
        loader.setActive(true);
        pill.addView(loader, new LinearLayout.LayoutParams(logoSize, logoSize));

        speedView =
                a.text(
                        NetworkSpeedMonitor.formatSpeedLabel(0L),
                        a.isTvDevice() ? 13f : 12f,
                        0xffd7e5f5);
        speedView.setTag("playback-loading-speed");
        speedView.setFontFeatureSettings("tnum");
        speedView.setIncludeFontPadding(false);
        speedView.setSingleLine(true);
        UiCompat.setShadowLayer(speedView, a.dp(4), 0, a.dp(1.5f), 0xcc000000);
        speedView.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        if (android.os.Build.VERSION.SDK_INT >= 19) {
            speedView.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_NONE);
        }
        LinearLayout.LayoutParams spdLp = new LinearLayout.LayoutParams(-2, -2);
        spdLp.topMargin = a.dp(10);
        pill.addView(speedView, spdLp);

        speedMonitor =
                new NetworkSpeedMonitor(
                        () -> {
                            if (a.activeEpisode != null
                                    && NetworkSpeedMonitor.isLocalMediaUrl(a.activeEpisode.url)) {
                                return 0L;
                            }
                            return a.player != null ? a.player.networkSpeedBytesPerSec() : -1L;
                        },
                        (bps, formatted) -> speedView.setText(formatted));

        addView(pill, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (loader != null) loader.setActive(getVisibility() == View.VISIBLE);
        if (speedMonitor != null && getVisibility() == View.VISIBLE) speedMonitor.start();
    }

    @Override
    protected void onVisibilityChanged(View changedView, int visibility) {
        super.onVisibilityChanged(changedView, visibility);
        boolean vis = visibility == View.VISIBLE && isAttachedToWindow();
        if (loader != null) loader.setActive(vis);
        if (speedMonitor != null) {
            if (vis) speedMonitor.start();
            else speedMonitor.stop();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        if (loader != null) loader.setActive(false);
        if (speedMonitor != null) speedMonitor.stop();
        super.onDetachedFromWindow();
    }
}
