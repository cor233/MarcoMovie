package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffColorFilter;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.text.TextPaint;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Layered artistic title & transparent ClearLogo view (Layer 1) for Android Mobile / Tablet hero
 * and detail headers.
 *
 * <p>Guarantees:
 * <ul>
 *   <li>Frame 0 zero-flash rendering: synchronous RAM cache hits render the ClearLogo in 0ms; cold
 *       misses render genre-aware local artistic calligraphy immediately while resolving
 *       asynchronously.
 *   <li>Strict generation-token + work-key stale callback protection so fast scrolling or detail
 *       navigation never flashes a previous work's logo.
 *   <li>Screen-reader accessibility always preserves the full textual title via {@code
 *       contentDescription} and {@code IMPORTANT_FOR_ACCESSIBILITY_YES}.
 *   <li>CJK-aware 2-line wrapping + stepwise auto-shrink handles long titles and up to 200%
 *       {@code fontScale} without overflowing or clipping {@code maxHeightPx}.
 * </ul>
 */
final class MobileArtisticTitleView extends FrameLayout {
    private static final long LOGO_CROSSFADE_MS = 200L;

    private static volatile Typeface cachedSerifTypeface;
    private static volatile boolean serifResolved = false;
    private static volatile Typeface cachedGeoSansTypeface;
    private static volatile boolean geoSansResolved = false;

    private final CalligraphyFallbackView calligraphyView;
    private final ClearLogoCanvasView logoView;

    private int maxWidthPx;
    private int maxHeightPx;
    private boolean centered = true;
    private boolean alignEnd = false;
    private boolean linearWatermarkSizing = false;
    private float watermarkScaleRatio = 1.0f;
    private boolean darkBackdrop = true;
    private boolean darkTheme = true;
    private float fontScale = 1.0f;
    private boolean reducedMotion = false;

    private long bindGeneration = 0L;
    private String boundWorkKey = "";
    private String displayTitle = "";
    private String genreHint = "";
    private boolean showingClearLogo = false;

    MobileArtisticTitleView(Context context) {
        super(context);
        setClipChildren(false);
        setClipToPadding(false);
        setFocusable(false);
        setClickable(false);
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);

        float density = safeDensity(context);
        this.maxWidthPx = Math.round(300f * density);
        this.maxHeightPx = Math.round(88f * density);

        calligraphyView = new CalligraphyFallbackView(context);
        calligraphyView.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        addView(
                calligraphyView,
                new LayoutParams(-2, -2, Gravity.CENTER_HORIZONTAL | Gravity.BOTTOM));

        logoView = new ClearLogoCanvasView(context);
        logoView.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        logoView.setVisibility(View.GONE);
        addView(logoView, new LayoutParams(-2, -2, Gravity.CENTER_HORIZONTAL | Gravity.BOTTOM));
    }

    private static float safeDensity(Context ctx) {
        try {
            if (ctx != null
                    && ctx.getResources() != null
                    && ctx.getResources().getDisplayMetrics() != null) {
                return Math.max(1f, ctx.getResources().getDisplayMetrics().density);
            }
        } catch (Throwable ignored) {
        }
        return 2.0f;
    }

    /**
     * Pure-JVM guard checking whether an asynchronous ClearLogo callback still matches the active
     * bind generation and work key.
     */
    static boolean shouldAcceptCallback(
            long expectedGeneration,
            long callbackGeneration,
            String expectedWorkKey,
            String callbackWorkKey) {
        if (callbackGeneration != expectedGeneration) return false;
        if (expectedWorkKey == null || callbackWorkKey == null) return false;
        return expectedWorkKey.equals(callbackWorkKey);
    }

    /**
     * Pure-JVM genre classifier choosing bold geometric sans-serif for sci-fi / action / cyber /
     * thriller genres and refined CJK display serif for drama / period / fantasy / default titles.
     */
    static boolean prefersGeometricSansForGenre(String genreHint) {
        if (genreHint == null || genreHint.trim().isEmpty()) return false;
        String lower = genreHint.toLowerCase(Locale.ROOT);
        return lower.contains("科幻")
                || lower.contains("动作")
                || lower.contains("机甲")
                || lower.contains("赛博")
                || lower.contains("犯罪")
                || lower.contains("惊悚")
                || lower.contains("灾难")
                || lower.contains("竞技")
                || lower.contains("sci-fi")
                || lower.contains("action")
                || lower.contains("thriller")
                || lower.contains("cyber");
    }

    /**
     * Pure-JVM aspect-preserving fit calculator for trimmed ClearLogo bitmaps inside {@code
     * (maxW, maxH)}.
     */
    static int[] computeFittedLogoSize(int bmpW, int bmpH, int maxW, int maxH) {
        if (bmpW <= 0 || bmpH <= 0 || maxW <= 0 || maxH <= 0) {
            return new int[] {0, 0};
        }
        float scale = Math.min(maxW / (float) bmpW, maxH / (float) bmpH);
        int w = Math.max(1, Math.min(maxW, Math.round(bmpW * scale)));
        int h = Math.max(1, Math.min(maxH, Math.round(bmpH * scale)));
        return new int[] {w, h};
    }

    void configureLayout(
            int maxWidthPx,
            int maxHeightPx,
            boolean centered,
            boolean darkBackdrop,
            boolean darkTheme,
            float fontScale,
            boolean reducedMotion) {
        int nextW = Math.max(48, maxWidthPx);
        int nextH = Math.max(24, maxHeightPx);
        float nextScale =
                (Float.isNaN(fontScale) || fontScale <= 0f)
                        ? 1.0f
                        : Math.max(0.75f, Math.min(2.4f, fontScale));

        boolean sizeOrAlignChanged =
                this.maxWidthPx != nextW
                        || this.maxHeightPx != nextH
                        || this.centered != centered
                        || this.alignEnd
                        || this.linearWatermarkSizing
                        || Math.abs(this.fontScale - nextScale) > 0.005f;
        boolean themeChanged = this.darkBackdrop != darkBackdrop || this.darkTheme != darkTheme;

        this.maxWidthPx = nextW;
        this.maxHeightPx = nextH;
        this.centered = centered;
        this.alignEnd = false;
        this.linearWatermarkSizing = false;
        this.watermarkScaleRatio = 1.0f;
        this.darkBackdrop = darkBackdrop;
        this.darkTheme = darkTheme;
        this.fontScale = nextScale;
        this.reducedMotion = reducedMotion;

        if (sizeOrAlignChanged) {
            int gravity = (centered ? Gravity.CENTER_HORIZONTAL : Gravity.START) | Gravity.BOTTOM;
            updateChildGravity(calligraphyView, gravity);
            updateChildGravity(logoView, gravity);
            calligraphyView.requestLayout();
            logoView.requestLayout();
        }
        if (sizeOrAlignChanged || themeChanged) {
            calligraphyView.markVisualDirty();
            logoView.refreshForBackdrop();
            calligraphyView.invalidate();
            logoView.invalidate();
        }
    }

    /**
     * Configures linear corner-watermark sizing & alignment (50%–180% scale, left or right corner)
     * without affecting hero/detail layout behavior.
     */
    void configureWatermarkLayout(
            int maxWidthPx,
            int maxHeightPx,
            boolean alignRight,
            boolean alignTop,
            float scaleRatio,
            boolean reducedMotion) {
        int nextW = Math.max(48, maxWidthPx);
        int nextH = Math.max(18, maxHeightPx);
        float nextRatio =
                (Float.isNaN(scaleRatio) || scaleRatio <= 0f)
                        ? 1.0f
                        : Math.max(0.5f, Math.min(1.8f, scaleRatio));

        boolean changed =
                this.maxWidthPx != nextW
                        || this.maxHeightPx != nextH
                        || this.centered
                        || this.alignEnd != alignRight
                        || !this.linearWatermarkSizing
                        || Math.abs(this.watermarkScaleRatio - nextRatio) > 0.004f
                        || !this.darkBackdrop
                        || !this.darkTheme;

        this.maxWidthPx = nextW;
        this.maxHeightPx = nextH;
        this.centered = false;
        this.alignEnd = alignRight;
        this.linearWatermarkSizing = true;
        this.watermarkScaleRatio = nextRatio;
        this.darkBackdrop = true;
        this.darkTheme = true;
        this.fontScale = 1.0f;
        this.reducedMotion = reducedMotion;

        int gravity =
                (alignRight ? Gravity.END : Gravity.START)
                        | (alignTop ? Gravity.TOP : Gravity.BOTTOM);
        updateChildGravity(calligraphyView, gravity);
        updateChildGravity(logoView, gravity);
        if (changed) {
            calligraphyView.markVisualDirty();
            logoView.refreshForBackdrop();
            calligraphyView.requestLayout();
            logoView.requestLayout();
            calligraphyView.invalidate();
            logoView.invalidate();
        }
    }

    private static void updateChildGravity(View child, int gravity) {
        LayoutParams lp = (LayoutParams) child.getLayoutParams();
        if (lp != null && lp.gravity != gravity) {
            lp.gravity = gravity;
            child.setLayoutParams(lp);
        }
    }

    long bindWork(
            MainActivity a,
            MobileClearLogoResolver.LogoRequest req,
            String displayTitle,
            String genreHint) {
        final String cleanTitle = displayTitle == null ? "" : displayTitle.trim();
        final String cleanGenre = genreHint == null ? "" : genreHint.trim();
        final String workKey = req != null ? req.cacheKey() : ("title|" + cleanTitle);

        // Preserve an already-displayed ClearLogo for the exact same work across posture/inline
        // relayouts so orientation settles never flash back to calligraphy text.
        if (workKey.equals(this.boundWorkKey)
                && cleanTitle.equals(this.displayTitle)
                && cleanGenre.equals(this.genreHint)
                && showingClearLogo
                && logoView.getVisibility() == View.VISIBLE) {
            return bindGeneration;
        }

        final long gen = ++bindGeneration;

        this.boundWorkKey = workKey;
        this.displayTitle = cleanTitle;
        this.genreHint = cleanGenre;
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        setContentDescription(cleanTitle);
        calligraphyView.setTitleAndGenre(cleanTitle, cleanGenre);

        // Synchronous warm-cache path: 0ms display, 0 network requests, 0 flicker!
        MobileClearLogoResolver.ResolvedLogo warm =
                req != null ? MobileClearLogoResolver.peekMemory(req) : null;
        if (warm != null && warm.isValid()) {
            applyResolvedLogo(gen, workKey, warm);
            return gen;
        }

        // Frame 0 immediate artistic typography fallback.
        switchToFallbackInternal();

        if (req != null && a != null) {
            MobileClearLogoResolver.resolveAsync(
                    a, req, resolved -> applyResolvedLogo(gen, workKey, resolved));
        }
        return gen;
    }

    void applyResolvedLogo(
            long generation, String workKey, MobileClearLogoResolver.ResolvedLogo logo) {
        if (!shouldAcceptCallback(bindGeneration, generation, boundWorkKey, workKey)) {
            return;
        }
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        setContentDescription(displayTitle);

        if (logo == null || !logo.isValid()) {
            switchToFallbackInternal();
            return;
        }

        showingClearLogo = true;
        logoView.setResolvedLogo(logo);
        logoView.setVisibility(View.VISIBLE);

        boolean instant = logo.fromCache || reducedMotion || !UiCompat.isAttached(this);
        logoView.animate().cancel();
        calligraphyView.animate().cancel();
        if (instant) {
            logoView.setAlpha(1f);
            calligraphyView.setVisibility(View.GONE);
            calligraphyView.setAlpha(1f);
        } else {
            logoView.setAlpha(0f);
            logoView.animate()
                    .alpha(1f)
                    .setDuration(LOGO_CROSSFADE_MS)
                    .setInterpolator(MotionTokens.createDecelerateInterpolator())
                    .start();
            calligraphyView.setVisibility(View.GONE);
            calligraphyView.setAlpha(1f);
        }
    }

    void showFallbackNow(String displayTitle, String genreHint) {
        bindGeneration++;
        String cleanTitle = displayTitle == null ? "" : displayTitle.trim();
        String cleanGenre = genreHint == null ? "" : genreHint.trim();
        this.boundWorkKey = "fallback|" + cleanTitle;
        this.displayTitle = cleanTitle;
        this.genreHint = cleanGenre;
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        setContentDescription(cleanTitle);
        calligraphyView.setTitleAndGenre(cleanTitle, cleanGenre);
        switchToFallbackInternal();
    }

    private void switchToFallbackInternal() {
        showingClearLogo = false;
        logoView.animate().cancel();
        logoView.setResolvedLogo(null);
        logoView.setVisibility(View.GONE);
        calligraphyView.animate().cancel();
        calligraphyView.setAlpha(1f);
        calligraphyView.setVisibility(View.VISIBLE);
    }

    boolean isShowingClearLogo() {
        return showingClearLogo;
    }

    long getCurrentGeneration() {
        return bindGeneration;
    }

    Rect getRenderedLogoBoundsInView() {
        if (!showingClearLogo || logoView.getVisibility() != View.VISIBLE) {
            return new Rect();
        }
        return logoView.copyBoundsInParent();
    }

    @Override
    protected void onDetachedFromWindow() {
        logoView.animate().cancel();
        calligraphyView.animate().cancel();
        super.onDetachedFromWindow();
    }

    static Typeface resolveArtisticSerifTypeface() {
        if (serifResolved) return cachedSerifTypeface;
        Typeface chosen = null;
        String[] cjkDisplayPaths = {
            "/system/fonts/NotoSerifCJK-Bold.ttc",
            "/system/fonts/NotoSerifCJK-SemiBold.ttc",
            "/system/fonts/NotoSerifCJK-Regular.ttc",
            "/system/fonts/SourceHanSerifCN-Bold.otf",
            "/system/fonts/Songti.ttf",
            "/system/fonts/FZSongS.ttf",
            "/system/fonts/FZXBSJW.ttf",
            "/system/fonts/FZKTJW.ttf",
            "/system/fonts/HarmonyOS_Sans_SC_Bold.ttf",
            "/system/fonts/MILanPro_SemiBold.ttf",
            "/system/fonts/MILanTingBold.ttf"
        };
        for (String path : cjkDisplayPaths) {
            try {
                File f = new File(path);
                if (f.isFile() && f.canRead() && f.length() > 32_768L) {
                    Typeface tf = Typeface.createFromFile(f);
                    if (tf != null) {
                        chosen = tf;
                        break;
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        if (chosen == null) {
            chosen = Typeface.create(Typeface.SERIF, Typeface.BOLD);
        }
        cachedSerifTypeface = chosen;
        serifResolved = true;
        return chosen;
    }

    static Typeface resolveGeometricSansTypeface() {
        if (geoSansResolved) return cachedGeoSansTypeface;
        Typeface chosen = null;
        try {
            chosen = Typeface.create("sans-serif-black", Typeface.BOLD);
        } catch (Throwable ignored) {
        }
        if (chosen == null) {
            chosen = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD);
        }
        cachedGeoSansTypeface = chosen;
        geoSansResolved = true;
        return chosen;
    }

    private final class ClearLogoCanvasView extends View {
        private final Paint drawPaint =
                new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG | Paint.DITHER_FLAG);
        private final Paint shadowPaint =
                new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private final Paint glowPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private final RectF dstRect = new RectF();
        private final RectF fxRect = new RectF();
        private final Rect lastLocalBounds = new Rect();

        private MobileClearLogoResolver.ResolvedLogo resolvedLogo;
        private Bitmap activeBitmap;

        ClearLogoCanvasView(Context context) {
            super(context);
            shadowPaint.setColorFilter(
                    new PorterDuffColorFilter(0x84000000, PorterDuff.Mode.SRC_IN));
            glowPaint.setColorFilter(new PorterDuffColorFilter(0x3CFFF6E0, PorterDuff.Mode.SRC_IN));
        }

        void setResolvedLogo(MobileClearLogoResolver.ResolvedLogo logo) {
            this.resolvedLogo = logo;
            selectActiveBitmap();
            requestLayout();
            invalidate();
        }

        void refreshForBackdrop() {
            selectActiveBitmap();
        }

        private void selectActiveBitmap() {
            if (resolvedLogo == null || !resolvedLogo.isValid()) {
                activeBitmap = null;
                lastLocalBounds.setEmpty();
                return;
            }
            if (darkBackdrop
                    && (resolvedLogo.opticalTreatment
                                    == MobileClearLogoAudit.TREATMENT_MONOCHROME_DARK_INVERT
                            || resolvedLogo.opticalTreatment
                                    == MobileClearLogoAudit.TREATMENT_DARK_COLOR_BOOST_GLOW)
                    && resolvedLogo.darkAdaptedBitmap != null
                    && !resolvedLogo.darkAdaptedBitmap.isRecycled()) {
                activeBitmap = resolvedLogo.darkAdaptedBitmap;
            } else {
                activeBitmap = resolvedLogo.bitmap;
            }
            int shadowColor;
            if (darkBackdrop) {
                shadowColor = 0x84000000;
            } else {
                shadowColor = resolvedLogo.avgLuma > 0.72f ? 0x70000000 : 0x26000000;
            }
            shadowPaint.setColorFilter(
                    new PorterDuffColorFilter(shadowColor, PorterDuff.Mode.SRC_IN));
        }

        Rect copyBoundsInParent() {
            if (lastLocalBounds.isEmpty()) return new Rect();
            return new Rect(
                    getLeft() + lastLocalBounds.left,
                    getTop() + lastLocalBounds.top,
                    getLeft() + lastLocalBounds.right,
                    getTop() + lastLocalBounds.bottom);
        }

        @Override
        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
            Bitmap bmp = activeBitmap;
            if (bmp == null || bmp.isRecycled() || bmp.getWidth() <= 0 || bmp.getHeight() <= 0) {
                setMeasuredDimension(0, 0);
                return;
            }
            int availW =
                    MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxWidthPx
                            : Math.min(maxWidthPx, MeasureSpec.getSize(widthMeasureSpec));
            int availH =
                    MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxHeightPx
                            : Math.min(maxHeightPx, MeasureSpec.getSize(heightMeasureSpec));
            if (availW <= 0) availW = maxWidthPx;
            if (availH <= 0) availH = maxHeightPx;

            int[] fit = computeFittedLogoSize(bmp.getWidth(), bmp.getHeight(), availW, availH);
            setMeasuredDimension(fit[0], fit[1]);
        }

        @Override
        protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
            super.onLayout(changed, left, top, right, bottom);
            updateDrawRect(right - left, bottom - top);
        }

        private boolean updateDrawRect(int w, int h) {
            Bitmap bmp = activeBitmap;
            if (bmp == null || bmp.isRecycled() || w <= 0 || h <= 0) {
                lastLocalBounds.setEmpty();
                return false;
            }
            float density = safeDensity(getContext());
            boolean needsHalo =
                    darkBackdrop
                            && resolvedLogo != null
                            && resolvedLogo.opticalTreatment
                                    == MobileClearLogoAudit.TREATMENT_DARK_COLOR_BOOST_GLOW;
            float pad = (needsHalo ? 3.5f : 2.5f) * density;
            float drawAvailW = Math.max(1f, w - pad * 2f);
            float drawAvailH = Math.max(1f, h - pad * 2f);
            float scale = Math.min(drawAvailW / bmp.getWidth(), drawAvailH / bmp.getHeight());
            float bw = bmp.getWidth() * scale;
            float bh = bmp.getHeight() * scale;
            float dx =
                    centered ? ((w - bw) * 0.5f) : (alignEnd ? Math.max(pad, w - bw - pad) : pad);
            float dy = Math.max(pad * 0.5f, h - bh - pad);
            dstRect.set(dx, dy, dx + bw, dy + bh);
            lastLocalBounds.set(
                    Math.round(dstRect.left),
                    Math.round(dstRect.top),
                    Math.round(dstRect.right),
                    Math.round(dstRect.bottom));
            return true;
        }

        @Override
        protected void onDraw(Canvas canvas) {
            if (!updateDrawRect(getWidth(), getHeight())) {
                return;
            }
            Bitmap bmp = activeBitmap;
            float density = safeDensity(getContext());
            boolean needsHalo =
                    darkBackdrop
                            && resolvedLogo != null
                            && resolvedLogo.opticalTreatment
                                    == MobileClearLogoAudit.TREATMENT_DARK_COLOR_BOOST_GLOW;
            float dx = dstRect.left;
            float dy = dstRect.top;
            float bw = dstRect.width();
            float bh = dstRect.height();

            if (needsHalo) {
                float r = 1.6f * density;
                float[][] offsets = {{-r, 0f}, {r, 0f}, {0f, -r}, {0f, r}};
                for (float[] off : offsets) {
                    fxRect.set(dx + off[0], dy + off[1], dx + off[0] + bw, dy + off[1] + bh);
                    canvas.drawBitmap(bmp, null, fxRect, glowPaint);
                }
            }
            fxRect.set(
                    dx + 1.0f * density,
                    dy + 2.0f * density,
                    dx + 1.0f * density + bw,
                    dy + 2.0f * density + bh);
            canvas.drawBitmap(bmp, null, fxRect, shadowPaint);
            canvas.drawBitmap(bmp, null, dstRect, drawPaint);
        }
    }

    private final class CalligraphyFallbackView extends View {
        private final TextPaint fillPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final TextPaint strokePaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final TextPaint shadowPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);

        private String text = "";
        private String genre = "";
        private String[] wrappedLines = new String[0];
        private float chosenTextSizePx = 0f;
        private float lineHeightPx = 0f;
        private boolean visualDirty = true;
        private int cachedShaderH = -1;
        private boolean cachedShaderDark = true;

        CalligraphyFallbackView(Context context) {
            super(context);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeJoin(Paint.Join.ROUND);
            applyTypefaceForGenre("");
        }

        void setTitleAndGenre(String nextTitle, String nextGenre) {
            String t = nextTitle == null ? "" : nextTitle;
            String g = nextGenre == null ? "" : nextGenre;
            boolean changed = !t.equals(text) || !g.equals(genre);
            this.text = t;
            this.genre = g;
            if (changed) {
                applyTypefaceForGenre(g);
                visualDirty = true;
                requestLayout();
                invalidate();
            }
        }

        void markVisualDirty() {
            visualDirty = true;
        }

        private void applyTypefaceForGenre(String genreHint) {
            boolean geoSans = prefersGeometricSansForGenre(genreHint);
            Typeface tf = geoSans ? resolveGeometricSansTypeface() : resolveArtisticSerifTypeface();
            float spacing = geoSans ? 0.02f : 0.05f;
            fillPaint.setTypeface(tf);
            fillPaint.setFakeBoldText(true);
            fillPaint.setLetterSpacing(spacing);
            strokePaint.setTypeface(tf);
            strokePaint.setFakeBoldText(true);
            strokePaint.setLetterSpacing(spacing);
            shadowPaint.setTypeface(tf);
            shadowPaint.setFakeBoldText(true);
            shadowPaint.setLetterSpacing(spacing);
        }

        @Override
        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
            float density = safeDensity(getContext());
            int availW =
                    MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxWidthPx
                            : Math.min(maxWidthPx, MeasureSpec.getSize(widthMeasureSpec));
            int availH =
                    MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxHeightPx
                            : Math.min(maxHeightPx, MeasureSpec.getSize(heightMeasureSpec));
            if (availW <= 0) availW = maxWidthPx;
            if (availH <= 0) availH = maxHeightPx;

            if (text.isEmpty()) {
                wrappedLines = new String[0];
                setMeasuredDimension(1, 1);
                return;
            }

            float padX = 4f * density;
            float padY = 4f * density;
            float usableW = Math.max(48f, availW - padX * 2f);
            float usableH = Math.max(18f, availH - padY * 2f);

            float desiredPx;
            float minPx;
            if (linearWatermarkSizing) {
                desiredPx =
                        Math.min(
                                usableH * 0.78f,
                                Math.max(8f * density, 21f * density * watermarkScaleRatio));
                minPx = Math.max(8f * density, Math.min(desiredPx * 0.65f, usableH * 0.45f));
            } else {
                // Base size responds smoothly to fontScale while strictly bounded by maxHeightPx so
                // 200% system font scale never overflows or clips vertically.
                desiredPx =
                        Math.min(
                                usableH * 0.72f,
                                Math.max(
                                        20f * density, 28f * density * Math.min(1.55f, fontScale)));
                minPx = Math.max(12f * density, Math.min(14f * density, usableH * 0.42f));
            }
            float stepPx =
                    Math.max(
                            1.0f * density,
                            linearWatermarkSizing ? 1.0f * density : 2.0f * density);

            float sizePx = desiredPx;
            String[] lines;
            float lineH;
            float totalH;
            while (true) {
                fillPaint.setTextSize(sizePx);
                lines = wrapCjkAwareLines(text, fillPaint, usableW, 2);
                Paint.FontMetrics fm = fillPaint.getFontMetrics();
                lineH = (fm.descent - fm.ascent) * 1.08f;
                totalH = lineH * lines.length;
                if (totalH <= usableH || sizePx <= minPx + 0.5f) {
                    break;
                }
                sizePx = Math.max(minPx, sizePx - stepPx);
            }

            // Guarantee vertical compliance even for extreme fontScale + tight maxHeightPx.
            if (totalH > usableH && lines.length > 1) {
                lines = wrapCjkAwareLines(text, fillPaint, usableW, 1);
                Paint.FontMetrics fm = fillPaint.getFontMetrics();
                lineH = (fm.descent - fm.ascent) * 1.08f;
                totalH = lineH;
                while (totalH > usableH && sizePx > 10f * density) {
                    sizePx = Math.max(10f * density, sizePx - 1.5f * density);
                    fillPaint.setTextSize(sizePx);
                    lines = wrapCjkAwareLines(text, fillPaint, usableW, 1);
                    fm = fillPaint.getFontMetrics();
                    lineH = (fm.descent - fm.ascent) * 1.08f;
                    totalH = lineH;
                }
            }

            wrappedLines = lines;
            chosenTextSizePx = sizePx;
            lineHeightPx = lineH;

            fillPaint.setTextSize(chosenTextSizePx);
            strokePaint.setTextSize(chosenTextSizePx);
            strokePaint.setStrokeWidth(Math.max(1.0f, 1.15f * density));
            shadowPaint.setTextSize(chosenTextSizePx);

            float maxLineW = 0f;
            for (String l : wrappedLines) {
                maxLineW = Math.max(maxLineW, fillPaint.measureText(l));
            }
            int measuredW = Math.min(availW, Math.max(1, Math.round(maxLineW + padX * 2f)));
            int measuredH = Math.min(availH, Math.max(1, Math.round(totalH + padY * 2f)));
            setMeasuredDimension(measuredW, measuredH);
        }

        private void ensureVisualPaints(int h) {
            if (!visualDirty && cachedShaderH == h && cachedShaderDark == darkBackdrop) return;
            visualDirty = false;
            cachedShaderH = h;
            cachedShaderDark = darkBackdrop;

            if (darkBackdrop) {
                fillPaint.setShader(
                        new LinearGradient(
                                0f,
                                0f,
                                0f,
                                Math.max(1, h),
                                new int[] {0xFFFFFFFF, 0xFFF5F7FB, 0xFFE3E8F2},
                                new float[] {0f, 0.62f, 1f},
                                Shader.TileMode.CLAMP));
                strokePaint.setColor(0x7A080B12);
                shadowPaint.setColor(0xA8000000);
            } else {
                fillPaint.setShader(null);
                fillPaint.setColor(0xFF11141A);
                strokePaint.setColor(0x52FFFFFF);
                shadowPaint.setColor(0x28000000);
            }
        }

        @Override
        protected void onDraw(Canvas canvas) {
            if (wrappedLines.length == 0) return;
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;

            ensureVisualPaints(h);

            float density = safeDensity(getContext());
            Paint.FontMetrics fm = fillPaint.getFontMetrics();
            float totalTextH = lineHeightPx * wrappedLines.length;
            float startY = Math.max(2f * density, h - totalTextH - 2f * density) - fm.ascent;
            float padX = 4f * density;

            for (int i = 0; i < wrappedLines.length; i++) {
                String line = wrappedLines[i];
                float lineW = fillPaint.measureText(line);
                float x =
                        centered
                                ? Math.max(0f, (w - lineW) * 0.5f)
                                : (alignEnd ? Math.max(padX, w - padX - lineW) : padX);
                float y = startY + i * lineHeightPx;
                canvas.drawText(line, x + 1.0f * density, y + 2.2f * density, shadowPaint);
                canvas.drawText(line, x, y, strokePaint);
                canvas.drawText(line, x, y, fillPaint);
            }
        }
    }

    static String[] wrapCjkAwareLines(
            String text, TextPaint paint, float maxWidthPx, int maxLines) {
        if (text == null || text.trim().isEmpty()) return new String[0];
        String s = text.trim();
        if (maxWidthPx <= 0f || paint.measureText(s) <= maxWidthPx) {
            return new String[] {s};
        }
        List<String> lines = new ArrayList<>(maxLines);
        int start = 0;
        int len = s.length();
        while (start < len && lines.size() < maxLines) {
            if (lines.size() == maxLines - 1) {
                CharSequence ell =
                        TextUtils.ellipsize(
                                s.substring(start), paint, maxWidthPx, TextUtils.TruncateAt.END);
                lines.add(ell.toString());
                break;
            }
            int count = paint.breakText(s, start, len, true, maxWidthPx, null);
            if (count <= 0) count = 1;
            int end = start + count;
            if (end < len) {
                int space = s.lastIndexOf(' ', end);
                if (space > start + 2) {
                    end = space;
                } else {
                    // Prefer breaking cleanly after Chinese punctuation or mid-word boundary.
                    for (int p = end; p > start + 2; p--) {
                        char ch = s.charAt(p - 1);
                        if (ch == '：' || ch == ':' || ch == '·' || ch == '—' || ch == '-') {
                            end = p;
                            break;
                        }
                    }
                }
            }
            lines.add(s.substring(start, end).trim());
            start = end;
            while (start < len && s.charAt(start) == ' ') start++;
        }
        return lines.toArray(new String[0]);
    }
}
