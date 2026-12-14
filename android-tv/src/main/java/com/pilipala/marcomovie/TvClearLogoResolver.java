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
 *   <li>A localized logo saved by {@link SeriesScrapeStore}.
 *   <li>TMDB artwork from the configured API or the public, localized title-logo gallery.
 *   <li>Bing China transparent PNG search ({@code
 *       photo-transparent}) guarded by strict caption/watermark filtering and pixel-level alpha +
 *       checkerboard + aspect-ratio + stroke-density QA + automatic transparent-margin cropping.
 * </ul>
 *
 * <p>Persists validated &amp; trimmed ClearLogos locally as lossless {@code tv_clearlogo_*.png}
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
    // Computed from the pixels already read by the decoder. Weak keys follow both bitmap caches.
    private static final java.util.Map<Bitmap, Boolean> LOGO_DARK_INK =
            java.util.Collections.synchronizedMap(new java.util.WeakHashMap<>());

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
                            + "图怪兽|手抄报|PPT|水印|二维码|公众号|自拍|周边|手游|海报设计|展板|易拉宝)");
    private static final Pattern ENGLISH_LOGO = Pattern.compile("(?i)(?:英文|英语|英語|\\bEnglish\\b)");
    private static final Pattern OTHER_LANGUAGE_LOGO =
            Pattern.compile(
                    "(?i)(?:日文|韩文|韓文|俄文|法文|德文|西班牙文|意大利文|\\b(?:Japanese|Korean|Russian|French|German|Spanish|Italian)\\b)");
    private static final Pattern CHINESE_LOGO =
            Pattern.compile(
                    "(?i)(?:简体|簡體|简中|繁体|繁體|中文|汉字|漢字|\\bChinese\\b|zh[-_](?:Hans|Hant|CN|TW))");
    private static final Pattern SIMPLIFIED_LOGO =
            Pattern.compile("(?i)(?:简体|簡體|简中|zh[-_](?:Hans|CN)|simplified\\s+Chinese)");
    private static final Pattern TITLE_LETTERING =
            Pattern.compile("(?:片名|剧名)(?:手写|题字|書法|书法|字标|字標|艺术字)|(?:手写|手寫|书法|書法)(?:片名|剧名)");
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
                    false,
                    reason,
                    borderRatio,
                    checkerboard,
                    0,
                    0,
                    -1,
                    -1,
                    0,
                    0,
                    0f,
                    0f,
                    1f,
                    false);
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
    static final ExecutorService LOGO_POOL = createLogoPool(8, "tv-clearlogo-resolver");
    private static final ExecutorService LOGO_PREWARM_POOL =
            createLogoPool(3, "tv-clearlogo-prewarm");
    private static final ExecutorService LOGO_FETCH_POOL = createLogoPool(10, "tv-clearlogo-fetch");

    private static ExecutorService createLogoPool(int threads, final String name) {
        ThreadPoolExecutor pool =
                new ThreadPoolExecutor(
                        threads,
                        threads,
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
                                            name);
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

    static String logoDiskFileName(String cacheKey, boolean tmdbConfigured) {
        // Older PNGs have no title-language evidence, including pictures from default Emby logos.
        return (tmdbConfigured ? "tv_clearlogo_v7_tmdb_" : "tv_clearlogo_v7_web_")
                + Integer.toHexString(cacheKey.hashCode())
                + ".png";
    }

    private static String previousDiskName(String key, boolean tmdb) {
        return (tmdb ? "tv_clearlogo_v6_tmdb_" : "tv_clearlogo_v6_web_")
                + Integer.toHexString(key.hashCode())
                + ".png";
    }

    static String previousDiskLogo(File dir, String title, String year, boolean tmdb) {
        if (dir == null || year == null || year.isEmpty()) return "";
        File old = new File(dir, previousDiskName(logoCacheKey(title, year), tmdb));
        return old.isFile() && old.length() > 256L ? toCanonicalFileUri(old) : "";
    }

    static boolean isCurrentSelection(String title, String year, String uri) {
        return uri != null
                && !uri.isEmpty()
                && uri.equals(LOGO_URI_CACHE.get(logoCacheKey(title, year)));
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
                            : new String[] {
                                logoCacheKey(clean, cleanYear), logoCacheKey(clean, "")
                            };
            for (String key : keys) {
                try {
                    for (boolean tmdb : new boolean[] {false, true}) {
                        File f = new File(cacheDir, logoDiskFileName(key, tmdb));
                        if (f.isFile()) f.delete();
                        File old = new File(cacheDir, previousDiskName(key, tmdb));
                        if (old.isFile()) old.delete();
                    }
                } catch (Throwable ignored) {
                }
            }
        }
    }

    private static String lookupKey(
            String title,
            String year,
            boolean series,
            String site,
            Cms.Video item,
            List<String> aliases) {
        return java.util.Arrays.asList(
                        logoCacheKey(title, year),
                        series,
                        site,
                        item == null ? "" : item.id,
                        ImmersivePoster.extractDirectDoubanId(item),
                        aliases)
                .toString();
    }

    private static boolean isNegativeCached(String key) {
        Long until = LOGO_NEGATIVE_UNTIL.get(key);
        if (until == null) return false;
        if (until.longValue() > System.currentTimeMillis()) return true;
        LOGO_NEGATIVE_UNTIL.remove(key, until);
        return false;
    }

    private static void recordNegative(String key) {
        if (LOGO_NEGATIVE_UNTIL.size() > 256) LOGO_NEGATIVE_UNTIL.clear();
        LOGO_NEGATIVE_UNTIL.put(key, Long.valueOf(System.currentTimeMillis() + NEGATIVE_TTL_MS));
    }

    static void rememberExternalLogoUrl(String cleanTitle, String cleanYear, String logoUrl) {
        if (cleanTitle == null
                || cleanTitle.trim().isEmpty()
                || logoUrl == null
                || logoUrl.trim().isEmpty()) {
            return;
        }
        String key = logoCacheKey(cleanTitle, cleanYear);
        LOGO_URI_CACHE.put(key, logoUrl.trim());
    }

    static void rememberCachedLogoBitmap(String uriOrKey, Bitmap bmp) {
        if (uriOrKey == null || uriOrKey.trim().isEmpty() || bmp == null || bmp.isRecycled()) {
            return;
        }
        LOGO_BITMAP_CACHE.put(uriOrKey.trim(), bmp);
    }

    /**
     * Persists the URL already selected from TMDB images as a trimmed lossless local PNG so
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
        final Context appCtx =
                ctx.getApplicationContext() != null ? ctx.getApplicationContext() : ctx;
        try {
            File cacheDir = appCtx.getCacheDir();
            if (cacheDir != null) {
                File existing = new File(cacheDir, logoDiskFileName(cacheKey, true));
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
                        Bitmap trimmed = loadSelectedLogo(appCtx, trimmedUrl);
                        if (trimmed == null) return;
                        LOGO_BITMAP_CACHE.put(trimmedUrl, trimmed);
                        String saved = persistTrimmedLogoPng(appCtx, cacheKey, trimmed, true);
                        if (!saved.isEmpty()) {
                            LOGO_BITMAP_CACHE.put(saved, trimmed);
                            LOGO_URI_CACHE.put(cacheKey, saved);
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
        if (context == null) return "";
        File cacheDir = null;
        try {
            cacheDir = context.getCacheDir();
        } catch (Throwable ignored) {
        }
        if (cacheDir == null) return "";
        String disk =
                findDiskLogo(
                        cacheDir,
                        cleanTitle,
                        cleanYear,
                        TvTmdbArtworkClient.hasValidApiKey(context));
        if (!disk.isEmpty()) LOGO_URI_CACHE.put(key, disk);
        return disk;
    }

    static String findDiskLogo(File cacheDir, String title, String year, boolean tmdbConfigured) {
        if (cacheDir == null || title == null || title.isEmpty()) return "";
        File disk = new File(cacheDir, logoDiskFileName(logoCacheKey(title, year), tmdbConfigured));
        if (disk.isFile() && disk.length() > 256L) return toCanonicalFileUri(disk);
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
        float balance = Math.min(totalGray, totalWhite) / (float) Math.max(totalGray, totalWhite);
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
        return bmp != null && Boolean.TRUE.equals(LOGO_DARK_INK.get(bmp));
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
            Bitmap result =
                    qa.contentWidth == w && qa.contentHeight == h
                            ? decoded
                            : Bitmap.createBitmap(
                                    decoded,
                                    qa.trimLeft,
                                    qa.trimTop,
                                    qa.contentWidth,
                                    qa.contentHeight);
            LOGO_DARK_INK.put(result, qa.darkInk);
            return result;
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
        if (w <= 0 || h <= 0 || (long) w * h > 2_000_000) return decoded;
        try {
            int[] pixels = new int[w * h];
            decoded.getPixels(pixels, 0, w, 0, 0, w, h);
            boolean darkInk = isDarkInkPixels(pixels, w, h);
            LOGO_DARK_INK.put(decoded, darkInk);
            if (w < 32 || h < 16) return decoded;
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
                LOGO_DARK_INK.put(cropped, darkInk);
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
        return parseBingClearLogoCandidates(html, targetTitle, false);
    }

    static List<String> parseBingClearLogoCandidates(
            String html, String targetTitle, boolean allowEnglish) {
        return parseBingClearLogoCandidates(html, targetTitle, allowEnglish, false);
    }

    static List<String> parseBingClearLogoCandidates(
            String html, String targetTitle, boolean allowEnglish, boolean simplifiedOnly) {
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

        Set<String> simplified = new LinkedHashSet<>();
        Set<String> prioritized = new LinkedHashSet<>();
        Set<String> secondary = new LinkedHashSet<>();

        Matcher cm = BING_CARD_ATTR_PATTERN.matcher(html);
        while (cm.find()) {
            String cardAttr = cm.group(1);
            if (cardAttr == null) cardAttr = cm.group(2);
            if (cardAttr == null) cardAttr = cm.group(3);
            if (cardAttr == null || cardAttr.isEmpty()) continue;

            String caption =
                    extractBingAttrField(cardAttr, BING_T_ESCAPED_PATTERN, BING_T_RAW_PATTERN);
            if (caption.isEmpty()) continue;
            if (!matchesClearLogoCaption(caption, cleanTitle, normTarget, normBase, allowEnglish)) {
                continue;
            }
            boolean explicitlySimplified =
                    SIMPLIFIED_LOGO
                                    .matcher(
                                            caption.replaceAll(
                                                    "(?i)" + Pattern.quote(cleanTitle), ""))
                                    .find()
                            && !caption.matches(
                                    "(?is).*(?:繁體|繁体|zh[-_]Hant|traditional\\s+Chinese).*");
            if (simplifiedOnly && !explicitlySimplified) continue;

            String rawMurl =
                    normalizeCandidateImageUrl(
                            extractBingAttrField(
                                    cardAttr, BING_MURL_ESCAPED_PATTERN, BING_MURL_RAW_PATTERN));
            if (!rawMurl.isEmpty() && isPersonOrAvatarImageUrl(rawMurl)) {
                continue;
            }

            boolean hasLogoHint = LOGO_HINT_PATTERN.matcher(caption).find();
            Set<String> bucket =
                    explicitlySimplified ? simplified : (hasLogoHint ? prioritized : secondary);

            if (!rawMurl.isEmpty()
                    && !rawMurl.toLowerCase(Locale.ROOT).endsWith(".svg")
                    && isAllowedArtworkCdnHost(rawMurl)) {
                bucket.add(rawMurl);
            }

            Matcher oipMatcher = BING_OIP_PATTERN.matcher(cardAttr);
            if (oipMatcher.find()) {
                String fullId = oipMatcher.group(0);
                String coreId = oipMatcher.group(1);
                if (coreId != null && !PORTRAIT_OIP_SUFFIX.matcher(coreId).find()) {
                    bucket.add("https://tse1-mm.cn.bing.net/th/id/" + fullId + "?o=7&pid=1.7");
                }
            }
        }

        Set<String> merged = new LinkedHashSet<>();
        merged.addAll(simplified);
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
        return matchesClearLogoCaption(caption, cleanTitle, normTarget, normBase, false);
    }

    private static boolean matchesClearLogoCaption(
            String caption,
            String cleanTitle,
            String normTarget,
            String normBase,
            boolean allowEnglish) {
        if (caption == null || caption.trim().isEmpty()) return false;
        String cap = caption.trim();
        if (REJECTED_WATERMARK_PATTERN.matcher(cap).find()) {
            return false;
        }
        String description = cap.replaceAll("(?i)" + Pattern.quote(cleanTitle), "");
        if (OTHER_LANGUAGE_LOGO.matcher(description).find()) return false;
        if (!allowEnglish
                && (ENGLISH_LOGO.matcher(description).find()
                        || !(CHINESE_LOGO.matcher(description).find()
                                || (TvTmdbArtworkClient.containsCjk(cleanTitle)
                                        && cap.contains("《" + cleanTitle + "》")
                                        && TITLE_LETTERING.matcher(description).find()))))
            return false;
        String normCap = ImmersivePoster.normalizeForStrictCompare(cap);
        if (normCap.isEmpty()) return false;

        boolean titleMatch =
                (!normTarget.isEmpty() && normCap.contains(normTarget))
                        || (!normBase.isEmpty()
                                && normBase.length() >= 2
                                && normCap.contains(normBase));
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
        return resolveClearLogoSync(
                ctx,
                siteKey,
                item,
                cleanTitle,
                cleanYear,
                likelyTvSeries,
                item == null ? null : item.aliases);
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
                    SeriesScrapeStore.load(
                            ctx, siteKey == null ? "" : siteKey, item.id, item.title, cleanYear);
            if (ov != null && ov.logoUrl != null && !ov.logoUrl.trim().isEmpty()) {
                return ov.logoUrl.trim();
            }
        }

        // Instant memory / disk PNG cache check
        String cached = peekCachedLogoUrl(ctx, cleanTitle, cleanYear);
        if (!cached.isEmpty()) return cached;

        final String cacheKey = logoCacheKey(cleanTitle, cleanYear);
        final String flightKey =
                lookupKey(cleanTitle, cleanYear, likelyTvSeries, siteKey, item, altTitles);
        if (Thread.currentThread().isInterrupted()) return "";
        if (isNegativeCached(flightKey))
            return previousSelection(ctx, siteKey, item, cleanTitle, cleanYear);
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
                                            flightKey,
                                            siteKey,
                                            altTitles));
            if (resolved != null && !resolved.isEmpty()) return resolved;
        } catch (Exception ignored) {
        }
        return Thread.currentThread().isInterrupted()
                ? ""
                : previousSelection(ctx, siteKey, item, cleanTitle, cleanYear);
    }

    private static String previousSelection(
            Context ctx, String site, Cms.Video item, String title, String year) {
        String saved =
                item == null
                        ? ""
                        : SeriesScrapeStore.previousScreenedLogo(ctx, site, item.id, title, year);
        if (!saved.isEmpty()) return saved;
        return previousDiskLogo(
                ctx.getCacheDir(), title, year, TvTmdbArtworkClient.hasValidApiKey(ctx));
    }

    static void prewarmClearLogoAsync(
            final MainActivity a,
            final String siteKey,
            final Cms.Video item,
            final String cleanTitle,
            final String cleanYear,
            final boolean likelyTvSeries) {
        prewarmClearLogoAsync(
                a,
                siteKey,
                item,
                cleanTitle,
                cleanYear,
                likelyTvSeries,
                item == null ? null : item.aliases);
    }

    static void prewarmClearLogoAsync(
            MainActivity a,
            String siteKey,
            Cms.Video item,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries,
            List<String> altTitles) {
        if (a == null || item == null || cleanTitle == null || cleanTitle.trim().isEmpty()) return;
        if (item.poster != null && item.poster.contains("fixture.test")) return;
        String cached = peekCachedLogoUrl(a, cleanTitle, cleanYear);
        if (!cached.isEmpty()) {
            if (peekCachedLogoBitmap(cached) == null) {
                ImageLoader.loadTransparentArtworkBitmap(
                        a,
                        cached,
                        a.dp(480),
                        a.dp(96),
                        a.generation,
                        0,
                        null,
                        bmp -> rememberCachedLogoBitmap(cached, bmp));
            }
            return;
        }
        if (isNegativeCached(
                lookupKey(cleanTitle, cleanYear, likelyTvSeries, siteKey, item, altTitles))) return;
        final int gen = a.generation;
        LOGO_PREWARM_POOL.execute(
                () -> {
                    if (gen != a.generation || a.isFinishing()) return;
                    String uri =
                            resolveClearLogoSync(
                                    a,
                                    siteKey,
                                    item,
                                    cleanTitle,
                                    cleanYear,
                                    likelyTvSeries,
                                    altTitles);
                    if (isCurrentSelection(cleanTitle, cleanYear, uri)
                            && gen == a.generation
                            && !a.isFinishing()) {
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
            String flightKey,
            String siteKey,
            List<String> altTitles) {
        String recheck = peekCachedLogoUrl(ctx, cleanTitle, cleanYear);
        if (!recheck.isEmpty()) return recheck;
        if (isNegativeCached(flightKey)) return "";
        if (Thread.currentThread().isInterrupted()) return "";
        final boolean tmdbConfigured = TvTmdbArtworkClient.hasValidApiKey(ctx);
        String localizedWebTitle = null;

        // Tier 2 (Optional when TMDB Key configured): TMDB official images.logos
        if (tmdbConfigured) {
            TvTmdbArtworkClient.ArtworkResult tmdb =
                    TvTmdbArtworkClient.resolveArtwork(
                            ctx, cleanTitle, cleanYear, likelyTvSeries, altTitles);
            if (tmdb != null) localizedWebTitle = tmdb.localizedWebLogoTitle;
            if (tmdb != null && tmdb.hasLogo()) {
                Bitmap selected = loadSelectedLogo(ctx, tmdb.logoUrl);
                if (selected != null) {
                    return rememberSelection(
                            ctx,
                            siteKey,
                            item,
                            cleanTitle,
                            cleanYear,
                            cacheKey,
                            tmdb.logoUrl,
                            selected,
                            true);
                }
            }
        }

        // Public TMDB galleries carry the territory on the logo itself. Try the exact work before
        // relying on image-search captions. A null result means the gallery can be retried.
        String galleryUrl = findPreferredGalleryLogo(cleanTitle, cleanYear, likelyTvSeries);
        if (galleryUrl != null && !galleryUrl.isEmpty()) {
            Bitmap logo = loadSelectedLogo(ctx, galleryUrl);
            if (logo != null) {
                return rememberSelection(
                        ctx,
                        siteKey,
                        item,
                        cleanTitle,
                        cleanYear,
                        cacheKey,
                        galleryUrl,
                        logo,
                        tmdbConfigured);
            }
            // The official CDN can be temporarily unavailable. Permit another resolver pass.
        }
        if (Thread.currentThread().isInterrupted()) return "";

        String queryBase = cleanTitle.trim();
        boolean allowEnglish = false;
        if (!TvTmdbArtworkClient.containsCjk(TvTmdbArtworkClient.stripSeasonQualifier(queryBase))) {
            if (localizedWebTitle == null) {
                localizedWebTitle =
                        ImmersivePoster.localizedTitleForWebLogo(
                                item, cleanTitle, cleanYear, likelyTvSeries);
            }
            if (!localizedWebTitle.isEmpty()) {
                queryBase = localizedWebTitle;
                allowEnglish = !TvTmdbArtworkClient.containsCjk(localizedWebTitle);
            }
        }
        String strippedSeason = TvTmdbArtworkClient.stripSeasonQualifier(queryBase);
        String primaryQuery =
                !strippedSeason.isEmpty() && !strippedSeason.equals(queryBase)
                        ? strippedSeason
                        : queryBase;

        String[][] bingQueries = {
            {
                "\"" + primaryQuery + "\" 简体中文 片名 艺术字",
                "+filterui:photo-transparent+filterui:aspect-wide"
            },
            {
                "\""
                        + primaryQuery
                        + (allowEnglish ? "\" official title logo png" : "\" 中文片名 logo png"),
                "+filterui:photo-transparent"
            }
        };

        // Fire both Bing transparent PNG queries concurrently while preserving tier-0 priority
        List<java.util.concurrent.Future<String>> queryFutures =
                new ArrayList<>(bingQueries.length);
        for (final String[] qSpec : bingQueries) {
            queryFutures.add(
                    LOGO_FETCH_POOL.submit(() -> fetchBingImagesHtml(qSpec[0], qSpec[1], 1500)));
        }
        String[] queryHtml = new String[bingQueries.length];
        long queryDeadlineNs = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(1850L);
        for (int i = 0; i < queryFutures.size(); i++) {
            if (Thread.currentThread().isInterrupted()) break;
            try {
                long remNs = Math.max(50_000_000L, queryDeadlineNs - System.nanoTime());
                queryHtml[i] = queryFutures.get(i).get(remNs, TimeUnit.NANOSECONDS);
            } catch (Throwable ignored) {
                queryFutures.get(i).cancel(true);
            }
        }
        for (java.util.concurrent.Future<String> qf : queryFutures) {
            if (!qf.isDone()) qf.cancel(true);
        }

        boolean anyDefinitiveSearchOk = false;
        Set<String> triedCandidates = new LinkedHashSet<>();

        for (int i = 0; i < bingQueries.length; i++) {
            if (Thread.currentThread().isInterrupted()) return "";
            String html = queryHtml[i];
            if (html == null) continue;
            anyDefinitiveSearchOk |= BING_CARD_ATTR_PATTERN.matcher(html).find();
            List<String> candidates =
                    parseBingClearLogoCandidates(html, primaryQuery, allowEnglish && i > 0, i == 0);
            List<String> batch = new ArrayList<>(3);
            for (String candUrl : candidates) {
                if (!triedCandidates.add(candUrl)) continue;
                batch.add(candUrl);
                if (batch.size() >= 3) break;
            }
            if (batch.isEmpty()) continue;

            CandidateLogoResult winner = downloadFirstValidWebLogoParallel(batch, 1450);
            if (winner != null && winner.bitmap != null && !winner.bitmap.isRecycled()) {
                if (galleryUrl == null && i > 0) {
                    // Use a lower-priority result for this view while the official gallery is down.
                    LOGO_BITMAP_CACHE.put(winner.url, winner.bitmap);
                    return winner.url;
                }
                return rememberSelection(
                        ctx,
                        siteKey,
                        item,
                        cleanTitle,
                        cleanYear,
                        cacheKey,
                        winner.url,
                        winner.bitmap,
                        false);
            }
        }

        if (galleryUrl != null
                && galleryUrl.isEmpty()
                && triedCandidates.isEmpty()
                && anyDefinitiveSearchOk
                && !Thread.currentThread().isInterrupted()) {
            recordNegative(flightKey);
        }
        return "";
    }

    private static final class CandidateLogoResult {
        final String url;
        final Bitmap bitmap;

        CandidateLogoResult(String url, Bitmap bitmap) {
            this.url = url;
            this.bitmap = bitmap;
        }
    }

    private static CandidateLogoResult downloadFirstValidWebLogoParallel(
            List<String> candidates, final int perReqTimeoutMs) {
        if (candidates == null || candidates.isEmpty() || Thread.currentThread().isInterrupted()) {
            return null;
        }
        if (candidates.size() == 1) {
            String u = candidates.get(0);
            Bitmap bmp = loadWebLogo(u, perReqTimeoutMs);
            return bmp != null ? new CandidateLogoResult(u, bmp) : null;
        }
        java.util.concurrent.CompletionService<CandidateLogoResult> cs =
                new java.util.concurrent.ExecutorCompletionService<>(LOGO_FETCH_POOL);
        List<java.util.concurrent.Future<CandidateLogoResult>> futs =
                new ArrayList<>(candidates.size());
        for (final String candUrl : candidates) {
            futs.add(
                    cs.submit(
                            () -> {
                                if (Thread.currentThread().isInterrupted()) return null;
                                Bitmap validated = loadWebLogo(candUrl, perReqTimeoutMs);
                                return validated != null
                                        ? new CandidateLogoResult(candUrl, validated)
                                        : null;
                            }));
        }
        CandidateLogoResult winner = null;
        long deadlineNs = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(perReqTimeoutMs + 400L);
        try {
            for (int i = 0; i < futs.size(); i++) {
                long remNs = deadlineNs - System.nanoTime();
                if (remNs <= 0L) break;
                java.util.concurrent.Future<CandidateLogoResult> done =
                        cs.poll(remNs, TimeUnit.NANOSECONDS);
                if (done == null) break;
                try {
                    CandidateLogoResult res = done.get();
                    if (res != null && res.bitmap != null && !res.bitmap.isRecycled()) {
                        if (winner == null) {
                            winner = res;
                            break;
                        } else {
                            res.bitmap.recycle();
                        }
                    }
                } catch (Throwable ignored) {
                }
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } finally {
            for (java.util.concurrent.Future<CandidateLogoResult> f : futs) {
                if (!f.isDone()) {
                    f.cancel(true);
                } else if (winner != null) {
                    try {
                        CandidateLogoResult extra = f.get();
                        if (extra != null
                                && extra != winner
                                && extra.bitmap != null
                                && !extra.bitmap.isRecycled()
                                && extra.bitmap != winner.bitmap) {
                            extra.bitmap.recycle();
                        }
                    } catch (Throwable ignored) {
                    }
                }
            }
        }
        return winner;
    }

    private static String rememberSelection(
            Context ctx,
            String site,
            Cms.Video item,
            String title,
            String year,
            String cacheKey,
            String url,
            Bitmap logo,
            boolean tmdb) {
        if (Thread.currentThread().isInterrupted()) return "";
        if (item != null)
            SeriesScrapeStore.confirmResolvedLogo(ctx, site, item.id, title, year, url);
        String file = persistTrimmedLogoPng(ctx, cacheKey, logo, tmdb);
        String uri = file.isEmpty() ? url : file;
        LOGO_BITMAP_CACHE.put(uri, logo);
        LOGO_URI_CACHE.put(cacheKey, uri);
        return uri;
    }

    static String findPreferredGalleryLogo(String title, String year, boolean series) {
        TvPublicLogoGallery.Candidate candidate =
                TvPublicLogoGallery.findCandidate(title, year, series);
        if (candidate == null) return null;
        if (candidate.url.isEmpty() || candidate.simplified) return candidate.url;
        String simplified = probeSimplifiedLogo(title);
        return simplified.isEmpty() ? candidate.url : simplified;
    }

    static String probeSimplifiedLogo(String title) {
        if (title == null || title.trim().isEmpty() || Thread.currentThread().isInterrupted())
            return "";
        String query = TvTmdbArtworkClient.stripSeasonQualifier(title);
        String html =
                fetchBingImagesHtml(
                        "\"" + query + "\" 简体中文片名 logo", "+filterui:photo-transparent", 1200);
        List<String> candidates = parseBingClearLogoCandidates(html, query, false, true);
        for (int i = 0; i < Math.min(2, candidates.size()); i++) {
            if (Thread.currentThread().isInterrupted()) break;
            String url = candidates.get(i);
            Bitmap logo = loadWebLogo(url, 1000);
            if (logo != null) {
                rememberCachedLogoBitmap(url, logo);
                return url;
            }
        }
        return "";
    }

    private static Bitmap loadWebLogo(String url, int timeout) {
        Bitmap decoded = decodeArgb8888Bounded(downloadLogoBytes(url, timeout), 960, 360);
        if (decoded == null) return null;
        Bitmap validated = validateAndTrimClearLogo(decoded);
        if (validated != decoded) decoded.recycle();
        return validated;
    }

    private static Bitmap loadSelectedLogo(Context ctx, String url) {
        Bitmap cached = peekCachedLogoBitmap(url);
        if (cached != null) return cached;
        Bitmap decoded =
                decodeArgb8888Bounded(
                        TvTmdbArtworkClient.fetchImageBytes(ctx, url, 2200, 2800), 1080, 360);
        if (decoded == null) return null;
        Bitmap trimmed = trimTransparentMarginsIfNeeded(decoded);
        if (trimmed != decoded) decoded.recycle();
        return trimmed;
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

    private static String persistTrimmedLogoPng(
            Context ctx, String cacheKey, Bitmap bmp, boolean tmdbConfigured) {
        if (ctx == null || bmp == null || bmp.isRecycled()) return "";
        File cacheDir = null;
        try {
            cacheDir = ctx.getCacheDir();
        } catch (Throwable ignored) {
        }
        if (cacheDir == null) return "";
        File target = new File(cacheDir, logoDiskFileName(cacheKey, tmdbConfigured));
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
        try {
            String urlStr =
                    "https://cn.bing.com/images/async?q="
                            + URLEncoder.encode(query, "UTF-8")
                            + "&first=1&count=20&qft="
                            + URLEncoder.encode(qft, "UTF-8");
            java.util.Map<String, String> headers = new java.util.LinkedHashMap<>();
            headers.put("User-Agent", DESKTOP_CHROME_UA);
            headers.put("Referer", "https://cn.bing.com/");
            headers.put("Accept", "text/html,application/xhtml+xml,*/*;q=0.8");
            headers.put("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8");
            return TvArtworkHttp.getText(urlStr, headers, timeoutMs, timeoutMs, 1024 * 1024);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static byte[] downloadLogoBytes(String urlStr, int timeoutMs) {
        if (urlStr == null || urlStr.trim().isEmpty() || Thread.currentThread().isInterrupted()) {
            return null;
        }
        String currentUrl = normalizeCandidateImageUrl(urlStr);
        if (TvArtworkHttp.canUsePooledClient(currentUrl)) {
            java.util.Map<String, String> headers = new java.util.LinkedHashMap<>();
            headers.put("User-Agent", DESKTOP_CHROME_UA);
            headers.put("Accept", "image/png,image/webp,*/*;q=0.8");
            String ref = ImageLoader.defaultArtworkReferer(currentUrl);
            if (!ref.isEmpty()) headers.put("Referer", ref);
            byte[] pooled =
                    TvArtworkHttp.getBytes(
                            currentUrl, headers, timeoutMs, timeoutMs, MAX_LOGO_BYTES);
            if (pooled != null && pooled.length >= 128) return pooled;
        }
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
                ImageLoader.applyArtworkHeaders(conn, currentUrl, java.util.Collections.emptyMap());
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
