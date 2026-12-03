package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.LruCache;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Zero-config transparent PNG ClearLogo resolver & pixel-level QA engine.
 *
 * <p>Resolves genuine transparent title ClearLogos without requiring any third-party API key:
 *
 * <ul>
 *   <li>Tier 0: {@link SeriesScrapeStore} manual override and Emby/Jellyfin {@code /Images/Logo}.
 *   <li>Tier 1 (Default Key-Free Primary): Bing China transparent PNG search ({@code
 *       photo-transparent}) guarded by strict caption/watermark filtering and pixel-level alpha +
 *       checkerboard + aspect-ratio + stroke-density QA + automatic transparent-margin cropping.
 *   <li>Tier 2 (Optional Enhancement): TMDB {@code images.logos} when a user-supplied TMDB Key is
 *       configured.
 * </ul>
 *
 * <p>Persists validated &amp; trimmed ClearLogos locally as lossless {@code tv_clearlogo_v2_*.png}
 * files preserving full {@code ARGB_8888} alpha, backed by dedicated memory caches, a 5-minute
 * negative cache (never poisoned on cancellation/transient errors), and {@link SingleFlight}
 * deduplication so Home and Detail pages never lock out an empty logo URL.
 */
final class TvClearLogoResolver {
    static final int MIN_LOGO_WIDTH = 140;
    static final int MIN_LOGO_HEIGHT = 36;
    static final float MIN_BORDER_TRANSPARENT_RATIO = 0.85f;
    static final float MIN_TRIMMED_ASPECT_RATIO = 1.30f;
    static final float MAX_TRIMMED_ASPECT_RATIO = 7.20f;
    static final float MIN_STROKE_RATIO = 0.05f;
    static final float MAX_STROKE_RATIO = 0.72f;
    static final float DARK_INK_LUMA_THRESHOLD = 0.30f;
    static final long NEGATIVE_TTL_MS = 5L * 60L * 1000L;
    private static final int MAX_LOGO_BYTES = 4 * 1024 * 1024;
    private static final int LOGO_BITMAP_CACHE_MAX_BYTES = 4 * 1024 * 1024;

    private static final String DESKTOP_CHROME_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

    private static final Pattern BING_CARD_ATTR_PATTERN =
            Pattern.compile(
                    "m=(?:\"(\\{[^\"<>]*?\\})\"|'(\\{[^'<>]*?\\})'|&quot;(\\{[^\"<>]*?\\})&quot;)");
    private static final Pattern BING_T_ESCAPED_PATTERN =
            Pattern.compile("&quot;t&quot;\\s*:\\s*&quot;([^&]{1,160})&quot;");
    private static final Pattern BING_T_RAW_PATTERN =
            Pattern.compile("\"t\"\\s*:\\s*\"([^\"\\\\]{1,160})\"");
    private static final Pattern BING_MURL_ESCAPED_PATTERN =
            Pattern.compile("&quot;murl&quot;\\s*:\\s*&quot;(https?://[^&\"']+)&quot;");
    private static final Pattern BING_MURL_RAW_PATTERN =
            Pattern.compile("\"murl\"\\s*:\\s*\"(https?://[^\"'\\\\]+)\"");
    private static final Pattern BING_OIP_PATTERN =
            Pattern.compile("OIP(?:-C)?\\.([A-Za-z0-9_-]+)");
    private static final Pattern PORTRAIT_OIP_SUFFIX = Pattern.compile("Ha[KNLMP][A-Za-z0-9]$");
    private static final Pattern BOOK_QUOTE_PATTERN = Pattern.compile("《([^》]{1,28})》");
    private static final Pattern REJECTED_WATERMARK_PATTERN =
            Pattern.compile(
                    "(?i)(?:CCTV|央视|卫视|爱奇艺|腾讯视频|优酷|芒果|哔哩哔哩|bilibili|台标|频道|"
                            + "头像|表情包|壁纸|素材|模板|千图|昵图|包图|花瓣|站酷|千库|摄图|设图|稿定|"
                            + "图怪兽|手抄报|PPT|水印|二维码|公众号|自拍|周边|手游|海报设计|展板|易拉宝|"
                            + "英文logo|英文片名|英文标题|english\\s+logo)");
    private static final Pattern LOGO_HINT_PATTERN =
            Pattern.compile("(?i)(?:logo|片名|剧名|标题|艺术字|透明|png|免抠|官宣|字标)");

    static final class ClearLogoInspection {
        final boolean valid;
        final String rejectReason;
        final float borderTransparentRatio;
        final boolean checkerboardDetected;
        final int trimLeft;
        final int trimTop;
        final int trimRight;
        final int trimBottom;
        final int contentWidth;
        final int contentHeight;
        final float trimmedAspectRatio;
        final float strokeRatio;
        final float avgInkLuma;
        final boolean darkInk;

        ClearLogoInspection(
                boolean valid,
                String rejectReason,
                float borderTransparentRatio,
                boolean checkerboardDetected,
                int trimLeft,
                int trimTop,
                int trimRight,
                int trimBottom,
                int contentWidth,
                int contentHeight,
                float trimmedAspectRatio,
                float strokeRatio,
                float avgInkLuma,
                boolean darkInk) {
            this.valid = valid;
            this.rejectReason = rejectReason == null ? "" : rejectReason;
            this.borderTransparentRatio = borderTransparentRatio;
            this.checkerboardDetected = checkerboardDetected;
            this.trimLeft = trimLeft;
            this.trimTop = trimTop;
            this.trimRight = trimRight;
            this.trimBottom = trimBottom;
            this.contentWidth = contentWidth;
            this.contentHeight = contentHeight;
            this.trimmedAspectRatio = trimmedAspectRatio;
            this.strokeRatio = strokeRatio;
            this.avgInkLuma = avgInkLuma;
            this.darkInk = darkInk;
        }

        static ClearLogoInspection rejected(
                String reason, float borderRatio, boolean checkerboard) {
            return new ClearLogoInspection(
                    false, reason, borderRatio, checkerboard, 0, 0, -1, -1, 0, 0, 0f, 0f, 1f, false);
        }
    }

    private static final LruCache<String, String> LOGO_URI_CACHE = new LruCache<>(192);
    private static final LruCache<String, Bitmap> LOGO_BITMAP_CACHE =
            new LruCache<String, Bitmap>(LOGO_BITMAP_CACHE_MAX_BYTES) {
                @Override
                protected int sizeOf(String key, Bitmap value) {
                    if (value == null || value.isRecycled()) return 1;
                    return Math.max(1, value.getByteCount());
                }
            };
    private static final ConcurrentHashMap<String, Long> LOGO_NEGATIVE_UNTIL =
            new ConcurrentHashMap<>();
    private static final SingleFlight<String> LOGO_IN_FLIGHT = new SingleFlight<>();
    static final ExecutorService LOGO_POOL = createLogoPool();

    private static ExecutorService createLogoPool() {
        ThreadPoolExecutor pool =
                new ThreadPoolExecutor(
                        6,
                        6,
                        20L,
                        TimeUnit.SECONDS,
                        new LinkedBlockingQueue<Runnable>(),
                        r -> {
                            Thread t =
                                    new Thread(
                                            () -> {
                                                try {
                                                    android.os.Process.setThreadPriority(
                                                            android.os.Process
                                                                    .THREAD_PRIORITY_BACKGROUND);
                                                } catch (Throwable ignored) {
                                                }
                                                r.run();
                                            },
                                            "tv-clearlogo-resolver");
                            t.setDaemon(true);
                            return t;
                        });
        pool.allowCoreThreadTimeOut(true);
        return pool;
    }

    private TvClearLogoResolver() {}

    static String logoCacheKey(String cleanTitle, String cleanYear) {
        String t = cleanTitle == null ? "" : cleanTitle.trim();
        String y = cleanYear == null ? "" : cleanYear.trim();
        return (t + "#" + y).toLowerCase(Locale.ROOT);
    }

    static String logoDiskFileName(String cacheKey) {
        return "tv_clearlogo_v3_" + Integer.toHexString(cacheKey.hashCode()) + ".png";
    }

    static void clearCache() {
        LOGO_URI_CACHE.evictAll();
        LOGO_BITMAP_CACHE.evictAll();
        LOGO_NEGATIVE_UNTIL.clear();
    }

    static void trimMemory(int level) {
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW
                || level >= android.content.ComponentCallbacks2.TRIM_MEMORY_MODERATE) {
            LOGO_BITMAP_CACHE.evictAll();
        } else if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            LOGO_BITMAP_CACHE.trimToSize(LOGO_BITMAP_CACHE_MAX_BYTES / 2);
        }
    }

    static void evictClearLogoCache(
            Context context, String title, String year, String matchedTitle) {
        LOGO_URI_CACHE.evictAll();
        LOGO_BITMAP_CACHE.evictAll();
        LOGO_NEGATIVE_UNTIL.clear();
        if (context == null) return;
        File cacheDir = null;
        try {
            cacheDir = context.getCacheDir();
        } catch (Throwable ignored) {
        }
        if (cacheDir == null) return;
        String cleanYear = extractFourDigitYear(year);
        String[] titles = {title, matchedTitle};
        for (String raw : titles) {
            String clean = ImmersivePoster.normalizeTitleForBackdrop(raw);
            if (clean.isEmpty()) continue;
            String[] keys =
                    cleanYear.isEmpty()
                            ? new String[] {logoCacheKey(clean, "")}
                            : new String[] {logoCacheKey(clean, cleanYear), logoCacheKey(clean, "")};
            for (String key : keys) {
                try {
                    File f = new File(cacheDir, logoDiskFileName(key));
                    if (f.isFile()) f.delete();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    static boolean isNegativeCached(String cleanTitle, String cleanYear) {
        String key = logoCacheKey(cleanTitle, cleanYear);
        Long until = LOGO_NEGATIVE_UNTIL.get(key);
        if (until == null) return false;
        if (until.longValue() > System.currentTimeMillis()) return true;
        LOGO_NEGATIVE_UNTIL.remove(key, until);
        return false;
    }

    static void recordNegative(String cleanTitle, String cleanYear) {
        String key = logoCacheKey(cleanTitle, cleanYear);
        if (LOGO_NEGATIVE_UNTIL.size() > 256) LOGO_NEGATIVE_UNTIL.clear();
        LOGO_NEGATIVE_UNTIL.put(key, Long.valueOf(System.currentTimeMillis() + NEGATIVE_TTL_MS));
    }

    static void rememberExternalLogoUrl(String cleanTitle, String cleanYear, String logoUrl) {
        if (cleanTitle == null || cleanTitle.trim().isEmpty()
                || logoUrl == null || logoUrl.trim().isEmpty()) {
            return;
        }
        String key = logoCacheKey(cleanTitle, cleanYear);
        LOGO_URI_CACHE.put(key, logoUrl.trim());
        LOGO_NEGATIVE_UNTIL.remove(key);
    }

    static void rememberCachedLogoBitmap(String uriOrKey, Bitmap bmp) {
        if (uriOrKey == null || uriOrKey.trim().isEmpty() || bmp == null || bmp.isRecycled()) {
            return;
        }
        LOGO_BITMAP_CACHE.put(uriOrKey.trim(), bmp);
    }

    /**
     * Persists a trusted external ClearLogo (e.g. TMDB or Emby) as a trimmed lossless local PNG so
     * subsequent opens & app restarts render it in &lt;5ms without waiting on network I/O.
     */
    static void cacheExternalLogoAsync(
            final Context ctx,
            final String cleanTitle,
            final String cleanYear,
            final String logoUrl) {
        if (ctx == null
                || cleanTitle == null
                || cleanTitle.trim().isEmpty()
                || logoUrl == null
                || logoUrl.trim().isEmpty()) {
            return;
        }
        final String trimmedUrl = logoUrl.trim();
        if (trimmedUrl.startsWith("file:")) return;
        final String cacheKey = logoCacheKey(cleanTitle, cleanYear);
        final Context appCtx = ctx.getApplicationContext() != null ? ctx.getApplicationContext() : ctx;
        try {
            File cacheDir = appCtx.getCacheDir();
            if (cacheDir != null) {
                File existing = new File(cacheDir, logoDiskFileName(cacheKey));
                if (existing.isFile() && existing.length() > 512L) {
                    String fileUri = toCanonicalFileUri(existing);
                    if (!fileUri.isEmpty()) {
                        LOGO_URI_CACHE.put(cacheKey, fileUri);
                    }
                    return;
                }
            }
        } catch (Throwable ignored) {
        }
        LOGO_POOL.execute(
                () -> {
                    try {
                        byte[] bytes =
                                TvTmdbArtworkClient.fetchImageBytes(appCtx, trimmedUrl, 2200, 2800);
                        Bitmap decoded = decodeArgb8888Bounded(bytes, 1080, 360);
                        if (decoded == null) return;
                        Bitmap trimmed = trimTransparentMarginsIfNeeded(decoded);
                        if (trimmed != decoded) decoded.recycle();
                        LOGO_BITMAP_CACHE.put(trimmedUrl, trimmed);
                        String saved = persistTrimmedLogoPng(appCtx, cacheKey, trimmed);
                        if (!saved.isEmpty()) {
                            LOGO_BITMAP_CACHE.put(saved, trimmed);
                            LOGO_URI_CACHE.put(cacheKey, saved);
                            LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                            ImmersivePoster.mergeResolvedLogoIntoBundle(
                                    cleanTitle, cleanYear, saved);
                        }
                    } catch (Throwable ignored) {
                    }
                });
    }

    static Bitmap peekCachedLogoBitmap(String uriOrKey) {
        if (uriOrKey == null || uriOrKey.trim().isEmpty()) return null;
        Bitmap bmp = LOGO_BITMAP_CACHE.get(uriOrKey.trim());
        if (bmp != null && !bmp.isRecycled()) return bmp;
        return null;
    }

    private static String toCanonicalFileUri(File file) {
        if (file == null) return "";
        String path = file.getAbsolutePath();
        if (path == null || path.isEmpty()) return "";
        if (!path.startsWith("/")) path = "/" + path;
        return "file://" + path;
    }

    static String peekCachedLogoUrl(Context context, String cleanTitle, String cleanYear) {
        if (cleanTitle == null || cleanTitle.trim().isEmpty()) return "";
        String key = logoCacheKey(cleanTitle, cleanYear);
        String mem = LOGO_URI_CACHE.get(key);
        if (mem != null && !mem.isEmpty()) {
            if (!mem.startsWith("file:") || isExistingFileUri(mem)) {
                return mem;
            }
            LOGO_URI_CACHE.remove(key);
        }
        if (cleanYear != null && !cleanYear.isEmpty()) {
            String noYearKey = logoCacheKey(cleanTitle, "");
            String memNoYear = LOGO_URI_CACHE.get(noYearKey);
            if (memNoYear != null && !memNoYear.isEmpty()) {
                if (!memNoYear.startsWith("file:") || isExistingFileUri(memNoYear)) {
                    return memNoYear;
                }
                LOGO_URI_CACHE.remove(noYearKey);
            }
        } else {
            String prefix = (cleanTitle.trim() + "#").toLowerCase(Locale.ROOT);
            for (java.util.Map.Entry<String, String> entry : LOGO_URI_CACHE.snapshot().entrySet()) {
                String k = entry.getKey();
                String v = entry.getValue();
                if (k != null
                        && k.startsWith(prefix)
                        && v != null
                        && !v.isEmpty()
                        && (!v.startsWith("file:") || isExistingFileUri(v))) {
                    return v;
                }
            }
        }
        if (context == null) return "";
        File cacheDir = null;
        try {
            cacheDir = context.getCacheDir();
        } catch (Throwable ignored) {
        }
        if (cacheDir == null) return "";
        File disk = new File(cacheDir, logoDiskFileName(key));
        if (disk.isFile() && disk.length() > 256L) {
            String uri = toCanonicalFileUri(disk);
            LOGO_URI_CACHE.put(key, uri);
            return uri;
        }
        if (cleanYear != null && !cleanYear.isEmpty()) {
            String noYearKey = logoCacheKey(cleanTitle, "");
            File diskNoYear = new File(cacheDir, logoDiskFileName(noYearKey));
            if (diskNoYear.isFile() && diskNoYear.length() > 256L) {
                String uri = toCanonicalFileUri(diskNoYear);
                LOGO_URI_CACHE.put(noYearKey, uri);
                return uri;
            }
        }
        return "";
    }

    private static boolean isExistingFileUri(String uriStr) {
        try {
            File f = new File(new java.net.URI(uriStr));
            return f.isFile() && f.length() > 256L;
        } catch (Throwable ignored) {
            return false;
        }
    }

    // -------------------------------------------------------------------------
    // Pure Pixel-Level ClearLogo Inspection, Checkerboard QA, Auto-Trim, Dark-Ink
    // -------------------------------------------------------------------------

    static ClearLogoInspection inspectClearLogoPixels(int[] pixels, int w, int h) {
        if (pixels == null || w < MIN_LOGO_WIDTH || h < MIN_LOGO_HEIGHT || pixels.length < w * h) {
            return ClearLogoInspection.rejected("too_small", 0f, false);
        }

        final int cornerW = Math.min(8, Math.max(1, w / 10));
        final int cornerH = Math.min(8, Math.max(1, h / 10));
        int borderTotal = 0;
        int borderTransparent = 0;

        for (int y = 0; y < h; y++) {
            boolean outerY = (y < 4 || y >= h - 4);
            boolean cornerY = (y < cornerH || y >= h - cornerH);
            if (!outerY && !cornerY) {
                // Only left/right 4px perimeter columns on middle rows
                int row = y * w;
                for (int x = 0; x < 4; x++) {
                    borderTotal++;
                    if (((pixels[row + x] >>> 24) & 0xff) <= 24) borderTransparent++;
                }
                for (int x = w - 4; x < w; x++) {
                    borderTotal++;
                    if (((pixels[row + x] >>> 24) & 0xff) <= 24) borderTransparent++;
                }
            } else {
                int row = y * w;
                for (int x = 0; x < w; x++) {
                    boolean inOuter = outerY || x < 4 || x >= w - 4;
                    boolean inCorner = cornerY && (x < cornerW || x >= w - cornerW);
                    if (inOuter || inCorner) {
                        borderTotal++;
                        if (((pixels[row + x] >>> 24) & 0xff) <= 24) borderTransparent++;
                    }
                }
            }
        }

        float borderTransparentRatio =
                borderTotal > 0 ? (borderTransparent / (float) borderTotal) : 0f;
        boolean checkerboard = detectCheckerboardPixels(pixels, w, h);
        if (checkerboard) {
            return ClearLogoInspection.rejected("checkerboard", borderTransparentRatio, true);
        }
        if (borderTransparentRatio < MIN_BORDER_TRANSPARENT_RATIO) {
            return ClearLogoInspection.rejected("opaque_border", borderTransparentRatio, false);
        }

        int minX = w;
        int minY = h;
        int maxX = -1;
        int maxY = -1;
        for (int y = 0; y < h; y++) {
            int row = y * w;
            for (int x = 0; x < w; x++) {
                int alpha = (pixels[row + x] >>> 24) & 0xff;
                if (alpha > 24) {
                    if (x < minX) minX = x;
                    if (x > maxX) maxX = x;
                    if (y < minY) minY = y;
                    if (y > maxY) maxY = y;
                }
            }
        }
        if (maxX < minX || maxY < minY) {
            return ClearLogoInspection.rejected("empty", borderTransparentRatio, false);
        }

        int contentW = maxX - minX + 1;
        int contentH = maxY - minY + 1;
        if (contentW < MIN_LOGO_WIDTH || contentH < MIN_LOGO_HEIGHT) {
            return new ClearLogoInspection(
                    false,
                    "trimmed_too_small",
                    borderTransparentRatio,
                    false,
                    minX,
                    minY,
                    maxX,
                    maxY,
                    contentW,
                    contentH,
                    contentW / (float) Math.max(1, contentH),
                    0f,
                    1f,
                    false);
        }

        float trimmedAr = contentW / (float) contentH;
        if (trimmedAr < MIN_TRIMMED_ASPECT_RATIO || trimmedAr > MAX_TRIMMED_ASPECT_RATIO) {
            return new ClearLogoInspection(
                    false,
                    "bad_aspect_ratio",
                    borderTransparentRatio,
                    false,
                    minX,
                    minY,
                    maxX,
                    maxY,
                    contentW,
                    contentH,
                    trimmedAr,
                    0f,
                    1f,
                    false);
        }

        int strokePixels = 0;
        int opaqueInkPixels = 0;
        double lumaSum = 0.0d;
        for (int y = minY; y <= maxY; y++) {
            int row = y * w;
            for (int x = minX; x <= maxX; x++) {
                int argb = pixels[row + x];
                int alpha = (argb >>> 24) & 0xff;
                if (alpha > 40) {
                    strokePixels++;
                    if (alpha > 80) {
                        int r = (argb >>> 16) & 0xff;
                        int g = (argb >>> 8) & 0xff;
                        int b = argb & 0xff;
                        lumaSum += (0.299d * r + 0.587d * g + 0.114d * b) / 255.0d;
                        opaqueInkPixels++;
                    }
                }
            }
        }

        float strokeRatio = strokePixels / (float) Math.max(1, contentW * contentH);
        float avgLuma = opaqueInkPixels > 0 ? (float) (lumaSum / opaqueInkPixels) : 1.0f;
        boolean darkInk = opaqueInkPixels > 0 && avgLuma < DARK_INK_LUMA_THRESHOLD;

        if (strokeRatio < MIN_STROKE_RATIO || strokeRatio > MAX_STROKE_RATIO) {
            return new ClearLogoInspection(
                    false,
                    "bad_stroke_density",
                    borderTransparentRatio,
                    false,
                    minX,
                    minY,
                    maxX,
                    maxY,
                    contentW,
                    contentH,
                    trimmedAr,
                    strokeRatio,
                    avgLuma,
                    darkInk);
        }

        return new ClearLogoInspection(
                true,
                "",
                borderTransparentRatio,
                false,
                minX,
                minY,
                maxX,
                maxY,
                contentW,
                contentH,
                trimmedAr,
                strokeRatio,
                avgLuma,
                darkInk);
    }

    /**
     * Classifies an ARGB pixel for fake-transparent checkerboard detection: {@code 1} = neutral
     * light gray ([180..220]), {@code 2} = neutral near-white ([235..255]), {@code 0} = other or
     * transparent.
     */
    private static int classifyCheckerTone(int argb) {
        int a = (argb >>> 24) & 0xff;
        if (a <= 24) return 0;
        int r = (argb >>> 16) & 0xff;
        int g = (argb >>> 8) & 0xff;
        int b = argb & 0xff;
        int maxC = Math.max(r, Math.max(g, b));
        int minC = Math.min(r, Math.min(g, b));
        if ((maxC - minC) > 18) return 0;
        int avg = (r + g + b) / 3;
        if (avg >= 235) return 2;
        if (avg >= 180 && avg <= 220) return 1;
        return 0;
    }

    static boolean detectCheckerboardPixels(int[] pixels, int w, int h) {
        if (pixels == null || w < 16 || h < 16 || pixels.length < w * h) return false;
        int rowStep = Math.max(1, h / 32);
        int colStep = Math.max(1, w / 48);

        int totalGray = 0;
        int totalWhite = 0;
        int totalOpaque = 0;
        int alternatingRows = 0;
        int borderAlternatingLines = 0;

        for (int y = 0; y < h; y += rowStep) {
            int row = y * w;
            int prevTone = 0;
            int prevRunLen = 0;
            int curTone = 0;
            int curRunLen = 0;
            int transitions = 0;

            for (int x = 0; x < w; x++) {
                int argb = pixels[row + x];
                if (((argb >>> 24) & 0xff) > 24) totalOpaque++;
                int tone = classifyCheckerTone(argb);
                if (tone == 1) totalGray++;
                else if (tone == 2) totalWhite++;

                if (tone == curTone) {
                    curRunLen++;
                } else {
                    if (curTone != 0
                            && prevTone != 0
                            && curTone != prevTone
                            && curRunLen >= 2
                            && curRunLen <= 48
                            && prevRunLen >= 2
                            && prevRunLen <= 48) {
                        transitions++;
                    }
                    if (curTone != 0) {
                        prevTone = curTone;
                        prevRunLen = curRunLen;
                    } else if (tone == 0) {
                        prevTone = 0;
                        prevRunLen = 0;
                    }
                    curTone = tone;
                    curRunLen = 1;
                }
            }
            if (curTone != 0
                    && prevTone != 0
                    && curTone != prevTone
                    && curRunLen >= 2
                    && curRunLen <= 48
                    && prevRunLen >= 2
                    && prevRunLen <= 48) {
                transitions++;
            }
            if (transitions >= 3) {
                alternatingRows++;
                if (y < 4 || y >= h - 4) borderAlternatingLines++;
            }
        }

        int alternatingCols = 0;
        int singleFlipCols = 0;
        for (int x = 0; x < w; x += colStep) {
            int prevTone = 0;
            int prevRunLen = 0;
            int curTone = 0;
            int curRunLen = 0;
            int transitions = 0;

            for (int y = 0; y < h; y++) {
                int tone = classifyCheckerTone(pixels[y * w + x]);
                if (tone == curTone) {
                    curRunLen++;
                } else {
                    if (curTone != 0
                            && prevTone != 0
                            && curTone != prevTone
                            && curRunLen >= 2
                            && curRunLen <= 48
                            && prevRunLen >= 2
                            && prevRunLen <= 48) {
                        transitions++;
                    }
                    if (curTone != 0) {
                        prevTone = curTone;
                        prevRunLen = curRunLen;
                    } else if (tone == 0) {
                        prevTone = 0;
                        prevRunLen = 0;
                    }
                    curTone = tone;
                    curRunLen = 1;
                }
            }
            if (curTone != 0
                    && prevTone != 0
                    && curTone != prevTone
                    && curRunLen >= 2
                    && curRunLen <= 48
                    && prevRunLen >= 2
                    && prevRunLen <= 48) {
                transitions++;
            }
            if (transitions >= 2) {
                alternatingCols++;
                if (x < 4 || x >= w - 4) borderAlternatingLines++;
            } else if (transitions >= 1) {
                singleFlipCols++;
            }
        }

        if (borderAlternatingLines >= 2 && totalGray >= 16 && totalWhite >= 16) {
            return true;
        }
        if (totalGray < 24 || totalWhite < 24 || totalOpaque <= 0) {
            return false;
        }
        float balance =
                Math.min(totalGray, totalWhite) / (float) Math.max(totalGray, totalWhite);
        float checkerShare = (totalGray + totalWhite) / (float) totalOpaque;
        if (alternatingRows >= 3
                && alternatingCols >= 3
                && balance >= 0.20f
                && checkerShare >= 0.20f) {
            return true;
        }
        return alternatingRows >= 6
                && (alternatingCols + singleFlipCols) >= 6
                && balance >= 0.30f
                && checkerShare >= 0.45f;
    }

    static boolean isDarkInkPixels(int[] pixels, int w, int h) {
        if (pixels == null || w <= 0 || h <= 0 || pixels.length < w * h) return false;
        int opaqueCount = 0;
        double lumaSum = 0.0d;
        int step = (w * h > 160_000) ? 2 : 1;
        for (int y = 0; y < h; y += step) {
            int row = y * w;
            for (int x = 0; x < w; x += step) {
                int argb = pixels[row + x];
                int alpha = (argb >>> 24) & 0xff;
                if (alpha > 80) {
                    int r = (argb >>> 16) & 0xff;
                    int g = (argb >>> 8) & 0xff;
                    int b = argb & 0xff;
                    lumaSum += (0.299d * r + 0.587d * g + 0.114d * b) / 255.0d;
                    opaqueCount++;
                }
            }
        }
        return opaqueCount > 0 && (lumaSum / opaqueCount) < DARK_INK_LUMA_THRESHOLD;
    }

    static boolean isDarkInkBitmap(Bitmap bmp) {
        if (bmp == null || bmp.isRecycled()) return false;
        int w = bmp.getWidth();
        int h = bmp.getHeight();
        if (w <= 0 || h <= 0) return false;
        try {
            int[] pixels = new int[w * h];
            bmp.getPixels(pixels, 0, w, 0, 0, w, h);
            return isDarkInkPixels(pixels, w, h);
        } catch (Throwable ignored) {
            return false;
        }
    }

    static Bitmap validateAndTrimClearLogo(Bitmap decoded) {
        if (decoded == null || decoded.isRecycled()) return null;
        int w = decoded.getWidth();
        int h = decoded.getHeight();
        if (w < MIN_LOGO_WIDTH || h < MIN_LOGO_HEIGHT) return null;
        try {
            int[] pixels = new int[w * h];
            decoded.getPixels(pixels, 0, w, 0, 0, w, h);
            ClearLogoInspection qa = inspectClearLogoPixels(pixels, w, h);
            if (!qa.valid) return null;
            if (qa.trimLeft == 0 && qa.trimTop == 0 && qa.contentWidth == w && qa.contentHeight == h) {
                return decoded;
            }
            return Bitmap.createBitmap(
                    decoded, qa.trimLeft, qa.trimTop, qa.contentWidth, qa.contentHeight);
        } catch (Throwable ignored) {
            return null;
        }
    }

    /**
     * Tightly trims excess transparent margins from an already-trusted transparent logo bitmap
     * (e.g. TMDB or Emby ClearLogo) for flush left-edge alignment, without rejecting valid images.
     */
    static Bitmap trimTransparentMarginsIfNeeded(Bitmap decoded) {
        if (decoded == null || decoded.isRecycled()) return decoded;
        int w = decoded.getWidth();
        int h = decoded.getHeight();
        if (w < 32 || h < 16 || w * h > 2_000_000) return decoded;
        try {
            int[] pixels = new int[w * h];
            decoded.getPixels(pixels, 0, w, 0, 0, w, h);
            int minX = w;
            int minY = h;
            int maxX = -1;
            int maxY = -1;
            for (int y = 0; y < h; y++) {
                int row = y * w;
                for (int x = 0; x < w; x++) {
                    if (((pixels[row + x] >>> 24) & 0xff) > 24) {
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        if (y > maxY) maxY = y;
                    }
                }
            }
            if (maxX < minX || maxY < minY) return decoded;
            int cw = maxX - minX + 1;
            int ch = maxY - minY + 1;
            if (cw < 24 || ch < 12) return decoded;
            int trimPadX = minX + (w - 1 - maxX);
            int trimPadY = minY + (h - 1 - maxY);
            if (trimPadX <= 4 && trimPadY <= 4) return decoded;
            Bitmap cropped = Bitmap.createBitmap(decoded, minX, minY, cw, ch);
            if (cropped != null && cropped != decoded) {
                return cropped;
            }
            return decoded;
        } catch (Throwable ignored) {
            return decoded;
        }
    }

    // -------------------------------------------------------------------------
    // Bing China Transparent PNG Candidate Parser (Pure JVM Testable)
    // -------------------------------------------------------------------------

    static boolean isAllowedArtworkCdnHost(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return false;
        try {
            String host = new URL(rawUrl.trim()).getHost();
            if (host == null) return false;
            String lower = host.toLowerCase(Locale.ROOT);
            return lower.equals("tse1-mm.cn.bing.net")
                    || lower.equals("tse2-mm.cn.bing.net")
                    || lower.equals("tse3-mm.cn.bing.net")
                    || lower.equals("tse4-mm.cn.bing.net")
                    || lower.equals("img1.doubanio.com")
                    || lower.equals("img2.doubanio.com")
                    || lower.equals("img3.doubanio.com")
                    || lower.equals("i0.hdslb.com")
                    || lower.equals("i1.hdslb.com")
                    || lower.equals("i2.hdslb.com")
                    || lower.equals("lain.bgm.tv")
                    || lower.equals("image.tmdb.org");
        } catch (Exception ignored) {
            return false;
        }
    }

    static boolean isPersonOrAvatarImageUrl(String rawUrl) {
        if (rawUrl == null || rawUrl.isEmpty()) return false;
        String lower = rawUrl.trim().toLowerCase(Locale.ROOT);
        return lower.contains("/view/personage/")
                || lower.contains("/personage/")
                || lower.contains("/view/celebrity/")
                || lower.contains("/celebrity/")
                || lower.contains("/avatar/")
                || lower.contains("/icon/u")
                || lower.contains("lain.bgm.tv/pic/crt/")
                || lower.contains("lain.bgm.tv/pic/user/")
                || lower.contains("huya.com")
                || lower.contains("douyucdn.cn");
    }

    static String normalizeCandidateImageUrl(String rawUrl) {
        if (rawUrl == null) return "";
        String url = rawUrl.trim().replace("\\/", "/");
        if (url.isEmpty()) return "";
        if (url.startsWith("//")) url = "https:" + url;
        if (url.contains("img9.doubanio.com")) {
            url = url.replace("img9.doubanio.com", "img3.doubanio.com");
        }
        return url;
    }

    static List<String> parseBingClearLogoCandidates(String html, String targetTitle) {
        List<String> out = new ArrayList<>();
        if (html == null || html.isEmpty() || targetTitle == null || targetTitle.trim().isEmpty()) {
            return out;
        }
        String cleanTitle = ImmersivePoster.normalizeTitleForBackdrop(targetTitle);
        if (cleanTitle.isEmpty()) return out;
        String normTarget = ImmersivePoster.normalizeForStrictCompare(cleanTitle);
        String strippedBase = TvTmdbArtworkClient.stripSeasonQualifier(cleanTitle);
        String normBase = ImmersivePoster.normalizeForStrictCompare(strippedBase);
        if (normTarget.isEmpty() && normBase.isEmpty()) return out;

        Set<String> prioritized = new LinkedHashSet<>();
        Set<String> secondary = new LinkedHashSet<>();

        Matcher cm = BING_CARD_ATTR_PATTERN.matcher(html);
        while (cm.find()) {
            String cardAttr = cm.group(1);
            if (cardAttr == null) cardAttr = cm.group(2);
            if (cardAttr == null) cardAttr = cm.group(3);
            if (cardAttr == null || cardAttr.isEmpty()) continue;

            String caption = extractBingAttrField(cardAttr, BING_T_ESCAPED_PATTERN, BING_T_RAW_PATTERN);
            if (caption.isEmpty()) continue;
            if (!matchesClearLogoCaption(caption, cleanTitle, normTarget, normBase)) {
                continue;
            }

            String rawMurl =
                    normalizeCandidateImageUrl(
                            extractBingAttrField(
                                    cardAttr, BING_MURL_ESCAPED_PATTERN, BING_MURL_RAW_PATTERN));
            if (!rawMurl.isEmpty() && isPersonOrAvatarImageUrl(rawMurl)) {
                continue;
            }

            boolean hasLogoHint = LOGO_HINT_PATTERN.matcher(caption).find();
            Set<String> bucket = hasLogoHint ? prioritized : secondary;

            Matcher oipMatcher = BING_OIP_PATTERN.matcher(cardAttr);
            if (oipMatcher.find()) {
                String fullId = oipMatcher.group(0);
                String coreId = oipMatcher.group(1);
                if (coreId != null && !PORTRAIT_OIP_SUFFIX.matcher(coreId).find()) {
                    bucket.add("https://tse1-mm.cn.bing.net/th/id/" + fullId + "?o=7&pid=1.7");
                }
            }

            if (!rawMurl.isEmpty()
                    && !rawMurl.toLowerCase(Locale.ROOT).endsWith(".svg")
                    && isAllowedArtworkCdnHost(rawMurl)) {
                bucket.add(rawMurl);
            }
        }

        Set<String> merged = new LinkedHashSet<>();
        merged.addAll(prioritized);
        merged.addAll(secondary);
        for (String u : merged) {
            out.add(u);
            if (out.size() >= 12) break;
        }
        return out;
    }

    private static String extractBingAttrField(String cardAttr, Pattern escaped, Pattern raw) {
        Matcher m = escaped.matcher(cardAttr);
        if (m.find()) {
            return unescapeHtmlBasic(m.group(1));
        }
        m = raw.matcher(cardAttr);
        if (m.find()) {
            return unescapeHtmlBasic(m.group(1));
        }
        return "";
    }

    private static String unescapeHtmlBasic(String raw) {
        if (raw == null) return "";
        return raw.replace("&amp;", "&")
                .replace("&quot;", "\"")
                .replace("&#39;", "'")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replaceAll("[\\u0000-\\u001f]", "")
                .trim();
    }

    static boolean matchesClearLogoCaption(
            String caption, String cleanTitle, String normTarget, String normBase) {
        if (caption == null || caption.trim().isEmpty()) return false;
        String cap = caption.trim();
        if (REJECTED_WATERMARK_PATTERN.matcher(cap).find()) {
            return false;
        }
        String normCap = ImmersivePoster.normalizeForStrictCompare(cap);
        if (normCap.isEmpty()) return false;

        boolean titleMatch =
                (!normTarget.isEmpty() && normCap.contains(normTarget))
                        || (!normBase.isEmpty() && normBase.length() >= 2 && normCap.contains(normBase));
        if (!titleMatch) {
            return false;
        }

        Matcher qm = BOOK_QUOTE_PATTERN.matcher(cap);
        boolean hasAnyQuote = false;
        boolean matchedQuote = false;
        boolean shortTitle = normTarget.length() <= 3;
        while (qm.find()) {
            String qt = qm.group(1);
            if (qt == null || qt.trim().isEmpty()) continue;
            hasAnyQuote = true;
            String normQt = ImmersivePoster.normalizeForStrictCompare(qt);
            String normQtBase =
                    ImmersivePoster.normalizeForStrictCompare(
                            TvTmdbArtworkClient.stripSeasonQualifier(qt));
            if (shortTitle) {
                if ((!normTarget.isEmpty()
                                && (normQt.equals(normTarget) || normQtBase.equals(normTarget)))
                        || (!normBase.isEmpty()
                                && normBase.length() >= 2
                                && (normQt.equals(normBase) || normQtBase.equals(normBase)))) {
                    matchedQuote = true;
                    break;
                }
            } else if ((!normTarget.isEmpty()
                            && (normQt.equals(normTarget)
                                    || normQt.contains(normTarget)
                                    || normTarget.contains(normQt)))
                    || (!normBase.isEmpty()
                            && normBase.length() >= 2
                            && (normQt.equals(normBase)
                                    || normQt.contains(normBase)
                                    || normBase.contains(normQt)))) {
                matchedQuote = true;
                break;
            }
        }
        if (hasAnyQuote && !matchedQuote) {
            return false;
        }

        // For very short 2-char Chinese titles, require explicit logo/title context or quotes
        if (cleanTitle.length() <= 2) {
            boolean quoted =
                    cap.contains("《" + cleanTitle + "》")
                            || cap.contains("「" + cleanTitle + "」")
                            || cap.contains("【" + cleanTitle + "】")
                            || cap.contains("\"" + cleanTitle + "\"");
            boolean hasLogoOrWorkCtx =
                    LOGO_HINT_PATTERN.matcher(cap).find()
                            || cap.contains("电影")
                            || cap.contains("电视")
                            || cap.contains("剧")
                            || cap.contains("动漫")
                            || cap.contains("动画");
            if (!quoted && !hasLogoOrWorkCtx) return false;
        }
        return true;
    }

    // -------------------------------------------------------------------------
    // Multi-Tier Async & Sync ClearLogo Resolution Engine
    // -------------------------------------------------------------------------

    static String resolveClearLogoSync(
            Context ctx,
            String siteKey,
            Cms.Video item,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries) {
        return resolveClearLogoSync(ctx, siteKey, item, cleanTitle, cleanYear, likelyTvSeries, null);
    }

    static String resolveClearLogoSync(
            Context ctx,
            String siteKey,
            Cms.Video item,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries,
            List<String> altTitles) {
        if (ctx == null || cleanTitle == null || cleanTitle.trim().isEmpty()) return "";
        if (item != null && item.poster != null && item.poster.contains("fixture.test")) return "";

        // Tier 0a: Manual override from SeriesScrapeStore always wins
        if (item != null) {
            SeriesScrapeStore.OverrideRecord ov =
                    SeriesScrapeStore.load(ctx, siteKey == null ? "" : siteKey, item.id, item.title);
            if (ov != null && ov.logoUrl != null && !ov.logoUrl.trim().isEmpty()) {
                return ov.logoUrl.trim();
            }
        }

        // Instant memory / disk PNG cache check
        String cached = peekCachedLogoUrl(ctx, cleanTitle, cleanYear);
        if (!cached.isEmpty()) return cached;

        boolean hasAltTitles = altTitles != null && !altTitles.isEmpty();
        if (!hasAltTitles && isNegativeCached(cleanTitle, cleanYear)) return "";
        if (Thread.currentThread().isInterrupted()) return "";

        final String cacheKey = logoCacheKey(cleanTitle, cleanYear);
        final String flightKey =
                hasAltTitles ? (cacheKey + "#" + altTitles.get(0).toLowerCase(Locale.ROOT)) : cacheKey;
        try {
            String resolved =
                    LOGO_IN_FLIGHT.get(
                            flightKey,
                            () ->
                                    resolveClearLogoUncached(
                                            ctx.getApplicationContext(),
                                            item,
                                            cleanTitle,
                                            cleanYear,
                                            likelyTvSeries,
                                            cacheKey,
                                            altTitles));
            return resolved == null ? "" : resolved;
        } catch (Exception ignored) {
            return "";
        }
    }

    static void prewarmClearLogoAsync(
            final MainActivity a,
            final String siteKey,
            final Cms.Video item,
            final String cleanTitle,
            final String cleanYear,
            final boolean likelyTvSeries) {
        if (a == null || item == null || cleanTitle == null || cleanTitle.trim().isEmpty()) return;
        if (item.poster != null && item.poster.contains("fixture.test")) return;
        String cached = peekCachedLogoUrl(a, cleanTitle, cleanYear);
        if (!cached.isEmpty()) {
            if (peekCachedLogoBitmap(cached) == null) {
                ImageLoader.loadTransparentArtworkBitmap(
                        a, cached, a.dp(420), a.dp(96), a.generation, 0, null, bmp -> {});
            }
            return;
        }
        if (isNegativeCached(cleanTitle, cleanYear)) return;
        final int gen = a.generation;
        LOGO_POOL.execute(
                () -> {
                    if (gen != a.generation || a.isFinishing()) return;
                    String uri =
                            resolveClearLogoSync(
                                    a, siteKey, item, cleanTitle, cleanYear, likelyTvSeries);
                    if (!uri.isEmpty() && gen == a.generation && !a.isFinishing()) {
                        ImmersivePoster.mergeResolvedLogoIntoBundle(cleanTitle, cleanYear, uri);
                    }
                });
    }

    private static String resolveClearLogoUncached(
            Context ctx,
            Cms.Video item,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries,
            String cacheKey,
            List<String> altTitles) {
        String recheck = peekCachedLogoUrl(ctx, cleanTitle, cleanYear);
        if (!recheck.isEmpty()) return recheck;
        boolean hasAltTitles = altTitles != null && !altTitles.isEmpty();
        if (!hasAltTitles && isNegativeCached(cleanTitle, cleanYear)) return "";
        if (Thread.currentThread().isInterrupted()) return "";

        // Tier 0b: Emby / Jellyfin direct /Images/Logo
        if (item != null && item.poster != null && !item.poster.isEmpty()) {
            String[] emby = ImmersivePoster.extractEmbyArtworkUrls(item.poster);
            if (emby != null && emby.length > 1) {
                byte[] embyBytes = TvTmdbArtworkClient.fetchImageBytes(ctx, emby[1], 1800, 2200);
                Bitmap embyBmp = decodeArgb8888Bounded(embyBytes, 800, 300);
                if (embyBmp != null) {
                    Bitmap trimmed = trimTransparentMarginsIfNeeded(embyBmp);
                    if (trimmed != embyBmp) embyBmp.recycle();
                    String saved = persistTrimmedLogoPng(ctx, cacheKey, trimmed);
                    if (!saved.isEmpty()) {
                        LOGO_BITMAP_CACHE.put(saved, trimmed);
                        LOGO_URI_CACHE.put(cacheKey, saved);
                        LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                        return saved;
                    }
                    LOGO_BITMAP_CACHE.put(emby[1], trimmed);
                    LOGO_URI_CACHE.put(cacheKey, emby[1]);
                    LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                    return emby[1];
                }
            }
        }

        // Tier 2 (Optional when TMDB Key configured): TMDB official images.logos
        if (TvTmdbArtworkClient.hasValidApiKey(ctx)) {
            TvTmdbArtworkClient.ArtworkResult tmdb =
                    TvTmdbArtworkClient.resolveArtwork(
                            ctx, cleanTitle, cleanYear, likelyTvSeries, altTitles);
            if (tmdb != null && tmdb.hasLogo()) {
                byte[] tmdbBytes =
                        TvTmdbArtworkClient.fetchImageBytes(ctx, tmdb.logoUrl, 2200, 2800);
                Bitmap tmdbBmp = decodeArgb8888Bounded(tmdbBytes, 1080, 360);
                if (tmdbBmp != null) {
                    Bitmap trimmed = trimTransparentMarginsIfNeeded(tmdbBmp);
                    if (trimmed != tmdbBmp) tmdbBmp.recycle();
                    LOGO_BITMAP_CACHE.put(tmdb.logoUrl, trimmed);
                    String saved = persistTrimmedLogoPng(ctx, cacheKey, trimmed);
                    if (!saved.isEmpty()) {
                        LOGO_BITMAP_CACHE.put(saved, trimmed);
                        LOGO_URI_CACHE.put(cacheKey, saved);
                        LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                        return saved;
                    }
                }
                LOGO_URI_CACHE.put(cacheKey, tmdb.logoUrl);
                LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                return tmdb.logoUrl;
            }
        }

        // Tier 1 (Default Key-Free Primary): Bing China transparent PNG search + pixel QA
        String queryBase = cleanTitle.trim();
        String strippedSeason = TvTmdbArtworkClient.stripSeasonQualifier(queryBase);
        String primaryQuery =
                !strippedSeason.isEmpty() && !strippedSeason.equals(queryBase)
                        ? strippedSeason
                        : queryBase;

        String[][] bingQueries = {
            {
                "\"" + primaryQuery + "\" (片名 OR 剧名 OR 官宣 OR logo)",
                "+filterui:photo-transparent+filterui:aspect-wide"
            },
            {"\"" + primaryQuery + "\" logo png", "+filterui:photo-transparent"}
        };

        boolean anyDefinitiveSearchOk = false;
        Set<String> triedCandidates = new LinkedHashSet<>();

        for (String[] qSpec : bingQueries) {
            if (Thread.currentThread().isInterrupted()) return "";
            String html = fetchBingImagesHtml(qSpec[0], qSpec[1], 1800);
            if (html == null) continue;
            anyDefinitiveSearchOk = true;
            List<String> candidates = parseBingClearLogoCandidates(html, cleanTitle);
            int checked = 0;
            for (String candUrl : candidates) {
                if (Thread.currentThread().isInterrupted()) return "";
                if (!triedCandidates.add(candUrl)) continue;
                if (checked >= 3) break;
                checked++;

                byte[] bytes = downloadLogoBytes(candUrl, 1600);
                Bitmap decoded = decodeArgb8888Bounded(bytes, 960, 360);
                if (decoded == null) continue;
                Bitmap validated = validateAndTrimClearLogo(decoded);
                if (validated == null) {
                    decoded.recycle();
                    continue;
                }
                if (validated != decoded) {
                    decoded.recycle();
                }
                String savedUri = persistTrimmedLogoPng(ctx, cacheKey, validated);
                if (!savedUri.isEmpty()) {
                    LOGO_BITMAP_CACHE.put(savedUri, validated);
                    LOGO_URI_CACHE.put(cacheKey, savedUri);
                    LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                    return savedUri;
                }
                LOGO_BITMAP_CACHE.put(candUrl, validated);
                LOGO_URI_CACHE.put(cacheKey, candUrl);
                LOGO_NEGATIVE_UNTIL.remove(cacheKey);
                return candUrl;
            }
        }

        if (anyDefinitiveSearchOk && !Thread.currentThread().isInterrupted()) {
            recordNegative(cleanTitle, cleanYear);
        }
        return "";
    }

    private static Bitmap decodeArgb8888Bounded(byte[] bytes, int maxW, int maxH) {
        if (bytes == null || bytes.length < 128 || bytes.length > MAX_LOGO_BYTES) return null;
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null;
            int sample = 1;
            while ((bounds.outWidth / (sample * 2)) >= maxW
                    && (bounds.outHeight / (sample * 2)) >= maxH) {
                sample *= 2;
            }
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inSampleSize = sample;
            opts.inPreferredConfig = Bitmap.Config.ARGB_8888;
            opts.inScaled = false;
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.length, opts);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static String persistTrimmedLogoPng(Context ctx, String cacheKey, Bitmap bmp) {
        if (ctx == null || bmp == null || bmp.isRecycled()) return "";
        File cacheDir = null;
        try {
            cacheDir = ctx.getCacheDir();
        } catch (Throwable ignored) {
        }
        if (cacheDir == null) return "";
        File target = new File(cacheDir, logoDiskFileName(cacheKey));
        File tmp = new File(cacheDir, target.getName() + ".tmp");
        try (FileOutputStream fos = new FileOutputStream(tmp)) {
            if (!bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)) {
                tmp.delete();
                return "";
            }
            fos.flush();
        } catch (Throwable ignored) {
            tmp.delete();
            return "";
        }
        if (target.exists()) target.delete();
        if (!tmp.renameTo(target)) {
            tmp.delete();
            return "";
        }
        return toCanonicalFileUri(target);
    }

    private static String fetchBingImagesHtml(String query, String qft, int timeoutMs) {
        if (Thread.currentThread().isInterrupted()) return null;
        HttpURLConnection conn = null;
        try {
            String urlStr =
                    "https://cn.bing.com/images/async?q="
                            + URLEncoder.encode(query, "UTF-8")
                            + "&first=1&count=20&qft="
                            + URLEncoder.encode(qft, "UTF-8");
            conn = (HttpURLConnection) new URL(urlStr).openConnection();
            RequestScope.attach(conn);
            conn.setConnectTimeout(timeoutMs);
            conn.setReadTimeout(timeoutMs);
            conn.setInstanceFollowRedirects(true);
            conn.setRequestProperty("User-Agent", DESKTOP_CHROME_UA);
            conn.setRequestProperty("Referer", "https://cn.bing.com/");
            conn.setRequestProperty("Accept", "text/html,application/xhtml+xml,*/*;q=0.8");
            conn.setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8");
            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) return null;
            try (InputStream in = conn.getInputStream();
                    ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buf = new byte[8192];
                int n;
                while ((n = in.read(buf)) != -1) {
                    if (Thread.currentThread().isInterrupted()) return null;
                    if (out.size() + n > 1024 * 1024) break;
                    out.write(buf, 0, n);
                }
                return new String(out.toByteArray(), StandardCharsets.UTF_8);
            }
        } catch (Throwable ignored) {
            return null;
        } finally {
            if (conn != null) {
                RequestScope.detach(conn);
                conn.disconnect();
            }
        }
    }

    private static byte[] downloadLogoBytes(String urlStr, int timeoutMs) {
        if (urlStr == null || urlStr.trim().isEmpty() || Thread.currentThread().isInterrupted()) {
            return null;
        }
        String currentUrl = normalizeCandidateImageUrl(urlStr);
        for (int hop = 0; hop < 3; hop++) {
            HttpURLConnection conn = null;
            try {
                URL u = new URL(currentUrl);
                boolean useDoh = TvTmdbArtworkClient.shouldUseDohForHost(u.getHost());
                conn =
                        useDoh
                                ? TvTmdbArtworkClient.openDohConnection(
                                        u, true, timeoutMs, timeoutMs)
                                : ProxyAddress.openHttpConnection(u);
                RequestScope.attach(conn);
                conn.setConnectTimeout(timeoutMs);
                conn.setReadTimeout(timeoutMs);
                conn.setInstanceFollowRedirects(false);
                conn.setRequestProperty("User-Agent", DESKTOP_CHROME_UA);
                conn.setRequestProperty("Accept", "image/png,image/webp,*/*;q=0.8");
                ImageLoader.applyArtworkHeaders(
                        conn, currentUrl, java.util.Collections.emptyMap());
                int code = conn.getResponseCode();
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                    String loc = conn.getHeaderField("Location");
                    if (loc == null || loc.trim().isEmpty()) return null;
                    currentUrl = new URL(u, loc.trim()).toString();
                    continue;
                }
                if (code < 200 || code >= 300) return null;
                try (InputStream in = conn.getInputStream();
                        ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                    byte[] buf = new byte[8192];
                    int n;
                    while ((n = in.read(buf)) != -1) {
                        if (Thread.currentThread().isInterrupted()) return null;
                        if (out.size() + n > MAX_LOGO_BYTES) return null;
                        out.write(buf, 0, n);
                    }
                    return out.toByteArray();
                }
            } catch (Throwable ignored) {
                return null;
            } finally {
                if (conn != null) {
                    RequestScope.detach(conn);
                    conn.disconnect();
                }
            }
        }
        return null;
    }

    private static String extractFourDigitYear(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        Matcher m = Pattern.compile("((?:19|20)\\d{2})").matcher(raw);
        return m.find() ? m.group(1) : "";
    }
}
