package com.pilipala.marcomovie;

import android.graphics.Rect;
import android.view.*;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import java.util.ArrayList;

/** A single focus reveal policy; retargeting retains position and velocity. */
final class TvScrollView extends ScrollView {
    /**
     * Vertical LinearLayout that skips drawing off-viewport children inside a {@link TvScrollView}
     * (with generous overscan for focus scale/halo) so full-tree DisplayList rebuilds only record
     * visible rows instead of hundreds of below-the-fold poster cards.
     */
    static final class ViewportLinearLayout extends LinearLayout {
        private final TvScrollView viewport;
        private final int overscanPx;
        private int lastFirst = Integer.MIN_VALUE;
        private int lastLast = Integer.MIN_VALUE;
        private int previousBottom, firstBottom, lastTop, nextTop;

        ViewportLinearLayout(MainActivity host, TvScrollView viewport) {
            super(host);
            setOrientation(VERTICAL);
            this.viewport = viewport;
            this.overscanPx = host != null ? host.dp(48) : 96;
        }

        private int computeOffsetYInViewport() {
            int offsetY = 0;
            View p = this;
            while (p != null && p != viewport) {
                offsetY += p.getTop();
                ViewParent parent = p.getParent();
                p = parent instanceof View ? (View) parent : null;
            }
            return p == viewport ? offsetY : Integer.MIN_VALUE;
        }

        // All rows are vertically ordered. Between two edge crossings, their retained display
        // list is identical; checking four boundaries avoids walking every row for each pixel.
        static boolean sameRange(
                int top,
                int bottom,
                int previousBottom,
                int firstBottom,
                int lastTop,
                int nextTop) {
            return previousBottom < top
                    && top <= firstBottom
                    && lastTop <= bottom
                    && bottom < nextTop;
        }

        private void updateRange(int top, int bottom, boolean invalidateChanged) {
            if (lastFirst >= 0
                    && sameRange(top, bottom, previousBottom, firstBottom, lastTop, nextTop))
                return;
            if (lastFirst == -1 && previousBottom < top && bottom < nextTop) return;
            int first = -1, last = -1;
            previousBottom = Integer.MIN_VALUE;
            nextTop = Integer.MAX_VALUE;
            for (int i = 0, count = getChildCount(); i < count; i++) {
                View child = getChildAt(i);
                if (child.getVisibility() == GONE) continue;
                if (child.getBottom() < top) {
                    previousBottom = child.getBottom();
                    continue;
                }
                if (child.getTop() > bottom) {
                    nextTop = child.getTop();
                    break;
                }
                if (first < 0) {
                    first = i;
                    firstBottom = child.getBottom();
                }
                last = i;
                lastTop = child.getTop();
            }
            boolean changed = first != lastFirst || last != lastLast;
            lastFirst = first;
            lastLast = last;
            if (changed && invalidateChanged) invalidate();
        }

        void syncViewportRange() {
            if (viewport == null || viewport.getHeight() <= 0 || getOrientation() != VERTICAL)
                return;
            int offset = computeOffsetYInViewport();
            if (offset == Integer.MIN_VALUE) return;
            int top = viewport.getScrollY() - offset;
            updateRange(top - overscanPx, top + viewport.getHeight() + overscanPx, true);
        }

        @Override
        protected void onAttachedToWindow() {
            super.onAttachedToWindow();
            if (viewport != null) viewport.registerCullingGroup(this);
        }

        @Override
        protected void onDetachedFromWindow() {
            if (viewport != null) viewport.cullingGroups.remove(this);
            super.onDetachedFromWindow();
        }

        @Override
        protected void onLayout(boolean changed, int l, int t, int r, int b) {
            super.onLayout(changed, l, t, r, b);
            lastFirst = Integer.MIN_VALUE;
            lastLast = Integer.MIN_VALUE;
        }

        @Override
        protected void dispatchDraw(android.graphics.Canvas canvas) {
            if (viewport == null || viewport.getHeight() <= 0 || getOrientation() != VERTICAL) {
                super.dispatchDraw(canvas);
                return;
            }
            int offsetY = computeOffsetYInViewport();
            if (offsetY == Integer.MIN_VALUE) {
                super.dispatchDraw(canvas);
                return;
            }
            int visTop = viewport.getScrollY() - offsetY - overscanPx;
            int visBottom = viewport.getScrollY() + viewport.getHeight() - offsetY + overscanPx;
            long drawTime = getDrawingTime();
            updateRange(visTop, visBottom, false);
            for (int i = lastFirst; i >= 0 && i <= lastLast; i++) {
                View child = getChildAt(i);
                if (child.getVisibility() != GONE) drawChild(canvas, child, drawTime);
            }
        }
    }

    final MainActivity a;
    final MotionSpring spring = new MotionSpring(0, 25, .4f);
    final Rect tempRect = new Rect();

    /** Keep the entire focused episode art, title and summary on screen with minimal movement. */
    static int episodeRevealTarget(
            int reference, int height, int maxY, int top, int bottom, int margin) {
        int target;
        if (bottom - top > height - 2 * margin) target = top - margin;
        else target = Math.min(top - margin, Math.max(reference, bottom + margin - height));
        return Math.max(0, Math.min(maxY, target));
    }

    private boolean revealEpisodeCard(View focused) {
        if (!(focused instanceof TvEpisodeFocusCard)
                || focused.getHeight() <= 0
                || getHeight() <= 0) return false;
        tempRect.set(0, 0, focused.getWidth(), focused.getHeight());
        offsetDescendantRectToMyCoords(focused, tempRect);
        int reference = motion == null ? getScrollY() : goal;
        int target =
                episodeRevealTarget(
                        reference, getHeight(), limit(), tempRect.top, tempRect.bottom, a.dp(12));
        if (target != reference) moveTo(target);
        return true;
    }

    final TvFocusFrame focusFrame;
    private final ArrayList<ViewportLinearLayout> cullingGroups = new ArrayList<>();
    MotionLoop.Step motion;
    boolean focusing, layingOut;
    boolean readingMode;
    View readingFooter;
    boolean suppressNextReveal;
    View pinnedTopFoldContainer;
    long lastReadingStep;
    int goal;

    void registerCullingGroup(ViewportLinearLayout group) {
        if (group != null && !cullingGroups.contains(group)) {
            cullingGroups.add(group);
        }
    }

    @Override
    protected void onScrollChanged(int l, int t, int oldl, int oldt) {
        super.onScrollChanged(l, t, oldl, oldt);
        if (t != oldt && !cullingGroups.isEmpty()) {
            for (int i = 0, n = cullingGroups.size(); i < n; i++) {
                cullingGroups.get(i).syncViewportRange();
            }
        }
    }

    TvScrollView(MainActivity host) {
        super(host);
        a = host;
        focusFrame = (host != null && host.isTvDevice()) ? new TvFocusFrame(host, this) : null;
        setOverScrollMode(OVER_SCROLL_NEVER);
        setSmoothScrollingEnabled(false);
        UiCompat.setDefaultFocusHighlightEnabled(this, false);
        setClipChildren(false);
        setClipToPadding(false);
    }

    void setFocusFrameEnabled(boolean enabled) {
        if (focusFrame != null) focusFrame.setEnabled(enabled);
    }

    @Override
    protected void dispatchDraw(android.graphics.Canvas canvas) {
        int save = canvas.save();
        canvas.clipRect(
                getScrollX(), getScrollY(), getScrollX() + getWidth(), getScrollY() + getHeight());
        super.dispatchDraw(canvas);
        if (focusFrame != null) focusFrame.draw(canvas);
        canvas.restoreToCount(save);
    }

    int limit() {
        return getChildCount() == 0
                ? 0
                : Math.max(
                        0,
                        getChildAt(0).getHeight()
                                - getHeight()
                                + getPaddingTop()
                                + getPaddingBottom());
    }

    int bound(int y) {
        return Math.max(0, Math.min(y, limit()));
    }

    void cancelMotion() {
        if (motion != null) MotionLoop.remove(motion);
        motion = null;
        spring.snap(getScrollY());
    }

    void moveTo(int y) {
        int end = bound(y);
        goal = end;
        if (a.reduced) {
            cancelMotion();
            spring.snap(end);
            super.scrollTo(0, end);
            return;
        }
        if (motion == null) spring.snap(getScrollY());
        spring.target(end);
        if (motion != null || getScrollY() == end && spring.velocity == 0) return;
        motion =
                seconds -> {
                    if (!isAttachedToWindow()) {
                        motion = null;
                        return false;
                    }
                    boolean moving = spring.step(seconds);
                    int next = bound(Math.round(spring.value));
                    if (next != getScrollY()) TvScrollView.super.scrollTo(0, next);
                    if (!moving) {
                        motion = null;
                        return false;
                    }
                    return true;
                };
        MotionLoop.add(motion);
    }

    static boolean shouldPinFocusToTopFold(
            boolean inPinnedTopFold, int focusedBottomInScroll, int viewportHeight) {
        return inPinnedTopFold && viewportHeight > 0 && focusedBottomInScroll <= viewportHeight;
    }

    private static boolean isDescendantOf(View child, View container) {
        if (child == null || container == null) return false;
        View cur = child;
        while (cur != null) {
            if (cur == container) return true;
            ViewParent p = cur.getParent();
            cur = p instanceof View ? (View) p : null;
        }
        return false;
    }

    void reveal(View focused) {
        if (suppressNextReveal) {
            suppressNextReveal = false;
            return;
        }
        if (focused == null || getHeight() == 0) return;
        if (revealEpisodeCard(focused)) return;
        tempRect.set(0, 0, focused.getWidth(), focused.getHeight());
        offsetDescendantRectToMyCoords(focused, tempRect);
        if (shouldPinFocusToTopFold(
                isDescendantOf(focused, pinnedTopFoldContainer), tempRect.bottom, getHeight())) {
            if (getScrollY() != 0 || goal != 0) {
                moveTo(0);
            }
            return;
        }
        reveal(tempRect);
    }

    /**
     * Pure-JVM golden-band scroll target computation. Keeps small intra-band focus steps stationary
     * and anchors taller/off-band poster shelves calmly near 43% of the TV viewport height.
     */
    static int computeCenteredRevealTarget(
            int referenceScrollY,
            int viewportHeight,
            int areaTop,
            int areaBottom,
            int marginPx,
            int maxScrollY) {
        if (viewportHeight <= 0) return Math.max(0, referenceScrollY);
        int clampedRef = Math.max(0, Math.min(Math.max(0, maxScrollY), referenceScrollY));
        int areaHeight = Math.max(0, areaBottom - areaTop);
        if (areaHeight > viewportHeight - 2 * marginPx) {
            return Math.max(0, Math.min(Math.max(0, maxScrollY), areaTop - marginPx));
        }
        if (clampedRef == 0
                && areaTop < Math.round(viewportHeight * 0.56f)
                && areaBottom <= viewportHeight - marginPx) {
            return clampedRef;
        }
        int bandTop = clampedRef + Math.round(viewportHeight * 0.25f);
        int bandBottom = clampedRef + Math.round(viewportHeight * 0.75f);
        if (areaTop >= bandTop && areaBottom <= bandBottom) {
            return clampedRef;
        }
        int anchorOffset = Math.max(marginPx, Math.round((viewportHeight - areaHeight) * 0.43f));
        return Math.max(0, Math.min(Math.max(0, maxScrollY), areaTop - anchorOffset));
    }

    void reveal(Rect area) {
        int margin = readingMode ? a.dp(56) : a.dp(14);
        int reference = motion == null ? getScrollY() : goal;
        if (readingMode) {
            int top = reference + margin, bottom = reference + getHeight() - margin;
            int y = reference;
            if (area.height() > getHeight() - 2 * margin) y = area.top - margin;
            else if (area.top < top)
                y = area.top - Math.max(margin, (getHeight() - area.height()) / 3);
            else if (area.bottom > bottom)
                y = area.bottom - getHeight() + Math.max(margin, (getHeight() - area.height()) / 3);
            else return;
            moveTo(y);
            return;
        }
        int targetY =
                computeCenteredRevealTarget(
                        reference, getHeight(), area.top, area.bottom, margin, limit());
        if (targetY != reference) {
            moveTo(targetY);
        }
    }

    @Override
    public void requestChildFocus(View child, View focused) {
        focusing = true;
        try {
            super.requestChildFocus(child, focused);
        } finally {
            focusing = false;
        }
        if (focusFrame != null) focusFrame.follow(focused);
        reveal(focused);
    }

    @Override
    public void scrollTo(int x, int y) {
        if (focusing) return;
        if (layingOut) {
            if (motion != null) return;
            super.scrollTo(x, y);
            spring.snap(getScrollY());
            return;
        }
        cancelMotion();
        super.scrollTo(x, y);
        spring.snap(getScrollY());
        goal = getScrollY();
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
        layingOut = true;
        try {
            super.onLayout(changed, l, t, r, b);
        } finally {
            layingOut = false;
        }
        if (motion != null && goal > limit()) moveTo(limit());
        revealEpisodeCard(findFocus());
    }

    @Override
    public boolean requestChildRectangleOnScreen(View child, Rect rectangle, boolean immediate) {
        if (focusing) return false;
        if (revealEpisodeCard(findFocus())) return true;
        Rect area = new Rect(rectangle);
        offsetDescendantRectToMyCoords(child, area);
        int old = goal;
        if (immediate && !readingMode) {
            int delta = computeScrollDeltaToGetChildRectOnScreen(area);
            scrollTo(0, getScrollY() + delta);
        } else reveal(area);
        return old != goal || motion != null;
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        int key = event.getKeyCode();
        if (readingMode
                && (key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN)
                && !event.isAltPressed()) return executeKeyEvent(event);
        return super.dispatchKeyEvent(event);
    }

    boolean readingKey(KeyEvent event, int direction, View focused, View next) {
        if (event.getRepeatCount() > 0 && event.getEventTime() - lastReadingStep < 90) return true;
        lastReadingStep = event.getEventTime();
        int reference = motion == null ? getScrollY() : goal;
        if (direction == FOCUS_DOWN
                && readingFooter != null
                && reference == limit()
                && getScrollY() == reference
                && readingFooter.requestFocus(FOCUS_DOWN)) {
            return true;
        }
        int top = reference + a.dp(12), bottom = reference + getHeight() - a.dp(12);
        // A focusable prose block (e.g. release notes) keeps reading until its edge.
        // Action rows move focus immediately even when the next row is off-screen.
        boolean readingText = focused instanceof android.widget.TextView && !focused.isClickable();
        boolean moreText = false;
        if (readingText) {
            Rect area = new Rect(0, 0, focused.getWidth(), focused.getHeight());
            offsetDescendantRectToMyCoords(focused, area);
            moreText = direction == FOCUS_DOWN ? area.bottom > bottom : area.top < top;
        }
        if (!moreText && next != null && next != this && next != focused) {
            if (next.requestFocus(direction)) {
                if (revealEpisodeCard(next)) return true;
                Rect area = new Rect(0, 0, next.getWidth(), next.getHeight());
                offsetDescendantRectToMyCoords(next, area);
                if (direction == FOCUS_UP && area.height() > getHeight() - a.dp(28)) {
                    moveTo(area.bottom - getHeight() + a.dp(14));
                } else if (area.top < top) {
                    moveTo(area.top - a.dp(12));
                } else if (area.bottom > bottom) {
                    moveTo(Math.min(area.top - a.dp(12), area.bottom - getHeight() + a.dp(12)));
                }
                return true;
            }
        }
        int lineHeight =
                readingText ? ((android.widget.TextView) focused).getLineHeight() : a.dp(24);
        int distance = TvReadingScrollPolicy.step(getHeight() - a.dp(24), lineHeight, a.dp(48));
        int step = distance * (direction == FOCUS_UP ? -1 : 1);
        // Limit queued travel while a remote sends rapid repeat events.
        int end = bound(reference + step);
        end = Math.max(getScrollY() - distance, Math.min(getScrollY() + distance, end));
        moveTo(end);
        return true;
    }

    @Override
    public boolean executeKeyEvent(KeyEvent event) {
        int key = event.getKeyCode();
        if ((key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN)
                && !event.isAltPressed()) {
            if (event.getAction() != KeyEvent.ACTION_DOWN) return true;
            int direction = key == KeyEvent.KEYCODE_DPAD_UP ? View.FOCUS_UP : View.FOCUS_DOWN;
            View focused = findFocus();
            if (focused == this) focused = null;
            View next = FocusFinder.getInstance().findNextFocus(this, focused, direction);
            if (readingMode) return readingKey(event, direction, focused, next);
            if (next != null && next != this) {
                next.requestFocus(direction);
                return true;
            }
            int end = key == KeyEvent.KEYCODE_DPAD_UP ? 0 : limit();
            if ((motion == null ? getScrollY() : goal) == end) return false;
            moveTo(end);
            return true;
        }
        return super.executeKeyEvent(event);
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent ev) {
        if (getAlpha() < 0.05f) return false;
        return super.dispatchTouchEvent(ev);
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        if (event.getActionMasked() == MotionEvent.ACTION_DOWN) cancelMotion();
        return super.onTouchEvent(event);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (focusFrame != null) focusFrame.onAttachedToWindow();
    }

    @Override
    protected void onDetachedFromWindow() {
        if (focusFrame != null) focusFrame.onDetachedFromWindow();
        cancelMotion();
        super.onDetachedFromWindow();
    }
}
