// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.Locale;

/**
 * One-time interactive Apple TV animated playback guide overlay. Highlights real toolbar buttons
 * with a gliding spring spotlight while running the vector remote/HUD demonstration inside a Liquid
 * Glass card. Triggers strictly once on first playback entry unless replayed from Settings.
 */
final class TvFirstPlayGuideOverlay extends FrameLayout {
    static final String KEY_TV_PLAY_GUIDE_SEEN = OnboardingScreen.KEY_TV_PLAY_GUIDE_SEEN;

    interface ButtonLookup {
        View findToolbarButton(String actionKey);
    }

    private final MainActivity a;
    private final OnboardingScreen.Store store;
    private final ButtonLookup buttonLookup;
    private final Runnable onDismissed;
    private final boolean zh;

    private final LinearLayout card;
    private final TextView eyebrowView;
    private final TextView titleView;
    private final TextView detailView;
    private final TvAppleGuideStageView stageView;
    private final LinearLayout dotsRow;
    private final TextView prevBtn;
    private final TextView nextBtn;
    private final TextView doneBtn;

    private final MotionSpring spotL = new MotionSpring(0f, 22f, 0.5f);
    private final MotionSpring spotT = new MotionSpring(0f, 22f, 0.5f);
    private final MotionSpring spotR = new MotionSpring(0f, 22f, 0.5f);
    private final MotionSpring spotB = new MotionSpring(0f, 22f, 0.5f);
    private boolean spotPositioned;
    private MotionLoop.Step spotAnimator;
    private final Rect tempRect = new Rect();
    private final RectF spotDrawRect = new RectF();
    private final Paint scrimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint clearPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint haloPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ringPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private boolean backDownTracked;
    private boolean dismissed;

    TvFirstPlayGuideOverlay(
            MainActivity host,
            OnboardingScreen.Store store,
            ButtonLookup lookup,
            Runnable onDismissed) {
        super(host);
        this.a = host;
        this.store = store;
        this.buttonLookup = lookup;
        this.onDismissed = onDismissed;
        String lang = Locale.getDefault().getLanguage();
        this.zh = lang != null && lang.toLowerCase(Locale.US).startsWith("zh");

        setWillNotDraw(false);
        setTag("tv-first-play-guide");
        setClickable(true);
        setFocusable(true);
        setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        UiCompat.setDefaultFocusHighlightEnabled(this, false);
        setClipChildren(false);
        setClipToPadding(false);

        if (Build.VERSION.SDK_INT >= 11) {
            setLayerType(LAYER_TYPE_HARDWARE, null);
        }
        scrimPaint.setColor(0x9a05070c);
        clearPaint.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.CLEAR));
        haloPaint.setStyle(Paint.Style.STROKE);
        haloPaint.setColor(0x485ac8fa);
        ringPaint.setStyle(Paint.Style.STROKE);
        ringPaint.setColor(0xf4ffffff);

        card = new LinearLayout(host);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setClipChildren(false);
        card.setClipToPadding(false);
        card.setPadding(a.dp(24), a.dp(18), a.dp(24), a.dp(18));
        card.setBackground(
                TvGlassTier.createLiquidPanel(host, a.dp(24), TvGlassTier.currentTier(host)));
        UiCompat.setElevation(card, a.dp(18));

        LinearLayout header = new LinearLayout(host);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        eyebrowView = host.text("", 12f, 0xff64d2ff);
        eyebrowView.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        header.addView(eyebrowView, new LinearLayout.LayoutParams(0, -2, 1f));
        TextView hintPill =
                host.text(zh ? "◀ ▶ 切换 · OK 开始观影" : "◀ ▶ Step · OK Watch", 11.5f, 0xb8dce8f8);
        header.addView(hintPill);
        card.addView(header, new LinearLayout.LayoutParams(-1, -2));

        titleView = host.text("", 21f, 0xfff5f5f7);
        titleView.setTypeface(null, Typeface.BOLD);
        LinearLayout.LayoutParams titleLp = new LinearLayout.LayoutParams(-1, -2);
        titleLp.topMargin = a.dp(6);
        card.addView(titleView, titleLp);

        detailView = host.text("", 13.5f, 0xffd2d9e6);
        detailView.setLineSpacing(a.dp(3), 1f);
        LinearLayout.LayoutParams detailLp = new LinearLayout.LayoutParams(-1, -2);
        detailLp.topMargin = a.dp(4);
        card.addView(detailView, detailLp);

        stageView = new TvAppleGuideStageView(host, zh);
        stageView.setMode(TvAppleGuideStageView.MODE_PLAYER_SHOWCASE);
        stageView.setReducedMotion(host.reduced);
        stageView.setAutoCycle(true);
        stageView.setOnChapterChangedListener(
                info -> {
                    syncChapterUi(info);
                    updateSpotlightTarget();
                });
        LinearLayout.LayoutParams stageLp = new LinearLayout.LayoutParams(-1, a.dp(196));
        stageLp.topMargin = a.dp(12);
        card.addView(stageView, stageLp);

        LinearLayout footer = new LinearLayout(host);
        footer.setOrientation(LinearLayout.HORIZONTAL);
        footer.setGravity(Gravity.CENTER_VERTICAL);
        footer.setClipChildren(false);
        footer.setClipToPadding(false);

        prevBtn = makeButton(zh ? "‹ 上一项" : "‹ Prev", false);
        prevBtn.setId(UiCompat.generateViewId());
        prevBtn.setOnClickListener(
                v -> {
                    stageView.setAutoCycle(false);
                    stageView.stepChapter(-1);
                });
        footer.addView(prevBtn);

        dotsRow = new LinearLayout(host);
        dotsRow.setOrientation(LinearLayout.HORIZONTAL);
        dotsRow.setGravity(Gravity.CENTER);
        footer.addView(dotsRow, new LinearLayout.LayoutParams(0, -2, 1f));

        nextBtn = makeButton(zh ? "下一项 ›" : "Next ›", false);
        nextBtn.setId(UiCompat.generateViewId());
        nextBtn.setOnClickListener(
                v -> {
                    stageView.setAutoCycle(false);
                    if (stageView.getChapter() >= TvAppleGuideStageView.PLAYER_CHAPTER_COUNT - 1) {
                        dismissAnimated();
                    } else {
                        stageView.stepChapter(1);
                    }
                });
        LinearLayout.LayoutParams nextLp = new LinearLayout.LayoutParams(-2, -2);
        nextLp.rightMargin = a.dp(10);
        footer.addView(nextBtn, nextLp);

        doneBtn = makeButton(zh ? "开始观影" : "Start Watching", true);
        doneBtn.setId(UiCompat.generateViewId());
        doneBtn.setOnClickListener(v -> dismissAnimated());
        footer.addView(doneBtn);

        prevBtn.setNextFocusRightId(nextBtn.getId());
        nextBtn.setNextFocusLeftId(prevBtn.getId());
        nextBtn.setNextFocusRightId(doneBtn.getId());
        doneBtn.setNextFocusLeftId(nextBtn.getId());

        LinearLayout.LayoutParams footLp = new LinearLayout.LayoutParams(-1, -2);
        footLp.topMargin = a.dp(14);
        card.addView(footer, footLp);

        int cardW =
                Math.min(a.dp(680), Math.max(a.dp(340), Math.round(host.windowWidth() * 0.68f)));
        FrameLayout.LayoutParams cardLp = new FrameLayout.LayoutParams(cardW, -2, Gravity.CENTER);
        cardLp.bottomMargin = a.dp(68);
        addView(card, cardLp);

        syncChapterUi(TvAppleGuideStageView.getPlayerChapter(0, zh));
        markSeen(store);
    }

    /** Returns {@code true} strictly once until Settings replays onboarding. */
    static boolean shouldShowOnce(OnboardingScreen.Store store) {
        return store != null && !store.getBoolean(KEY_TV_PLAY_GUIDE_SEEN, false);
    }

    static void markSeen(OnboardingScreen.Store store) {
        if (store != null) {
            store.putBoolean(KEY_TV_PLAY_GUIDE_SEEN, true);
        }
    }

    static void reset(OnboardingScreen.Store store) {
        if (store != null) {
            store.putBoolean(KEY_TV_PLAY_GUIDE_SEEN, false);
        }
    }

    void showAnimated() {
        dismissed = false;
        markSeen(store);
        setVisibility(VISIBLE);
        if (a.reduced) {
            setAlpha(1f);
            card.setScaleX(1f);
            card.setScaleY(1f);
        } else {
            setAlpha(0f);
            card.setScaleX(0.95f);
            card.setScaleY(0.95f);
            animate().alpha(1f).setDuration(200L).start();
            card.animate()
                    .scaleX(1f)
                    .scaleY(1f)
                    .setDuration(220L)
                    .setInterpolator(FocusMotion.tvSpringCurve())
                    .start();
        }
        post(
                () -> {
                    if (!dismissed && isAttachedToWindow()) {
                        updateSpotlightTarget();
                        doneBtn.requestFocus();
                    }
                });
    }

    void hideImmediate() {
        dismissed = true;
        stopSpotlightAnim();
        animate().cancel();
        card.animate().cancel();
        setVisibility(GONE);
    }

    void dismissAnimated() {
        if (dismissed) return;
        dismissed = true;
        markSeen(store);
        stopSpotlightAnim();
        if (a.reduced || !isAttachedToWindow()) {
            setVisibility(GONE);
            if (onDismissed != null) onDismissed.run();
            return;
        }
        UiCompat.startWithEndAction(
                animate().alpha(0f).setDuration(180L),
                this,
                180L,
                () -> {
                    setVisibility(GONE);
                    if (onDismissed != null) onDismissed.run();
                });
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (event == null || dismissed) return super.dispatchKeyEvent(event);
        int key = event.getKeyCode();
        if (key == KeyEvent.KEYCODE_BACK) {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                if (event.getRepeatCount() == 0) {
                    event.startTracking();
                    backDownTracked = true;
                }
                return true;
            }
            if (event.getAction() == KeyEvent.ACTION_UP) {
                boolean wasTracked = backDownTracked;
                backDownTracked = false;
                if (wasTracked && !event.isCanceled()) {
                    dismissAnimated();
                }
                return true;
            }
        }
        if (event.getAction() == KeyEvent.ACTION_DOWN) {
            if (key == KeyEvent.KEYCODE_DPAD_LEFT
                    && !prevBtn.hasFocus()
                    && !nextBtn.hasFocus()
                    && !doneBtn.hasFocus()) {
                stageView.setAutoCycle(false);
                stageView.stepChapter(-1);
                return true;
            }
            if (key == KeyEvent.KEYCODE_DPAD_RIGHT
                    && !prevBtn.hasFocus()
                    && !nextBtn.hasFocus()
                    && !doneBtn.hasFocus()) {
                stageView.setAutoCycle(false);
                stageView.stepChapter(1);
                return true;
            }
            if ((key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER)
                    && !prevBtn.hasFocus()
                    && !nextBtn.hasFocus()) {
                dismissAnimated();
                return true;
            }
        }
        return super.dispatchKeyEvent(event);
    }

    @Override
    protected void onDetachedFromWindow() {
        stopSpotlightAnim();
        super.onDetachedFromWindow();
    }

    private void syncChapterUi(TvAppleGuideStageView.ChapterInfo info) {
        eyebrowView.setText(
                (zh ? "首次播放导览 · " : "Playback Guide · ")
                        + (info.index + 1)
                        + "/"
                        + TvAppleGuideStageView.PLAYER_CHAPTER_COUNT);
        titleView.setText(info.headline);
        detailView.setText(info.detail);
        renderDots(info.index);
        nextBtn.setText(
                info.index >= TvAppleGuideStageView.PLAYER_CHAPTER_COUNT - 1
                        ? (zh ? "完成 ›" : "Done ›")
                        : (zh ? "下一项 ›" : "Next ›"));
    }

    private void renderDots(int active) {
        dotsRow.removeAllViews();
        for (int i = 0; i < TvAppleGuideStageView.PLAYER_CHAPTER_COUNT; i++) {
            View dot = new View(a);
            GradientDrawable bg = new GradientDrawable();
            bg.setCornerRadius(a.dp(4));
            bg.setColor(i == active ? 0xff0a84ff : 0x48ffffff);
            UiCompat.setBackground(dot, bg);
            LinearLayout.LayoutParams lp =
                    new LinearLayout.LayoutParams(a.dp(i == active ? 18 : 6), a.dp(6));
            lp.leftMargin = a.dp(3);
            lp.rightMargin = a.dp(3);
            dotsRow.addView(dot, lp);
        }
    }

    private void updateSpotlightTarget() {
        if (buttonLookup == null || !isAttachedToWindow()) return;
        TvAppleGuideStageView.ChapterInfo info =
                TvAppleGuideStageView.getPlayerChapter(stageView.getChapter(), zh);
        View btn = buttonLookup.findToolbarButton(info.buttonKey);
        if (btn == null || !btn.isShown()) {
            btn = buttonLookup.findToolbarButton(TvPlayerToolbarOrder.KEY_MORE);
        }
        if (btn == null || !btn.isShown()) {
            btn = buttonLookup.findToolbarButton(TvPlayerToolbarOrder.KEY_PLAY_PAUSE);
        }
        if (btn == null || !btn.isShown() || btn.getWidth() <= 0 || btn.getHeight() <= 0) {
            return;
        }
        int[] selfLoc = new int[2];
        int[] btnLoc = new int[2];
        getLocationInWindow(selfLoc);
        btn.getLocationInWindow(btnLoc);
        float pad = a.dp(5);
        float l = btnLoc[0] - selfLoc[0] - pad;
        float t = btnLoc[1] - selfLoc[1] - pad;
        float r = l + btn.getWidth() + pad * 2f;
        float b = t + btn.getHeight() + pad * 2f;

        if (!spotPositioned || a.reduced) {
            spotL.snap(l);
            spotT.snap(t);
            spotR.snap(r);
            spotB.snap(b);
            spotPositioned = true;
            invalidate();
            return;
        }
        spotL.target(l);
        spotT.target(t);
        spotR.target(r);
        spotB.target(b);
        if (spotAnimator == null) {
            spotAnimator =
                    sec -> {
                        if (dismissed || !isAttachedToWindow()) {
                            spotAnimator = null;
                            return false;
                        }
                        boolean moving = spotL.step(sec);
                        moving |= spotT.step(sec);
                        moving |= spotR.step(sec);
                        moving |= spotB.step(sec);
                        invalidate();
                        if (!moving) spotAnimator = null;
                        return moving;
                    };
            MotionLoop.add(spotAnimator);
        }
    }

    private void stopSpotlightAnim() {
        if (spotAnimator != null) {
            MotionLoop.remove(spotAnimator);
            spotAnimator = null;
        }
    }

    @Override
    protected void onDraw(Canvas canvas) {
        canvas.drawRect(0f, 0f, getWidth(), getHeight(), scrimPaint);
        if (spotPositioned && spotR.value > spotL.value && spotB.value > spotT.value) {
            spotDrawRect.set(spotL.value, spotT.value, spotR.value, spotB.value);
            float radius = Math.min(spotDrawRect.height() * 0.5f, a.dp(16));
            canvas.drawRoundRect(spotDrawRect, radius, radius, clearPaint);
            haloPaint.setStrokeWidth(a.dp(4));
            canvas.drawRoundRect(spotDrawRect, radius, radius, haloPaint);
            ringPaint.setStrokeWidth(a.dp(2));
            canvas.drawRoundRect(spotDrawRect, radius, radius, ringPaint);
        }
        super.onDraw(canvas);
    }

    private TextView makeButton(String label, final boolean primary) {
        final TextView btn = a.text(label, 13.5f, primary ? 0xff101218 : 0xfff5f5f7);
        btn.setTypeface(null, Typeface.BOLD);
        btn.setGravity(android.view.Gravity.CENTER);
        btn.setFocusable(true);
        btn.setClickable(true);
        btn.setSingleLine(true);
        btn.setPadding(a.dp(16), a.dp(8), a.dp(16), a.dp(8));
        UiCompat.setDefaultFocusHighlightEnabled(btn, false);
        styleBtn(btn, primary, false);
        btn.setOnFocusChangeListener(
                (v, focused) -> {
                    styleBtn(btn, primary, focused);
                    btn.animate().cancel();
                    if (a.reduced) {
                        btn.setScaleX(1f);
                        btn.setScaleY(1f);
                    } else {
                        float sc = focused ? 1.055f : 1f;
                        btn.animate()
                                .scaleX(sc)
                                .scaleY(sc)
                                .setDuration(140L)
                                .setInterpolator(FocusMotion.tvSpringCurve())
                                .start();
                    }
                });
        return btn;
    }

    private void styleBtn(TextView btn, boolean primary, boolean focused) {
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(a.dp(999));
        if (focused) {
            bg.setColor(0xfff5f5f7);
            bg.setStroke(a.dp(2), 0xffffffff);
            btn.setTextColor(0xff101218);
        } else if (primary) {
            bg.setColor(0xff0a84ff);
            bg.setStroke(a.dp(1), 0x55ffffff);
            btn.setTextColor(0xffffffff);
        } else {
            bg.setColor(0x28ffffff);
            bg.setStroke(a.dp(1), 0x38ffffff);
            btn.setTextColor(0xfff5f5f7);
        }
        UiCompat.setBackground(btn, bg);
    }
}
