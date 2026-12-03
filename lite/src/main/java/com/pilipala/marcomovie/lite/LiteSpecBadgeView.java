// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.view.View;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * API 14+ frameless luminous cinema spec badge strip backported from Marco Movie TV.
 *
 * <p>Renders borderless metallic/glowing emblems (4K/2K/1080P, Dolby Vision, Dolby Atmos, 7.1/5.1
 * acoustic constellation, HDR10+, WEB-DL/REMUX optical disc, HEVC/H.264, subtitle language, and
 * active decoder/LIVE tags) directly over the playback HUD without boxy frames.
 */
public final class LiteSpecBadgeView extends View {
    public static final int KIND_RES_4K = 1;
    public static final int KIND_RES_HD = 2;
    public static final int KIND_DOLBY_VISION = 3;
    public static final int KIND_DOLBY_ATMOS = 4;
    public static final int KIND_CHANNELS = 5;
    public static final int KIND_HDR = 6;
    public static final int KIND_SOURCE = 7;
    public static final int KIND_CODEC = 8;
    public static final int KIND_SUB_LANG = 9;
    public static final int KIND_DECODER = 10;
    public static final int KIND_LIVE = 11;

    public static final class Badge {
        public final int kind;
        public final String primary;
        public final String secondary;

        public Badge(int kind, String primary, String secondary) {
            this.kind = kind;
            this.primary = primary == null ? "" : primary;
            this.secondary = secondary == null ? "" : secondary;
        }
    }

    private final List<Badge> badges = new ArrayList<Badge>();
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint subPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint glyphPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF scratchRect = new RectF();
    private final Path scratchPath = new Path();
    private float density = 1f;

    public LiteSpecBadgeView(Context context) {
        super(context);
        if (context != null && context.getResources() != null) {
            density = context.getResources().getDisplayMetrics().density;
        }
        textPaint.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
        subPaint.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
        glyphPaint.setStyle(Paint.Style.FILL);
        strokePaint.setStyle(Paint.Style.STROKE);
        strokePaint.setStrokeCap(Paint.Cap.ROUND);
        strokePaint.setStrokeJoin(Paint.Join.ROUND);
    }

    private float dp(float v) {
        return v * density;
    }

    public void setBadges(List<Badge> items) {
        badges.clear();
        if (items != null) badges.addAll(items);
        requestLayout();
        invalidate();
    }

    public void updateFromMedia(
            int videoWidth,
            int videoHeight,
            String titleOrFile,
            String lineName,
            String streamUrl,
            String decoderLabel,
            boolean isLive) {
        setBadges(
                detectBadges(
                        videoWidth,
                        videoHeight,
                        titleOrFile,
                        lineName,
                        streamUrl,
                        decoderLabel,
                        isLive));
    }

    public static List<Badge> detectBadges(
            int videoWidth,
            int videoHeight,
            String titleOrFile,
            String lineName,
            String streamUrl,
            String decoderLabel,
            boolean isLive) {
        List<Badge> out = new ArrayList<Badge>();
        String combined =
                ((titleOrFile == null ? "" : titleOrFile)
                                + " "
                                + (lineName == null ? "" : lineName)
                                + " "
                                + (streamUrl == null ? "" : streamUrl))
                        .toUpperCase(Locale.ROOT);

        if (isLive) {
            out.add(new Badge(KIND_LIVE, "LIVE", ""));
        }

        // 1. Resolution
        String res = "";
        boolean is4k = false;
        if (videoWidth >= 3600 || videoHeight >= 2000) {
            res = "4K";
            is4k = true;
        } else if (videoWidth >= 2400 || videoHeight >= 1350) {
            res = "2K";
            is4k = true;
        } else if (videoWidth >= 1800 || videoHeight >= 1000) {
            res = "1080P";
        } else if (videoWidth >= 1200 || videoHeight >= 700) {
            res = "720P";
        } else if (combined.contains("4K")
                || combined.contains("2160P")
                || combined.contains("UHD")) {
            res = "4K";
            is4k = true;
        } else if (combined.contains("1080P") || combined.contains("蓝光")) {
            res = "1080P";
        } else if (combined.contains("720P")) {
            res = "720P";
        }
        if (res.length() > 0) {
            out.add(new Badge(is4k ? KIND_RES_4K : KIND_RES_HD, res, ""));
        }

        // 2. Dolby Vision & HDR
        if (combined.contains("DOLBY VISION")
                || combined.contains("DOVI")
                || combined.contains(".DV.")
                || combined.contains("杜比视界")) {
            out.add(new Badge(KIND_DOLBY_VISION, "DOLBY", "VISION"));
        } else if (combined.contains("HDR10+")) {
            out.add(new Badge(KIND_HDR, "HDR10+", ""));
        } else if (combined.contains("HDR10") || combined.contains("HDR")) {
            out.add(new Badge(KIND_HDR, "HDR", ""));
        }

        // 3. Dolby Atmos & surround channels
        if (combined.contains("ATMOS") || combined.contains("全景声")) {
            out.add(new Badge(KIND_DOLBY_ATMOS, "DOLBY", "ATMOS"));
        }
        if (combined.contains("7.1") || combined.contains("8CH")) {
            out.add(new Badge(KIND_CHANNELS, "7.1", ""));
        } else if (combined.contains("5.1")
                || combined.contains("DDP")
                || combined.contains("EAC3")
                || combined.contains("DTS")
                || combined.contains("AC3")) {
            out.add(new Badge(KIND_CHANNELS, "5.1", ""));
        }

        // 4. Video codec
        if (combined.contains("HEVC")
                || combined.contains("H265")
                || combined.contains("H.265")
                || combined.contains("X265")) {
            out.add(new Badge(KIND_CODEC, "HEVC", ""));
        } else if (combined.contains("AV1")) {
            out.add(new Badge(KIND_CODEC, "AV1", ""));
        } else if (combined.contains("H264")
                || combined.contains("H.264")
                || combined.contains("X264")
                || combined.contains("AVC")) {
            out.add(new Badge(KIND_CODEC, "H.264", ""));
        }

        // 5. Source release type
        if (combined.contains("REMUX")) {
            out.add(new Badge(KIND_SOURCE, "REMUX", ""));
        } else if (combined.contains("BLURAY") || combined.contains("BLU-RAY")) {
            out.add(new Badge(KIND_SOURCE, "BluRay", ""));
        } else if (combined.contains("WEB-DL") || combined.contains("WEBDL")) {
            out.add(new Badge(KIND_SOURCE, "WEB-DL", ""));
        } else if (combined.contains("ISO")) {
            out.add(new Badge(KIND_SOURCE, "ISO", ""));
        }

        // 6. Subtitle language indicator
        if (combined.contains("CHS") && combined.contains("CHT")) {
            out.add(new Badge(KIND_SUB_LANG, "CHS+CHT", ""));
        } else if (combined.contains("中英") || combined.contains("双语")) {
            out.add(new Badge(KIND_SUB_LANG, "中英双字", ""));
        }

        // 7. Decoder pill
        if (decoderLabel != null && decoderLabel.trim().length() > 0) {
            out.add(new Badge(KIND_DECODER, decoderLabel.trim(), ""));
        }
        return out;
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        int h = (int) Math.ceil(dp(26f));
        float totalW = dp(2f);
        float gap = dp(11f);
        for (int i = 0; i < badges.size(); i++) {
            if (i > 0) totalW += gap;
            totalW += measureBadgeWidth(badges.get(i));
        }
        int desiredW = (int) Math.ceil(totalW + dp(4f));
        int wMode = MeasureSpec.getMode(widthMeasureSpec);
        int wSize = MeasureSpec.getSize(widthMeasureSpec);
        int finalW = desiredW;
        if (wMode == MeasureSpec.EXACTLY) finalW = wSize;
        else if (wMode == MeasureSpec.AT_MOST) finalW = Math.min(desiredW, wSize);
        setMeasuredDimension(Math.max(finalW, 1), h);
    }

    private float measureBadgeWidth(Badge b) {
        if (b.kind == KIND_RES_4K) {
            textPaint.setTextSize(dp(16f));
            return textPaint.measureText(b.primary) + dp(2f);
        }
        if (b.kind == KIND_DOLBY_VISION || b.kind == KIND_DOLBY_ATMOS) {
            subPaint.setTextSize(dp(8.5f));
            textPaint.setTextSize(dp(10.5f));
            float tw = Math.max(subPaint.measureText(b.primary), textPaint.measureText(b.secondary));
            return dp(17f) + dp(4f) + tw;
        }
        if (b.kind == KIND_CHANNELS) {
            textPaint.setTextSize(dp(13f));
            return textPaint.measureText(b.primary) + dp(14f);
        }
        if (b.kind == KIND_SOURCE) {
            textPaint.setTextSize(dp(11.5f));
            return dp(13f) + textPaint.measureText(b.primary);
        }
        if (b.kind == KIND_LIVE) {
            textPaint.setTextSize(dp(11.5f));
            return dp(12f) + textPaint.measureText(b.primary);
        }
        if (b.kind == KIND_SUB_LANG) {
            textPaint.setTextSize(dp(10.5f));
            return textPaint.measureText(b.primary) + dp(10f);
        }
        textPaint.setTextSize(dp(11.5f));
        return textPaint.measureText(b.primary) + dp(4f);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        if (badges.isEmpty()) return;
        float x = dp(2f);
        float midY = getHeight() * 0.5f;
        float gap = dp(11f);
        float maxX = getWidth() - dp(2f);

        for (int i = 0; i < badges.size(); i++) {
            Badge b = badges.get(i);
            float bw = measureBadgeWidth(b);
            if (x + bw > maxX && i > 0) break;
            drawBadge(canvas, b, x, midY, bw);
            x += bw + gap;
        }
    }

    private void drawBadge(Canvas c, Badge b, float x, float midY, float bw) {
        textPaint.setShader(null);
        textPaint.clearShadowLayer();
        subPaint.setShader(null);
        subPaint.clearShadowLayer();

        if (b.kind == KIND_RES_4K) {
            textPaint.setTextSize(dp(16f));
            textPaint.setShader(
                    new LinearGradient(
                            x,
                            midY - dp(8f),
                            x,
                            midY + dp(8f),
                            0xFFFFD88A,
                            0xFFE8863A,
                            Shader.TileMode.CLAMP));
            textPaint.setShadowLayer(dp(4f), 0f, dp(1f), 0x88FF9E3D);
            c.drawText(b.primary, x, midY + dp(5.5f), textPaint);
            return;
        }

        if (b.kind == KIND_RES_HD || b.kind == KIND_HDR) {
            textPaint.setTextSize(dp(12.5f));
            int top = b.kind == KIND_HDR ? 0xFFFFE599 : 0xFFE8F4FF;
            int bot = b.kind == KIND_HDR ? 0xFFF59E0B : 0xFF93C5FD;
            textPaint.setShader(
                    new LinearGradient(
                            x, midY - dp(7f), x, midY + dp(7f), top, bot, Shader.TileMode.CLAMP));
            textPaint.setShadowLayer(dp(3f), 0f, dp(1f), 0x66000000);
            c.drawText(b.primary, x, midY + dp(4.5f), textPaint);
            return;
        }

        if (b.kind == KIND_DOLBY_VISION || b.kind == KIND_DOLBY_ATMOS) {
            boolean atmos = b.kind == KIND_DOLBY_ATMOS;
            int accent = atmos ? 0xFF5EEAD4 : 0xFFA5B4FC;
            int glow = atmos ? 0x7714B8A6 : 0x77818CF8;
            // Draw iconic vector double-D emblem
            float dW = dp(15f);
            float dH = dp(12f);
            float top = midY - dH * 0.5f;
            glyphPaint.setColor(accent);
            glyphPaint.setShadowLayer(dp(3f), 0f, 0f, glow);
            scratchRect.set(x, top, x + dW * 0.46f, top + dH);
            c.drawRoundRect(scratchRect, dp(2f), dp(2f), glyphPaint);
            scratchRect.set(x + dW * 0.54f, top, x + dW, top + dH);
            c.drawRoundRect(scratchRect, dp(2f), dp(2f), glyphPaint);
            // Cut inner half-discs to form twin opposing D's
            glyphPaint.clearShadowLayer();
            glyphPaint.setColor(0xEE0A0E17);
            scratchRect.set(x + dp(1.8f), top + dp(2.2f), x + dW * 0.44f, top + dH - dp(2.2f));
            c.drawArc(scratchRect, -90f, 180f, true, glyphPaint);
            scratchRect.set(x + dW * 0.56f, top + dp(2.2f), x + dW - dp(1.8f), top + dH - dp(2.2f));
            c.drawArc(scratchRect, 90f, 180f, true, glyphPaint);

            float tx = x + dW + dp(4f);
            subPaint.setTextSize(dp(8.0f));
            subPaint.setColor(atmos ? 0xFFCCFBF1 : 0xFFE0E7FF);
            subPaint.setShadowLayer(dp(2f), 0f, dp(1f), 0x88000000);
            c.drawText(b.primary, tx, midY - dp(1.2f), subPaint);

            textPaint.setTextSize(dp(10.0f));
            textPaint.setColor(accent);
            textPaint.setShadowLayer(dp(3f), 0f, dp(1f), glow);
            c.drawText(b.secondary, tx, midY + dp(7.5f), textPaint);
            return;
        }

        if (b.kind == KIND_CHANNELS) {
            // Acoustic surround dot constellation flanking 7.1 / 5.1
            float cx = x + bw * 0.5f;
            float rx = bw * 0.48f;
            float ry = dp(9.5f);
            glyphPaint.setColor(0xFFD4AF37);
            glyphPaint.setShadowLayer(dp(2.5f), 0f, 0f, 0x77F59E0B);
            int dots = b.primary.startsWith("7") ? 8 : 6;
            for (int d = 0; d < dots; d++) {
                double ang = (Math.PI * 2.0 * d) / dots;
                float px = cx + (float) Math.cos(ang) * rx;
                float py = midY + (float) Math.sin(ang) * ry;
                c.drawCircle(px, py, dp(1.2f), glyphPaint);
            }
            glyphPaint.clearShadowLayer();
            textPaint.setTextSize(dp(12.5f));
            textPaint.setColor(0xFFFDE68A);
            textPaint.setShadowLayer(dp(3f), 0f, dp(1f), 0x88000000);
            float tw = textPaint.measureText(b.primary);
            c.drawText(b.primary, cx - tw * 0.5f, midY + dp(4.5f), textPaint);
            return;
        }

        if (b.kind == KIND_SOURCE) {
            // Optical disc glyph ◎ + source text
            float r = dp(4.8f);
            float cx = x + r + dp(0.5f);
            strokePaint.setColor(0xFFBAE6FD);
            strokePaint.setStrokeWidth(dp(1.4f));
            c.drawCircle(cx, midY, r, strokePaint);
            glyphPaint.setColor(0xFF38BDF8);
            c.drawCircle(cx, midY, dp(1.5f), glyphPaint);
            textPaint.setTextSize(dp(11.0f));
            textPaint.setColor(0xFFE2E8F0);
            textPaint.setShadowLayer(dp(2.5f), 0f, dp(1f), 0x88000000);
            c.drawText(b.primary, x + dp(12.5f), midY + dp(4.0f), textPaint);
            return;
        }

        if (b.kind == KIND_LIVE) {
            glyphPaint.setColor(0xFFFB7185);
            glyphPaint.setShadowLayer(dp(4f), 0f, 0f, 0xAAF43F5E);
            c.drawCircle(x + dp(4f), midY, dp(3.2f), glyphPaint);
            glyphPaint.clearShadowLayer();
            textPaint.setTextSize(dp(11.5f));
            textPaint.setColor(0xFFFDA4AF);
            textPaint.setShadowLayer(dp(2.5f), 0f, dp(1f), 0x88000000);
            c.drawText(b.primary, x + dp(11f), midY + dp(4.2f), textPaint);
            return;
        }

        if (b.kind == KIND_SUB_LANG) {
            textPaint.setTextSize(dp(10.0f));
            textPaint.setColor(0xFFF1F5F9);
            textPaint.setShadowLayer(dp(2.5f), 0f, dp(1f), 0x88000000);
            strokePaint.setColor(0x99CBD5E1);
            strokePaint.setStrokeWidth(dp(1.1f));
            // Subtle top/bottom cinema brackets (frameless horizontal ticks)
            c.drawLine(x, midY - dp(7.5f), x + bw, midY - dp(7.5f), strokePaint);
            c.drawLine(x, midY + dp(7.5f), x + bw, midY + dp(7.5f), strokePaint);
            float tw = textPaint.measureText(b.primary);
            c.drawText(b.primary, x + (bw - tw) * 0.5f, midY + dp(3.6f), textPaint);
            return;
        }

        if (b.kind == KIND_DECODER) {
            textPaint.setTextSize(dp(10.8f));
            textPaint.setColor(0xFF7DD3FC);
            textPaint.setShadowLayer(dp(2.5f), 0f, dp(1f), 0x88000000);
            c.drawText("▸ " + b.primary, x, midY + dp(3.8f), textPaint);
            return;
        }

        // Codec or fallback technical mark
        textPaint.setTextSize(dp(11.0f));
        textPaint.setColor(0xFFCBD5E1);
        textPaint.setShadowLayer(dp(2.5f), 0f, dp(1f), 0x88000000);
        c.drawText(b.primary, x, midY + dp(4.0f), textPaint);
    }
}
