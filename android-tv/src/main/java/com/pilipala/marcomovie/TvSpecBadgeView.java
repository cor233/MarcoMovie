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
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Custom Canvas frameless luminous vector cinema logotype badge for Android TV player HUDs.
 *
 * <p>Inspired by UHD Blu-ray / Infuse / Zidoo floating AV emblems: renders pure frameless sculpted
 * metallic-gradient vector marks with zero outer box/pill borders — including glowing gold {@code
 * 4K}/{@code 8K}, stacked Double-D {@code DOLBY VISION} and {@code DOLBY ATMOS}, radial
 * surround-speaker dot constellations ({@code 7.1}/{@code 5.1}/{@code 2.0}), luminous {@code
 * HDR10+}/{@code HLG}, sculpted {@code 1080P}/{@code H.265}/{@code H.264}/{@code AV1}, optical disc
 * {@code REMUX}/{@code ISO}, and crisp frameless decode engine marks.
 *
 * <p>All drop shadows are drawn via hardware-safe multi-pass Canvas strokes/text rather than {@code
 * setShadowLayer} so Android TV GPU composition remains artifact-free.
 */
final class TvSpecBadgeView extends View {
    static final int KIND_GENERIC = 0;
    static final int KIND_DOLBY_VISION = 1;
    static final int KIND_4K_8K = 2;
    static final int KIND_HDR = 3;
    static final int KIND_DOLBY_AUDIO = 4;
    static final int KIND_AUDIO_FORMAT = 5;
    static final int KIND_RESOLUTION_HD = 6;
    static final int KIND_CODEC = 7;
    static final int KIND_SOURCE = 8;
    static final int KIND_ENGINE = 9;
    static final int KIND_LIVE = 10;

    private static final Pattern CHANNEL_LAYOUT_PATTERN = Pattern.compile("\\b([257]\\.[01])\\b");

    private final String rawLabel;
    private final int kind;
    private final String displayText;
    private final boolean useDoubleD;
    private final boolean combinedDvAtmos;
    private final String codecPart;
    private final String channelLayout;
    private final float unitPx;

    private final Paint shadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint glowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint mainPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint accentPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint microShadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint microPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint vectorShadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint vectorPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ringPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    private final RectF scratchRect = new RectF();
    private final Path emblemPath = new Path();

    private float badgeHeightPx;
    private float measuredContentW;
    private int cachedShaderH;

    TvSpecBadgeView(Context context, String label, float unitPx) {
        super(context);
        this.rawLabel = label == null ? "" : label.trim();
        this.kind = classifyKind(this.rawLabel);
        this.displayText = formatDisplayText(this.rawLabel, this.kind);
        this.useDoubleD = shouldUseDoubleDEmblem(this.rawLabel, this.kind);
        String upper = this.rawLabel.toUpperCase(Locale.ROOT);
        this.combinedDvAtmos =
                this.kind == KIND_DOLBY_VISION && upper.contains("ATMOS");
        this.channelLayout = extractChannelLayout(this.rawLabel);
        this.codecPart = stripChannelLayout(this.rawLabel, this.channelLayout);
        this.unitPx = Math.max(1f, unitPx);

        setFocusable(false);
        setClickable(false);
        setContentDescription(this.rawLabel);

        initMetricsAndPaints();
    }

    static int classifyKind(String rawLabel) {
        if (rawLabel == null) return KIND_GENERIC;
        String u = rawLabel.trim().toUpperCase(Locale.ROOT);
        if (u.isEmpty()) return KIND_GENERIC;
        if (u.contains("DOLBY VISION")
                || u.startsWith("DOLBY P")
                || u.contains("DV ·")
                || u.contains("DV·")
                || "DV".equals(u)) {
            return KIND_DOLBY_VISION;
        }
        if ("4K".equals(u)
                || "8K".equals(u)
                || u.startsWith("4K ")
                || u.startsWith("8K ")
                || "2160P".equals(u)
                || "UHD".equals(u)) {
            return KIND_4K_8K;
        }
        if (u.contains("HDR10") || "HDR".equals(u) || u.contains("HLG")) {
            return KIND_HDR;
        }
        if (u.contains("ATMOS")
                || u.contains("TRUEHD")
                || u.contains("DTS")
                || u.contains("DD+")
                || "DD".equals(u)
                || u.startsWith("DD ")
                || u.startsWith("DD5")
                || u.contains("DOLBY AUDIO")) {
            return KIND_DOLBY_AUDIO;
        }
        if (u.contains("AAC")
                || u.contains("FLAC")
                || u.contains("LPCM")
                || u.contains("PCM")
                || u.contains("OPUS")
                || u.contains("AC3")
                || u.contains("EAC3")
                || u.contains("MP3")) {
            return KIND_AUDIO_FORMAT;
        }
        if ("2K".equals(u)
                || "1080P".equals(u)
                || "720P".equals(u)
                || "SD".equals(u)
                || "FHD".equals(u)
                || "HD".equals(u)) {
            return KIND_RESOLUTION_HD;
        }
        if (u.contains("AV1")
                || u.contains("HEVC")
                || u.contains("H.265")
                || u.contains("H265")
                || u.contains("H.264")
                || u.contains("H264")
                || u.contains("VP9")
                || u.contains("MPEG")) {
            return KIND_CODEC;
        }
        if (u.contains("REMUX")
                || u.contains("BLURAY")
                || u.contains("BLU-RAY")
                || u.contains("WEB-DL")
                || u.contains("ISO")
                || u.contains("原盘")) {
            return KIND_SOURCE;
        }
        if (u.startsWith("MPV")
                || "原生播放".equals(rawLabel.trim())
                || "IJK 播放".equals(rawLabel.trim())
                || "软解播放".equals(rawLabel.trim())
                || "系统播放".equals(rawLabel.trim())) {
            return KIND_ENGINE;
        }
        if (u.contains("直播") || "LIVE".equals(u)) {
            return KIND_LIVE;
        }
        return KIND_GENERIC;
    }

    static boolean shouldUseDoubleDEmblem(String rawLabel, int kind) {
        if (kind == KIND_DOLBY_VISION) return true;
        if (kind != KIND_DOLBY_AUDIO || rawLabel == null) return false;
        String u = rawLabel.trim().toUpperCase(Locale.ROOT);
        return u.contains("ATMOS")
                || u.contains("DOLBY")
                || "DD".equals(u)
                || u.startsWith("DD+")
                || u.startsWith("DD ")
                || u.startsWith("DD5");
    }

    static String formatDisplayText(String rawLabel, int kind) {
        String trimmed = rawLabel == null ? "" : rawLabel.trim();
        if (trimmed.isEmpty()) return "";
        String u = trimmed.toUpperCase(Locale.ROOT);
        switch (kind) {
            case KIND_DOLBY_VISION:
                if ("DV".equals(u) || "DOLBY VISION".equals(u)) return "VISION";
                if (u.startsWith("DV ·")) return "VISION" + trimmed.substring(2);
                if (u.startsWith("DV·")) return "VISION · " + trimmed.substring(3).trim();
                return trimmed;
            case KIND_4K_8K:
                if ("4K".equals(u) || "2160P".equals(u)) return "4K UHD";
                if ("8K".equals(u)) return "8K UHD";
                return trimmed;
            case KIND_DOLBY_AUDIO:
                if ("DOLBY AUDIO".equals(u)) return "AUDIO";
                return trimmed;
            case KIND_RESOLUTION_HD:
                if ("2K".equals(u)) return "2K QHD";
                return trimmed;
            case KIND_ENGINE:
                if ("原生播放".equals(trimmed)) return "EXO 硬解";
                if ("MPV 播放".equals(trimmed)) return "MPV";
                if ("IJK 播放".equals(trimmed)) return "IJK";
                if ("软解播放".equals(trimmed)) return "软解";
                if ("系统播放".equals(trimmed)) return "原生";
                return trimmed;
            case KIND_LIVE:
                if ("直播频道".equals(trimmed)) return "LIVE";
                return trimmed;
            default:
                return trimmed;
        }
    }

    static String extractChannelLayout(String rawLabel) {
        if (rawLabel == null) return "";
        Matcher m = CHANNEL_LAYOUT_PATTERN.matcher(rawLabel);
        return m.find() ? m.group(1) : "";
    }

    private static String stripChannelLayout(String rawLabel, String layout) {
        if (rawLabel == null) return "";
        String s = rawLabel.trim();
        if (layout != null && !layout.isEmpty()) {
            s = s.replace(layout, "").trim();
        }
        return s.replaceAll("\\s{2,}", " ");
    }

    static boolean isFramelessCinemaStyle() {
        return true;
    }

    private void initMetricsAndPaints() {
        badgeHeightPx = Math.round(unitPx * 26.5f);

        Typeface boldTf = Typeface.create("sans-serif-black", Typeface.BOLD);
        Typeface medTf = Typeface.create("sans-serif-medium", Typeface.BOLD);

        mainPaint.setTypeface(boldTf);
        mainPaint.setTextSize(unitPx * 13.8f);
        shadowPaint.setTypeface(boldTf);
        shadowPaint.setTextSize(unitPx * 13.8f);
        shadowPaint.setColor(0xc2000000);

        glowPaint.setTypeface(boldTf);
        glowPaint.setTextSize(unitPx * 13.8f);

        accentPaint.setTypeface(medTf);
        accentPaint.setTextSize(unitPx * 12.2f);

        microPaint.setTypeface(medTf);
        microPaint.setTextSize(unitPx * 6.8f);
        microShadowPaint.setTypeface(medTf);
        microShadowPaint.setTextSize(unitPx * 6.8f);
        microShadowPaint.setColor(0xb8000000);
        if (android.os.Build.VERSION.SDK_INT >= 21) {
            mainPaint.setLetterSpacing(0.03f);
            shadowPaint.setLetterSpacing(0.03f);
            glowPaint.setLetterSpacing(0.03f);
            microPaint.setLetterSpacing(0.14f);
            microShadowPaint.setLetterSpacing(0.14f);
        }

        vectorShadowPaint.setColor(0xb8000000);
        vectorShadowPaint.setStrokeCap(Paint.Cap.ROUND);
        vectorShadowPaint.setStrokeJoin(Paint.Join.ROUND);

        vectorPaint.setStrokeCap(Paint.Cap.ROUND);
        vectorPaint.setStrokeJoin(Paint.Join.ROUND);

        ringPaint.setStyle(Paint.Style.STROKE);
        ringPaint.setStrokeCap(Paint.Cap.ROUND);

        measuredContentW = computeContentWidth();
    }

    private float computeContentWidth() {
        float u = unitPx;
        switch (kind) {
            case KIND_4K_8K:
                {
                    String token = rawLabel.toUpperCase(Locale.ROOT).startsWith("8K") ? "8K" : "4K";
                    mainPaint.setTextSize(u * 16.4f);
                    float w = mainPaint.measureText(token);
                    return w + u * 4f;
                }
            case KIND_DOLBY_VISION:
                {
                    float singleLockup = measureDolbyStackedLockup("VISION");
                    if (combinedDvAtmos) {
                        return singleLockup + u * 11f + measureDolbyStackedLockup("ATMOS") + u * 3f;
                    }
                    return singleLockup + u * 3f;
                }
            case KIND_DOLBY_AUDIO:
                {
                    String upper = rawLabel.toUpperCase(Locale.ROOT);
                    float w;
                    if (useDoubleD) {
                        String bottom =
                                upper.contains("ATMOS")
                                        ? "ATMOS"
                                        : (upper.contains("DD+")
                                                ? "DIGITAL+"
                                                : (upper.contains("DD")
                                                        ? "DIGITAL"
                                                        : "AUDIO"));
                        w = measureDolbyStackedLockup(bottom);
                    } else {
                        String label = codecPart.isEmpty() ? displayText : codecPart.toUpperCase(Locale.ROOT);
                        mainPaint.setTextSize(u * 13.8f);
                        w = mainPaint.measureText(label);
                    }
                    if (!channelLayout.isEmpty()) {
                        w += u * 8f + u * 26.0f;
                    }
                    return w + u * 3f;
                }
            case KIND_AUDIO_FORMAT:
                {
                    String label = codecPart.isEmpty() ? displayText : codecPart.toUpperCase(Locale.ROOT);
                    mainPaint.setTextSize(u * 13.4f);
                    float w = mainPaint.measureText(label);
                    if (!channelLayout.isEmpty()) {
                        w += u * 7.0f + u * 26.0f;
                    } else {
                        w += u * 13f;
                    }
                    return w + u * 3f;
                }
            case KIND_HDR:
                {
                    String upper = rawLabel.toUpperCase(Locale.ROOT);
                    if (upper.contains("HLG")) {
                        mainPaint.setTextSize(u * 14.2f);
                        return mainPaint.measureText("HLG") + u * 5f;
                    }
                    mainPaint.setTextSize(u * 14.0f);
                    float baseW = mainPaint.measureText("HDR");
                    String sup = upper.contains("10+") ? "10+" : (upper.contains("10") ? "10" : "");
                    accentPaint.setTextSize(u * 9.8f);
                    float supW = sup.isEmpty() ? 0f : (accentPaint.measureText(sup) + u * 1.5f);
                    return baseW + supW + u * 4f;
                }
            case KIND_RESOLUTION_HD:
                {
                    String token = rawLabel.trim().toUpperCase(Locale.ROOT);
                    if ("2K".equals(token)) token = "2K";
                    mainPaint.setTextSize(u * 14.2f);
                    return mainPaint.measureText(token) + u * 4.5f;
                }
            case KIND_CODEC:
                {
                    String token = rawLabel.trim().toUpperCase(Locale.ROOT);
                    mainPaint.setTextSize(u * 13.2f);
                    return mainPaint.measureText(token) + u * 4.5f;
                }
            case KIND_SOURCE:
                {
                    String token = rawLabel.trim().toUpperCase(Locale.ROOT);
                    mainPaint.setTextSize(u * 13.2f);
                    return u * 15f + mainPaint.measureText(token) + u * 4f;
                }
            case KIND_LIVE:
                {
                    mainPaint.setTextSize(u * 13.0f);
                    return u * 15f + mainPaint.measureText("LIVE") + u * 4f;
                }
            case KIND_ENGINE:
                {
                    accentPaint.setTextSize(u * 11.4f);
                    return u * 11.5f + accentPaint.measureText(displayText) + u * 4f;
                }
            case KIND_GENERIC:
            default:
                {
                    accentPaint.setTextSize(u * 11.5f);
                    return accentPaint.measureText(displayText) + u * 4f;
                }
        }
    }

    private float measureDolbyStackedLockup(String bottomWord) {
        float u = unitPx;
        float ddW = u * 15.0f;
        microPaint.setTextSize(u * 6.5f);
        mainPaint.setTextSize(u * 10.6f);
        float textW = Math.max(microPaint.measureText("DOLBY"), mainPaint.measureText(bottomWord));
        return ddW + u * 3.8f + textW;
    }

    int getBadgeKind() {
        return kind;
    }

    String getDisplayText() {
        return displayText;
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        int desiredW = Math.max(Math.round(unitPx * 24f), Math.round(measuredContentW));
        int desiredH = Math.round(badgeHeightPx);
        setMeasuredDimension(
                resolveSize(desiredW, widthMeasureSpec),
                resolveSize(desiredH, heightMeasureSpec));
    }

    @Override
    protected void onDraw(Canvas c) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 4 || h <= 4) return;
        float cy = h * 0.50f;
        float x = unitPx * 1.6f;

        switch (kind) {
            case KIND_4K_8K:
                draw4kOr8k(c, x, cy, h);
                break;
            case KIND_DOLBY_VISION:
                {
                    float nextX = drawDolbyStackedLockup(c, x, cy, h, "VISION", true);
                    if (combinedDvAtmos) {
                        drawDolbyStackedLockup(c, nextX + unitPx * 10f, cy, h, "ATMOS", false);
                    }
                    break;
                }
            case KIND_DOLBY_AUDIO:
                drawDolbyAudio(c, x, cy, h);
                break;
            case KIND_AUDIO_FORMAT:
                drawAudioFormat(c, x, cy, h);
                break;
            case KIND_HDR:
                drawHdr(c, x, cy, h);
                break;
            case KIND_RESOLUTION_HD:
                drawResolutionHd(c, x, cy, h);
                break;
            case KIND_CODEC:
                drawCodec(c, x, cy, h);
                break;
            case KIND_SOURCE:
                drawSource(c, x, cy, h);
                break;
            case KIND_LIVE:
                drawLive(c, x, cy, h);
                break;
            case KIND_ENGINE:
                drawEngine(c, x, cy, h);
                break;
            case KIND_GENERIC:
            default:
                drawGeneric(c, x, cy, h);
                break;
        }
    }

    private LinearGradient verticalGradient(int h, int top, int mid, int bot) {
        float t = h * 0.16f;
        float b = h * 0.86f;
        return new LinearGradient(
                0f,
                t,
                0f,
                b,
                new int[] {top, mid, bot},
                new float[] {0f, 0.52f, 1f},
                Shader.TileMode.CLAMP);
    }

    private void drawSculptedText(
            Canvas c,
            String text,
            float x,
            float baseline,
            float sizePx,
            int h,
            int topArgb,
            int midArgb,
            int botArgb,
            int haloArgb) {
        float u = unitPx;
        shadowPaint.setTextSize(sizePx);
        c.drawText(text, x + u * 0.7f, baseline + u * 1.3f, shadowPaint);

        if (haloArgb != 0) {
            glowPaint.setTextSize(sizePx);
            glowPaint.setColor(haloArgb);
            c.drawText(text, x, baseline - u * 0.35f, glowPaint);
        }

        mainPaint.setTextSize(sizePx);
        mainPaint.setShader(verticalGradient(h, topArgb, midArgb, botArgb));
        c.drawText(text, x, baseline, mainPaint);
        mainPaint.setShader(null);
    }

    /** Floating luminous amber-gold 4K / 8K cinema logotype (zero outer box). */
    private void draw4kOr8k(Canvas c, float x, float cy, int h) {
        String token = rawLabel.toUpperCase(Locale.ROOT).startsWith("8K") ? "8K" : "4K";
        float size = unitPx * 16.4f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                token,
                x,
                baseline,
                size,
                h,
                0xffffe799,
                0xffff9f38,
                0xffcf5a14,
                0x36ff9f0a);
    }

    /**
     * Iconic stacked cinema lockup: compact Double-D emblem + 2-line {@code DOLBY} over {@code
     * VISION}/{@code ATMOS}/{@code DIGITAL+} with zero outer pill frame.
     */
    private float drawDolbyStackedLockup(
            Canvas c, float x, float cy, int h, String bottomWord, boolean isVision) {
        float u = unitPx;
        int topC = isVision ? 0xffffffff : 0xffffffff;
        int midC = isVision ? 0xffd7c7ff : 0xff9ee8ff;
        int botC = isVision ? 0xff8d7ee6 : 0xff38bdf8;
        int haloC = isVision ? 0x32a855f7 : 0x3238bdf8;

        // Compact engraved Dolby Double-D mark (tightly framing twin D's like official cinema mark)
        float ddW = u * 14.6f;
        float ddH = u * 11.4f;
        float ddL = x;
        float ddT = cy - ddH * 0.5f;
        float ddCx = ddL + ddW * 0.5f;

        // Subtle luminous backing outline around Double-D only (classic Dolby mini mark)
        float corner = u * 2.2f;
        scratchRect.set(ddL + u * 0.5f, ddT + u * 1.0f, ddL + ddW + u * 0.5f, ddT + ddH + u * 1.0f);
        vectorShadowPaint.setStyle(Paint.Style.STROKE);
        vectorShadowPaint.setStrokeWidth(Math.max(1f, u * 1.0f));
        c.drawRoundRect(scratchRect, corner, corner, vectorShadowPaint);

        scratchRect.set(ddL, ddT, ddL + ddW, ddT + ddH);
        vectorPaint.setShader(verticalGradient(h, topC, midC, botC));
        vectorPaint.setStyle(Paint.Style.STROKE);
        vectorPaint.setStrokeWidth(Math.max(1f, u * 0.95f));
        c.drawRoundRect(scratchRect, corner, corner, vectorPaint);

        drawDoubleDGlyph(c, ddCx + u * 0.4f, cy + u * 0.8f, ddW * 0.36f, ddH * 0.34f, vectorShadowPaint);
        drawDoubleDGlyph(c, ddCx, cy, ddW * 0.36f, ddH * 0.34f, vectorPaint);
        vectorPaint.setShader(null);

        // Stacked "DOLBY" (micro tracked) + "VISION" / "ATMOS" (bold)
        float tx = ddL + ddW + u * 3.8f;
        float topSize = u * 6.5f;
        float botSize = u * 10.6f;

        microShadowPaint.setTextSize(topSize);
        c.drawText("DOLBY", tx + u * 0.5f, cy - u * 1.2f + u * 0.9f, microShadowPaint);
        microPaint.setTextSize(topSize);
        microPaint.setShader(verticalGradient(h, topC, midC, botC));
        c.drawText("DOLBY", tx, cy - u * 1.2f, microPaint);
        microPaint.setShader(null);

        mainPaint.setTextSize(botSize);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float botBaseline = cy + u * 1.0f - fm.ascent * 0.78f;
        drawSculptedText(c, bottomWord, tx, botBaseline, botSize, h, topC, midC, botC, haloC);

        float textW = Math.max(microPaint.measureText("DOLBY"), mainPaint.measureText(bottomWord));

        // Signature sweeping subtle orbital sound-arc underneath ATMOS
        if ("ATMOS".equals(bottomWord)) {
            ringPaint.setStrokeWidth(Math.max(1f, u * 0.85f));
            ringPaint.setColor(0x885ac8fa);
            scratchRect.set(tx - u * 1.5f, cy + u * 4.5f, tx + textW + u * 1.5f, cy + u * 10.5f);
            c.drawArc(scratchRect, 15f, 150f, false, ringPaint);
        }
        return tx + textW;
    }

    private void drawDoubleDGlyph(
            Canvas c, float cx, float cy, float halfW, float halfH, Paint p) {
        p.setStyle(Paint.Style.FILL);
        float gap = halfW * 0.16f;
        float dSpan = halfW - gap * 0.5f;

        emblemPath.reset();
        float lLeft = cx - halfW;
        float lRight = cx - gap * 0.5f;
        emblemPath.moveTo(lLeft, cy - halfH);
        emblemPath.lineTo(lLeft + dSpan * 0.34f, cy - halfH);
        scratchRect.set(lLeft - dSpan * 0.28f, cy - halfH, lRight, cy + halfH);
        emblemPath.arcTo(scratchRect, -90f, 180f, false);
        emblemPath.lineTo(lLeft, cy + halfH);
        emblemPath.close();
        c.drawPath(emblemPath, p);

        emblemPath.reset();
        float rLeft = cx + gap * 0.5f;
        float rRight = cx + halfW;
        emblemPath.moveTo(rRight, cy - halfH);
        emblemPath.lineTo(rRight - dSpan * 0.34f, cy - halfH);
        scratchRect.set(rLeft, cy - halfH, rRight + dSpan * 0.28f, cy + halfH);
        emblemPath.arcTo(scratchRect, -90f, -180f, false);
        emblemPath.lineTo(rRight, cy + halfH);
        emblemPath.close();
        c.drawPath(emblemPath, p);
    }

    private void drawDolbyAudio(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        String upper = rawLabel.toUpperCase(Locale.ROOT);
        float nextX;
        if (useDoubleD) {
            String bottom =
                    upper.contains("ATMOS")
                            ? "ATMOS"
                            : (upper.contains("DD+")
                                    ? "DIGITAL+"
                                    : (upper.contains("DD") ? "DIGITAL" : "AUDIO"));
            nextX = drawDolbyStackedLockup(c, x, cy, h, bottom, false);
        } else {
            String label = codecPart.isEmpty() ? displayText : codecPart.toUpperCase(Locale.ROOT);
            float size = u * 13.8f;
            mainPaint.setTextSize(size);
            Paint.FontMetrics fm = mainPaint.getFontMetrics();
            float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
            drawSculptedText(
                    c,
                    label,
                    x,
                    baseline,
                    size,
                    h,
                    0xffffffff,
                    0xff93d8ff,
                    0xff3b82f6,
                    0x2e3b82f6);
            nextX = x + mainPaint.measureText(label);
        }
        if (!channelLayout.isEmpty()) {
            drawSurroundConstellation(c, nextX + u * 7.5f, cy, h, channelLayout);
        }
    }

    private void drawAudioFormat(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        String label = codecPart.isEmpty() ? displayText : codecPart.toUpperCase(Locale.ROOT);
        float size = u * 13.4f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                label,
                x,
                baseline,
                size,
                h,
                0xffffffff,
                0xff99f6e4,
                0xff2dd4bf,
                0x2814b8a6);
        float nextX = x + mainPaint.measureText(label);
        if (!channelLayout.isEmpty()) {
            drawSurroundConstellation(c, nextX + u * 6.5f, cy, h, channelLayout);
        } else {
            // Minimalist floating acoustic wave arcs (no box)
            float waveCx = nextX + u * 4.5f;
            vectorPaint.setStyle(Paint.Style.STROKE);
            vectorPaint.setStrokeWidth(Math.max(1f, u * 1.15f));
            vectorPaint.setColor(0xff5eead4);
            scratchRect.set(waveCx - u * 2.5f, cy - u * 3.6f, waveCx + u * 2.5f, cy + u * 3.6f);
            c.drawArc(scratchRect, -50f, 100f, false, vectorPaint);
            scratchRect.set(waveCx - u * 1.2f, cy - u * 6.0f, waveCx + u * 5.6f, cy + u * 6.0f);
            c.drawArc(scratchRect, -52f, 104f, false, vectorPaint);
        }
    }

    /**
     * Signature radial surround-speaker dot constellation encircling warm champagne-gold {@code
     * 7.1} / {@code 5.1} / {@code 2.0} channel numerals (directly inspired by UHD Blu-ray HUDs).
     */
    private void drawSurroundConstellation(
            Canvas c, float leftX, float cy, int h, String layout) {
        float u = unitPx;
        float radius = u * 11.2f;
        float cx = leftX + radius;

        // Subtle faint orbit ring
        ringPaint.setStrokeWidth(Math.max(0.8f, u * 0.65f));
        ringPaint.setColor(0x3cfde68a);
        c.drawCircle(cx, cy, radius * 0.92f, ringPaint);

        // Speaker constellation dots around orbit with generous moat around numerals
        int dots = layout.startsWith("7") ? 8 : (layout.startsWith("5") ? 6 : 4);
        float dotR = Math.max(1.1f, u * 1.15f);
        vectorShadowPaint.setStyle(Paint.Style.FILL);
        vectorPaint.setStyle(Paint.Style.FILL);
        vectorPaint.setColor(0xfffff0b8);
        for (int i = 0; i < dots; i++) {
            double ang;
            if (dots == 4) {
                // Symmetrical stereo L/R dual acoustic dots well clear of "2.0"
                double[] stereoAngles = {-0.52, 0.52, Math.PI - 0.52, Math.PI + 0.52};
                ang = stereoAngles[i];
            } else {
                ang = -Math.PI * 0.5 + (2.0 * Math.PI * i / dots);
            }
            float dx = (float) (cx + Math.cos(ang) * radius * 0.96f);
            float dy = (float) (cy + Math.sin(ang) * radius * 0.96f);
            c.drawCircle(dx + u * 0.4f, dy + u * 0.7f, dotR, vectorShadowPaint);
            c.drawCircle(dx, dy, dotR, vectorPaint);
        }

        // Bold warm champagne-gold "7.1" / "5.1" / "2.0" centered cleanly inside constellation
        float numSize = u * 8.6f;
        mainPaint.setTextSize(numSize);
        float numW = mainPaint.measureText(layout);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                layout,
                cx - numW * 0.5f,
                baseline,
                numSize,
                h,
                0xfffff6cc,
                0xfffbbf24,
                0xffd97706,
                0x2ef59e0b);
    }

    private void drawHdr(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        String upper = rawLabel.toUpperCase(Locale.ROOT);
        if (upper.contains("HLG")) {
            float size = u * 14.2f;
            mainPaint.setTextSize(size);
            Paint.FontMetrics fm = mainPaint.getFontMetrics();
            float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
            drawSculptedText(
                    c,
                    "HLG",
                    x,
                    baseline,
                    size,
                    h,
                    0xffffffff,
                    0xff7dd3fc,
                    0xff0284c7,
                    0x3038bdf8);
            float tw = mainPaint.measureText("HLG");
            ringPaint.setStrokeWidth(Math.max(1f, u * 1.0f));
            ringPaint.setColor(0xaa7dd3fc);
            c.drawLine(x, cy + u * 7.8f, x + tw, cy + u * 7.8f, ringPaint);
            return;
        }
        float baseSize = u * 14.0f;
        mainPaint.setTextSize(baseSize);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                "HDR",
                x,
                baseline,
                baseSize,
                h,
                0xffffffff,
                0xffbae6fd,
                0xff38bdf8,
                0x3038bdf8);
        float baseW = mainPaint.measureText("HDR");
        String sup = upper.contains("10+") ? "10+" : (upper.contains("10") ? "10" : "");
        float totalW = baseW;
        if (!sup.isEmpty()) {
            float supSize = u * 9.8f;
            accentPaint.setTextSize(supSize);
            drawSculptedText(
                    c,
                    sup,
                    x + baseW + u * 1.2f,
                    baseline - u * 3.0f,
                    supSize,
                    h,
                    0xfffff2b3,
                    0xfffbbf24,
                    0xffea580c,
                    0x30f59e0b);
            totalW += u * 1.2f + accentPaint.measureText(sup);
        }
        // Subtle luminous horizon beam underline
        ringPaint.setStrokeWidth(Math.max(1f, u * 1.0f));
        ringPaint.setShader(
                new LinearGradient(
                        x,
                        0f,
                        x + totalW,
                        0f,
                        new int[] {0x0038bdf8, 0xcc7dd3fc, 0xddfbbf24, 0x00fbbf24},
                        null,
                        Shader.TileMode.CLAMP));
        c.drawLine(x, cy + u * 7.8f, x + totalW, cy + u * 7.8f, ringPaint);
        ringPaint.setShader(null);
    }

    /** Pure floating sculpted resolution logotype: 1080P / 2K / 720P / SD (zero box). */
    private void drawResolutionHd(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        String token = rawLabel.trim().toUpperCase(Locale.ROOT);
        boolean hiRes = "1080P".equals(token) || "2K".equals(token) || "FHD".equals(token);
        float size = u * 14.2f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f - u * 0.7f;
        drawSculptedText(
                c,
                token,
                x,
                baseline,
                size,
                h,
                0xffffffff,
                hiRes ? 0xffbae6fd : 0xffcbd5e1,
                hiRes ? 0xff38bdf8 : 0xff64748b,
                hiRes ? 0x2c38bdf8 : 0x00000000);
        float tw = mainPaint.measureText(token);
        // Whisper-thin gleaming bottom accent bar floating cleanly below baseline
        ringPaint.setStrokeWidth(Math.max(1f, u * 1.05f));
        ringPaint.setShader(
                new LinearGradient(
                        x,
                        0f,
                        x + tw,
                        0f,
                        new int[] {
                            hiRes ? 0xcc38bdf8 : 0x8894a3b8,
                            hiRes ? 0xeeffffff : 0xaacbd5e1,
                            0x0038bdf8
                        },
                        null,
                        Shader.TileMode.CLAMP));
        c.drawLine(x, cy + u * 8.6f, x + tw, cy + u * 8.6f, ringPaint);
        ringPaint.setShader(null);
    }

    /** Pure floating sculpted codec mark: H.265 / HEVC / H.264 / AV1 / VP9 (zero box). */
    private void drawCodec(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        String token = rawLabel.trim().toUpperCase(Locale.ROOT);
        float size = u * 13.2f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f - u * 0.7f;
        drawSculptedText(
                c,
                token,
                x,
                baseline,
                size,
                h,
                0xffffffff,
                0xffc7d2fe,
                0xff818cf8,
                0x286366f1);
        float tw = mainPaint.measureText(token);
        ringPaint.setStrokeWidth(Math.max(0.9f, u * 0.9f));
        ringPaint.setColor(0x66818cf8);
        c.drawLine(x, cy + u * 8.6f, x + tw * 0.72f, cy + u * 8.6f, ringPaint);
    }

    /** Pure floating optical disc + sculpted REMUX / BLURAY / ISO emblem. */
    private void drawSource(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        float r = u * 5.6f;
        float discCx = x + r;
        vectorShadowPaint.setStyle(Paint.Style.STROKE);
        vectorShadowPaint.setStrokeWidth(Math.max(1.2f, u * 1.2f));
        c.drawCircle(discCx + u * 0.5f, cy + u * 0.9f, r, vectorShadowPaint);

        vectorPaint.setStyle(Paint.Style.STROKE);
        vectorPaint.setStrokeWidth(Math.max(1.2f, u * 1.25f));
        vectorPaint.setShader(verticalGradient(h, 0xffffffff, 0xff6ee7b7, 0xff10b981));
        c.drawCircle(discCx, cy, r, vectorPaint);
        c.drawCircle(discCx, cy, r * 0.34f, vectorPaint);
        vectorPaint.setShader(null);

        String token = rawLabel.trim().toUpperCase(Locale.ROOT);
        float size = u * 13.2f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                token,
                x + r * 2f + u * 3.5f,
                baseline,
                size,
                h,
                0xffffffff,
                0xffa7f3d0,
                0xff34d399,
                0x2810b981);
    }

    /** Pure floating ruby broadcast pulse + chrome LIVE emblem. */
    private void drawLive(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        float dotCx = x + u * 5.8f;
        vectorPaint.setStyle(Paint.Style.FILL);
        vectorPaint.setColor(0xffff4d63);
        c.drawCircle(dotCx, cy, u * 2.5f, vectorPaint);

        vectorPaint.setStyle(Paint.Style.STROKE);
        vectorPaint.setStrokeWidth(Math.max(1f, u * 1.0f));
        vectorPaint.setColor(0xb8ff7a8a);
        scratchRect.set(dotCx - u * 4.8f, cy - u * 4.8f, dotCx + u * 4.8f, cy + u * 4.8f);
        c.drawArc(scratchRect, -45f, 90f, false, vectorPaint);
        c.drawArc(scratchRect, 135f, 90f, false, vectorPaint);

        float size = u * 13.0f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                "LIVE",
                x + u * 13.5f,
                baseline,
                size,
                h,
                0xffffffff,
                0xfffecdd3,
                0xfff43f5e,
                0x30f43f5e);
    }

    /** Clean frameless playback engine mark (EXO 硬解 / MPV / IJK) like reference top-right. */
    private void drawEngine(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        float triCx = x + u * 4.2f;
        float triR = u * 3.8f;
        emblemPath.reset();
        emblemPath.moveTo(triCx - triR * 0.45f, cy - triR * 0.68f);
        emblemPath.lineTo(triCx + triR * 0.72f, cy);
        emblemPath.lineTo(triCx - triR * 0.45f, cy + triR * 0.68f);
        emblemPath.close();

        vectorShadowPaint.setStyle(Paint.Style.FILL);
        c.save();
        c.translate(u * 0.5f, u * 0.9f);
        c.drawPath(emblemPath, vectorShadowPaint);
        c.restore();

        vectorPaint.setStyle(Paint.Style.FILL);
        vectorPaint.setColor(0xffe8eef6);
        c.drawPath(emblemPath, vectorPaint);

        float size = u * 11.6f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                displayText,
                x + u * 10.5f,
                baseline,
                size,
                h,
                0xffffffff,
                0xffe8eef6,
                0xffcbd5e1,
                0);
    }

    private void drawGeneric(Canvas c, float x, float cy, int h) {
        float u = unitPx;
        float size = u * 11.5f;
        mainPaint.setTextSize(size);
        Paint.FontMetrics fm = mainPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) * 0.5f;
        drawSculptedText(
                c,
                displayText,
                x,
                baseline,
                size,
                h,
                0xf4ffffff,
                0xd8d6dde8,
                0xb09ca3af,
                0);
    }
}
