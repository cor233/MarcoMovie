package com.pilipala.marcomovie;

import android.graphics.Canvas;
import android.view.View;

/**
 * Legacy gliding focus-ring compatibility stub. Poster cards and TV controls now render tight
 * self-contained L3 white-jade rims ({@link TvV17PosterCard} / {@link FocusMotion}) with zero
 * global tree observers, spring animation loops, or extra canvas passes.
 */
final class TvFocusFrame {
    final MainActivity a;
    final TvScrollView scroller;
    boolean enabled = false;

    static void attachCard(View view, String group) {
        if (view == null || group == null || group.isEmpty()) return;
        FocusMotion.state(view).focusFrameGroup = group;
    }

    static String groupOf(View view) {
        if (view == null) return null;
        Object obj = view.getTag(R.id.focus_motion);
        return (obj instanceof FocusMotion.State)
                ? ((FocusMotion.State) obj).focusFrameGroup
                : null;
    }

    static boolean isManagedByActiveGlidingFrame(MainActivity a, View card) {
        return false;
    }

    static boolean shouldGlideBetween(
            String fromGroup,
            String toGroup,
            float fromCx,
            float fromCy,
            float toCx,
            float toCy,
            float targetW,
            float targetH) {
        if (fromGroup == null || toGroup == null || !fromGroup.equals(toGroup)) return false;
        float w = Math.max(1f, targetW);
        float h = Math.max(1f, targetH);
        float dx = Math.abs(toCx - fromCx);
        float dy = Math.abs(toCy - fromCy);
        return dx <= w * 3.2f && dy <= h * 2.4f;
    }

    TvFocusFrame(MainActivity activity, TvScrollView host) {
        a = activity;
        scroller = host;
    }

    void setEnabled(boolean value) {
        enabled = false;
    }

    void onAttachedToWindow() {}

    void onDetachedFromWindow() {}

    boolean handles(View view) {
        return false;
    }

    void follow(View view) {}

    private boolean hasVisibleOrActiveRing() {
        return false;
    }

    void clear() {
        if (!hasVisibleOrActiveRing()) return;
    }

    void draw(Canvas canvas) {}
}
