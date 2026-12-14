package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.os.SystemClock;
import android.view.View;

/**
 * Pure-Canvas layered hero backdrop View (Layer 0) supporting portrait full-bleed, widescreen 16:9
 * landscape, wide-screen portrait ambient extension, and foldable tabletop top-media presentation.
 *
 * <p>Strictly API 23+ GPU-safe: uses zero RenderScript, zero {@code RenderEffect}, and zero
 * offscreen {@code Canvas.saveLayer} FBOs. All gradient shaders are cached and rebuilt only on size
 * or artwork changes so 120Hz scrolling incurs zero per-frame allocations.
 */
final class MobileImmersiveBackdropView extends View {
    static final int MODE_FULL_BLEED_PORTRAIT = 0;
    static final int MODE_WIDE_LANDSCAPE_16_9 = 1;
    static final int MODE_WIDE_PORTRAIT_AMBIENT_EXTENSION = 2;
    static final int MODE_TABLETOP_TOP_MEDIA = 3;

    static final int SCRIM_BOTTOM_CENTER = 0;
    static final int SCRIM_LEFT_NARRATIVE = 1;
    static final int SCRIM_NONE = 2;

    private static final long CROSSFADE_MS = MotionTokens.DURATION_STANDARD_MS;

    private long bindGeneration = 0L;
    private int displayMode = MODE_FULL_BLEED_PORTRAIT;
    private int scrimMode = SCRIM_BOTTOM_CENTER;
    private boolean darkTheme = true;
    private int canvasColor = 0xFF0A0B0E;
    private boolean reducedMotion = false;

    private Bitmap currentBitmap;
    private boolean currentIsLandscape;
    private Bitmap prevBitmap;
    private boolean prevIsLandscape;
    private long fadeStartMs = 0L;
    private float fadeProgress = 1f;

    private int dominantColor = 0xFF182232;
    private int secondaryColor = 0xFF101622;
    private int bottomEdgeColor = 0xFF0E121B;
    private float highKeyFactor = 0.25f;

    private boolean portraitAmbientExtensionActive = false;
    private int recommendedTextRightClearancePx = 0;

    private final Paint bitmapPaint =
            new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG | Paint.DITHER_FLAG);
    private final Paint prevBitmapPaint =
            new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG | Paint.DITHER_FLAG);
    private final Paint ambientFillPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
    private final Paint auraPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
    private final Paint posterFeatherLeftPaint =
            new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
    private final Paint posterFeatherRightPaint =
            new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
    private final Paint scrimPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
    private final Paint bottomDissolvePaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);
    private final Paint topVignettePaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.DITHER_FLAG);

    private final RectF drawRect = new RectF();
    private final RectF prevDrawRect = new RectF();
    private final RectF posterRect = new RectF();
    private final RectF leftFeatherRect = new RectF();
    private final RectF rightFeatherRect = new RectF();

    private boolean shadersDirty = true;
    private int cachedW = 0;
    private int cachedH = 0;

    MobileImmersiveBackdropView(Context context) {
        super(context);
        setFocusable(false);
        setClickable(false);
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    long nextBindGeneration() {
        return ++bindGeneration;
    }

    void configureAppearance(
            int displayMode,
            int scrimMode,
            boolean darkTheme,
            int canvasColor,
            boolean reducedMotion) {
        int clampedDisplay =
                (displayMode >= MODE_FULL_BLEED_PORTRAIT && displayMode <= MODE_TABLETOP_TOP_MEDIA)
                        ? displayMode
                        : MODE_FULL_BLEED_PORTRAIT;
        int clampedScrim =
                (scrimMode >= SCRIM_BOTTOM_CENTER && scrimMode <= SCRIM_NONE)
                        ? scrimMode
                        : SCRIM_BOTTOM_CENTER;
        boolean changed =
                this.displayMode != clampedDisplay
                        || this.scrimMode != clampedScrim
                        || this.darkTheme != darkTheme
                        || this.canvasColor != canvasColor
                        || this.reducedMotion != reducedMotion;
        this.displayMode = clampedDisplay;
        this.scrimMode = clampedScrim;
        this.darkTheme = darkTheme;
        this.canvasColor = canvasColor;
        this.reducedMotion = reducedMotion;
        if (reducedMotion && fadeProgress < 1f) {
            fadeProgress = 1f;
            prevBitmap = null;
        }
        recomputeLayoutMetrics();
        if (changed) {
            shadersDirty = true;
            invalidate();
        }
    }

    void setArtwork(
            long generation,
            Bitmap bmp,
            boolean isLandscape,
            int dominantColor,
            int secondaryColor,
            int bottomEdgeColor,
            float highKeyFactor) {
        if (generation != bindGeneration) {
            return;
        }
        Bitmap nextBmp = (bmp != null && !bmp.isRecycled()) ? bmp : null;
        boolean sameBitmap = nextBmp == currentBitmap;
        if (!sameBitmap) {
            if (!reducedMotion
                    && UiCompat.isAttached(this)
                    && currentBitmap != null
                    && !currentBitmap.isRecycled()
                    && nextBmp != null) {
                prevBitmap = currentBitmap;
                prevIsLandscape = currentIsLandscape;
                fadeStartMs = SystemClock.uptimeMillis();
                fadeProgress = 0f;
            } else {
                prevBitmap = null;
                fadeProgress = 1f;
            }
            currentBitmap = nextBmp;
            currentIsLandscape = isLandscape;
        }
        this.dominantColor = dominantColor;
        this.secondaryColor = secondaryColor;
        this.bottomEdgeColor = bottomEdgeColor;
        this.highKeyFactor = Math.max(0f, Math.min(1f, highKeyFactor));

        recomputeLayoutMetrics();
        shadersDirty = true;
        invalidate();
    }

    boolean isPortraitAmbientExtensionActive() {
        return portraitAmbientExtensionActive;
    }

    int getRecommendedTextRightClearancePx() {
        return recommendedTextRightClearancePx;
    }

    /**
     * Pure-JVM helper determining whether wide portrait ambient extension should activate for a
     * given mode and artwork orientation.
     */
    static boolean shouldActivatePortraitAmbientExtension(
            int displayMode, boolean hasBitmap, boolean bmpIsLandscape) {
        if (displayMode == MODE_WIDE_PORTRAIT_AMBIENT_EXTENSION) {
            return true;
        }
        if (displayMode == MODE_WIDE_LANDSCAPE_16_9 && hasBitmap && !bmpIsLandscape) {
            return true;
        }
        return displayMode == MODE_TABLETOP_TOP_MEDIA && hasBitmap && !bmpIsLandscape;
    }

    /**
     * Pure-JVM helper computing the horizontal right clearance needed so left-aligned narrative
     * text does not cover the trailing complete portrait poster in wide ambient-extension mode.
     */
    static int computeRecommendedRightClearancePx(
            int viewWidthPx,
            int viewHeightPx,
            int bmpW,
            int bmpH,
            int displayMode,
            boolean bmpIsLandscape) {
        if (viewWidthPx <= 0 || viewHeightPx <= 0) return 0;
        if (displayMode == MODE_TABLETOP_TOP_MEDIA || displayMode == MODE_FULL_BLEED_PORTRAIT) {
            return 0;
        }
        boolean hasBitmap = bmpW > 0 && bmpH > 0;
        if (!shouldActivatePortraitAmbientExtension(displayMode, hasBitmap, bmpIsLandscape)) {
            return 0;
        }
        float ar = hasBitmap ? Math.max(0.50f, Math.min(0.95f, bmpW / (float) bmpH)) : 0.67f;
        float targetH = viewHeightPx * 0.96f;
        float targetW = Math.min(viewWidthPx * 0.46f, targetH * ar);
        float rightMargin = viewWidthPx * 0.035f;
        float safeBuffer = viewWidthPx * 0.03f;
        int clearance = Math.round(targetW + rightMargin + safeBuffer);
        return Math.min(Math.round(viewWidthPx * 0.54f), Math.max(0, clearance));
    }

    private void recomputeLayoutMetrics() {
        boolean hasBmp = currentBitmap != null && !currentBitmap.isRecycled();
        int bw = hasBmp ? currentBitmap.getWidth() : 0;
        int bh = hasBmp ? currentBitmap.getHeight() : 0;
        int w = getWidth() > 0 ? getWidth() : getMeasuredWidth();
        int h = getHeight() > 0 ? getHeight() : getMeasuredHeight();
        portraitAmbientExtensionActive =
                shouldActivatePortraitAmbientExtension(displayMode, hasBmp, currentIsLandscape);
        recommendedTextRightClearancePx =
                computeRecommendedRightClearancePx(w, h, bw, bh, displayMode, currentIsLandscape);
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        recomputeLayoutMetrics();
        shadersDirty = true;
    }

    @Override
    protected void onDetachedFromWindow() {
        prevBitmap = null;
        fadeProgress = 1f;
        super.onDetachedFromWindow();
    }

    private void ensureShaders(int w, int h) {
        if (!shadersDirty && cachedW == w && cachedH == h) return;
        cachedW = w;
        cachedH = h;
        shadersDirty = false;

        int domBase = dominantColor | 0xFF000000;
        int secBase = secondaryColor | 0xFF000000;
        int canvasOpaque = canvasColor | 0xFF000000;

        // Ambient multi-stop extension gradient.
        int ambLeft = MobileTheme.blend(canvasOpaque, domBase, darkTheme ? 0.52f : 0.34f);
        int ambMid = MobileTheme.blend(domBase, secBase, 0.35f);
        int ambRight = MobileTheme.blend(secBase, canvasOpaque, darkTheme ? 0.30f : 0.22f);
        ambientFillPaint.setShader(
                new LinearGradient(
                        0f,
                        0f,
                        w,
                        h * 0.35f,
                        new int[] {ambLeft, ambMid, ambRight},
                        new float[] {0f, 0.56f, 1f},
                        Shader.TileMode.CLAMP));

        // Soft radial theatrical aura behind trailing/centered poster subject.
        float auraCx = displayMode == MODE_TABLETOP_TOP_MEDIA ? (w * 0.50f) : (w * 0.72f);
        float auraCy = h * 0.44f;
        float auraRadius = Math.max(1f, Math.max(w, h) * 0.58f);
        auraPaint.setShader(
                new RadialGradient(
                        auraCx,
                        auraCy,
                        auraRadius,
                        new int[] {
                            MobileTheme.withAlpha(domBase, 0x88),
                            MobileTheme.withAlpha(secBase, 0x38),
                            MobileTheme.withAlpha(canvasOpaque, 0x00)
                        },
                        new float[] {0f, 0.55f, 1f},
                        Shader.TileMode.CLAMP));

        // Compute complete unclipped portrait poster rect + edge-feather shaders when in
        // portrait ambient extension mode (zero saveLayer FBO needed!).
        if (portraitAmbientExtensionActive) {
            computePortraitPlacementRect(
                    w, h, currentBitmap, displayMode == MODE_TABLETOP_TOP_MEDIA, posterRect);
            float pW = Math.max(1f, posterRect.width());
            float leftBand = Math.max(12f, pW * 0.30f);
            float rightBand = Math.max(10f, pW * 0.18f);
            leftFeatherRect.set(
                    posterRect.left - 2f,
                    posterRect.top - 1f,
                    posterRect.left + leftBand,
                    posterRect.bottom + 1f);
            rightFeatherRect.set(
                    posterRect.right - rightBand,
                    posterRect.top - 1f,
                    posterRect.right + 2f,
                    posterRect.bottom + 1f);

            int edgeLeftColor = displayMode == MODE_TABLETOP_TOP_MEDIA ? ambMid : ambLeft;
            posterFeatherLeftPaint.setShader(
                    new LinearGradient(
                            leftFeatherRect.left,
                            0f,
                            leftFeatherRect.right,
                            0f,
                            new int[] {
                                MobileTheme.withAlpha(edgeLeftColor, 0xFF),
                                MobileTheme.withAlpha(edgeLeftColor, 0xA8),
                                MobileTheme.withAlpha(edgeLeftColor, 0x36),
                                MobileTheme.withAlpha(edgeLeftColor, 0x00)
                            },
                            new float[] {0f, 0.30f, 0.68f, 1f},
                            Shader.TileMode.CLAMP));
            posterFeatherRightPaint.setShader(
                    new LinearGradient(
                            rightFeatherRect.left,
                            0f,
                            rightFeatherRect.right,
                            0f,
                            new int[] {
                                MobileTheme.withAlpha(ambRight, 0x00),
                                MobileTheme.withAlpha(ambRight, 0x48),
                                MobileTheme.withAlpha(ambRight, 0xEA)
                            },
                            new float[] {0f, 0.55f, 1f},
                            Shader.TileMode.CLAMP));
        }

        // Smoothstep bottom dissolve into page canvasColor (zero banding / zero hard seam).
        int bottomStartY =
                Math.round(h * (displayMode == MODE_FULL_BLEED_PORTRAIT ? 0.46f : 0.52f));
        int botTone =
                MobileTheme.blend(
                        canvasOpaque, bottomEdgeColor | 0xFF000000, darkTheme ? 0.25f : 0.08f);
        bottomDissolvePaint.setShader(
                new LinearGradient(
                        0f,
                        bottomStartY,
                        0f,
                        h,
                        new int[] {
                            MobileTheme.withAlpha(botTone, 0x00),
                            MobileTheme.withAlpha(botTone, 0x22),
                            MobileTheme.withAlpha(botTone, 0x62),
                            MobileTheme.withAlpha(canvasOpaque, 0xB4),
                            MobileTheme.withAlpha(canvasOpaque, 0xEA),
                            MobileTheme.withAlpha(canvasOpaque, 0xFF)
                        },
                        new float[] {0f, 0.22f, 0.46f, 0.72f, 0.90f, 1f},
                        Shader.TileMode.CLAMP));

        // Top status-bar / safe-area vignette.
        int topAlpha = Math.round((0.36f + 0.16f * highKeyFactor) * 255f);
        topVignettePaint.setShader(
                new LinearGradient(
                        0f,
                        0f,
                        0f,
                        h * 0.24f,
                        new int[] {
                            MobileTheme.withAlpha(0xFF07090E, topAlpha),
                            MobileTheme.withAlpha(0xFF07090E, topAlpha / 3),
                            0x0007090E
                        },
                        new float[] {0f, 0.52f, 1f},
                        Shader.TileMode.CLAMP));

        // Directional readability scrim scaled dynamically by highKeyFactor.
        if (scrimMode == SCRIM_LEFT_NARRATIVE) {
            float strength = Math.max(0.68f, Math.min(0.92f, 0.72f + 0.18f * highKeyFactor));
            int a0 = Math.round(strength * 255f);
            int a1 = Math.round(strength * 0.78f * 255f);
            int a2 = Math.round(strength * 0.34f * 255f);
            int scrimBase = darkTheme ? 0xFF080A10 : 0xFF0C1018;
            scrimPaint.setShader(
                    new LinearGradient(
                            0f,
                            0f,
                            w * 0.72f,
                            0f,
                            new int[] {
                                MobileTheme.withAlpha(scrimBase, a0),
                                MobileTheme.withAlpha(scrimBase, a1),
                                MobileTheme.withAlpha(scrimBase, a2),
                                MobileTheme.withAlpha(scrimBase, 0x00)
                            },
                            new float[] {0f, 0.36f, 0.68f, 1f},
                            Shader.TileMode.CLAMP));
        } else if (scrimMode == SCRIM_BOTTOM_CENTER) {
            float strength = Math.max(0.56f, Math.min(0.86f, 0.60f + 0.22f * highKeyFactor));
            int a0 = Math.round(strength * 0.24f * 255f);
            int a1 = Math.round(strength * 0.68f * 255f);
            int a2 = Math.round(strength * 255f);
            int scrimBase = 0xFF07090E;
            scrimPaint.setShader(
                    new LinearGradient(
                            0f,
                            h * 0.34f,
                            0f,
                            h,
                            new int[] {
                                0x0007090E,
                                MobileTheme.withAlpha(scrimBase, a0),
                                MobileTheme.withAlpha(scrimBase, a1),
                                MobileTheme.withAlpha(scrimBase, a2)
                            },
                            new float[] {0f, 0.28f, 0.66f, 1f},
                            Shader.TileMode.CLAMP));
        } else {
            scrimPaint.setShader(null);
        }
    }

    private static void computePortraitPlacementRect(
            int w, int h, Bitmap bmp, boolean centerHorizontally, RectF out) {
        float ar = 0.67f;
        if (bmp != null && !bmp.isRecycled() && bmp.getWidth() > 0 && bmp.getHeight() > 0) {
            ar = Math.max(0.45f, Math.min(1.05f, bmp.getWidth() / (float) bmp.getHeight()));
        }
        float maxW = centerHorizontally ? (w * 0.62f) : (w * 0.46f);
        float pH = h * 0.96f;
        float pW = pH * ar;
        if (pW > maxW) {
            pW = maxW;
            pH = pW / ar;
        }
        float top = Math.max(0f, (h - pH) * 0.5f);
        float left;
        if (centerHorizontally) {
            left = (w - pW) * 0.5f;
        } else {
            float rightMargin = w * 0.035f;
            left = Math.max(0f, w - rightMargin - pW);
        }
        out.set(left, top, left + pW, top + pH);
    }

    private static void computeCenterCropRect(
            int viewW, int viewH, Bitmap bmp, float verticalBias, RectF out) {
        float bw = bmp.getWidth();
        float bh = bmp.getHeight();
        float scale = Math.max(viewW / bw, viewH / bh);
        float drawW = bw * scale;
        float drawH = bh * scale;
        float dx = (viewW - drawW) * 0.5f;
        float dy = (viewH - drawH) * verticalBias;
        out.set(dx, dy, dx + drawW, dy + drawH);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 0 || h <= 0) return;

        ensureShaders(w, h);

        // Advance crossfade timeline cleanly.
        boolean animating = false;
        if (fadeProgress < 1f) {
            if (reducedMotion) {
                fadeProgress = 1f;
                prevBitmap = null;
            } else {
                long elapsed = Math.max(0L, SystemClock.uptimeMillis() - fadeStartMs);
                float rawT = Math.min(1f, elapsed / (float) CROSSFADE_MS);
                float inv = 1f - rawT;
                fadeProgress = 1f - inv * inv * inv; // Smooth cubic ease-out
                if (rawT < 1f) {
                    animating = true;
                } else {
                    fadeProgress = 1f;
                    prevBitmap = null;
                }
            }
        }

        // Base canvas & ambient fill.
        canvas.drawRect(0f, 0f, w, h, ambientFillPaint);

        if (portraitAmbientExtensionActive) {
            canvas.drawRect(0f, 0f, w, h, auraPaint);
            drawBitmapLayer(canvas, w, h, true);
            if (currentBitmap != null && !currentBitmap.isRecycled()) {
                canvas.drawRect(leftFeatherRect, posterFeatherLeftPaint);
                canvas.drawRect(rightFeatherRect, posterFeatherRightPaint);
            }
        } else {
            drawBitmapLayer(canvas, w, h, false);
        }

        // Scrim & bottom/top seamless dissolves.
        if (scrimMode != SCRIM_NONE && scrimPaint.getShader() != null) {
            canvas.drawRect(0f, 0f, w, h, scrimPaint);
        }
        canvas.drawRect(0f, 0f, w, h, bottomDissolvePaint);
        canvas.drawRect(0f, 0f, w, h * 0.24f, topVignettePaint);

        if (animating) {
            UiCompat.postOnAnimation(this, this::invalidate);
        }
    }

    private void drawBitmapLayer(Canvas canvas, int w, int h, boolean ambientExtMode) {
        float verticalBias = (displayMode == MODE_FULL_BLEED_PORTRAIT) ? 0.22f : 0.18f;

        if (prevBitmap != null && !prevBitmap.isRecycled() && fadeProgress < 1f) {
            prevBitmapPaint.setAlpha(255);
            if (ambientExtMode && !prevIsLandscape) {
                computePortraitPlacementRect(
                        w, h, prevBitmap, displayMode == MODE_TABLETOP_TOP_MEDIA, prevDrawRect);
            } else {
                computeCenterCropRect(w, h, prevBitmap, verticalBias, prevDrawRect);
            }
            canvas.drawBitmap(prevBitmap, null, prevDrawRect, prevBitmapPaint);
        }

        if (currentBitmap != null && !currentBitmap.isRecycled()) {
            bitmapPaint.setAlpha(Math.max(0, Math.min(255, Math.round(fadeProgress * 255f))));
            if (ambientExtMode) {
                canvas.drawBitmap(currentBitmap, null, posterRect, bitmapPaint);
            } else {
                computeCenterCropRect(w, h, currentBitmap, verticalBias, drawRect);
                canvas.drawBitmap(currentBitmap, null, drawRect, bitmapPaint);
            }
        }
    }
}
