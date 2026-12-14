// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.Drawable;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.view.ViewTreeObserver;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.SeekBar;

/** Keeps the preview attached to the painted thumb as HUD rows appear, disappear or relayout. */
final class TvSeekPreviewAnchor implements ViewTreeObserver.OnPreDrawListener {
    private final MainActivity host;
    private final FrameLayout layer;
    private final SeekBar timeline;
    private final Rect safe = new Rect(), visible = new Rect();
    private final RectF thumb = new RectF();
    private final int[] origin = new int[2], decorOrigin = new int[2];
    private SeekBar lightRail;
    private LinearLayout picture;
    private boolean pictureReady;
    private String placement = "inactive";
    private boolean active;
    private int position, duration;

    TvSeekPreviewAnchor(MainActivity host, SeekBar timeline) {
        this.host = host;
        this.layer = host.playbackLayer;
        this.timeline = timeline;
    }

    void update(int position, int duration) {
        if (duration <= 0) return;
        this.position = Math.max(0, Math.min(position, duration));
        this.duration = duration;
        if (!active) {
            active = true;
            layer.getViewTreeObserver().addOnPreDrawListener(this);
        }
        if (timeline.getMax() != duration) timeline.setMax(duration);
        if (timeline.getProgress() != this.position) timeline.setProgress(this.position);
        place();
    }

    void preparePicture(LinearLayout panel) {
        picture = panel;
        pictureReady = false;
        panel.setVisibility(View.INVISIBLE);
        place();
    }

    String showPicture(LinearLayout panel) {
        picture = panel;
        pictureReady = true;
        if (panel.getVisibility() == View.GONE) panel.setVisibility(View.INVISIBLE);
        place();
        return placement;
    }

    void clearPicture() {
        pictureReady = false;
        if (picture != null) picture.setVisibility(active ? View.INVISIBLE : View.GONE);
        if (!active) picture = null;
    }

    @Override
    public boolean onPreDraw() {
        place();
        return true;
    }

    private void safeBounds() {
        safe.set(
                layer.getPaddingLeft(),
                layer.getPaddingTop(),
                layer.getWidth() - layer.getPaddingRight(),
                layer.getHeight() - layer.getPaddingBottom());
        if (!layer.getLocalVisibleRect(visible) || !safe.intersect(visible)) {
            safe.setEmpty();
            return;
        }
        if (host.playerChrome != null) {
            Rect insets = host.playerChrome.windowInsets;
            View decor = host.getWindow().getDecorView();
            layer.getLocationInWindow(origin);
            decor.getLocationInWindow(decorOrigin);
            int x = decorOrigin[0] - origin[0], y = decorOrigin[1] - origin[1];
            if (!safe.intersect(
                    x + insets.left,
                    y + insets.top,
                    x + decor.getWidth() - insets.right,
                    y + decor.getHeight() - insets.bottom)) {
                safe.setEmpty();
                return;
            }
        }
        safe.inset(PlayerChrome.vp(host, 14), PlayerChrome.vp(host, 8));
    }

    private boolean normalRailVisible() {
        if (!host.controlsVisible || !timeline.isShown() || !timeline.getLocalVisibleRect(visible))
            return false;
        for (View view = timeline; view != layer; ) {
            if (view.getAlpha() <= .01f || !(view.getParent() instanceof View)) return false;
            view = (View) view.getParent();
        }
        return true;
    }

    private SeekBar lightRail() {
        if (host.playerChrome != null && host.playerChrome.slimProgressBar != null)
            host.playerChrome.slimProgressBar.setActiveVisible(false);
        if (lightRail == null) {
            lightRail =
                    new SeekBar(host) {
                        @Override
                        public boolean onTouchEvent(MotionEvent event) {
                            return false;
                        }
                    };
            lightRail.setTag("tv-seek-preview-rail");
            lightRail.setFocusable(false);
            lightRail.setClickable(false);
            lightRail.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            lightRail.setBackgroundColor(android.graphics.Color.TRANSPARENT);
            PlaybackControls.styleTvTimeline(host, lightRail, true);
            layer.addView(
                    lightRail, new FrameLayout.LayoutParams(1, 1, Gravity.LEFT | Gravity.TOP));
        }
        int width = Math.min(safe.width(), PlayerChrome.vp(host, 880));
        int height = PlayerChrome.vp(host, 18);
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) lightRail.getLayoutParams();
        if (lp.width != width || lp.height != height) {
            lp.width = width;
            lp.height = height;
            lightRail.setLayoutParams(lp);
        }
        lightRail.setX(safe.centerX() - width / 2f);
        lightRail.setY(safe.bottom - height - PlayerChrome.vp(host, 16));
        if (lightRail.getMax() != duration) lightRail.setMax(duration);
        if (lightRail.getProgress() != position) lightRail.setProgress(position);
        lightRail.setVisibility(View.VISIBLE);
        return lightRail;
    }

    private void place() {
        if (!active) {
            placement = "inactive";
            return;
        }
        safeBounds();
        if (safe.isEmpty()) {
            placement = "no_safe_area";
            if (picture != null) picture.setVisibility(View.INVISIBLE);
            if (lightRail != null) lightRail.setVisibility(View.GONE);
            return;
        }
        SeekBar rail;
        if (normalRailVisible()) {
            rail = timeline;
            if (lightRail != null) lightRail.setVisibility(View.GONE);
        } else {
            rail = lightRail();
        }
        if (picture == null) return;
        Drawable knob = rail.getThumb();
        if (knob == null || rail.getWidth() <= 0 || knob.getBounds().isEmpty()) {
            placement = "no_thumb";
            picture.setVisibility(View.INVISIBLE);
            return;
        }
        // AbsSeekBar draws the real thumb under this canvas translation (including RTL thumb
        // placement).
        thumb.set(knob.getBounds());
        thumb.offset(rail.getPaddingLeft() - rail.getThumbOffset(), rail.getPaddingTop());
        for (View child = rail; child != layer; ) {
            ViewParent parent = child.getParent();
            if (!(parent instanceof View)) {
                placement = "rail_detached";
                picture.setVisibility(View.INVISIBLE);
                return;
            }
            View container = (View) parent;
            child.getMatrix().mapRect(thumb);
            thumb.offset(
                    child.getLeft() - container.getScrollX(),
                    child.getTop() - container.getScrollY());
            child = container;
        }
        int gap = PlayerChrome.vp(host, 6), nodeTop = (int) Math.floor(thumb.top);
        View caption = picture.getChildAt(1);
        if (caption.getMeasuredHeight() == 0)
            caption.measure(
                    View.MeasureSpec.makeMeasureSpec(safe.width(), View.MeasureSpec.AT_MOST),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        int width =
                TvSeekPreviewGeometry.width(
                        PlayerChrome.vp(host, 192),
                        safe.width(),
                        safe.top,
                        nodeTop,
                        gap,
                        caption.getMeasuredHeight());
        if (width <= 1) {
            placement = "no_space";
            picture.setVisibility(View.INVISIBLE);
            return;
        }
        int imageHeight = width * 9 / 16;
        View image = picture.getChildAt(0);
        ViewGroup.LayoutParams imageParams = image.getLayoutParams();
        if (imageParams.height != imageHeight) {
            imageParams.height = imageHeight;
            image.setLayoutParams(imageParams);
        }
        ViewGroup.LayoutParams params = picture.getLayoutParams();
        if (params.width != width) {
            params.width = width;
            picture.setLayoutParams(params);
        }
        int top = nodeTop - gap - picture.getHeight();
        if (picture.getWidth() != width || image.getHeight() != imageHeight || top < safe.top) {
            placement = "await_layout";
            picture.setVisibility(View.INVISIBLE);
            return;
        }
        picture.setX(
                TvSeekPreviewGeometry.left(
                        Math.round(thumb.centerX()), width, safe.left, safe.right));
        picture.setY(top);
        picture.setVisibility(pictureReady ? View.VISIBLE : View.INVISIBLE);
        placement = "placed";
    }

    void end() {
        if (active && layer.getViewTreeObserver().isAlive())
            layer.getViewTreeObserver().removeOnPreDrawListener(this);
        active = false;
        clearPicture();
        if (lightRail != null) lightRail.setVisibility(View.GONE);
    }

    void close() {
        end();
        if (lightRail != null) layer.removeView(lightRail);
        lightRail = null;
    }
}
