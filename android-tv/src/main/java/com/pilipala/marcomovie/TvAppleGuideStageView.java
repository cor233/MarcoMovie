// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.view.View;

/**
 * Pure-vector 60fps animated Apple TV (tvOS) interactive demonstration stage.
 *
 * <p>Zero external video assets and zero per-frame allocations inside {@link #onDraw(Canvas)}.
 * Supports both a Home/Search efficiency showcase ({@link #MODE_HOME_SEARCH}) and a 6-chapter
 * Playback HUD + Siri Remote gesture showcase ({@link #MODE_PLAYER_SHOWCASE}).
 */
public final class TvAppleGuideStageView extends View {
    public static final int MODE_HOME_SEARCH = 0;
    public static final int MODE_PLAYER_SHOWCASE = 1;
    public static final int PLAYER_CHAPTER_COUNT = 6;
    private static final float CHAPTER_DURATION_SEC = 4.0f;

    /** Pure-Java metadata for each interactive playback HUD demonstration chapter. */
    public static final class ChapterInfo {
        public final int index;
        public final String buttonKey;
        public final String chipLabel;
        public final String headline;
        public final String detail;

        public ChapterInfo(
                int index, String buttonKey, String chipLabel, String headline, String detail) {
            this.index = index;
            this.buttonKey = buttonKey;
            this.chipLabel = chipLabel;
            this.headline = headline;
            this.detail = detail;
        }
    }

    public interface OnChapterChangedListener {
        void onChapterChanged(ChapterInfo info);
    }

    public static ChapterInfo getPlayerChapter(int index, boolean zh) {
        int i = ((index % PLAYER_CHAPTER_COUNT) + PLAYER_CHAPTER_COUNT) % PLAYER_CHAPTER_COUNT;
        if (zh) {
            switch (i) {
                case 0:
                    return new ChapterInfo(
                            0,
                            "episodes",
                            "选集 / 换源",
                            "选集与无缝切换线路",
                            "底部点击「选集」或「线路」，无需退出即可秒切剧集与高清晰度片源。");
                case 1:
                    return new ChapterInfo(
                            1,
                            "decoder",
                            "解码 / 内核",
                            "硬解、软解与内核切换",
                            "遇到黑屏、卡顿或音画不同步时，打开「更多 / 解码」一键切 Media3 或 MPV。");
                case 2:
                    return new ChapterInfo(
                            2, "danmaku", "弹幕", "实时弹幕与样式调节", "随时开关弹幕并匹配弹幕源，支持调整字号、透明度与同屏显示区域。");
                case 3:
                    return new ChapterInfo(
                            3,
                            "tracks",
                            "音轨字幕",
                            "多语字幕、音轨与倍速",
                            "统一开关外挂/内嵌字幕、切换声道音轨，并可在倍速与画面铺满间随时微调。");
                case 4:
                    return new ChapterInfo(
                            4,
                            "skip-intro-tool",
                            "片头 / 定时",
                            "自动跳过片头尾 & 睡眠定时",
                            "在「更多」设置一次片头片尾时间即可全剧自动跳过，并支持定时自动息屏。");
                default:
                    return new ChapterInfo(
                            5,
                            "play-pause",
                            "遥控手势",
                            "短按 ◀/▶ 步进 · 长按 ◀/▶ 加速拖动",
                            "播放时短按左右键快进/快退 15 秒；长按左右键呼出加速预览胶囊，松手即播、返回取消。");
            }
        }
        switch (i) {
            case 0:
                return new ChapterInfo(
                        0,
                        "episodes",
                        "Episodes",
                        "Episodes & Instant Line Switch",
                        "Switch episodes or backup sources cleanly from the bottom dock without leaving playback.");
            case 1:
                return new ChapterInfo(
                        1,
                        "decoder",
                        "Decoder",
                        "Hardware & Software Decoders",
                        "Open Decoder / More to switch between Media3 and MPV if any stream stutters or goes black.");
            case 2:
                return new ChapterInfo(
                        2,
                        "danmaku",
                        "Danmaku",
                        "Live Danmaku & Appearance",
                        "Toggle danmaku on the fly and customize font scale, opacity, speed, and density.");
            case 3:
                return new ChapterInfo(
                        3,
                        "tracks",
                        "Tracks",
                        "Subtitles, Audio Tracks & Speed",
                        "Switch embedded or external subtitles, multi-language audio tracks, and playback speed.");
            case 4:
                return new ChapterInfo(
                        4,
                        "skip-intro-tool",
                        "Skip / Sleep",
                        "Auto Skip Intro & Sleep Timer",
                        "Mark intro/outro timestamps once to skip automatically across every episode.");
            default:
                return new ChapterInfo(
                        5,
                        "play-pause",
                        "Remote Seek",
                        "Short Left/Right 15s · Hold to Scrub",
                        "Tap Left/Right for 15s jumps; hold Left/Right for accelerated scrub preview, release to play.");
        }
    }

    private final boolean zh;
    private int mode = MODE_PLAYER_SHOWCASE;
    private int chapter;
    private float chapterPhase = 0.25f;
    private boolean autoCycle = true;
    private boolean reduceMotion;
    private OnChapterChangedListener listener;

    private final MotionSpring spotlightIdx = new MotionSpring(0f, 18f, 0.004f);
    private MotionLoop.Step loopStep;

    // Pre-allocated drawing primitives (zero GC in onDraw)
    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF stageRect = new RectF();
    private final RectF remoteRect = new RectF();
    private final RectF tempRect = new RectF();
    private final RectF dockRect = new RectF();
    private final RectF pillRect = new RectF();
    private final RectF calloutRect = new RectF();
    private final Path chevronPath = new Path();
    private LinearGradient screenBgShader;
    private float lastShaderW = -1f;
    private float lastShaderH = -1f;

    private static final String[] DOCK_LABELS_ZH = {"选集", "解码", "弹幕", "音字", "跳过", "快进"};
    private static final String[] DOCK_LABELS_EN = {"Eps", "Dec", "Danmu", "Sub", "Skip", "Seek"};

    public TvAppleGuideStageView(Context context, boolean chinese) {
        super(context);
        this.zh = chinese;
        strokePaint.setStyle(Paint.Style.STROKE);
        textPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        setFocusable(false);
        setClickable(false);
    }

    public void setMode(int nextMode) {
        this.mode = nextMode;
        invalidate();
    }

    public void setReducedMotion(boolean reduced) {
        this.reduceMotion = reduced;
        if (reduced) {
            stopLoop();
            chapterPhase = 0.55f;
            spotlightIdx.snap(chapter);
        } else if (isAttachedToWindow()) {
            startLoop();
        }
        invalidate();
    }

    public void setAutoCycle(boolean auto) {
        this.autoCycle = auto;
    }

    public void setOnChapterChangedListener(OnChapterChangedListener l) {
        this.listener = l;
    }

    public int getChapter() {
        return chapter;
    }

    public void setChapter(int nextChapter) {
        int clamped =
                ((nextChapter % PLAYER_CHAPTER_COUNT) + PLAYER_CHAPTER_COUNT)
                        % PLAYER_CHAPTER_COUNT;
        boolean changed = clamped != chapter;
        chapter = clamped;
        chapterPhase = reduceMotion ? 0.55f : 0.06f;
        if (reduceMotion) {
            spotlightIdx.snap(clamped);
        } else {
            spotlightIdx.target(clamped);
        }
        if (changed && listener != null) {
            listener.onChapterChanged(getPlayerChapter(chapter, zh));
        }
        invalidate();
    }

    public int stepChapter(int delta) {
        setChapter(chapter + delta);
        return chapter;
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (!reduceMotion) startLoop();
    }

    @Override
    protected void onVisibilityChanged(View changedView, int visibility) {
        super.onVisibilityChanged(changedView, visibility);
        if (visibility == VISIBLE && isAttachedToWindow() && !reduceMotion) {
            startLoop();
        } else {
            stopLoop();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        stopLoop();
        super.onDetachedFromWindow();
    }

    private void startLoop() {
        if (loopStep != null || reduceMotion) return;
        loopStep =
                dt -> {
                    if (!isAttachedToWindow() || getVisibility() != VISIBLE || reduceMotion) {
                        loopStep = null;
                        return false;
                    }
                    chapterPhase += dt / CHAPTER_DURATION_SEC;
                    if (chapterPhase >= 1f) {
                        chapterPhase -= 1f;
                        if (autoCycle && mode == MODE_PLAYER_SHOWCASE) {
                            chapter = (chapter + 1) % PLAYER_CHAPTER_COUNT;
                            spotlightIdx.target(chapter);
                            if (listener != null) {
                                listener.onChapterChanged(getPlayerChapter(chapter, zh));
                            }
                        }
                    }
                    spotlightIdx.step(dt);
                    invalidate();
                    return true;
                };
        MotionLoop.add(loopStep);
    }

    private void stopLoop() {
        if (loopStep != null) {
            MotionLoop.remove(loopStep);
            loopStep = null;
        }
    }

    private float dp(float v) {
        return v * getResources().getDisplayMetrics().density;
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 8 || h <= 8) return;

        float pad = dp(4);
        float gap = dp(14);
        float remoteW = Math.min(dp(116), Math.max(dp(74), w * 0.24f));
        float stageW = Math.max(dp(120), w - pad * 2f - remoteW - gap);

        stageRect.set(pad, pad, pad + stageW, h - pad);
        remoteRect.set(stageRect.right + gap, pad, w - pad, h - pad);

        if (lastShaderW != stageW || lastShaderH != stageRect.height() || screenBgShader == null) {
            lastShaderW = stageW;
            lastShaderH = stageRect.height();
            screenBgShader =
                    new LinearGradient(
                            stageRect.left,
                            stageRect.top,
                            stageRect.right,
                            stageRect.bottom,
                            new int[] {0xff0d1322, 0xff152238, 0xff090d16},
                            new float[] {0f, 0.55f, 1f},
                            Shader.TileMode.CLAMP);
        }

        if (mode == MODE_HOME_SEARCH) {
            drawHomeSearchStage(canvas);
        } else {
            drawPlayerShowcaseStage(canvas);
        }
        drawSiriRemote(canvas);
    }

    private void drawStageBackdrop(Canvas canvas, float r) {
        fillPaint.setShader(screenBgShader);
        fillPaint.setStyle(Paint.Style.FILL);
        canvas.drawRoundRect(stageRect, r, r, fillPaint);
        fillPaint.setShader(null);

        strokePaint.setColor(0x36ffffff);
        strokePaint.setStrokeWidth(Math.max(1f, dp(1)));
        canvas.drawRoundRect(stageRect, r, r, strokePaint);
    }

    private void drawHomeSearchStage(Canvas canvas) {
        float r = dp(12);
        drawStageBackdrop(canvas, r);

        float inset = dp(10);
        // Animated top Liquid Glass nav bar
        float navH = dp(18);
        pillRect.set(
                stageRect.left + inset,
                stageRect.top + inset,
                stageRect.right - inset,
                stageRect.top + inset + navH);
        fillPaint.setColor(0x9a141b29);
        canvas.drawRoundRect(pillRect, navH * 0.5f, navH * 0.5f, fillPaint);
        strokePaint.setColor(0x34ffffff);
        strokePaint.setStrokeWidth(Math.max(1f, dp(0.8f)));
        canvas.drawRoundRect(pillRect, navH * 0.5f, navH * 0.5f, strokePaint);

        float glide = Math.min(1f, Math.max(0f, chapterPhase * 3.2f));
        float pillW = pillRect.width() * 0.2f;
        float lensX = pillRect.left + dp(4) + glide * pillW * 1.15f;
        tempRect.set(lensX, pillRect.top + dp(2), lensX + pillW, pillRect.bottom - dp(2));
        fillPaint.setColor(0x52eef6ff);
        canvas.drawRoundRect(tempRect, navH * 0.45f, navH * 0.45f, fillPaint);

        // Mini left keyboard + quick top suggestion chip bar
        float bodyTop = pillRect.bottom + dp(8);
        float kbdW = stageRect.width() * 0.44f;
        tempRect.set(
                stageRect.left + inset,
                bodyTop,
                stageRect.left + inset + kbdW,
                stageRect.bottom - inset);
        fillPaint.setColor(0x660b101a);
        canvas.drawRoundRect(tempRect, dp(8), dp(8), fillPaint);

        // Quick suggestion chip bar above keyboard lighting up cleanly
        boolean chipActive = chapterPhase >= 0.42f;
        pillRect.set(
                tempRect.left + dp(6),
                tempRect.top + dp(6),
                tempRect.right - dp(6),
                tempRect.top + dp(20));
        fillPaint.setColor(chipActive ? 0xfff5f5f7 : 0x2cffffff);
        canvas.drawRoundRect(pillRect, dp(7), dp(7), fillPaint);
        textPaint.setTextSize(dp(8.5f));
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setColor(chipActive ? 0xff101218 : 0xffd8e4f5);
        canvas.drawText(
                zh ? "联想：长相思 (▲ 直达)" : "Suggestion: CXS (1x UP)",
                pillRect.centerX(),
                pillRect.centerY() + dp(3),
                textPaint);

        // Keycaps grid (c - x - s lit sequentially)
        float keyTop = pillRect.bottom + dp(6);
        float keyW = (tempRect.width() - dp(16)) / 4f;
        float keyH = Math.max(dp(10), (tempRect.bottom - keyTop - dp(10)) / 2f);
        String[] keys = {"A", "C", "X", "S", "Q", "Y", "N", "Z"};
        int activeKey =
                chapterPhase < 0.18f
                        ? 1
                        : (chapterPhase < 0.30f ? 2 : (chapterPhase < 0.42f ? 3 : -1));
        for (int idx = 0; idx < 8; idx++) {
            int row = idx / 4;
            int col = idx % 4;
            float kx = tempRect.left + dp(6) + col * (keyW + dp(1.5f));
            float ky = keyTop + row * (keyH + dp(2));
            pillRect.set(kx, ky, kx + keyW, ky + keyH);
            boolean lit = idx == activeKey;
            fillPaint.setColor(lit ? 0xff0a84ff : 0x24ffffff);
            canvas.drawRoundRect(pillRect, dp(4), dp(4), fillPaint);
            textPaint.setTextSize(dp(8));
            textPaint.setColor(lit ? 0xffffffff : 0xcce2ecfa);
            canvas.drawText(
                    keys[idx], pillRect.centerX(), pillRect.centerY() + dp(2.8f), textPaint);
        }

        // Right result poster cards lighting up when suggestion activates
        float gridLeft = tempRect.right + dp(8);
        float cardW = (stageRect.right - inset - gridLeft - dp(6)) / 2f;
        for (int c = 0; c < 2; c++) {
            float cx = gridLeft + c * (cardW + dp(6));
            tempRect.set(cx, bodyTop, cx + cardW, stageRect.bottom - inset);
            fillPaint.setColor(c == 0 && chipActive ? 0x520a84ff : 0x28ffffff);
            canvas.drawRoundRect(tempRect, dp(8), dp(8), fillPaint);
            if (c == 0 && chipActive) {
                strokePaint.setColor(0xf4ffffff);
                strokePaint.setStrokeWidth(dp(1.5f));
                canvas.drawRoundRect(tempRect, dp(8), dp(8), strokePaint);
            }
        }
    }

    private void drawPlayerShowcaseStage(Canvas canvas) {
        float r = dp(14);
        drawStageBackdrop(canvas, r);

        float inset = dp(10);
        // Subtle cinema horizon glow inside miniature player viewport
        tempRect.set(
                stageRect.left + inset,
                stageRect.top + inset,
                stageRect.right - inset,
                stageRect.top + inset + dp(20));

        // Top-left 4K · DV spec badges (always visible for authentic Apple TV look)
        pillRect.set(tempRect.left, tempRect.top, tempRect.left + dp(28), tempRect.top + dp(16));
        fillPaint.setColor(0x36ff9f0a);
        canvas.drawRoundRect(pillRect, dp(4.5f), dp(4.5f), fillPaint);
        strokePaint.setColor(0x70ff9f0a);
        strokePaint.setStrokeWidth(Math.max(1f, dp(0.75f)));
        canvas.drawRoundRect(pillRect, dp(4.5f), dp(4.5f), strokePaint);
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setTextSize(dp(8.5f));
        textPaint.setColor(0xffffc766);
        canvas.drawText("4K", pillRect.centerX(), pillRect.centerY() + dp(3f), textPaint);

        pillRect.set(
                pillRect.right + dp(5),
                tempRect.top,
                pillRect.right + dp(72),
                tempRect.top + dp(16));
        fillPaint.setColor(0x365e5ce6);
        canvas.drawRoundRect(pillRect, dp(4.5f), dp(4.5f), fillPaint);
        strokePaint.setColor(0x80bf5af2);
        canvas.drawRoundRect(pillRect, dp(4.5f), dp(4.5f), strokePaint);
        textPaint.setColor(0xffebd6ff);
        canvas.drawText("DV · ATMOS", pillRect.centerX(), pillRect.centerY() + dp(3f), textPaint);

        // Chapter-specific dynamic HUD demonstrations inside viewport
        if (chapter == 2) {
            // Animated flowing danmaku streams
            textPaint.setTextAlign(Paint.Align.LEFT);
            textPaint.setTextSize(dp(10));
            for (int row = 0; row < 2; row++) {
                float speedOffset = ((chapterPhase + row * 0.42f) % 1f);
                float dx = stageRect.right - inset - speedOffset * (stageRect.width() - dp(70));
                float dy = stageRect.top + dp(46 + row * 18);
                textPaint.setColor(row == 0 ? 0xeef5f8ff : 0xc870d7ff);
                canvas.drawText(
                        row == 0
                                ? (zh ? "高能名场面 · 杜比视界画质绝了" : "Crisp Dolby Vision frame!")
                                : (zh ? "前方高能注意！" : "Amazing cinematography"),
                        Math.max(stageRect.left + inset, dx),
                        dy,
                        textPaint);
            }
        } else if (chapter == 4) {
            // Animated 3s Skip Intro countdown pill
            float pW = dp(104);
            float pH = dp(24);
            pillRect.set(
                    stageRect.right - inset - pW,
                    stageRect.bottom - dp(76),
                    stageRect.right - inset,
                    stageRect.bottom - dp(76) + pH);
            fillPaint.setColor(0xdc241b10);
            canvas.drawRoundRect(pillRect, pH * 0.5f, pH * 0.5f, fillPaint);
            strokePaint.setColor(0x88ff9f0a);
            strokePaint.setStrokeWidth(dp(1));
            canvas.drawRoundRect(pillRect, pH * 0.5f, pH * 0.5f, strokePaint);
            int sec = Math.max(1, 3 - (int) (chapterPhase * 3f));
            textPaint.setTextAlign(Paint.Align.CENTER);
            textPaint.setTextSize(dp(9.5f));
            textPaint.setColor(0xffffc766);
            canvas.drawText(
                    zh ? (sec + "s 自动跳过片头") : ("Skip Intro " + sec + "s"),
                    pillRect.centerX(),
                    pillRect.centerY() + dp(3.3f),
                    textPaint);
        } else if (chapter == 5) {
            // Animated FastForwardScrubCapsule top-center preview
            boolean longHold = chapterPhase >= 0.35f && chapterPhase <= 0.90f;
            float cW = dp(longHold ? 132 : 96);
            float cH = dp(24);
            pillRect.set(
                    stageRect.centerX() - cW * 0.5f,
                    stageRect.top + dp(34),
                    stageRect.centerX() + cW * 0.5f,
                    stageRect.top + dp(34) + cH);
            fillPaint.setColor(0xdc161d2b);
            canvas.drawRoundRect(pillRect, cH * 0.5f, cH * 0.5f, fillPaint);
            strokePaint.setColor(longHold ? 0xff5ac8fa : 0x54ffffff);
            strokePaint.setStrokeWidth(dp(1.1f));
            canvas.drawRoundRect(pillRect, cH * 0.5f, cH * 0.5f, strokePaint);
            textPaint.setTextAlign(Paint.Align.CENTER);
            textPaint.setTextSize(dp(9.5f));
            textPaint.setColor(longHold ? 0xff8ae0ff : 0xfff5f5f7);
            String label =
                    longHold
                            ? (zh ? "⏩ ×4.0 加速预览" : "⏩ 4.0× Scrub")
                            : (zh ? "+15s 快进" : "+15s Seek");
            canvas.drawText(label, pillRect.centerX(), pillRect.centerY() + dp(3.2f), textPaint);
        }

        // Bottom Liquid Glass dock (6 icons matching PlayerChrome toolbar)
        float dockH = dp(40);
        dockRect.set(
                stageRect.left + inset,
                stageRect.bottom - inset - dockH,
                stageRect.right - inset,
                stageRect.bottom - inset);
        fillPaint.setColor(0xd4161c28);
        canvas.drawRoundRect(dockRect, dp(12), dp(12), fillPaint);
        strokePaint.setColor(0x38ffffff);
        strokePaint.setStrokeWidth(Math.max(1f, dp(1)));
        canvas.drawRoundRect(dockRect, dp(12), dp(12), strokePaint);

        // Mini scrub progress bar inside the top of the dock
        float progRatio =
                chapter == 5
                        ? (chapterPhase < 0.35f
                                ? 0.32f + 0.08f * (chapterPhase / 0.35f)
                                : 0.40f + 0.46f * Math.min(1f, (chapterPhase - 0.35f) / 0.55f))
                        : (0.28f + 0.1f * chapter);
        float barLeft = dockRect.left + dp(10);
        float barRight = dockRect.right - dp(10);
        float barY = dockRect.top + dp(7);
        fillPaint.setColor(0x38ffffff);
        pillRect.set(barLeft, barY, barRight, barY + dp(2.8f));
        canvas.drawRoundRect(pillRect, dp(1.4f), dp(1.4f), fillPaint);
        fillPaint.setColor(chapter == 5 ? 0xff5ac8fa : 0xfff5f5f7);
        pillRect.set(
                barLeft,
                barY,
                barLeft + (barRight - barLeft) * Math.min(0.95f, progRatio),
                barY + dp(2.8f));
        canvas.drawRoundRect(pillRect, dp(1.4f), dp(1.4f), fillPaint);

        // 6 icon pills across the bottom dock
        float rowTop = dockRect.top + dp(13);
        float cellGap = dp(5);
        float innerW = dockRect.width() - dp(16) - cellGap * (PLAYER_CHAPTER_COUNT - 1);
        float cellW = innerW / PLAYER_CHAPTER_COUNT;
        float cellH = dp(21);
        String[] labels = zh ? DOCK_LABELS_ZH : DOCK_LABELS_EN;
        for (int i = 0; i < PLAYER_CHAPTER_COUNT; i++) {
            float cx = dockRect.left + dp(8) + i * (cellW + cellGap);
            boolean active = i == chapter;
            pillRect.set(cx, rowTop, cx + cellW, rowTop + cellH);
            if (active) {
                pillRect.inset(-dp(1), -dp(1));
                fillPaint.setColor(0xfff5f5f7);
                canvas.drawRoundRect(pillRect, cellH * 0.5f, cellH * 0.5f, fillPaint);
            } else {
                fillPaint.setColor(0x22ffffff);
                canvas.drawRoundRect(pillRect, cellH * 0.5f, cellH * 0.5f, fillPaint);
            }
            textPaint.setTextAlign(Paint.Align.CENTER);
            textPaint.setTextSize(dp(8.5f));
            textPaint.setColor(active ? 0xff101218 : 0xd0dfe8f6);
            canvas.drawText(labels[i], pillRect.centerX(), pillRect.centerY() + dp(3f), textPaint);
        }

        // Gliding luminous spotlight pointer bubble right above active button
        float spotCenterX =
                dockRect.left + dp(8) + spotlightIdx.value * (cellW + cellGap) + cellW * 0.5f;
        ChapterInfo info = getPlayerChapter(chapter, zh);
        float callW = dp(92);
        float callH = dp(20);
        float cl =
                Math.max(
                        stageRect.left + inset,
                        Math.min(stageRect.right - inset - callW, spotCenterX - callW * 0.5f));
        calloutRect.set(cl, dockRect.top - dp(26), cl + callW, dockRect.top - dp(6));
        fillPaint.setColor(0xe60a84ff);
        canvas.drawRoundRect(calloutRect, dp(10), dp(10), fillPaint);
        strokePaint.setColor(0x88ffffff);
        strokePaint.setStrokeWidth(Math.max(1f, dp(0.85f)));
        canvas.drawRoundRect(calloutRect, dp(10), dp(10), strokePaint);
        textPaint.setTextSize(dp(8.8f));
        textPaint.setColor(0xffffffff);
        canvas.drawText(
                info.chipLabel, calloutRect.centerX(), calloutRect.centerY() + dp(3f), textPaint);
    }

    private void drawSiriRemote(Canvas canvas) {
        float w = remoteRect.width();
        float h = remoteRect.height();
        float bodyW = Math.min(w * 0.88f, Math.max(dp(58), h * 0.44f));
        float bodyH = Math.min(h * 0.94f, dp(174));
        float cx = remoteRect.centerX();
        float cy = remoteRect.centerY();
        tempRect.set(cx - bodyW * 0.5f, cy - bodyH * 0.5f, cx + bodyW * 0.5f, cy + bodyH * 0.5f);

        float radius = bodyW * 0.24f;
        fillPaint.setColor(0xff1b202b);
        canvas.drawRoundRect(tempRect, radius, radius, fillPaint);
        strokePaint.setColor(0x66dfe8f5);
        strokePaint.setStrokeWidth(dp(1.25f));
        canvas.drawRoundRect(tempRect, radius, radius, strokePaint);

        // Circular clickpad touch ring in upper half
        float ringR = bodyW * 0.34f;
        float ringCx = tempRect.centerX();
        float ringCy = tempRect.top + dp(12) + ringR;
        fillPaint.setColor(0xff11151e);
        canvas.drawCircle(ringCx, ringCy, ringR, fillPaint);
        strokePaint.setColor(0x48ffffff);
        strokePaint.setStrokeWidth(dp(1));
        canvas.drawCircle(ringCx, ringCy, ringR, strokePaint);

        // Determine animated button glow based on mode/chapter
        boolean pressRight = false;
        boolean pressUp = false;
        boolean pressOk = false;
        boolean longHold = false;
        if (mode == MODE_HOME_SEARCH) {
            pressUp = chapterPhase >= 0.40f && chapterPhase < 0.72f;
            pressOk = chapterPhase >= 0.72f;
        } else if (chapter == 5) {
            pressRight = chapterPhase < 0.90f;
            longHold = chapterPhase >= 0.35f && chapterPhase <= 0.90f;
        } else {
            pressRight = chapterPhase < 0.45f;
            pressOk = chapterPhase >= 0.45f && chapterPhase <= 0.82f;
        }

        // Outer pulse ring on active remote action
        float pulse = 0.5f + 0.5f * (float) Math.sin(chapterPhase * Math.PI * 6f);
        if (pressRight) {
            float px = ringCx + ringR * 0.64f;
            float py = ringCy;
            fillPaint.setColor(longHold ? 0xaa0a84ff : 0x705ac8fa);
            canvas.drawCircle(px, py, dp(longHold ? (7f + pulse * 3f) : 6.5f), fillPaint);
            if (longHold) {
                strokePaint.setColor(0xff5ac8fa);
                strokePaint.setStrokeWidth(dp(2));
                float arcProgress = Math.min(1f, (chapterPhase - 0.35f) / 0.55f);
                pillRect.set(
                        ringCx - ringR - dp(3),
                        ringCy - ringR - dp(3),
                        ringCx + ringR + dp(3),
                        ringCy + ringR + dp(3));
                canvas.drawArc(pillRect, -45f, 360f * arcProgress, false, strokePaint);
            }
        }
        if (pressUp) {
            float px = ringCx;
            float py = ringCy - ringR * 0.64f;
            fillPaint.setColor(0x995ac8fa);
            canvas.drawCircle(px, py, dp(6.5f + pulse * 2f), fillPaint);
        }

        // Subtle directional dots (N/S/W/E)
        fillPaint.setColor(0x88ffffff);
        canvas.drawCircle(ringCx, ringCy - ringR * 0.66f, dp(1.5f), fillPaint);
        canvas.drawCircle(ringCx, ringCy + ringR * 0.66f, dp(1.5f), fillPaint);
        fillPaint.setColor(pressRight ? 0xffffffff : 0x88ffffff);
        canvas.drawCircle(ringCx + ringR * 0.66f, ringCy, dp(1.8f), fillPaint);
        fillPaint.setColor(0x88ffffff);
        canvas.drawCircle(ringCx - ringR * 0.66f, ringCy, dp(1.5f), fillPaint);

        // Concave Center OK circle
        float okR = ringR * 0.38f;
        fillPaint.setColor(pressOk ? 0xfff5f5f7 : 0xff222836);
        canvas.drawCircle(ringCx, ringCy, okR, fillPaint);
        strokePaint.setColor(pressOk ? 0xff5ac8fa : 0x44ffffff);
        strokePaint.setStrokeWidth(dp(pressOk ? 1.5f : 0.9f));
        canvas.drawCircle(ringCx, ringCy, okR, strokePaint);
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setTextSize(dp(6.5f));
        textPaint.setColor(pressOk ? 0xff101218 : 0xb0ffffff);
        canvas.drawText("OK", ringCx, ringCy + dp(2.3f), textPaint);

        // Back & Menu secondary buttons below clickpad
        float subY = ringCy + ringR + dp(18);
        float subR = Math.max(dp(7), bodyW * 0.14f);
        float subDx = bodyW * 0.20f;
        fillPaint.setColor(0xff141923);
        canvas.drawCircle(ringCx - subDx, subY, subR, fillPaint);
        canvas.drawCircle(ringCx + subDx, subY, subR, fillPaint);
        strokePaint.setColor(0x36ffffff);
        strokePaint.setStrokeWidth(dp(0.8f));
        canvas.drawCircle(ringCx - subDx, subY, subR, strokePaint);
        canvas.drawCircle(ringCx + subDx, subY, subR, strokePaint);
        textPaint.setTextSize(dp(7));
        textPaint.setColor(0xa0dce6f5);
        canvas.drawText("‹", ringCx - subDx, subY + dp(2.5f), textPaint);
        canvas.drawText("☰", ringCx + subDx, subY + dp(2.5f), textPaint);

        // Remote caption underneath
        textPaint.setTextSize(dp(8.5f));
        textPaint.setColor(0xccdfe8f6);
        String hint;
        if (mode == MODE_HOME_SEARCH) {
            hint = zh ? "遥控 1× ▲ 直达联想" : "1x UP -> Suggestions";
        } else if (chapter == 5) {
            hint =
                    longHold
                            ? (zh ? "长按 ▶ 加速预览" : "Hold ▶ to Scrub")
                            : (zh ? "短按 ▶ +15s" : "Tap ▶ +15s");
        } else {
            hint = zh ? "◀▶ 切换 · OK 选用" : "◀▶ Select · OK";
        }
        canvas.drawText(
                hint, cx, Math.min(remoteRect.bottom - dp(2), tempRect.bottom + dp(11)), textPaint);
    }
}
