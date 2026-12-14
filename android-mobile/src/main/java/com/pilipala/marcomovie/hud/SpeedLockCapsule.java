package com.pilipala.marcomovie.hud;

import android.content.Context;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.pilipala.marcomovie.MotionTokens;
import java.util.Locale;

/**
 * Top-center borderless text indicator for long-press speed boost and swipe-up speed lock.
 *
 * <p>Displays only the current speed multiplier text and concise quick-action hint text with a
 * subtle dark text shadow over the video frame—no floating card box, no icons, and no detent chips.
 */
public final class SpeedLockCapsule extends LinearLayout {
    public static final long LOCKED_DIM_DELAY_MS = 3000L;
    public static final float LOCKED_DIM_ALPHA = 0.72f;
    private static final int DEFAULT_ACCENT_ARGB = 0xFF007AFF;
    private static final int LOCKED_AMBER_ARGB = 0xFFFFB340;
    private static final int PRIMARY_TEXT_ARGB = 0xFFFFFFFF;
    private static final int HINT_TEXT_ARGB = 0xE6F2F4F8;
    private static final int TEXT_SHADOW_ARGB = 0xCC000000;

    private final TextView primaryText;
    private final TextView secondaryText;
    private final Runnable dimRunnable = this::applyDimmedAlpha;

    private int accentColor = DEFAULT_ACCENT_ARGB;
    private boolean reducedMotion;
    private boolean lockedMode;
    private boolean showing;
    private int safeTopPx;

    public SpeedLockCapsule(Context context) {
        super(context);
        setTag("player-speed-lock-capsule");
        setOrientation(VERTICAL);
        setGravity(Gravity.CENTER_HORIZONTAL);
        setFocusable(false);
        setClickable(false);
        setBackground(null);
        setPadding(dp(12), dp(6), dp(12), dp(6));

        float shadowRadius = dp(4);
        float shadowDy = Math.max(1f, dp(1.5f));

        primaryText = new TextView(context);
        primaryText.setTag("player-speed-primary");
        primaryText.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f);
        primaryText.setTextColor(PRIMARY_TEXT_ARGB);
        primaryText.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        primaryText.setSingleLine(true);
        primaryText.setIncludeFontPadding(false);
        primaryText.setGravity(Gravity.CENTER);
        primaryText.setShadowLayer(shadowRadius, 0f, shadowDy, TEXT_SHADOW_ARGB);
        addView(primaryText, new LayoutParams(-2, -2));

        secondaryText = new TextView(context);
        secondaryText.setTag("player-speed-secondary");
        secondaryText.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        secondaryText.setTextColor(HINT_TEXT_ARGB);
        secondaryText.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
        secondaryText.setSingleLine(true);
        secondaryText.setIncludeFontPadding(false);
        secondaryText.setGravity(Gravity.CENTER);
        secondaryText.setShadowLayer(shadowRadius, 0f, shadowDy, TEXT_SHADOW_ARGB);
        LayoutParams secLp = new LayoutParams(-2, -2);
        secLp.topMargin = dp(4);
        addView(secondaryText, secLp);

        if (Build.VERSION.SDK_INT >= 21) {
            setElevation(0f);
        }
        setVisibility(View.GONE);
    }

    private int dp(float v) {
        float d = getResources() != null ? getResources().getDisplayMetrics().density : 1f;
        return Math.max(1, Math.round(v * d));
    }

    public static String formatSpeed(float speed) {
        if (Math.abs(speed - Math.round(speed)) < 0.01f) {
            return String.format(Locale.US, "%.1f×", speed);
        }
        if (Math.abs(speed * 10f - Math.round(speed * 10f)) < 0.01f) {
            return String.format(Locale.US, "%.1f×", speed);
        }
        return String.format(Locale.US, "%.2f×", speed);
    }

    public void setAccentColor(int accentArgb) {
        this.accentColor = accentArgb == 0 ? DEFAULT_ACCENT_ARGB : accentArgb;
    }

    public void setStatusIcons(Drawable lockDrawable, Drawable boostDrawable) {
        // Pure-text indicator intentionally omits icons and popup frames.
    }

    public void setAccessibilityFlags(boolean reducedMotion, boolean reducedTransparency) {
        this.reducedMotion = reducedMotion;
    }

    public void updateSafeTop(int safeTopPx) {
        this.safeTopPx = Math.max(0, safeTopPx);
        if (getLayoutParams() instanceof FrameLayout.LayoutParams) {
            FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) getLayoutParams();
            int nextTop = Math.max(dp(16), this.safeTopPx + dp(16));
            if (lp.topMargin != nextTop) {
                lp.topMargin = nextTop;
                setLayoutParams(lp);
            }
        }
    }

    /**
     * Lifts darker accent presets (such as Graphite Slate {@code #64748B}) toward white so lock-ready
     * text maintains crisp high contrast over video playback.
     */
    public static int ensureDarkSurfaceContrast(int argb) {
        int a = (argb >>> 24) & 0xFF;
        if (a == 0) a = 0xFF;
        int r = (argb >> 16) & 0xFF;
        int g = (argb >> 8) & 0xFF;
        int b = argb & 0xFF;
        double luma = 0.299 * r + 0.587 * g + 0.114 * b;
        if (luma >= 165.0) {
            return (a << 24) | (r << 16) | (g << 8) | b;
        }
        float mix = luma < 125.0 ? 0.42f : 0.35f;
        int nr = Math.min(255, Math.round(r + (255 - r) * mix));
        int ng = Math.min(255, Math.round(g + (255 - g) * mix));
        int nb = Math.min(255, Math.round(b + (255 - b) * mix));
        return (a << 24) | (nr << 16) | (ng << 8) | nb;
    }

    private void revealAnimatedIfNeeded() {
        animate().cancel();
        boolean newlyShown = !showing || getVisibility() != View.VISIBLE;
        showing = true;
        if (!newlyShown || !isAttachedToWindow()) {
            setVisibility(View.VISIBLE);
            setAlpha(1f);
            setTranslationY(0f);
            setScaleX(1f);
            setScaleY(1f);
            return;
        }
        setVisibility(View.VISIBLE);
        setAlpha(0f);
        if (reducedMotion) {
            setTranslationY(0f);
            setScaleX(1f);
            setScaleY(1f);
            animate()
                    .alpha(1f)
                    .setDuration(MotionTokens.DURATION_REDUCED_HUD_FADE_MS)
                    .setInterpolator(MotionTokens.createLinearInterpolator())
                    .withEndAction(null)
                    .start();
        } else {
            setTranslationY(-dp(3));
            setScaleX(1f);
            setScaleY(1f);
            animate()
                    .alpha(1f)
                    .translationY(0f)
                    .setDuration(MotionTokens.DURATION_FAST_MS)
                    .setInterpolator(MotionTokens.createDecelerateInterpolator())
                    .withEndAction(null)
                    .start();
        }
    }

    public void showBoosting(float speed, int detentIndex, boolean lockReady) {
        removeCallbacks(dimRunnable);
        lockedMode = false;
        setClickable(false);
        setOnClickListener(null);
        setBackground(null);

        String speedStr = formatSpeed(speed);
        int lockAccent = ensureDarkSurfaceContrast(accentColor);
        primaryText.setTextColor(lockReady ? lockAccent : PRIMARY_TEXT_ARGB);
        primaryText.setText(speedStr + " 倍速");

        secondaryText.setVisibility(View.VISIBLE);
        secondaryText.setTextColor(lockReady ? lockAccent : HINT_TEXT_ARGB);
        secondaryText.setText(lockReady ? ("松手锁定 " + speedStr) : "左右滑动调速 · 上滑锁定");

        revealAnimatedIfNeeded();
    }

    public void showLocked(float speed, Runnable onUnlockClick) {
        removeCallbacks(dimRunnable);
        lockedMode = true;
        setBackground(null);

        String speedStr = formatSpeed(speed);
        primaryText.setTextColor(LOCKED_AMBER_ARGB);
        primaryText.setText(speedStr + " 已锁定");

        secondaryText.setVisibility(View.VISIBLE);
        secondaryText.setTextColor(HINT_TEXT_ARGB);
        secondaryText.setText("点击恢复原速");

        setClickable(true);
        setOnClickListener(
                v -> {
                    if (onUnlockClick != null) onUnlockClick.run();
                });
        revealAnimatedIfNeeded();
        postDelayed(dimRunnable, LOCKED_DIM_DELAY_MS);
    }

    public void hide() {
        removeCallbacks(dimRunnable);
        lockedMode = false;
        setClickable(false);
        setOnClickListener(null);
        if (!showing && getVisibility() != View.VISIBLE) {
            animate().cancel();
            setAlpha(1f);
            setTranslationY(0f);
            setScaleX(1f);
            setScaleY(1f);
            return;
        }
        showing = false;
        animate().cancel();
        if (!isAttachedToWindow()) {
            setAlpha(1f);
            setTranslationY(0f);
            setScaleX(1f);
            setScaleY(1f);
            setVisibility(View.GONE);
            return;
        }
        if (reducedMotion) {
            animate()
                    .alpha(0f)
                    .setDuration(MotionTokens.DURATION_REDUCED_HUD_FADE_MS)
                    .setInterpolator(MotionTokens.createLinearInterpolator())
                    .withEndAction(
                            () -> {
                                if (!showing) {
                                    setVisibility(View.GONE);
                                    setAlpha(1f);
                                    setTranslationY(0f);
                                }
                            })
                    .start();
        } else {
            animate()
                    .alpha(0f)
                    .translationY(-dp(3))
                    .setDuration(MotionTokens.DURATION_FAST_MS)
                    .setInterpolator(MotionTokens.createAccelerateInterpolator())
                    .withEndAction(
                            () -> {
                                if (!showing) {
                                    setVisibility(View.GONE);
                                    setAlpha(1f);
                                    setTranslationY(0f);
                                }
                            })
                    .start();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        removeCallbacks(dimRunnable);
        animate().withEndAction(null).cancel();
        super.onDetachedFromWindow();
    }

    private void applyDimmedAlpha() {
        if (!lockedMode || !showing || getVisibility() != View.VISIBLE) return;
        if (reducedMotion) {
            setAlpha(LOCKED_DIM_ALPHA);
        } else {
            animate()
                    .alpha(LOCKED_DIM_ALPHA)
                    .setDuration(MotionTokens.DURATION_STANDARD_MS)
                    .setInterpolator(MotionTokens.createLinearInterpolator())
                    .start();
        }
    }
}
