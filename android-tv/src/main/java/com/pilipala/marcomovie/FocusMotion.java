package com.pilipala.marcomovie;

import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.view.animation.DecelerateInterpolator;
import android.widget.TextView;

/** Shared frame clock and velocity-preserving focus/press springs. No layout animation. */
final class FocusMotion {
    static final float TV_SPRING_FREQ = 17.5f;
    static final float TV_SPRING_THRESH = 0.002f;
    private static DecelerateInterpolator tvDecelCache;
    private static android.view.animation.Interpolator tvSpringCurveCache;
    private static Object tvZeroShadowOutline;

    static void applyZeroShadowOutline(View view) {
        if (view == null || android.os.Build.VERSION.SDK_INT < 21) return;
        try {
            if (tvZeroShadowOutline == null) {
                tvZeroShadowOutline =
                        new ViewOutlineProvider() {
                            @Override
                            public void getOutline(View v, android.graphics.Outline outline) {
                                outline.setRect(0, 0, v.getWidth(), v.getHeight());
                                outline.setAlpha(0f);
                            }
                        };
            }
            ViewOutlineProvider provider = (ViewOutlineProvider) tvZeroShadowOutline;
            if (view.getOutlineProvider() != provider) {
                view.setOutlineProvider(provider);
            }
            if (view.getElevation() != 0f) {
                view.setElevation(0f);
            }
        } catch (Throwable ignored) {
        }
    }

    interface ProgressCallback {
        void apply(float progress);
    }

    static final class SpringHandle {
        final MainActivity a;
        final View view;
        final MotionSpring spring = new MotionSpring(0f, TV_SPRING_FREQ, TV_SPRING_THRESH);
        final float scaleGain;
        final ProgressCallback callback;
        MotionLoop.Step animator;
        boolean focused;

        SpringHandle(MainActivity a, View view, float scaleGain, ProgressCallback callback) {
            this.a = a;
            this.view = view;
            this.scaleGain = Math.max(1f, scaleGain);
            this.callback = callback;
            UiCompat.setDefaultFocusHighlightEnabled(view, false);
            if (a != null && a.isTvDevice()) {
                applyZeroShadowOutline(view);
            }
            view.addOnAttachStateChangeListener(
                    new View.OnAttachStateChangeListener() {
                        @Override
                        public void onViewAttachedToWindow(View v) {
                            unclipAncestors(v);
                        }

                        @Override
                        public void onViewDetachedFromWindow(View v) {
                            stop();
                            spring.snap(focused ? 1f : 0f);
                            applyFrame();
                        }
                    });
            applyFrame();
        }

        void stop() {
            if (animator != null) {
                MotionLoop.remove(animator);
                animator = null;
            }
        }

        void setFocused(boolean nextFocused) {
            focused = nextFocused;
            spring.target(nextFocused ? 1f : 0f);
            if (nextFocused) unclipAncestors(view);
            boolean reduced = isReducedMotion(a);
            if (reduced || !view.isAttachedToWindow()) {
                stop();
                spring.snap(spring.target);
                applyFrame();
                return;
            }
            if (animator == null && spring.step(0f)) {
                animator =
                        seconds -> {
                            if (!view.isAttachedToWindow()) {
                                animator = null;
                                return false;
                            }
                            if (isReducedMotion(a)) {
                                spring.snap(spring.target);
                                applyFrame();
                                animator = null;
                                return false;
                            }
                            boolean moving = spring.step(seconds);
                            applyFrame();
                            if (!moving) animator = null;
                            return moving;
                        };
                MotionLoop.add(animator);
            } else {
                applyFrame();
            }
        }

        void refresh() {
            applyFrame();
        }

        private void applyFrame() {
            float p = Math.max(0f, Math.min(1f, spring.value));
            boolean reduced = isReducedMotion(a);
            float scale = reduced ? 1f : (1f + (scaleGain - 1f) * p);
            if (view.getScaleX() != scale) view.setScaleX(scale);
            if (view.getScaleY() != scale) view.setScaleY(scale);
            if (android.os.Build.VERSION.SDK_INT >= 21 && a != null && a.isTvDevice()) {
                float tz = (!reduced && scaleGain > 1.001f) ? p * a.dp(2) : 0f;
                if (view.getTranslationZ() != tz) view.setTranslationZ(tz);
            }
            if (callback != null) {
                callback.apply(p);
            }
        }
    }

    static SpringHandle bindCustomSpring(
            MainActivity a, View view, float scaleGain, ProgressCallback callback) {
        return new SpringHandle(a, view, scaleGain, callback);
    }

    private static DecelerateInterpolator tvDecel() {
        if (tvDecelCache == null) tvDecelCache = new DecelerateInterpolator();
        return tvDecelCache;
    }

    static android.view.animation.Interpolator tvSpringCurve() {
        if (tvSpringCurveCache == null) {
            tvSpringCurveCache =
                    android.os.Build.VERSION.SDK_INT >= 21
                            ? new android.view.animation.PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f)
                            : tvDecel();
        }
        return tvSpringCurveCache;
    }

    interface EmphasisListener {
        void changed(boolean active);
    }

    static final class State {
        final GradientDrawable background = new GradientDrawable();
        final MotionSpring emphasis = new MotionSpring(0, TV_SPRING_FREQ, TV_SPRING_THRESH),
                compression = new MotionSpring(0, 36f, .0025f);
        MotionLoop.Step animator, preparedAnimator;
        int targetColor, color, stroke, text, normal, active, idleText, activeText, radiusPx;
        int appliedRadiusPx = -1, strokeWidthPx = -1;
        float scale = 1, elevation, gain = 1;
        float baseAlpha = 1f;
        boolean ready, pressed, border, unclipped, tvMode;
        boolean pastMidpoint;
        EmphasisListener onMidpoint;
        String focusFrameGroup;
    }

    static int lerpColor(int start, int end, float fraction) {
        if (start == end || fraction <= 0f) return start;
        if (fraction >= 1f) return end;
        int a0 = (start >>> 24) & 0xff,
                r0 = (start >>> 16) & 0xff,
                g0 = (start >>> 8) & 0xff,
                b0 = start & 0xff;
        int a1 = (end >>> 24) & 0xff,
                r1 = (end >>> 16) & 0xff,
                g1 = (end >>> 8) & 0xff,
                b1 = end & 0xff;
        return ((a0 + Math.round((a1 - a0) * fraction)) << 24)
                | ((r0 + Math.round((r1 - r0) * fraction)) << 16)
                | ((g0 + Math.round((g1 - g0) * fraction)) << 8)
                | (b0 + Math.round((b1 - b0) * fraction));
    }

    static boolean hasDirectScrollChild(ViewGroup g) {
        for (int i = 0, n = g.getChildCount(); i < n; i++) {
            View c = g.getChildAt(i);
            if (c instanceof android.widget.ScrollView
                    || c instanceof android.widget.HorizontalScrollView
                    || "scroll-viewport-clip".equals(c.getTag())) {
                return true;
            }
        }
        return false;
    }

    static void unclipAncestors(View view) {
        if (view == null) return;
        if (view.getContext() instanceof MainActivity
                && !((MainActivity) view.getContext()).isTvDevice()) {
            return;
        }
        ViewParent p = view.getParent();
        while (p instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) p;
            Object tag = g.getTag();
            if (g instanceof android.widget.ScrollView
                    || g instanceof android.widget.HorizontalScrollView
                    || g.getClipToOutline()
                    || "scroll-viewport-clip".equals(tag)
                    || "player-dock".equals(tag)
                    || "app-dialog".equals(tag)
                    || "source-picker".equals(tag)
                    || "account-panel".equals(tag)
                    || "plugin-dialog-card".equals(tag)
                    || "netdisk-qr-bubble".equals(tag)
                    || "search-right-panel".equals(tag)
                    || "search-keyboard-scroll".equals(tag)) {
                break;
            }
            if (!hasDirectScrollChild(g)) {
                if (g.getClipChildren()) g.setClipChildren(false);
                if (g.getClipToPadding()) g.setClipToPadding(false);
            }
            p = g.getParent();
        }
    }

    static State state(View view) {
        UiCompat.setDefaultFocusHighlightEnabled(view, false);
        State state = (State) view.getTag(R.id.focus_motion);
        if (state == null) {
            state = new State();
            view.setTag(R.id.focus_motion, state);
            final State saved = state;
            view.addOnAttachStateChangeListener(
                    new View.OnAttachStateChangeListener() {
                        public void onViewAttachedToWindow(View v) {
                            unclipAncestors(v);
                            saved.unclipped = true;
                        }

                        public void onViewDetachedFromWindow(View v) {
                            cancel(saved);
                            v.animate().cancel();
                            saved.pressed = false;
                            saved.unclipped = false;
                            saved.compression.snap(0);
                            v.setAlpha(1);
                        }
                    });
        }
        return state;
    }

    static void cancel(State state) {
        if (state.animator != null) {
            MotionLoop.remove(state.animator);
            state.animator = null;
        }
    }

    /** Prepare the spring for reused live rows before they can receive focus. */
    static void prepare(MainActivity a, View view) {
        State state = state(view);
        if (state.preparedAnimator == null) state.preparedAnimator = animatorStep(a, view, state);
    }

    static void observeEmphasisMidpoint(View view, EmphasisListener listener) {
        State state = state(view);
        state.onMidpoint = listener;
        listener.changed(state.pastMidpoint);
    }

    static void setBaseAlpha(View view, float alpha) {
        State state = state(view);
        if (state.baseAlpha == alpha) return;
        state.baseAlpha = alpha;
        view.setAlpha(alpha * (1 - .1f * Math.max(0f, Math.min(1f, state.compression.value))));
    }

    static void style(
            MainActivity a,
            View view,
            boolean focused,
            int normal,
            int active,
            int radius,
            int idleText,
            int activeText,
            boolean border,
            float gain) {
        State state = state(view);
        if (!state.unclipped) {
            unclipAncestors(view);
            if (view.isAttachedToWindow()) state.unclipped = true;
        }
        if (state.strokeWidthPx < 0)
            state.strokeWidthPx =
                    Math.max(1, Math.round(view.getResources().getDisplayMetrics().density * 2));
        if (!state.ready) {
            state.ready = true;
            state.color = normal;
            state.text = idleText;
            state.stroke = 0x00f5f5f7;
            state.background.setColor(normal);
            state.background.setStroke(state.strokeWidthPx, state.stroke);
            view.animate().cancel();
        }
        state.targetColor = focused ? active : normal;
        state.normal = normal;
        state.active = active;
        state.idleText = idleText;
        state.activeText = activeText;
        state.border = border;
        state.gain = gain;
        state.tvMode = a != null && a.isTvDevice();
        if (state.tvMode) applyZeroShadowOutline(view);
        state.radiusPx = a.dp(radius);
        if (state.appliedRadiusPx != state.radiusPx && view.getWidth() == 0) {
            state.appliedRadiusPx = state.radiusPx;
            state.background.setCornerRadius(state.radiusPx);
        }
        if (view.getBackground() != state.background) view.setBackground(state.background);
        if (!focused) {
            state.pressed = false;
            state.compression.target(0);
        }
        state.emphasis.target(focused ? 1 : 0);
        transition(a, view, state);
    }

    static boolean isReducedMotion(MainActivity a) {
        return a != null
                && (a.reduced || (a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED, false)));
    }

    static float resolveScale(float gain, float emphasis, float compression, boolean reduced) {
        if (reduced) {
            return MotionTokens.TV_FOCUS_REDUCED_SCALE;
        }
        float f = Math.max(0f, Math.min(1f, emphasis));
        float p = Math.max(0f, Math.min(1f, compression));
        return (1f + (gain - 1f) * f) * (1f - 0.03f * p);
    }

    static int resolveStrokeColor(boolean border, float emphasis, boolean reduced) {
        float f = Math.max(0f, Math.min(1f, emphasis));
        if (reduced) {
            return f >= 0.5f ? MotionTokens.TV_FOCUS_STROKE_ARGB : 0x00f5f5f7;
        }
        return border ? lerpColor(0x00f5f5f7, MotionTokens.TV_FOCUS_STROKE_ARGB, f) : 0x00f5f5f7;
    }

    static void transition(MainActivity a, View view, State state) {
        boolean reduced = isReducedMotion(a);
        if (a != null && a.isTvDevice()) {
            state.tvMode = true;
            applyZeroShadowOutline(view);
        }
        if (reduced || !view.isAttachedToWindow()) {
            cancel(state);
            view.animate().cancel();
            state.emphasis.snap(state.emphasis.target);
            state.compression.snap(state.compression.target);
            paint(a, view, state, reduced);
            return;
        }
        if (!state.emphasis.step(0) && !state.compression.step(0)) {
            paint(a, view, state, false);
            return;
        }
        if (state.animator != null) return;
        state.animator = state.preparedAnimator != null
                ? state.preparedAnimator : animatorStep(a, view, state);
        MotionLoop.add(state.animator);
    }

    private static MotionLoop.Step animatorStep(MainActivity a, View view, State state) {
        return seconds -> {
            if (!view.isAttachedToWindow()) {
                state.animator = null;
                return false;
            }
            if (isReducedMotion(a)) {
                state.emphasis.snap(state.emphasis.target);
                state.compression.snap(state.compression.target);
                paint(a, view, state, true);
                state.animator = null;
                return false;
            }
            boolean moving = state.emphasis.step(seconds);
            moving |= state.compression.step(seconds);
            paint(a, view, state, false);
            if (!moving) state.animator = null;
            return moving;
        };
    }

    private static boolean hasScrollFocusFrame(View view) {
        if (view == null) return false;
        ViewParent p = view.getParent();
        while (p instanceof ViewGroup) {
            if (p instanceof TvScrollView) {
                TvScrollView sv = (TvScrollView) p;
                return sv.focusFrame != null && sv.focusFrame.handles(view);
            }
            p = p.getParent();
        }
        return false;
    }

    private static float resolveEffectiveGain(MainActivity a, View view, State state) {
        if (a == null || !a.isTvDevice()) {
            return state.gain;
        }
        if (state.gain <= 1.001f) {
            return 1f;
        }
        if ("home-curated-hero-play".equals(view.getTag())) {
            return Math.min(state.gain, 1.032f);
        }
        int w = view.getWidth();
        if (w >= a.dp(360)) {
            return Math.min(state.gain, 1.022f);
        }
        if (w >= a.dp(160)) {
            return Math.min(Math.max(state.gain, 1.028f), 1.038f);
        }
        return Math.min(Math.max(state.gain, 1.036f), 1.052f);
    }

    private static int resolveActiveTextColor(View view, State state) {
        int activeResolved = state.activeText;
        if (view instanceof TextView && Color.alpha(state.active) > 220) {
            float light =
                    (Color.red(state.active) * .299f
                            + Color.green(state.active) * .587f
                            + Color.blue(state.active) * .114f);
            activeResolved =
                    light > 150
                            ? MainActivity.DARK
                            : state.activeText == MainActivity.DARK
                                    ? MainActivity.WHITE
                                    : state.activeText;
        }
        return activeResolved;
    }

    static void paint(View view, State state, boolean reduced) {
        paint(null, view, state, reduced);
    }

    static void paint(MainActivity a, View view, State state, boolean reduced) {
        float f = Math.max(0, Math.min(1, state.emphasis.value)),
                p = Math.max(0, Math.min(1, state.compression.value));
        int color = lerpColor(state.normal, state.active, f);
        boolean suppressRing = a != null && a.isTvDevice() && hasScrollFocusFrame(view);
        int outline = suppressRing ? 0x00f5f5f7 : resolveStrokeColor(state.border, f, reduced);
        int activeResolved = resolveActiveTextColor(view, state);
        int text =
                reduced
                        ? (f < .5f ? state.idleText : activeResolved)
                        : lerpColor(state.idleText, activeResolved, f);
        float effectiveGain = resolveEffectiveGain(a, view, state);
        if (android.os.Build.VERSION.SDK_INT >= 21 && a != null && a.isTvDevice()) {
            applyZeroShadowOutline(view);
            float tz = (!reduced && effectiveGain > 1.001f) ? f * a.dp(2) : 0f;
            if (view.getTranslationZ() != tz) view.setTranslationZ(tz);
        }
        apply(
                view,
                state,
                color,
                outline,
                text,
                resolveScale(effectiveGain, f, p, reduced),
                0,
                state.baseAlpha * (1 - .1f * p));
        if (state.onMidpoint != null && state.pastMidpoint != (f >= .5f)) {
            state.pastMidpoint = f >= .5f;
            state.onMidpoint.changed(state.pastMidpoint);
        }
    }

    static void apply(
            View view,
            State state,
            int color,
            int stroke,
            int text,
            float scale,
            float elevation,
            float alpha) {
        if (state.color != color) {
            state.background.setColor(color);
            state.color = color;
        }
        int maxRadius =
                view.getWidth() > 0 && view.getHeight() > 0
                        ? Math.min(view.getWidth(), view.getHeight()) / 2
                        : state.radiusPx;
        int effectiveRadius = Math.min(state.radiusPx, maxRadius);
        if (state.stroke != stroke) {
            int newAlpha = Color.alpha(stroke);
            int oldAlpha = Color.alpha(state.stroke);
            boolean endpoint =
                    newAlpha == 0
                            || stroke == MotionTokens.TV_FOCUS_STROKE_ARGB
                            || Math.abs(newAlpha - oldAlpha) >= 8;
            if (endpoint) {
                int sw =
                        state.strokeWidthPx > 0
                                ? state.strokeWidthPx
                                : Math.max(
                                        1,
                                        Math.round(
                                                view.getResources().getDisplayMetrics().density
                                                        * 2));
                state.background.setStroke(sw, stroke);
                state.stroke = stroke;
            }
        }
        if (state.appliedRadiusPx != effectiveRadius) {
            state.background.setCornerRadius(effectiveRadius);
            state.appliedRadiusPx = effectiveRadius;
        }
        if (view instanceof TextView && ((TextView) view).getCurrentTextColor() != text)
            ((TextView) view).setTextColor(text);
        if (view.getScaleX() != scale) view.setScaleX(scale);
        if (view.getScaleY() != scale) view.setScaleY(scale);
        if (view.getElevation() != elevation) view.setElevation(elevation);
        if (view.getAlpha() != alpha) view.setAlpha(alpha);
        state.text = text;
        state.scale = scale;
        state.elevation = elevation;
    }

    static void press(MainActivity a, View view, boolean pressed) {
        State state = (State) view.getTag(R.id.focus_motion);
        if (state == null || state.pressed == pressed) return;
        state.pressed = pressed;
        state.compression.target(pressed ? 1 : 0);
        transition(a, view, state);
    }

    static void key(MainActivity a, View view, int key, KeyEvent event) {
        if (key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER)
            press(a, view, event.getAction() == KeyEvent.ACTION_DOWN);
    }

    /** Soft 3.5dp Apple TV-style damped boundary nudge when D-pad hits a navigation edge. */
    static void nudgeBoundary(MainActivity a, View view, int keyCode) {
        if (a == null || view == null || isReducedMotion(a) || !view.isAttachedToWindow()) {
            return;
        }
        float d = a.dp(3.5f);
        float dx = 0f;
        float dy = 0f;
        if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) dx = -d;
        else if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) dx = d;
        else if (keyCode == KeyEvent.KEYCODE_DPAD_UP) dy = -d;
        else if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) dy = d;
        else return;

        view.animate().cancel();
        view.animate()
                .translationX(dx)
                .translationY(dy)
                .setDuration(60L)
                .setInterpolator(tvDecel())
                .withEndAction(
                        () -> {
                            if (view.isAttachedToWindow()) {
                                view.animate()
                                        .translationX(0f)
                                        .translationY(0f)
                                        .setDuration(140L)
                                        .setInterpolator(tvSpringCurve())
                                        .start();
                            } else {
                                view.setTranslationX(0f);
                                view.setTranslationY(0f);
                            }
                        })
                .start();
    }
}
