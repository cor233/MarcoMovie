package com.pilipala.marcomovie;

import android.animation.ValueAnimator;
import android.graphics.Color;
import android.graphics.Outline;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.animation.DecelerateInterpolator;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** The player owns the space above this overlay. The poster beneath it stays stationary. */
final class InlineDetailSheet extends ViewGroup {
    private static final int OPEN = 0, HALF = 1, DOCK = 2;
    private final MainActivity activity;
    private final TextView title;
    private final LinearLayout panel;
    private final FrameLayout grip;
    final ScrollView contentScroll;
    private final int touchSlop;
    private final int[] stops = new int[3];
    private int stop = HALF;
    private float top;
    private int dockInset, dockBottom, dockClearance;
    private int postureBottomInsetPx = -1;
    private boolean entering, dragging, fromGrip, tracking, horizontal;
    private float downX, downY, lastY;
    private ValueAnimator animation;
    private VelocityTracker velocity;

    InlineDetailSheet(MainActivity a, TextView posterTitle) {
        super(a);
        activity = a;
        title = posterTitle;
        touchSlop = ViewConfiguration.get(a).getScaledTouchSlop();
        setTag("detail-inline-overlay");
        MobileTheme.Palette colors = MobileTheme.of(a);

        panel = a.vertical();
        panel.setTag("detail-inline-panel");
        panel.setBackgroundColor(colors.bgCanvas);
        panel.setOutlineProvider(
                new ViewOutlineProvider() {
                    @Override
                    public void getOutline(View v, Outline outline) {
                        int bottom =
                                Math.min(v.getHeight(), getHeight() - Math.round(top) - dockBottom);
                        outline.setRoundRect(
                                dockInset,
                                0,
                                v.getWidth() - dockInset,
                                Math.max(1, bottom),
                                a.dp(24));
                    }
                });
        panel.setClipToOutline(true);
        addView(panel);

        grip = new FrameLayout(a);
        grip.setFocusable(true);
        grip.setTag("detail-inline-grip");
        grip.setOnClickListener(v -> settle(stop == OPEN ? HALF : stop - 1, true));
        grip.setAccessibilityDelegate(
                new View.AccessibilityDelegate() {
                    @Override
                    public void onInitializeAccessibilityNodeInfo(
                            View host, AccessibilityNodeInfo info) {
                        super.onInitializeAccessibilityNodeInfo(host, info);
                        info.setClassName("android.widget.Button");
                        if (stop > OPEN)
                            info.addAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD);
                        if (stop < DOCK)
                            info.addAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD);
                    }

                    @Override
                    public boolean performAccessibilityAction(View host, int action, Bundle args) {
                        if (action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD && stop > OPEN) {
                            settle(stop - 1, true);
                            return true;
                        }
                        if (action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD && stop < DOCK) {
                            settle(stop + 1, true);
                            return true;
                        }
                        return super.performAccessibilityAction(host, action, args);
                    }
                });
        panel.addView(grip, new LinearLayout.LayoutParams(-1, a.dp(48)));
        View line = new View(a);
        GradientDrawable bar = new GradientDrawable();
        bar.setCornerRadius(a.dp(4));
        bar.setColor(colors.textSecondary);
        line.setAlpha(0.65f);
        line.setBackground(bar);
        grip.addView(line, new FrameLayout.LayoutParams(a.dp(36), a.dp(4), Gravity.CENTER));

        contentScroll = new ScrollView(a);
        contentScroll.setFillViewport(true);
        contentScroll.setVerticalScrollBarEnabled(false);
        try {
            contentScroll.setClipChildren(false);
            contentScroll.setClipToPadding(false);
        } catch (LinkageError ignored) {
        }
        panel.addView(contentScroll, new LinearLayout.LayoutParams(-1, 0, 1f));

        // Draw the title last and reserve its measured height even at the highest stop.
        title.setPadding(a.dp(16), a.dp(14), a.dp(16), a.dp(10));
        title.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        title.setContentDescription(title.getText());
        title.setShadowLayer(a.dp(4), 0, a.dp(1), 0xE6000000);
        title.setBackground(
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {Color.TRANSPARENT, 0x75000000, 0x75000000, Color.TRANSPARENT}));
        addView(title);
    }

    /**
     * Updates sheet safe insets, snap stops, and bounds cleanly on fold/rotation/split-screen
     * posture changes without detaching {@code lowerBody} or resetting {@code contentScroll} Y.
     */
    void applyPostureSpec(MobilePostureLayout.Spec spec) {
        if (spec != null) {
            postureBottomInsetPx =
                    Math.max(0, Math.max(spec.combinedSafeInsetsPx.bottom, spec.bottomDockPx));
            int hPad = Math.max(activity.dp(12), spec.horizontalMarginPx);
            title.setPadding(hPad, activity.dp(14), hPad, activity.dp(10));
        } else {
            postureBottomInsetPx = -1;
        }
        requestLayout();
        if (panel != null && getWidth() > 0 && getHeight() > 0) {
            panel.invalidateOutline();
        }
    }

    void syncTitleText(String workTitle) {
        String clean = workTitle == null ? "" : workTitle.trim();
        title.setText(clean);
        title.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        title.setContentDescription(clean);
    }

    void open(View body) {
        entering = true;
        stop = HALF;
        if (body.getParent() instanceof ViewGroup && body.getParent() != contentScroll) {
            ((ViewGroup) body.getParent()).removeView(body);
        }
        if (body.getParent() != contentScroll) {
            contentScroll.addView(body, new ScrollView.LayoutParams(-1, -2));
            contentScroll.scrollTo(0, 0);
        }
        setVisibility(VISIBLE);
        requestLayout();
    }

    void close(View body) {
        cancelMotion();
        releaseTouch();
        contentScroll.removeView(body);
        setVisibility(GONE);
    }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        int w = Math.max(0, MeasureSpec.getSize(widthSpec));
        int h = Math.max(0, MeasureSpec.getSize(heightSpec));
        setMeasuredDimension(w, h);
        int width = MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY);
        title.measure(
                width,
                MeasureSpec.makeMeasureSpec(Math.max(0, h - activity.dp(48)), MeasureSpec.AT_MOST));
        panel.measure(
                width,
                MeasureSpec.makeMeasureSpec(
                        Math.max(0, h - title.getMeasuredHeight()), MeasureSpec.EXACTLY));
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 0 || h <= 0) {
            return;
        }
        int titleH = Math.max(0, Math.min(h, title.getMeasuredHeight()));
        int panelH = Math.max(0, panel.getMeasuredHeight());
        panel.layout(0, 0, w, panelH);
        title.layout(0, 0, w, titleH);
        int bottomSafe =
                postureBottomInsetPx >= 0 ? postureBottomInsetPx : activity.navigationBarHeight();
        dockClearance = Math.max(0, bottomSafe) + activity.dp(8);
        int gripH = Math.max(activity.dp(48), grip.getHeight());
        int dock = Math.max(titleH, h - gripH - dockClearance);
        boolean resized = stops[OPEN] != titleH || stops[DOCK] != dock;
        stops[OPEN] = titleH;
        stops[DOCK] = dock;
        stops[HALF] = titleH + Math.round(Math.max(0, dock - titleH) * 0.48f);
        if (entering) {
            entering = false;
            position(dock);
            settle(HALF, true);
        } else if (resized) {
            cancelMotion();
            int safeStop = Math.max(OPEN, Math.min(DOCK, stop));
            position(stops[safeStop]);
        } else {
            position(top);
        }
    }

    private void position(float y) {
        top = Math.max(stops[OPEN], Math.min(stops[DOCK], y));
        panel.setTranslationY(top);
        title.setTranslationY(top - title.getMeasuredHeight());
        float range = Math.min(activity.dp(100), stops[DOCK] - stops[HALF]);
        float folded = range <= 0 ? 0 : Math.max(0f, 1f - (stops[DOCK] - top) / range);
        dockInset = Math.round(folded * Math.max(0, (getWidth() - activity.dp(140)) / 2f));
        dockBottom = Math.round(folded * dockClearance);
        panel.invalidateOutline();
        contentScroll.setAlpha(1f - folded);
        contentScroll.setImportantForAccessibility(
                folded >= 1f
                        ? IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                        : IMPORTANT_FOR_ACCESSIBILITY_AUTO);
    }

    private void settle(int target, boolean animate) {
        cancelMotion();
        stop = target;
        grip.setContentDescription(target == OPEN ? "收起详情" : "展开详情");
        int dest = stops[target];
        if (!animate || Math.abs(dest - top) < 1 || MobileMotion.isReduced(activity)) {
            position(dest);
            return;
        }
        animation = ValueAnimator.ofFloat(top, dest);
        animation.setDuration(280);
        animation.setInterpolator(new DecelerateInterpolator(1.6f));
        animation.addUpdateListener(v -> position((Float) v.getAnimatedValue()));
        animation.start();
    }

    private void cancelMotion() {
        if (animation != null) {
            animation.cancel();
            animation = null;
        }
    }

    private void releaseTouch() {
        tracking = false;
        dragging = false;
        if (velocity != null) {
            velocity.recycle();
            velocity = null;
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        cancelMotion();
        releaseTouch();
        super.onDetachedFromWindow();
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
        int action = e.getActionMasked();
        float x = e.getX(), y = e.getY();
        if (action == MotionEvent.ACTION_DOWN) {
            releaseTouch();
            if (y < top
                    || y >= getHeight() - dockBottom
                    || x < dockInset
                    || x >= getWidth() - dockInset) return false;
            cancelMotion();
            tracking = true;
            horizontal = false;
            fromGrip = y < top + grip.getHeight();
            downX = x;
            lastY = downY = y;
            velocity = VelocityTracker.obtain();
        }
        if (!tracking) return super.dispatchTouchEvent(e);
        velocity.addMovement(e);
        float dy = y - lastY;
        if (action == MotionEvent.ACTION_POINTER_UP && e.getActionIndex() == 0) {
            // Rebase the drag to the remaining finger without introducing a jump or a fling.
            downX = e.getX(1);
            lastY = downY = e.getY(1);
            velocity.clear();
            if (!dragging) super.dispatchTouchEvent(e);
            return true;
        }
        if (action == MotionEvent.ACTION_MOVE) {
            float dx = Math.abs(x - downX), travel = Math.abs(y - downY);
            if (!dragging && dx > touchSlop && dx > travel) horizontal = true;
            if (!dragging
                    && !horizontal
                    && travel > touchSlop
                    && travel > dx
                    && (fromGrip
                            || top > stops[OPEN] + 1
                            || (dy > 0 && !contentScroll.canScrollVertically(-1)))) {
                MotionEvent cancel = MotionEvent.obtain(e);
                cancel.setAction(MotionEvent.ACTION_CANCEL);
                super.dispatchTouchEvent(cancel);
                cancel.recycle();
                dragging = true;
            }
            if (dragging) {
                // A swipe that reaches the upper stop may continue into the episode list.
                if (!fromGrip && dy > 0 && contentScroll.getScrollY() > 0) {
                    int consumed = Math.min(contentScroll.getScrollY(), Math.round(dy));
                    contentScroll.scrollBy(0, -consumed);
                    dy -= consumed;
                }
                float next = top + dy;
                position(next);
                if (!fromGrip && next < stops[OPEN])
                    contentScroll.scrollBy(0, Math.round(stops[OPEN] - next));
            }
        }
        lastY = y;
        if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
            boolean wasDragging = dragging;
            if (wasDragging) {
                velocity.computeCurrentVelocity(1000);
                float speed = action == MotionEvent.ACTION_UP ? velocity.getYVelocity() : 0;
                int nearest = OPEN;
                for (int i = HALF; i <= DOCK; i++)
                    if (Math.abs(stops[i] - top) < Math.abs(stops[nearest] - top)) nearest = i;
                if (Math.abs(speed) > activity.dp(550)
                        && Math.abs(stops[nearest] - top) > touchSlop) {
                    if (speed > 0 && stops[nearest] < top) nearest++;
                    if (speed < 0 && stops[nearest] > top) nearest--;
                }
                settle(nearest, true);
            } else {
                super.dispatchTouchEvent(e);
                // A tap can interrupt the entrance animation without selecting the handle.
                if (animation == null && Math.abs(top - stops[stop]) > 1) settle(stop, true);
            }
            releaseTouch();
            return true;
        }
        if (!dragging) super.dispatchTouchEvent(e);
        return true;
    }
}
