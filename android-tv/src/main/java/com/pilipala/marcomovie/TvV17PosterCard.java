package com.pilipala.marcomovie;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.ColorFilter;
import android.graphics.Outline;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.TextView;

/** Presentation only: callers own image loading, identity, actions and focus restoration. */
final class TvV17PosterCard {
    static final float FOCUS_SCALE = 1.064f;
    private static final int IDLE_TITLE_COLOR = 0xff949fb0;
    private static final int FOCUSED_TITLE_COLOR = 0xfff5f5f7;
    private static final int TAG_POSTER_VIEW = 0x5f505354; // "PST"
    private static final int TAG_DOUBAN_BADGE = 0x5f444242; // "DBB"
    private static final int TAG_RIM_DRAWABLE = 0x5f52494d; // "RIM"
    private static final int TAG_OUTLINE_INSTALLED = 0x5f4f5554; // "OUT"
    private static final int TAG_LIFT_CTRL = 0x5f4c4654; // "LFT"

    static int focusInsetPx(int artSize, int minimum) {
        return Math.max(minimum, (int) Math.ceil(artSize * (FOCUS_SCALE - 1f) * 0.5f) + 1);
    }

    static int focusedArtPixels(int restingPixels) {
        return (int) Math.ceil(restingPixels * (double) FOCUS_SCALE);
    }

    /** Keep the lifted bitmap inside the card's own compositing bounds while pressed. */
    static void padHomePoster(MainActivity a, View card, int artWidth, int artHeight) {
        int minimum = a.dp(4);
        int horizontal = focusInsetPx(artWidth, minimum);
        card.setPadding(horizontal, focusInsetPx(artHeight, minimum), horizontal, minimum);
    }

    static View resolveArtworkSurface(View card) {
        if (card == null) return null;
        if (card instanceof ViewGroup && ((ViewGroup) card).getChildCount() > 0) {
            return ((ViewGroup) card).getChildAt(0);
        }
        return card;
    }

    /** Tight 1:1 edge highlight that blooms cleanly with lift progress without detached boxes. */
    private static final class PosterRimDrawable extends Drawable {
        private final Paint idlePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint focusPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint contrastPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF idleRect = new RectF();
        private final RectF focusRect = new RectF();
        private final float radiusPx;
        private final float idleStrokePx;
        private final float focusStrokePx;
        private float focusProgress;

        PosterRimDrawable(float radiusPx, float idleStrokePx, float focusStrokePx) {
            this.radiusPx = radiusPx;
            this.idleStrokePx = Math.max(1f, idleStrokePx);
            this.focusStrokePx = Math.max(2f, focusStrokePx);

            idlePaint.setStyle(Paint.Style.STROKE);
            idlePaint.setStrokeWidth(this.idleStrokePx);
            idlePaint.setColor(0x12ffffff);

            focusPaint.setStyle(Paint.Style.STROKE);
            focusPaint.setStrokeWidth(this.focusStrokePx);
            focusPaint.setColor(TvV17Theme.FOCUS);
            contrastPaint.setStyle(Paint.Style.STROKE);
            contrastPaint.setStrokeWidth(this.focusStrokePx * 2f);
            contrastPaint.setColor(Color.BLACK);
        }

        void setFocusProgress(float p) {
            float clamped = Math.max(0f, Math.min(1f, p));
            if (Math.abs(clamped - focusProgress) < 0.002f) return;
            focusProgress = clamped;
            invalidateSelf();
        }

        @Override
        protected void onBoundsChange(Rect bounds) {
            super.onBoundsChange(bounds);
            float hIdle = idleStrokePx * 0.5f;
            idleRect.set(
                    bounds.left + hIdle,
                    bounds.top + hIdle,
                    bounds.right - hIdle,
                    bounds.bottom - hIdle);
            float hFocus = focusStrokePx * 0.5f;
            focusRect.set(
                    bounds.left + hFocus,
                    bounds.top + hFocus,
                    bounds.right - hFocus,
                    bounds.bottom - hFocus);
        }

        @Override
        public void draw(Canvas canvas) {
            float maxR = Math.min(idleRect.width(), idleRect.height()) * 0.5f;
            float idleR = Math.max(0f, Math.min(radiusPx - idleStrokePx * 0.5f, maxR));
            if (focusProgress < 0.995f) {
                idlePaint.setAlpha(Math.round(0x12 * (1f - focusProgress * 0.7f)));
                canvas.drawRoundRect(idleRect, idleR, idleR, idlePaint);
            }
            if (focusProgress > 0.005f) {
                float focusR = Math.max(0f, Math.min(radiusPx - focusStrokePx * 0.5f, maxR));
                contrastPaint.setAlpha(Math.round(182f * focusProgress));
                canvas.drawRoundRect(focusRect, focusR, focusR, contrastPaint);
                focusPaint.setAlpha(Math.round(246f * focusProgress));
                canvas.drawRoundRect(focusRect, focusR, focusR, focusPaint);
            }
        }

        @Override
        public void setAlpha(int alpha) {}

        @Override
        public void setColorFilter(ColorFilter colorFilter) {}

        @Override
        public int getOpacity() {
            return PixelFormat.TRANSLUCENT;
        }
    }

    private static final class PosterLiftController {
        final View card;
        final View artSurface;
        final TextView title;
        final TextView badge;
        final PosterRimDrawable rim;
        final MotionSpring progress = new MotionSpring(0f, 17.5f, 0.002f);
        boolean reducedMotion;
        float maxTyPx;
        float liftedTzPx;
        MotionLoop.Step step;

        PosterLiftController(
                View card, View artSurface, TextView title, TextView badge, PosterRimDrawable rim) {
            this.card = card;
            this.artSurface = artSurface;
            this.title = title;
            this.badge = badge;
            this.rim = rim;
        }

        void update(
                boolean focused, boolean reduced, boolean immediate, float maxTy, float liftedTz) {
            this.maxTyPx = maxTy;
            this.liftedTzPx = liftedTz;
            reducedMotion = reduced;
            float targetP = focused ? 1f : 0f;
            if (immediate || reduced || !artSurface.isAttachedToWindow()) {
                stop();
                progress.snap(targetP);
                apply(targetP);
                return;
            }
            progress.target(targetP);
            if (!progress.step(0f)) {
                stop();
                apply(progress.value);
                return;
            }
            apply(progress.value);
            if (step == null) {
                step =
                        dt -> {
                            if (!card.isAttachedToWindow() || !artSurface.isAttachedToWindow()) {
                                step = null;
                                return false;
                            }
                            boolean moving = progress.step(dt);
                            apply(progress.value);
                            if (!moving) step = null;
                            return moving;
                        };
                MotionLoop.add(step);
            }
        }

        void apply(float p) {
            float clamped = Math.max(0f, Math.min(1f, p));
            float lift = reducedMotion ? 0f : clamped;
            float scale = 1f + (FOCUS_SCALE - 1f) * lift;
            artSurface.setScaleX(scale);
            artSurface.setScaleY(scale);
            if (Build.VERSION.SDK_INT >= 21) {
                float tz = liftedTzPx * lift;
                if (Math.abs(artSurface.getTranslationZ() - tz) > 0.05f) {
                    artSurface.setTranslationZ(tz);
                }
                if (card != artSurface && Math.abs(card.getTranslationZ() - tz) > 0.05f) {
                    card.setTranslationZ(tz);
                }
            }
            if (rim != null) {
                rim.setFocusProgress(clamped);
            }
            if (title != null) {
                title.setTextColor(
                        FocusMotion.lerpColor(IDLE_TITLE_COLOR, FOCUSED_TITLE_COLOR, clamped));
            }
            if (badge != null) {
                badge.setAlpha(0.82f + 0.18f * clamped);
            }
            if (card instanceof ViewGroup) {
                ViewGroup vg = (ViewGroup) card;
                float ty = maxTyPx * lift;
                for (int i = 1, n = vg.getChildCount(); i < n; i++) {
                    View child = vg.getChildAt(i);
                    if (child != null) child.setTranslationY(ty);
                }
            }
        }

        void stop() {
            if (step != null) {
                MotionLoop.remove(step);
                step = null;
            }
        }
    }

    static void artwork(MainActivity a, ImageView art) {
        art.setScaleType(ImageView.ScaleType.CENTER_CROP);
        art.setBackground(
                TvV17Surface.rounded(TvV17Theme.CARD_PLACEHOLDER, a.dp(12), Color.TRANSPARENT, 0));
        art.setClipToOutline(true);
    }

    /** Creates a consistent, sleek top-right Douban rating badge pill over poster artwork. */
    static TextView createDoubanBadge(MainActivity a) {
        TextView badge = a.text("", 10.5f, 0xfffbbf24);
        badge.setTag("card-douban-score");
        badge.setTypeface(null, Typeface.BOLD);
        badge.setSingleLine(true);
        badge.setIncludeFontPadding(false);
        badge.setPadding(a.dp(6), a.dp(2.5f), a.dp(6), a.dp(2.5f));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0xd010141c);
        bg.setCornerRadius(a.dp(6));
        bg.setStroke(Math.max(1, a.dp(0.8f)), 0x44fbbf24);
        badge.setBackground(bg);
        badge.setVisibility(View.GONE);
        return badge;
    }

    static void attachDoubanBadge(MainActivity a, FrameLayout container, Cms.Video video) {
        attachDoubanBadge(a, container, video, 0);
    }

    static void attachDoubanBadge(
            MainActivity a, FrameLayout container, Cms.Video video, int scopeToken) {
        if (a == null || container == null || video == null) return;
        TextView badge = createDoubanBadge(a);
        FrameLayout.LayoutParams lp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.END);
        lp.topMargin = a.dp(6);
        lp.rightMargin = a.dp(6);
        container.addView(badge, lp);
        container.setTag(TAG_DOUBAN_BADGE, badge);
        DoubanScoreRepository.bindBadge(a, badge, video, scopeToken);
    }

    static FrameLayout wrapArtworkWithDoubanBadge(
            MainActivity a, ImageView art, Cms.Video video, boolean showBadge) {
        return wrapArtworkWithDoubanBadge(a, art, video, showBadge, 0);
    }

    static FrameLayout wrapArtworkWithDoubanBadge(
            MainActivity a, ImageView art, Cms.Video video, boolean showBadge, int scopeToken) {
        FrameLayout wrap = new FrameLayout(a);
        wrap.setClipChildren(true);
        wrap.addView(art, new FrameLayout.LayoutParams(-1, -1));
        wrap.setTag(TAG_POSTER_VIEW, art);
        if (showBadge && video != null) {
            attachDoubanBadge(a, wrap, video, scopeToken);
        }
        return wrap;
    }

    /** Finds the underlying poster ImageView even when wrapped inside a badge FrameLayout. */
    static ImageView findPosterView(View root) {
        if (root == null) return null;
        if (root instanceof ImageView) return (ImageView) root;
        Object tagged = root.getTag(TAG_POSTER_VIEW);
        if (tagged instanceof ImageView) return (ImageView) tagged;
        if (root instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) root;
            for (int i = 0; i < group.getChildCount(); i++) {
                ImageView found = findPosterView(group.getChildAt(i));
                if (found != null) return found;
            }
        }
        return null;
    }

    /** Finds the Douban rating badge TextView attached to a poster card, if present. */
    static TextView findDoubanBadge(View root) {
        if (root == null) return null;
        if (root instanceof TextView && "card-douban-score".equals(root.getTag())) {
            return (TextView) root;
        }
        Object tagged = root.getTag(TAG_DOUBAN_BADGE);
        if (tagged instanceof TextView) return (TextView) tagged;
        if (root instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) root;
            for (int i = 0; i < group.getChildCount(); i++) {
                TextView found = findDoubanBadge(group.getChildAt(i));
                if (found != null) return found;
            }
        }
        return null;
    }

    /**
     * Unbinds both the nested poster {@link ImageView} and any Douban rating badge inside a card so
     * late image or rating callbacks cannot backfill offscreen cards or leak views. Preserves
     * {@code card.getTag()} focus identity and the badge's {@code "card-douban-score"} tag.
     */
    static void unbindCard(View card) {
        if (card == null) return;
        Object ctrl = card.getTag(TAG_LIFT_CTRL);
        if (ctrl instanceof PosterLiftController) {
            ((PosterLiftController) ctrl).stop();
        }
        ImageView poster = findPosterView(card);
        if (poster != null) {
            ImageLoader.unbind(poster);
        }
        TextView badge = findDoubanBadge(card);
        if (badge != null) {
            DoubanScoreRepository.unbindBadge(badge);
        }
    }

    static void focus(MainActivity a, View card, TextView title, boolean focused) {
        focus(a, card, title, focused, 12);
    }

    static void focus(MainActivity a, View card, TextView title, boolean focused, int cornerDp) {
        if (card == null || a == null) return;
        card.animate().cancel();
        card.setScaleX(1f);
        card.setScaleY(1f);
        card.setBackground(null);
        if (card instanceof ViewGroup) {
            ViewGroup vg = (ViewGroup) card;
            vg.setClipChildren(false);
            vg.setClipToPadding(false);
        }
        if (card.getParent() instanceof ViewGroup) {
            ViewGroup parent = (ViewGroup) card.getParent();
            String cls = parent.getClass().getName();
            if (!cls.contains("RecyclerView")) {
                parent.setClipChildren(false);
                parent.setClipToPadding(false);
            }
        }

        View artSurface = resolveArtworkSurface(card);

        final int radiusPx = Math.max(1, a.dp(cornerDp));
        FocusMotion.State fmState = FocusMotion.state(card);
        fmState.gain = FOCUS_SCALE;
        fmState.radiusPx = radiusPx;

        if (Build.VERSION.SDK_INT >= 21) {
            if (card != artSurface && card.getOutlineProvider() != null) {
                card.setOutlineProvider(null);
            }
            if (artSurface.getTag(TAG_OUTLINE_INSTALLED) == null) {
                artSurface.setTag(TAG_OUTLINE_INSTALLED, Boolean.TRUE);
                artSurface.setClipToOutline(true);
                artSurface.setOutlineProvider(
                        new ViewOutlineProvider() {
                            @Override
                            public void getOutline(View view, Outline outline) {
                                int w = Math.max(1, view.getWidth());
                                int h = Math.max(1, view.getHeight());
                                outline.setRoundRect(0, 0, w, h, radiusPx);
                                outline.setAlpha(0f);
                            }
                        });
                if (Build.VERSION.SDK_INT >= 28) {
                    artSurface.setOutlineAmbientShadowColor(Color.TRANSPARENT);
                    artSurface.setOutlineSpotShadowColor(Color.TRANSPARENT);
                }
            }
        }

        PosterRimDrawable rim = null;
        if (Build.VERSION.SDK_INT >= 23) {
            Object existingRim = artSurface.getTag(TAG_RIM_DRAWABLE);
            if (existingRim instanceof PosterRimDrawable) {
                rim = (PosterRimDrawable) existingRim;
            } else {
                rim = new PosterRimDrawable(radiusPx, a.dp(0.8f), a.dp(1.9f));
                artSurface.setTag(TAG_RIM_DRAWABLE, rim);
                artSurface.setForeground(rim);
            }
        }

        boolean reduced = FocusMotion.isReducedMotion(a);
        TextView badge = findDoubanBadge(card);
        Object existingCtrl = card.getTag(TAG_LIFT_CTRL);
        PosterLiftController ctrl =
                (existingCtrl instanceof PosterLiftController
                                && ((PosterLiftController) existingCtrl).artSurface == artSurface
                                && ((PosterLiftController) existingCtrl).rim == rim)
                        ? (PosterLiftController) existingCtrl
                        : new PosterLiftController(card, artSurface, title, badge, rim);
        if (ctrl != existingCtrl) {
            if (existingCtrl instanceof PosterLiftController) {
                ((PosterLiftController) existingCtrl).stop();
            }
            card.setTag(TAG_LIFT_CTRL, ctrl);
        }
        boolean immediate =
                Build.VERSION.SDK_INT <= 28
                        && a.current != null
                        && a.current.home
                        && a.current.retainedHome != null
                        && a.current.retainedHome.isNavigating();
        ctrl.update(focused, reduced, immediate, a.dp(4.5f), a.dp(4));
    }
}
