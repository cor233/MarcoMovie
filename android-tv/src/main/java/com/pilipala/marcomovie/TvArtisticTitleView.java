package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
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
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Hero & Detail artistic title view.
 *
 * <p>Displays official transparent PNG ClearLogos (decoded strictly as {@link
 * Bitmap.Config#ARGB_8888} via {@link ImageLoader#loadTransparentArtworkBitmap} with soft ambient
 * drop shadow and adaptive aspect ratio) when available; otherwise renders custom Canvas
 * gilded/warm-jade calligraphy serif typography with metallic gradient fill, outer contour stroke,
 * cast shadow, and a stamp-locked year/English-subtitle seal.
 */
final class TvArtisticTitleView extends FrameLayout {
    static final int STYLE_GILDED = 0;
    static final int STYLE_WARM_JADE = 1;

    private static final Pattern ENGLISH_SUBTITLE_PATTERN =
            Pattern.compile("([A-Za-z][A-Za-z0-9'\":&\\-\\s]{2,42})");

    private final MainActivity host;
    private final CalligraphyTitleView calligraphyView;
    private final ClearLogoView logoView;

    private String title = "";
    private String subtitle = "";
    private String year = "";
    private String logoUrl = "";
    private int scopeToken = 0;
    private int bindSeq = 0;
    private int maxLogoWidthPx;
    private int maxLogoHeightPx;
    private int maxTextWidthPx;
    private int maxTextHeightPx;
    private int explicitMaxLogoHeightPx = 0;
    private int explicitMaxTextHeightPx = 0;
    private float baseTextSizeSp = 31f;
    private int styleVariant = STYLE_GILDED;
    private boolean compactMode = false;
    private boolean explicitMaxLogoHeight = false;
    private boolean explicitMaxTextHeight = false;
    private boolean showingClearLogo = false;
    private boolean logoOnly, logoOnlyVisible;
    private TvArtisticTitleView logoMirror;
    private boolean animateLogoArrival = true;
    private boolean logoLoading;
    private int logoGeneration;

    TvArtisticTitleView(Context context) {
        this(context instanceof MainActivity ? (MainActivity) context : null, context);
    }

    TvArtisticTitleView(MainActivity a) {
        this(a, a);
    }

    private TvArtisticTitleView(MainActivity a, Context ctx) {
        super(ctx);
        this.host = a;
        setClipChildren(false);
        setClipToPadding(false);
        setFocusable(false);
        setClickable(false);

        float density = Math.max(1f, ctx.getResources().getDisplayMetrics().density);
        this.maxLogoWidthPx = Math.round(480f * density);
        this.maxLogoHeightPx = Math.round(96f * density);
        this.maxTextWidthPx = Math.round(580f * density);

        calligraphyView = new CalligraphyTitleView(ctx);
        addView(calligraphyView, new LayoutParams(-2, -2, Gravity.START | Gravity.CENTER_VERTICAL));

        logoView = new ClearLogoView(ctx);
        logoView.setVisibility(View.GONE);
        addView(logoView, new LayoutParams(-2, -2, Gravity.START | Gravity.CENTER_VERTICAL));
    }

    void setBaseTextSizeSp(float sp) {
        this.baseTextSizeSp = Math.max(18f, Math.min(48f, sp));
        calligraphyView.requestLayout();
        calligraphyView.invalidate();
    }

    void setMaxTextWidthPx(int px) {
        if (px > 0) {
            this.maxTextWidthPx = px;
            calligraphyView.requestLayout();
            calligraphyView.invalidate();
        }
    }

    void setMaxLogoBoundsDp(int maxWidthDp, int maxHeightDp) {
        float density = Math.max(1f, getResources().getDisplayMetrics().density);
        if (maxWidthDp > 0) maxLogoWidthPx = Math.round(maxWidthDp * density);
        if (maxHeightDp > 0) {
            explicitMaxLogoHeightPx = Math.round(maxHeightDp * density);
            explicitMaxLogoHeight = true;
            maxLogoHeightPx =
                    resolveLogoHeightCapPx(explicitMaxLogoHeightPx, true, compactMode, density);
        }
        logoView.requestLayout();
        logoView.invalidate();
    }

    void setMaxTextHeightDp(int maxHeightDp) {
        float density = Math.max(1f, getResources().getDisplayMetrics().density);
        explicitMaxTextHeightPx = maxHeightDp > 0 ? Math.round(maxHeightDp * density) : 0;
        explicitMaxTextHeight = maxHeightDp > 0;
        maxTextHeightPx =
                resolveTextHeightCapPx(
                        explicitMaxTextHeightPx, explicitMaxTextHeight, compactMode, density);
        calligraphyView.requestLayout();
        calligraphyView.invalidate();
    }

    void setCompactMode(boolean compact) {
        this.compactMode = compact;
        float density = Math.max(1f, getResources().getDisplayMetrics().density);
        maxLogoHeightPx =
                resolveLogoHeightCapPx(
                        explicitMaxLogoHeightPx, explicitMaxLogoHeight, compact, density);
        maxTextHeightPx =
                resolveTextHeightCapPx(
                        explicitMaxTextHeightPx, explicitMaxTextHeight, compact, density);
        logoView.requestLayout();
        calligraphyView.requestLayout();
        invalidate();
    }

    int getMaxLogoHeightPx() {
        return maxLogoHeightPx;
    }

    int getMaxTextHeightPx() {
        return maxTextHeightPx;
    }

    static int resolveLogoHeightCapPx(
            int explicitPx, boolean explicitCap, boolean compact, float density) {
        if (compact) {
            int compactLogoH = Math.round(54f * density);
            return (!explicitCap || explicitPx <= 0)
                    ? compactLogoH
                    : Math.min(explicitPx, compactLogoH);
        }
        return (explicitCap && explicitPx > 0) ? explicitPx : Math.round(88f * density);
    }

    static int resolveTextHeightCapPx(
            int explicitPx, boolean explicitCap, boolean compact, float density) {
        if (compact) {
            int compactTextH = Math.round(64f * density);
            return (!explicitCap || explicitPx <= 0)
                    ? compactTextH
                    : Math.min(explicitPx, compactTextH);
        }
        return (explicitCap && explicitPx > 0) ? explicitPx : 0;
    }

    static int estimateMaxTitleHeightDp(
            int maxLogoHeightDp, int maxTextHeightDp, boolean compactMode) {
        int logoCap = maxLogoHeightDp > 0 ? maxLogoHeightDp : (compactMode ? 56 : 88);
        int textCap = maxTextHeightDp > 0 ? maxTextHeightDp : (compactMode ? 64 : 96);
        return Math.max(logoCap, textCap);
    }

    void setStyleVariant(int variant) {
        this.styleVariant = variant == STYLE_WARM_JADE ? STYLE_WARM_JADE : STYLE_GILDED;
        calligraphyView.invalidate();
    }

    String getTitleText() {
        return title;
    }

    boolean isShowingClearLogo() {
        return showingClearLogo;
    }

    /** The playback corner has no text fallback and never participates in remote focus. */
    void setLogoOnlyVisible(boolean visible) {
        if (logoOnly && logoOnlyVisible == visible) return;
        logoOnly = true;
        logoOnlyVisible = visible;
        calligraphyView.setVisibility(View.GONE);
        setVisibility(visible && showingClearLogo ? View.VISIBLE : View.GONE);
    }

    /** Share the decoded HUD image when it arrives, including on a later enable. */
    void setLogoMirror(TvArtisticTitleView mirror) {
        if (logoMirror == mirror) return;
        logoMirror = mirror;
        if (mirror != null) {
            if (showingClearLogo) mirror.applyClearLogoBitmap(logoView.logoBitmap, false);
            else mirror.showFallbackCalligraphy();
        }
    }

    void setAnimateLogoArrival(boolean animate) {
        animateLogoArrival = animate;
    }

    void clearLogo() {
        updateLogoUrl("");
    }

    void setTitleContent(String title, String subtitle, String year, String logoUrl) {
        setTitleContent(title, subtitle, year, logoUrl, 0);
    }

    void setTitleContent(
            String rawTitle, String rawSubtitle, String rawYear, String rawLogoUrl, int scope) {
        String nextTitle = rawTitle == null ? "" : rawTitle.trim();
        String nextSub = rawSubtitle == null ? "" : rawSubtitle.trim();
        String nextYear = extractFourDigitYear(rawYear);
        String nextLogo = rawLogoUrl == null ? "" : rawLogoUrl.trim();
        boolean scopeChanged = scopeToken != scope;
        if (scopeChanged) logoLoading = false;
        this.scopeToken = scope;

        boolean textChanged =
                !nextTitle.equals(this.title)
                        || !nextSub.equals(this.subtitle)
                        || !nextYear.equals(this.year);
        this.title = nextTitle;
        this.subtitle = nextSub;
        this.year = nextYear;
        setContentDescription(nextTitle);

        if (textChanged) {
            calligraphyView.requestLayout();
            calligraphyView.invalidate();
        }
        updateLogoUrl(nextLogo);
    }

    void updateLogoUrl(String rawLogoUrl) {
        String nextLogo = rawLogoUrl == null ? "" : rawLogoUrl.trim();
        if (nextLogo.equals(this.logoUrl)
                && (nextLogo.isEmpty()
                        || showingClearLogo
                        || (logoLoading && host != null && logoGeneration == host.generation))) {
            return;
        }
        this.logoUrl = nextLogo;
        final int seq = ++bindSeq;
        logoLoading = false;
        if (nextLogo.isEmpty() || host == null) {
            if (host != null) ImageLoader.unbindBitmapTarget(host, this);
            showFallbackCalligraphy();
            return;
        }
        Bitmap instantBmp = TvClearLogoResolver.peekCachedLogoBitmap(nextLogo);
        if (instantBmp != null
                && !instantBmp.isRecycled()
                && instantBmp.getWidth() > 0
                && instantBmp.getHeight() > 0) {
            ImageLoader.unbindBitmapTarget(host, this);
            applyClearLogoBitmap(instantBmp, false);
            return;
        }
        showFallbackCalligraphy();
        final int expectedTicket = host.generation;
        logoGeneration = expectedTicket;
        logoLoading = true;
        ImageLoader.loadTransparentArtworkBitmap(
                host,
                nextLogo,
                maxLogoWidthPx,
                maxLogoHeightPx,
                expectedTicket,
                scopeToken,
                this,
                new ImageLoader.BitmapFallbackCallback() {
                    @Override
                    public void onUnavailable() {
                        if (seq == bindSeq) logoLoading = false;
                    }

                    @Override
                    public void onBitmap(Bitmap bitmap) {
                        if (seq != bindSeq
                                || host.isFinishing()
                                || host.generation != expectedTicket) return;
                        logoLoading = false;
                        if (bitmap == null || bitmap.isRecycled()) return;
                        TvClearLogoResolver.rememberCachedLogoBitmap(nextLogo, bitmap);
                        applyClearLogoBitmap(bitmap, true);
                    }
                });
    }

    private void showFallbackCalligraphy() {
        if (!showingClearLogo) return;
        showingClearLogo = false;
        logoView.animate().cancel();
        logoView.setBitmap(null);
        logoView.setVisibility(View.GONE);
        calligraphyView.animate().cancel();
        calligraphyView.setAlpha(1f);
        calligraphyView.setVisibility(logoOnly ? View.GONE : View.VISIBLE);
        if (logoOnly) setVisibility(View.GONE);
        if (logoMirror != null) logoMirror.showFallbackCalligraphy();
        requestLayout();
    }

    private void applyClearLogoBitmap(Bitmap bmp, boolean animate) {
        showingClearLogo = true;
        logoView.setBitmap(bmp);
        if (logoOnly) setVisibility(logoOnlyVisible ? View.VISIBLE : View.GONE);
        if (logoMirror != null) logoMirror.applyClearLogoBitmap(bmp, false);
        logoView.setVisibility(View.VISIBLE);
        boolean reduce = host != null && host.reduced;
        if (animate && animateLogoArrival && !reduce && isAttachedToWindow()) {
            logoView.animate().cancel();
            logoView.setAlpha(0f);
            logoView.animate().alpha(1f).setDuration(200L).start();
            calligraphyView.animate().cancel();
            calligraphyView.setVisibility(View.GONE);
        } else {
            logoView.animate().cancel();
            logoView.setAlpha(1f);
            calligraphyView.setVisibility(View.GONE);
        }
        requestLayout();
    }

    @Override
    protected void onDetachedFromWindow() {
        if (host != null) {
            ++bindSeq;
            logoLoading = false;
            ImageLoader.unbindBitmapTarget(host, this);
        }
        super.onDetachedFromWindow();
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (!logoUrl.isEmpty() && !showingClearLogo) updateLogoUrl(logoUrl);
    }

    static String extractEnglishSubtitle(Cms.Video item) {
        if (item == null) return "";
        for (String alias : item.aliases) {
            String candidate = pickEnglishCandidate(alias);
            if (!candidate.isEmpty()) return candidate;
        }
        String fromTitle = pickEnglishCandidate(item.title);
        if (!fromTitle.isEmpty()) return fromTitle;
        return "";
    }

    private static String pickEnglishCandidate(String raw) {
        if (raw == null || raw.trim().isEmpty()) return "";
        String cleaned =
                raw.replaceAll("(?i)\\b(2160p|1080p|720p|4k|hdr|dv|h264|h265|hevc|mp4|mkv)\\b", "")
                        .trim();
        Matcher m = ENGLISH_SUBTITLE_PATTERN.matcher(cleaned);
        while (m.find()) {
            String grp = m.group(1).trim();
            if (grp.length() >= 3 && !grp.matches("^[0-9\\s\\-]+$")) {
                return grp.length() > 26 ? grp.substring(0, 26).trim() : grp;
            }
        }
        return "";
    }

    static String extractFourDigitYear(String raw) {
        if (raw == null) return "";
        Matcher m = Pattern.compile("((?:19|20)\\d{2})").matcher(raw);
        return m.find() ? m.group(1) : "";
    }

    static String[] wrapCalligraphyLines(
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
                }
            }
            lines.add(s.substring(start, end).trim());
            start = end;
            while (start < len && s.charAt(start) == ' ') start++;
        }
        return lines.toArray(new String[0]);
    }

    private final class ClearLogoView extends View {
        private final Paint drawPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private final Paint shadowPaint =
                new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private final Paint glowWarmPaint =
                new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private final Paint glowWhitePaint =
                new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        private final RectF dstRect = new RectF();
        private final RectF shadowRect = new RectF();
        private final RectF glowRect = new RectF();
        private Bitmap logoBitmap;
        private boolean darkInk;

        ClearLogoView(Context context) {
            super(context);
            shadowPaint.setColorFilter(
                    new PorterDuffColorFilter(0x88000000, PorterDuff.Mode.SRC_IN));
            glowWarmPaint.setColorFilter(
                    new PorterDuffColorFilter(0x52fff4d8, PorterDuff.Mode.SRC_IN));
            glowWhitePaint.setColorFilter(
                    new PorterDuffColorFilter(0x34ffffff, PorterDuff.Mode.SRC_IN));
        }

        void setBitmap(Bitmap bmp) {
            if (logoBitmap == bmp) return;
            this.logoBitmap = bmp;
            this.darkInk = TvClearLogoResolver.isDarkInkBitmap(bmp);
            requestLayout();
            invalidate();
        }

        @Override
        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
            Bitmap bmp = logoBitmap;
            if (bmp == null || bmp.isRecycled() || bmp.getWidth() <= 0 || bmp.getHeight() <= 0) {
                setMeasuredDimension(0, 0);
                return;
            }
            int availW =
                    MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxLogoWidthPx
                            : Math.min(maxLogoWidthPx, MeasureSpec.getSize(widthMeasureSpec));
            int availH =
                    MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxLogoHeightPx
                            : Math.min(maxLogoHeightPx, MeasureSpec.getSize(heightMeasureSpec));
            if (availW <= 0) availW = maxLogoWidthPx;
            if (availH <= 0) availH = maxLogoHeightPx;
            float scale =
                    Math.min(availW / (float) bmp.getWidth(), availH / (float) bmp.getHeight());
            int w = Math.max(1, Math.round(bmp.getWidth() * scale));
            int h = Math.max(1, Math.round(bmp.getHeight() * scale));
            setMeasuredDimension(w, h);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            Bitmap bmp = logoBitmap;
            if (bmp == null || bmp.isRecycled()) return;
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;
            float density = getResources().getDisplayMetrics().density;
            float padShadow = (darkInk ? 4.5f : 3f) * density;
            float drawW = Math.max(1f, w - padShadow);
            float drawH = Math.max(1f, h - padShadow);
            float scale = Math.min(drawW / bmp.getWidth(), drawH / bmp.getHeight());
            float bw = bmp.getWidth() * scale;
            float bh = bmp.getHeight() * scale;
            float dx = darkInk ? 2.2f * density : 0f;
            float dy = (drawH - bh) * 0.5f + (darkInk ? 2.2f * density : 0f);
            if (darkInk) {
                // Soft pale-gold / warm-white outer glow so dark calligraphic logos pop cleanly
                // over dark cinema stills without ugly rectangular plates.
                float outer = 2.2f * density;
                float diag = outer * 0.72f;
                float[][] warmOffsets = {
                    {-outer, 0f},
                    {outer, 0f},
                    {0f, -outer},
                    {0f, outer},
                    {-diag, -diag},
                    {diag, -diag},
                    {-diag, diag},
                    {diag, diag}
                };
                for (float[] off : warmOffsets) {
                    glowRect.set(dx + off[0], dy + off[1], dx + off[0] + bw, dy + off[1] + bh);
                    canvas.drawBitmap(bmp, null, glowRect, glowWarmPaint);
                }
                float inner = 1.15f * density;
                float[][] whiteOffsets = {
                    {-inner, 0f},
                    {inner, 0f},
                    {0f, -inner},
                    {0f, inner}
                };
                for (float[] off : whiteOffsets) {
                    glowRect.set(dx + off[0], dy + off[1], dx + off[0] + bw, dy + off[1] + bh);
                    canvas.drawBitmap(bmp, null, glowRect, glowWhitePaint);
                }
            } else {
                shadowRect.set(
                        1.5f * density,
                        dy + 2.5f * density,
                        1.5f * density + bw,
                        dy + 2.5f * density + bh);
                canvas.drawBitmap(bmp, null, shadowRect, shadowPaint);
            }
            dstRect.set(dx, dy, dx + bw, dy + bh);
            canvas.drawBitmap(bmp, null, dstRect, drawPaint);
        }
    }

    private static volatile Typeface cachedArtisticTypeface;
    private static volatile boolean artisticTypefaceResolved = false;

    static Typeface resolveArtisticTypeface() {
        if (artisticTypefaceResolved) {
            return cachedArtisticTypeface;
        }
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
            "/system/fonts/FZLTYS_GBK.ttf",
            "/system/fonts/MILanPro_SemiBold.ttf",
            "/system/fonts/MILanTingBold.ttf"
        };
        for (String path : cjkDisplayPaths) {
            try {
                java.io.File f = new java.io.File(path);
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
        cachedArtisticTypeface = chosen;
        artisticTypefaceResolved = true;
        return chosen;
    }

    private final class CalligraphyTitleView extends View {
        private final TextPaint fillPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final TextPaint strokePaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final TextPaint shadowPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final TextPaint sealTextPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
        private final Paint sealFillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint sealStrokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint ornamentPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF sealRect = new RectF();
        private final Rect textBounds = new Rect();

        private String[] cachedLines = new String[0];
        private String cachedSeal = "";
        private float cachedTextSizePx = 0f;
        private float cachedLineHeight = 0f;
        private float cachedSealH = 0f;
        private float cachedSealGap = 0f;
        private boolean cachedSealOnNewLine = false;
        private int cachedShaderH = -1;
        private int cachedVariant = -1;

        CalligraphyTitleView(Context context) {
            super(context);
            Typeface serif = resolveArtisticTypeface();
            fillPaint.setTypeface(serif);
            fillPaint.setFakeBoldText(true);
            fillPaint.setLetterSpacing(0.06f);
            strokePaint.setTypeface(serif);
            strokePaint.setFakeBoldText(true);
            strokePaint.setLetterSpacing(0.06f);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeJoin(Paint.Join.ROUND);
            strokePaint.setColor(0x88080b12);
            shadowPaint.setTypeface(serif);
            shadowPaint.setFakeBoldText(true);
            shadowPaint.setLetterSpacing(0.06f);
            shadowPaint.setColor(0xb8000000);

            sealTextPaint.setTypeface(Typeface.create(Typeface.SERIF, Typeface.BOLD));
            sealTextPaint.setLetterSpacing(0.06f);
            sealFillPaint.setStyle(Paint.Style.FILL);
            sealStrokePaint.setStyle(Paint.Style.STROKE);
            ornamentPaint.setStyle(Paint.Style.FILL);
        }

        private float spToPx(float sp) {
            return TypedValue.applyDimension(
                    TypedValue.COMPLEX_UNIT_SP, sp, getResources().getDisplayMetrics());
        }

        private String buildSealText() {
            if (!year.isEmpty() && !subtitle.isEmpty()) {
                return year + " · " + subtitle.toUpperCase(java.util.Locale.ROOT);
            }
            if (!year.isEmpty()) return year;
            if (!subtitle.isEmpty()) return subtitle.toUpperCase(java.util.Locale.ROOT);
            return "";
        }

        @Override
        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
            float density = Math.max(1f, getResources().getDisplayMetrics().density);
            int availW =
                    MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED
                            ? maxTextWidthPx
                            : Math.min(maxTextWidthPx, MeasureSpec.getSize(widthMeasureSpec));
            if (availW <= 0) availW = maxTextWidthPx;
            float padX = 4f * density;
            float usableW = Math.max(80f, availW - padX * 2f);

            if (title.isEmpty()) {
                cachedLines = new String[0];
                cachedSeal = "";
                int emptyH = Math.round(spToPx(baseTextSizeSp));
                if (maxTextHeightPx > 0) emptyH = Math.min(maxTextHeightPx, emptyH);
                setMeasuredDimension(1, Math.max(1, emptyH));
                return;
            }

            cachedSeal = buildSealText();
            float chosenSp = baseTextSizeSp;
            float minSp = maxTextHeightPx > 0 ? 15f : Math.max(18f, baseTextSizeSp * 0.68f);
            String[] lines = null;
            Paint.FontMetrics fm;
            float sealH = 20f * density;
            float sealGap = 6f * density;
            float padY = 6f * density;
            float sealW = 0f;
            float maxLineW = 0f;
            float lastLineW = 0f;
            float totalH = 0f;
            boolean sealNewLine = false;

            while (true) {
                fillPaint.setTextSize(spToPx(chosenSp));
                lines = wrapCalligraphyLines(title, fillPaint, usableW, 2);
                fm = fillPaint.getFontMetrics();
                cachedLineHeight = (fm.descent - fm.ascent) * 1.08f;
                boolean tight = compactMode || chosenSp <= 20f || maxTextHeightPx > 0;
                sealTextPaint.setTextSize(spToPx(tight ? 10f : 11f));
                sealH = tight ? 17f * density : 20f * density;
                sealGap = tight ? 4f * density : 6f * density;
                padY = tight ? 4f * density : 6f * density;

                maxLineW = 0f;
                for (String l : lines) {
                    maxLineW = Math.max(maxLineW, fillPaint.measureText(l));
                }
                lastLineW = lines.length > 0 ? fillPaint.measureText(lines[lines.length - 1]) : 0f;
                sealNewLine = false;
                if (!cachedSeal.isEmpty()) {
                    sealTextPaint.getTextBounds(cachedSeal, 0, cachedSeal.length(), textBounds);
                    sealW = sealTextPaint.measureText(cachedSeal) + 14f * density;
                    if (lastLineW + 10f * density + sealW > usableW) {
                        sealNewLine = true;
                    }
                }
                totalH =
                        cachedLineHeight * lines.length
                                + (sealNewLine ? (sealH + sealGap) : 0f)
                                + padY;
                boolean fitsLines = lines.length <= 1;
                boolean fitsHeight = maxTextHeightPx <= 0 || totalH <= maxTextHeightPx;
                if ((fitsLines && fitsHeight) || chosenSp <= minSp + 0.5f) {
                    break;
                }
                chosenSp = Math.max(minSp, chosenSp - 2.0f);
            }

            // Guarantee vertical budget compliance even for very long multi-line titles + seal
            if (maxTextHeightPx > 0 && totalH > maxTextHeightPx && lines.length > 1) {
                lines = wrapCalligraphyLines(title, fillPaint, usableW, 1);
                maxLineW = lines.length > 0 ? fillPaint.measureText(lines[0]) : 0f;
                lastLineW = maxLineW;
                sealNewLine =
                        !cachedSeal.isEmpty() && (lastLineW + 10f * density + sealW > usableW);
                totalH =
                        cachedLineHeight * lines.length
                                + (sealNewLine ? (sealH + sealGap) : 0f)
                                + padY;
                while (totalH > maxTextHeightPx && chosenSp > 13.5f) {
                    chosenSp = Math.max(13.5f, chosenSp - 1.5f);
                    fillPaint.setTextSize(spToPx(chosenSp));
                    lines = wrapCalligraphyLines(title, fillPaint, usableW, 1);
                    fm = fillPaint.getFontMetrics();
                    cachedLineHeight = (fm.descent - fm.ascent) * 1.08f;
                    maxLineW = lines.length > 0 ? fillPaint.measureText(lines[0]) : 0f;
                    lastLineW = maxLineW;
                    sealNewLine =
                            !cachedSeal.isEmpty() && (lastLineW + 10f * density + sealW > usableW);
                    totalH =
                            cachedLineHeight * lines.length
                                    + (sealNewLine ? (sealH + sealGap) : 0f)
                                    + padY;
                }
            }

            cachedLines = lines;
            cachedTextSizePx = spToPx(chosenSp);
            cachedSealH = sealH;
            cachedSealGap = sealGap;
            cachedSealOnNewLine = sealNewLine;
            fillPaint.setTextSize(cachedTextSizePx);
            strokePaint.setTextSize(cachedTextSizePx);
            strokePaint.setStrokeWidth(Math.max(1.0f, 1.25f * density));
            shadowPaint.setTextSize(cachedTextSizePx);

            float totalW = maxLineW;
            if (!cachedSeal.isEmpty()) {
                totalW =
                        cachedSealOnNewLine
                                ? Math.max(maxLineW, sealW)
                                : Math.max(maxLineW, lastLineW + 10f * density + sealW);
            }

            int measuredW = Math.min(availW, Math.max(1, Math.round(totalW + padX * 2f)));
            int measuredH = Math.max(1, Math.round(totalH));
            if (maxTextHeightPx > 0) {
                measuredH = Math.min(maxTextHeightPx, measuredH);
            }
            setMeasuredDimension(measuredW, measuredH);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            if (cachedLines.length == 0) return;
            float density = Math.max(1f, getResources().getDisplayMetrics().density);
            int h = Math.max(1, getHeight());
            if (cachedShaderH != h || cachedVariant != styleVariant) {
                cachedShaderH = h;
                cachedVariant = styleVariant;
                int[] colors =
                        styleVariant == STYLE_WARM_JADE
                                ? new int[] {0xfff7fcf9, 0xffd7efe5, 0xff9ec7b7}
                                : new int[] {0xfffff8e1, 0xfff5dc9b, 0xffd4a94d};
                fillPaint.setShader(
                        new LinearGradient(
                                0f,
                                0f,
                                0f,
                                h,
                                colors,
                                new float[] {0f, 0.54f, 1f},
                                Shader.TileMode.CLAMP));
            }

            Paint.FontMetrics fm = fillPaint.getFontMetrics();
            float padX = 2f * density;
            float baseline = -fm.ascent + 1.5f * density;
            float lastBaseline = baseline;
            float lastLineW = 0f;

            for (int i = 0; i < cachedLines.length; i++) {
                String line = cachedLines[i];
                float y = baseline + i * cachedLineHeight;
                lastBaseline = y;
                lastLineW = fillPaint.measureText(line);
                canvas.drawText(line, padX + 1.5f * density, y + 3.0f * density, shadowPaint);
                canvas.drawText(line, padX, y, strokePaint);
                canvas.drawText(line, padX, y, fillPaint);
            }

            // Subtle cinema-poster gold/jade hairline ornament under fallback title
            float barW =
                    Math.min(Math.max(54f * density, lastLineW * 0.44f), getWidth() - padX * 2f);
            float barY = lastBaseline + Math.max(2f * density, fm.descent * 0.52f);
            if (barW > 20f && barY + 2f * density < getHeight()) {
                int barStart = styleVariant == STYLE_WARM_JADE ? 0xc8a7d8c5 : 0xd8f2d282;
                int barEnd = styleVariant == STYLE_WARM_JADE ? 0x00a7d8c5 : 0x00d4a94d;
                ornamentPaint.setShader(
                        new LinearGradient(
                                padX,
                                barY,
                                padX + barW,
                                barY,
                                new int[] {barStart, barEnd},
                                new float[] {0f, 1f},
                                Shader.TileMode.CLAMP));
                canvas.drawRect(
                        padX,
                        barY,
                        padX + barW,
                        barY + Math.max(1.5f, 1.6f * density),
                        ornamentPaint);
            }

            if (!cachedSeal.isEmpty()) {
                float sealW = sealTextPaint.measureText(cachedSeal) + 14f * density;
                float sealH = cachedSealH > 0f ? cachedSealH : 20f * density;
                float sealGap = cachedSealGap > 0f ? cachedSealGap : 4f * density;
                float sx = cachedSealOnNewLine ? padX : (padX + lastLineW + 10f * density);
                float sy =
                        cachedSealOnNewLine
                                ? (lastBaseline + fm.descent + sealGap)
                                : (lastBaseline - sealH * 0.82f);
                sealRect.set(sx, sy, sx + sealW, sy + sealH);
                int accent = styleVariant == STYLE_WARM_JADE ? 0xffa7d8c5 : 0xffe8c674;
                sealFillPaint.setColor(0x9610141c);
                sealStrokePaint.setColor(
                        Color.argb(
                                175, Color.red(accent), Color.green(accent), Color.blue(accent)));
                sealStrokePaint.setStrokeWidth(Math.max(1f, 1.1f * density));
                float corner = 4f * density;
                canvas.drawRoundRect(sealRect, corner, corner, sealFillPaint);
                canvas.drawRoundRect(sealRect, corner, corner, sealStrokePaint);

                sealTextPaint.setColor(accent);
                Paint.FontMetrics sfm = sealTextPaint.getFontMetrics();
                float textY = sealRect.centerY() - (sfm.ascent + sfm.descent) * 0.5f;
                canvas.drawText(cachedSeal, sx + 7f * density, textY, sealTextPaint);
            }
        }
    }
}
