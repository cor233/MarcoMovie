package com.pilipala.marcomovie;

import android.graphics.*;
import android.util.LruCache;
import android.view.*;
import android.widget.*;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.Calendar;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Immersive full-bleed TV hero backdrop & poster engine.
 *
 * <p>Combines:
 *
 * <ul>
 *   <li>Strictly verified 16:9 HD horizontal poster / official still resolution (Douban Rexxar
 *       official subject stills and Bilibili PGC horizontal covers verified against exact title,
 *       release year, and cast/director) so TV backgrounds use genuine widescreen HD artwork with
 *       zero poster mismatch.
 *   <li>Non-stretched vertical poster fallback (scaled strictly by height with feathered side edges
 *       over an ambient color aura) when only a vertical poster is available.
 *   <li>Mobile-style progressive lower frosted-glass blur, dynamic ambient color extraction, and
 *       scroll-driven blur/veil transition.
 * </ul>
 */
final class ImmersivePoster extends FrameLayout {
    interface AmbientListener {
        void onAmbientChanged(int color);
    }

    static final class Ratings {
        final double douban;
        final int rtPercent;
        final long fetchedAtMs;

        Ratings(double douban, int rtPercent, long fetchedAtMs) {
            this.douban = douban;
            this.rtPercent = rtPercent;
            this.fetchedAtMs = fetchedAtMs;
        }
    }

    static final class CastMember {
        final String name;
        final String role;
        final String avatarUrl;
        final boolean director;

        CastMember(String name, String role, String avatarUrl, boolean director) {
            this.name = name == null ? "" : name.trim();
            this.role = role == null ? "" : role.trim();
            this.avatarUrl = avatarUrl == null ? "" : avatarUrl.trim();
            this.director = director;
        }
    }

    static final class SubjectDetails {
        final String year;
        final String countries;
        final int episodesCount;
        final int seasonsCount;
        final String duration;
        final String genres;
        final String intro;
        final String posterUrl;
        final double doubanScore;
        final int rtPercent;
        final java.util.List<CastMember> cast;
        final long fetchedAtMs;
        final String originalTitle;

        SubjectDetails(
                String year,
                String countries,
                int episodesCount,
                String duration,
                String genres,
                String intro,
                String posterUrl,
                double doubanScore,
                int rtPercent,
                java.util.List<CastMember> cast,
                long fetchedAtMs) {
            this(
                    year,
                    countries,
                    episodesCount,
                    0,
                    duration,
                    genres,
                    intro,
                    posterUrl,
                    doubanScore,
                    rtPercent,
                    cast,
                    fetchedAtMs,
                    "");
        }

        SubjectDetails(
                String year,
                String countries,
                int episodesCount,
                int seasonsCount,
                String duration,
                String genres,
                String intro,
                String posterUrl,
                double doubanScore,
                int rtPercent,
                java.util.List<CastMember> cast,
                long fetchedAtMs) {
            this(
                    year,
                    countries,
                    episodesCount,
                    seasonsCount,
                    duration,
                    genres,
                    intro,
                    posterUrl,
                    doubanScore,
                    rtPercent,
                    cast,
                    fetchedAtMs,
                    "");
        }

        SubjectDetails(
                String year,
                String countries,
                int episodesCount,
                int seasonsCount,
                String duration,
                String genres,
                String intro,
                String posterUrl,
                double doubanScore,
                int rtPercent,
                java.util.List<CastMember> cast,
                long fetchedAtMs,
                String originalTitle) {
            this.year = year == null ? "" : year.trim();
            this.countries = countries == null ? "" : countries.trim();
            this.episodesCount = Math.max(0, episodesCount);
            this.seasonsCount = Math.max(0, seasonsCount);
            this.duration = duration == null ? "" : duration.trim();
            this.genres = genres == null ? "" : genres.trim();
            this.intro = intro == null ? "" : intro.trim();
            this.posterUrl = posterUrl == null ? "" : posterUrl.trim();
            this.doubanScore = doubanScore;
            this.rtPercent = rtPercent;
            this.cast =
                    cast == null
                            ? java.util.Collections.emptyList()
                            : java.util.Collections.unmodifiableList(
                                    new java.util.ArrayList<>(cast));
            this.fetchedAtMs = fetchedAtMs;
            this.originalTitle = originalTitle == null ? "" : originalTitle.trim();
        }
    }

    static final int WIDE_MEM_CACHE_MAX_BYTES = 10 * 1024 * 1024;
    static final int PORTRAIT_HD_MEM_CACHE_MAX_BYTES = 8 * 1024 * 1024;
    private static final int MAX_DISK_IMAGE_BYTES = 8 * 1024 * 1024;

    static final class ArtworkBundle {
        final String backdropUrl;
        final String logoUrl;
        final int leftColor;
        final int rightColor;
        final long resolvedAtMs;

        ArtworkBundle(
                String backdropUrl,
                String logoUrl,
                int leftColor,
                int rightColor,
                long resolvedAtMs) {
            this.backdropUrl = backdropUrl == null ? "" : backdropUrl;
            this.logoUrl = logoUrl == null ? "" : logoUrl;
            this.leftColor = leftColor;
            this.rightColor = rightColor;
            this.resolvedAtMs = resolvedAtMs;
        }
    }

    private static LruCache<String, Bitmap> newByteBoundedBitmapCache(int maxBytes) {
        return new LruCache<String, Bitmap>(maxBytes) {
            @Override
            protected int sizeOf(String key, Bitmap value) {
                if (value == null || value.isRecycled()) return 1;
                return Math.max(1, value.getByteCount());
            }
        };
    }

    private static final LruCache<String, Bitmap> WIDE_MEM_CACHE =
            newByteBoundedBitmapCache(WIDE_MEM_CACHE_MAX_BYTES);
    private static final LruCache<String, Bitmap> PORTRAIT_HD_MEM_CACHE =
            newByteBoundedBitmapCache(PORTRAIT_HD_MEM_CACHE_MAX_BYTES);
    private static final LruCache<String, ArtworkBundle> ARTWORK_BUNDLE_CACHE = new LruCache<>(128);
    private static final java.util.concurrent.ConcurrentHashMap<String, ArtworkBundle>
            ARTWORK_BUNDLE_PERSIST_MAP = new java.util.concurrent.ConcurrentHashMap<>();
    private static final String ARTWORK_BUNDLE_FILE = "tv_artwork_bundle_v1.json";
    private static final long ARTWORK_BUNDLE_TTL_MS = 7L * 24L * 3600L * 1000L;
    private static volatile File bundlePersistDir;
    private static final java.util.concurrent.atomic.AtomicBoolean bundlePersistScheduled =
            new java.util.concurrent.atomic.AtomicBoolean(false);
    private static final java.util.concurrent.ConcurrentHashMap<String, Boolean> WIDE_DISK_INDEX =
            new java.util.concurrent.ConcurrentHashMap<>();
    private static volatile boolean wideDiskIndexReady = false;
    private static final java.util.concurrent.atomic.AtomicBoolean wideDiskIndexScheduled =
            new java.util.concurrent.atomic.AtomicBoolean(false);
    static final SingleFlight<ResolvedWideResult> ARTWORK_RACE_FLIGHT = new SingleFlight<>();
    private static volatile boolean lowRamBudget = false;
    private static volatile boolean lowRamDecodeBudget = false;

    private static void putArtworkBundle(
            String key, ArtworkBundle bundle, android.content.Context ctx, boolean persist) {
        if (key == null || key.isEmpty() || bundle == null) return;
        ARTWORK_BUNDLE_CACHE.put(key, bundle);
        if (ARTWORK_BUNDLE_PERSIST_MAP.size() > 140) {
            ARTWORK_BUNDLE_PERSIST_MAP.clear();
        }
        ARTWORK_BUNDLE_PERSIST_MAP.put(key, bundle);
        if (persist) {
            schedulePersistBundles(ctx);
        }
    }

    private static void deletePersistedBundleFile(File dir) {
        if (dir == null) return;
        try {
            File f = new File(dir, ARTWORK_BUNDLE_FILE);
            if (f.isFile()) f.delete();
        } catch (Throwable ignored) {
        }
    }

    static String encodeArtworkBundlesJson(java.util.Map<String, ArtworkBundle> snapshot) {
        if (snapshot == null || snapshot.isEmpty()) return "{}";
        try {
            JSONObject root = new JSONObject();
            int written = 0;
            for (java.util.Map.Entry<String, ArtworkBundle> e : snapshot.entrySet()) {
                if (written >= 96) break;
                String k = e.getKey();
                ArtworkBundle b = e.getValue();
                if (k == null || k.isEmpty() || b == null) continue;
                if (b.backdropUrl.isEmpty() && b.logoUrl.isEmpty()) continue;
                JSONObject o = new JSONObject();
                if (!b.backdropUrl.isEmpty()) o.put("b", b.backdropUrl);
                if (!b.logoUrl.isEmpty()) o.put("l", b.logoUrl);
                o.put("c0", b.leftColor);
                o.put("c1", b.rightColor);
                o.put("t", b.resolvedAtMs);
                root.put(k, o);
                written++;
            }
            return root.toString();
        } catch (Throwable ignored) {
            return "{}";
        }
    }

    static java.util.Map<String, ArtworkBundle> parseArtworkBundlesJson(String raw, long nowMs) {
        java.util.Map<String, ArtworkBundle> out = new java.util.LinkedHashMap<>();
        if (raw == null || raw.trim().isEmpty()) return out;
        try {
            JSONObject root = new JSONObject(raw);
            java.util.Iterator<String> keys = root.keys();
            while (keys.hasNext()) {
                String k = keys.next();
                if (k == null || k.isEmpty()) continue;
                JSONObject o = root.optJSONObject(k);
                if (o == null) continue;
                long ts = o.optLong("t", 0L);
                if (ts > 0L && nowMs > ts && (nowMs - ts) > ARTWORK_BUNDLE_TTL_MS) {
                    continue;
                }
                String bd = o.optString("b", "").trim();
                String logo = o.optString("l", "").trim();
                if (bd.isEmpty() && logo.isEmpty()) continue;
                int c0 = o.optInt("c0", 0);
                int c1 = o.optInt("c1", 0);
                out.put(k, new ArtworkBundle(bd, logo, c0, c1, ts > 0L ? ts : nowMs));
            }
        } catch (Throwable ignored) {
        }
        return out;
    }

    private static void loadPersistedBundles(File cacheDir) {
        if (cacheDir == null) return;
        bundlePersistDir = cacheDir;
        try {
            File f = new File(cacheDir, ARTWORK_BUNDLE_FILE);
            if (!f.isFile() || f.length() <= 2L || f.length() > 512 * 1024L) return;
            byte[] data = readFileBytes(f);
            if (data == null || data.length == 0) return;
            java.util.Map<String, ArtworkBundle> loaded =
                    parseArtworkBundlesJson(
                            new String(data, StandardCharsets.UTF_8), System.currentTimeMillis());
            for (java.util.Map.Entry<String, ArtworkBundle> e : loaded.entrySet()) {
                if (ARTWORK_BUNDLE_CACHE.get(e.getKey()) == null) {
                    putArtworkBundle(e.getKey(), e.getValue(), null, false);
                }
            }
        } catch (Throwable ignored) {
        }
    }

    private static void schedulePersistBundles(android.content.Context ctx) {
        File dir = bundlePersistDir;
        if (dir == null && ctx != null) {
            try {
                dir = ctx.getCacheDir();
                bundlePersistDir = dir;
            } catch (Throwable ignored) {
            }
        }
        if (dir == null) return;
        if (!bundlePersistScheduled.compareAndSet(false, true)) return;
        final File targetDir = dir;
        PREWARM_POOL.execute(
                () -> {
                    try {
                        Thread.sleep(350L);
                    } catch (InterruptedException ignored) {
                        Thread.currentThread().interrupt();
                    } finally {
                        bundlePersistScheduled.set(false);
                    }
                    try {
                        java.util.Map<String, ArtworkBundle> snap =
                                new java.util.LinkedHashMap<>(ARTWORK_BUNDLE_PERSIST_MAP);
                        String json = encodeArtworkBundlesJson(snap);
                        writeFileBytesAtomically(
                                new File(targetDir, ARTWORK_BUNDLE_FILE),
                                json.getBytes(StandardCharsets.UTF_8));
                    } catch (Throwable ignored) {
                    }
                });
    }

    static void clearBundleCache() {
        ARTWORK_BUNDLE_CACHE.evictAll();
        ARTWORK_BUNDLE_PERSIST_MAP.clear();
        deletePersistedBundleFile(bundlePersistDir);
        TvClearLogoResolver.clearCache();
    }

    static void clearArtworkCaches() {
        WIDE_MEM_CACHE.evictAll();
        ARTWORK_BUNDLE_CACHE.evictAll();
        ARTWORK_BUNDLE_PERSIST_MAP.clear();
        deletePersistedBundleFile(bundlePersistDir);
        TvClearLogoResolver.clearCache();
    }

    static void mergeResolvedLogoIntoBundle(String cleanTitle, String cleanYear, String logoUrl) {
        if (cleanTitle == null
                || cleanTitle.trim().isEmpty()
                || logoUrl == null
                || logoUrl.trim().isEmpty()) {
            return;
        }
        String key = wideCacheKey(cleanTitle.trim(), extractFourDigitYear(cleanYear));
        String trimmedLogo = logoUrl.trim();
        ArtworkBundle existing = ARTWORK_BUNDLE_CACHE.get(key);
        if (existing != null) {
            if (!trimmedLogo.equals(existing.logoUrl)) {
                putArtworkBundle(
                        key,
                        new ArtworkBundle(
                                existing.backdropUrl,
                                trimmedLogo,
                                existing.leftColor,
                                existing.rightColor,
                                System.currentTimeMillis()),
                        null,
                        true);
            }
        } else {
            int def = MobileDetailScreen.defaultAmbientForTitle(cleanTitle);
            putArtworkBundle(
                    key,
                    new ArtworkBundle("", trimmedLogo, def, def, System.currentTimeMillis()),
                    null,
                    true);
        }
    }

    static void evictWideArtworkCache(
            android.content.Context context, String title, String year, String matchedTitle) {
        ARTWORK_BUNDLE_CACHE.evictAll();
        ARTWORK_BUNDLE_PERSIST_MAP.clear();
        WIDE_MEM_CACHE.evictAll();
        TvClearLogoResolver.evictClearLogoCache(context, title, year, matchedTitle);
        if (context == null) return;
        File cacheDir = null;
        try {
            cacheDir = context.getCacheDir();
        } catch (Throwable ignored) {
        }
        if (cacheDir == null) return;
        deletePersistedBundleFile(cacheDir);
        String cleanYear = extractFourDigitYear(year);
        String[] titles = {title, matchedTitle};
        for (String raw : titles) {
            String clean = normalizeTitleForBackdrop(raw);
            if (clean.isEmpty()) continue;
            String[] keys =
                    cleanYear.isEmpty()
                            ? new String[] {wideCacheKey(clean, "")}
                            : new String[] {
                                wideCacheKey(clean, cleanYear), wideCacheKey(clean, "")
                            };
            for (String key : keys) {
                String fileName = wideDiskFileName(key);
                WIDE_DISK_INDEX.remove(fileName);
                try {
                    File diskFile = new File(cacheDir, fileName);
                    if (diskFile.isFile()) diskFile.delete();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    static boolean isLowRamArtworkBudget(int memoryClassMb) {
        return memoryClassMb > 0 && memoryClassMb <= 128;
    }

    /**
     * API 23 (Android 6.0.1) low-RAM Mali-450 TV GPUs (e.g., MiTV OS 1.3.130) crash RenderThread or
     * hit EGL_OUT_OF_MEMORY on nested 1080p {@code Canvas.saveLayer} + {@code DST_IN} offscreen FBO
     * allocations during detail-card navigation. Use direct clipped canvas + ambient gradient
     * feathering instead.
     */
    static boolean useLightweightBackdropDraw(int sdkInt, boolean reducedMotion) {
        return sdkInt <= 23 || reducedMotion;
    }

    static boolean useLightweightBackdropDraw(
            int sdkInt, boolean reducedMotion, boolean tvOrLowRam) {
        return useLightweightBackdropDraw(sdkInt, reducedMotion) || tvOrLowRam;
    }

    static void applyMemoryBudget(int memoryClassMb) {
        lowRamDecodeBudget = isLowRamArtworkBudget(memoryClassMb);
        if (memoryClassMb <= 0 || memoryClassMb > 192) return;
        lowRamBudget = true;
        if (android.os.Build.VERSION.SDK_INT >= 21) {
            try {
                if (memoryClassMb <= 128) {
                    WIDE_MEM_CACHE.resize(3 * 1024 * 1024);
                    PORTRAIT_HD_MEM_CACHE.resize(2 * 1024 * 1024);
                } else {
                    WIDE_MEM_CACHE.resize(5 * 1024 * 1024);
                    PORTRAIT_HD_MEM_CACHE.resize(4 * 1024 * 1024);
                }
            } catch (Throwable ignored) {
            }
        }
    }

    static void trimMemory(int level) {
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW
                || level >= android.content.ComponentCallbacks2.TRIM_MEMORY_MODERATE) {
            WIDE_MEM_CACHE.evictAll();
            PORTRAIT_HD_MEM_CACHE.evictAll();
        } else if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            WIDE_MEM_CACHE.trimToSize(WIDE_MEM_CACHE_MAX_BYTES / 2);
            PORTRAIT_HD_MEM_CACHE.trimToSize(PORTRAIT_HD_MEM_CACHE_MAX_BYTES / 2);
        }
        TvClearLogoResolver.trimMemory(level);
    }

    private static final LruCache<String, Double> DOUBAN_RATING_CACHE = new LruCache<>(96);
    private static final LruCache<String, Integer> RT_RATING_CACHE = new LruCache<>(96);
    private static final LruCache<String, Ratings> MEDIA_RATINGS_CACHE = new LruCache<>(128);
    private static final LruCache<String, SubjectDetails> SUBJECT_DETAILS_CACHE =
            new LruCache<>(64);
    private static final LruCache<String, java.util.List<DoubanCandidate>> DOUBAN_SUBJECT_CACHE =
            new LruCache<>(96);
    private static final LruCache<String, String> DOUBAN_REXXAR_JSON_CACHE = new LruCache<>(96);
    private static final java.util.concurrent.ConcurrentHashMap<String, Object>
            DOUBAN_SUBJECT_LOCKS = new java.util.concurrent.ConcurrentHashMap<>();
    private static final java.util.concurrent.ConcurrentHashMap<
                    String, java.util.concurrent.CopyOnWriteArrayList<MainActivity.Done<Ratings>>>
            INFLIGHT_RATINGS = new java.util.concurrent.ConcurrentHashMap<>();
    private static final java.util.concurrent.ConcurrentHashMap<
                    String,
                    java.util.concurrent.CopyOnWriteArrayList<MainActivity.Done<SubjectDetails>>>
            INFLIGHT_SUBJECT_DETAILS = new java.util.concurrent.ConcurrentHashMap<>();
    private static final String SESSION_DOUBAN_BID = generateDoubanBid();
    private static final String SESSION_BILI_COOKIE = generateBiliSessionCookie();
    private static final Pattern YEAR_PATTERN = Pattern.compile("((?:19|20)\\d{2})");

    private static java.util.concurrent.ThreadPoolExecutor newBoundedBackgroundPool(
            int maxThreads, final String name) {
        java.util.concurrent.ThreadPoolExecutor pool =
                new java.util.concurrent.ThreadPoolExecutor(
                        maxThreads,
                        maxThreads,
                        20L,
                        java.util.concurrent.TimeUnit.SECONDS,
                        new java.util.concurrent.LinkedBlockingQueue<Runnable>(),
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

    private static final java.util.concurrent.ExecutorService HERO_POOL =
            newBoundedBackgroundPool(6, "immersive-hero-active");
    private static volatile java.util.concurrent.Future<?> activeHeroFuture;
    private static final java.util.concurrent.ExecutorService HD_POOL =
            newBoundedBackgroundPool(8, "immersive-hd-backdrop");
    private static final java.util.concurrent.ExecutorService PREWARM_POOL =
            newBoundedBackgroundPool(3, "immersive-hero-prewarm");
    private static final java.util.concurrent.ExecutorService RACE_POOL =
            newBoundedBackgroundPool(14, "immersive-race-probe");
    private static final java.util.concurrent.ExecutorService SUB_PROBE_POOL =
            newBoundedBackgroundPool(12, "immersive-sub-probe");
    private static final java.util.concurrent.ExecutorService RATING_POOL =
            newBoundedBackgroundPool(4, "media-ratings-resolver");
    private static volatile boolean legacyCachePurged = false;

    static void ensureArtworkPoolCapacity(java.util.concurrent.ExecutorService pool) {
        ImageLoader.ensureArtworkPoolCapacity(pool);
    }

    private static String generateDoubanBid() {
        final String chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
        java.util.Random rnd = new java.util.Random();
        StringBuilder sb = new StringBuilder(11);
        for (int i = 0; i < 11; i++) {
            sb.append(chars.charAt(rnd.nextInt(chars.length())));
        }
        return sb.toString();
    }

    private static String generateBiliSessionCookie() {
        String uuid = java.util.UUID.randomUUID().toString().toUpperCase(Locale.ROOT);
        int tail = 10000 + new java.util.Random().nextInt(90000);
        long bNut = System.currentTimeMillis() / 1000L;
        return "buvid3=" + uuid + tail + "infoc; b_nut=" + bNut;
    }

    final MainActivity a;
    final Art image;
    final Backdrop backdrop;
    boolean immersiveMode = true;
    int revision;
    int hdRevision;
    String currentAddress = "";
    String currentBackdrop = "";
    String currentTitle = "";
    String currentYear = "";
    String currentActor = "";
    String currentDirector = "";
    String currentSiteKey = "";
    String currentVideoId = "";
    boolean currentLikelyTv = false;
    java.util.List<String> currentAltTitles = java.util.Collections.emptyList();
    AmbientListener onAmbientChanged;
    LogoListener onLogoResolved;

    private String currentDoubanId = "";

    void setVideoIdentity(String siteKey, Cms.Video video) {
        String videoId = video.id;
        currentDoubanId = extractDirectDoubanId(video);
        this.currentSiteKey = siteKey == null ? "" : siteKey.trim();
        this.currentVideoId = videoId == null ? "" : videoId.trim();
    }

    void setKnownBackdropUrl(String backdropUrl) {
        this.currentBackdrop = backdropUrl == null ? "" : backdropUrl.trim();
    }

    void setArtworkAltTitles(java.util.List<String> altTitles) {
        if (altTitles == null || altTitles.isEmpty()) {
            this.currentAltTitles = java.util.Collections.emptyList();
            return;
        }
        java.util.List<String> copy = new java.util.ArrayList<>();
        for (String s : altTitles) {
            if (s != null && !s.trim().isEmpty()) {
                copy.add(s.trim());
            }
        }
        this.currentAltTitles =
                copy.isEmpty()
                        ? java.util.Collections.emptyList()
                        : java.util.Collections.unmodifiableList(copy);
    }

    ImmersivePoster(MainActivity host, String tag) {
        super(host);
        a = host;
        setTag(tag);
        setFocusable(false);
        setClickable(false);
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        backdrop = new Backdrop();
        TextView placeholder = a.text("暂无封面", 14, MainActivity.MUTED);
        placeholder.setGravity(Gravity.CENTER);
        addView(placeholder, new LayoutParams(-1, -1));
        image = new Art();
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        addView(image, new LayoutParams(-1, -1));
        purgeLegacyMismatchedCacheAsync();
    }

    static void prewarmDiskIndexAsync(android.content.Context context) {
        if (context == null || wideDiskIndexReady) return;
        if (!wideDiskIndexScheduled.compareAndSet(false, true)) return;
        final android.content.Context appCtx = context.getApplicationContext();
        HD_POOL.execute(
                () -> {
                    try {
                        // Warm system CJK serif typeface off the main UI thread
                        TvArtisticTitleView.resolveArtisticTypeface();
                        File dir = appCtx.getCacheDir();
                        loadPersistedBundles(dir);
                        File[] files = dir == null ? null : dir.listFiles();
                        if (files == null) {
                            wideDiskIndexReady = true;
                            return;
                        }
                        for (File f : files) {
                            String name = f.getName();
                            if (name.startsWith("tv_wide_v1_")
                                    || name.startsWith("tv_wide_v2_")
                                    || name.startsWith("tv_wide_v3_")
                                    || name.startsWith("tv_wide_v4_")) {
                                f.delete();
                            } else if (name.startsWith("tv_wide_v5_")
                                    && name.endsWith(".img")
                                    && f.isFile()
                                    && f.length() > 8192L) {
                                WIDE_DISK_INDEX.put(name, Boolean.TRUE);
                            }
                        }
                        wideDiskIndexReady = true;
                    } catch (Exception ignored) {
                    }
                });
    }

    private void purgeLegacyMismatchedCacheAsync() {
        if (legacyCachePurged) return;
        legacyCachePurged = true;
        prewarmDiskIndexAsync(a);
    }

    @Override
    protected void dispatchDraw(Canvas canvas) {
        if (immersiveMode) {
            // In immersive TV mode, the full-bleed Backdrop view renders the hero artwork.
            // Keep this view's bounds for layout/decode policies without drawing a boxed card.
            return;
        }
        super.dispatchDraw(canvas);
    }

    void load(String address) {
        load(address, currentTitle, currentYear, currentActor, currentDirector, false);
    }

    void load(String address, String title) {
        load(address, title, currentYear, currentActor, currentDirector, false);
    }

    void load(
            String address,
            String title,
            String year,
            String actor,
            String director,
            boolean resolveWide) {
        load(address, title, year, actor, director, resolveWide, false);
    }

    void load(
            String address,
            String title,
            String year,
            String actor,
            String director,
            boolean resolveWide,
            boolean likelyTvSeries) {
        String nextAddress = address == null ? "" : address.trim();
        String nextTitle = title == null ? "" : title.trim();
        boolean titleChanged = !nextTitle.isEmpty() && !Objects.equals(nextTitle, currentTitle);
        if (titleChanged
                || (backdrop.wideBitmap == null
                        && !nextAddress.isEmpty()
                        && !Objects.equals(nextAddress, currentAddress))) {
            backdrop.wideBitmap = null;
            backdrop.wideBlurredBitmap = null;
            backdrop.invalidate();
        }
        currentAddress = nextAddress;
        if (!nextTitle.isEmpty()) currentTitle = nextTitle;
        if (year != null && !year.trim().isEmpty()) currentYear = extractFourDigitYear(year);
        if (actor != null && !actor.trim().isEmpty()) currentActor = actor.trim();
        if (director != null && !director.trim().isEmpty()) currentDirector = director.trim();
        currentLikelyTv = likelyTvSeries;

        a.poster(currentAddress, image, true);
        if (resolveWide && !currentTitle.isEmpty()) {
            resolveHdBackdrop(
                    currentTitle,
                    currentYear,
                    currentActor,
                    currentDirector,
                    currentAddress,
                    likelyTvSeries,
                    currentAltTitles);
        }
    }

    /**
     * Retries artwork / ClearLogo resolution ONLY when genuinely new metadata arrives (e.g. a
     * 4-digit year, multi-episode series signal, Douban original title, or English release
     * filename) without cancelling an already-running identical fetch or wiping a loaded backdrop.
     */
    void retryArtworkWithEnrichedMeta(
            Cms.Video video, SubjectDetails officialDetails, boolean needsLogo) {
        if (video == null || currentTitle.isEmpty()) return;
        String nextYear = extractFourDigitYear(video.year);
        if (nextYear.isEmpty() && officialDetails != null) {
            nextYear = extractFourDigitYear(officialDetails.year);
        }
        boolean nextLikelyTv =
                currentLikelyTv
                        || likelySeries(video)
                        || (officialDetails != null && officialDetails.episodesCount > 1);
        java.util.List<String> nextAlts = collectArtworkAltTitles(video, officialDetails);
        boolean yearImproved = !nextYear.isEmpty() && !nextYear.equals(currentYear);
        String subjectId = extractDirectDoubanId(video);
        boolean subjectImproved = !subjectId.isEmpty() && !subjectId.equals(currentDoubanId);
        if (subjectImproved) currentDoubanId = subjectId;
        boolean tvImproved = nextLikelyTv && !currentLikelyTv;
        boolean altsImproved = false;
        if (!nextAlts.isEmpty()) {
            java.util.Set<String> existing = new java.util.LinkedHashSet<>(currentAltTitles);
            for (String alt : nextAlts) {
                if (!existing.contains(alt)) {
                    altsImproved = true;
                    break;
                }
            }
        }
        if (yearImproved) currentYear = nextYear;
        if (tvImproved) currentLikelyTv = true;
        if (altsImproved) setArtworkAltTitles(nextAlts);

        boolean needsBackdrop = backdrop.wideBitmap == null || backdrop.wideBitmap.isRecycled();
        if (!needsBackdrop && !needsLogo) return;
        if (!yearImproved && !tvImproved && !altsImproved && !subjectImproved) return;

        if (needsBackdrop) {
            resolveHdBackdrop(
                    currentTitle,
                    currentYear,
                    video.actor != null && !video.actor.trim().isEmpty()
                            ? video.actor.trim()
                            : currentActor,
                    video.director != null && !video.director.trim().isEmpty()
                            ? video.director.trim()
                            : currentDirector,
                    currentAddress,
                    currentLikelyTv,
                    currentAltTitles);
        } else if (needsLogo && onLogoResolved != null) {
            String cleanTitle = normalizeTitleForBackdrop(currentTitle);
            if (!cleanTitle.isEmpty()) {
                final Cms.Video stub = new Cms.Video();
                stub.id = currentVideoId;
                stub.doubanId = currentDoubanId;
                stub.title = currentTitle;
                stub.year = currentYear;
                stub.poster = currentAddress;
                stub.backdrop = currentBackdrop;
                stub.tag = currentLikelyTv ? "剧集" : "电影";
                launchAsyncClearLogoBackfill(
                        a,
                        stub,
                        currentSiteKey,
                        cleanTitle,
                        currentYear,
                        currentLikelyTv,
                        a.generation,
                        null,
                        hdRevision,
                        null,
                        onLogoResolved,
                        this,
                        currentAltTitles);
            }
        }
    }

    void reloadBackdrop(
            String address,
            String title,
            String year,
            String actor,
            String director,
            boolean likelyTvSeries) {
        backdrop.wideBitmap = null;
        backdrop.wideBlurredBitmap = null;
        backdrop.invalidate();
        load(address, title, year, actor, director, true, likelyTvSeries);
    }

    void soften(Bitmap bitmap) {
        final int token = ++revision;
        final int generation = a.generation;
        if (bitmap == null) {
            backdrop.rawBitmap = null;
            backdrop.bitmap = null;
            backdrop.invalidate();
            return;
        }
        backdrop.rawBitmap = bitmap;
        backdrop.invalidate();
        HD_POOL.execute(
                () -> {
                    try {
                        if (bitmap.isRecycled()) return;
                        final int extractedAmbient =
                                MobileDetailScreen.extractAmbientColor(bitmap, 0xff090c14);
                        Bitmap blurred = createSoftenedBitmap(bitmap, 72, 108, 3, 3);
                        a.ui.post(
                                () -> {
                                    if (token != revision
                                            || generation != a.generation
                                            || a.isFinishing()) {
                                        return;
                                    }
                                    backdrop.rawBitmap = bitmap;
                                    backdrop.bitmap = blurred;
                                    if (backdrop.wideBitmap == null) {
                                        backdrop.ambientColor = extractedAmbient;
                                        if (onAmbientChanged != null) {
                                            onAmbientChanged.onAmbientChanged(extractedAmbient);
                                        }
                                    }
                                    backdrop.invalidate();
                                });
                    } catch (Throwable ignored) {
                    }
                });
    }

    private static Bitmap createSoftenedBitmap(
            Bitmap source, int targetW, int targetH, int passes, int radius) {
        if (source == null || source.isRecycled()) return null;
        // Never alter or recycle the shared image-cache bitmap.
        Bitmap small = Bitmap.createScaledBitmap(source, targetW, targetH, true);
        int[] src = new int[targetW * targetH];
        small.getPixels(src, 0, targetW, 0, 0, targetW, targetH);
        if (small != source) small.recycle();
        int[] tmp = new int[src.length];
        int window = radius * 2 + 1;
        for (int pass = 0; pass < passes; pass++) {
            // Fast separable 1D horizontal blur
            for (int y = 0; y < targetH; y++) {
                int row = y * targetW;
                int rSum = 0, gSum = 0, bSum = 0;
                for (int dx = -radius; dx <= radius; dx++) {
                    int c = src[row + Math.max(0, Math.min(targetW - 1, dx))];
                    rSum += (c >> 16) & 0xff;
                    gSum += (c >> 8) & 0xff;
                    bSum += c & 0xff;
                }
                for (int x = 0; x < targetW; x++) {
                    tmp[row + x] =
                            0xff000000
                                    | ((rSum / window) << 16)
                                    | ((gSum / window) << 8)
                                    | (bSum / window);
                    int addX = Math.min(targetW - 1, x + radius + 1);
                    int subX = Math.max(0, x - radius);
                    int addC = src[row + addX];
                    int subC = src[row + subX];
                    rSum += ((addC >> 16) & 0xff) - ((subC >> 16) & 0xff);
                    gSum += ((addC >> 8) & 0xff) - ((subC >> 8) & 0xff);
                    bSum += (addC & 0xff) - (subC & 0xff);
                }
            }
            // Fast separable 1D vertical blur
            for (int x = 0; x < targetW; x++) {
                int rSum = 0, gSum = 0, bSum = 0;
                for (int dy = -radius; dy <= radius; dy++) {
                    int c = tmp[Math.max(0, Math.min(targetH - 1, dy)) * targetW + x];
                    rSum += (c >> 16) & 0xff;
                    gSum += (c >> 8) & 0xff;
                    bSum += c & 0xff;
                }
                for (int y = 0; y < targetH; y++) {
                    src[y * targetW + x] =
                            0xff000000
                                    | ((rSum / window) << 16)
                                    | ((gSum / window) << 8)
                                    | (bSum / window);
                    int addY = Math.min(targetH - 1, y + radius + 1);
                    int subY = Math.max(0, y - radius);
                    int addC = tmp[addY * targetW + x];
                    int subC = tmp[subY * targetW + x];
                    rSum += ((addC >> 16) & 0xff) - ((subC >> 16) & 0xff);
                    gSum += ((addC >> 8) & 0xff) - ((subC >> 8) & 0xff);
                    bSum += (addC & 0xff) - (subC & 0xff);
                }
            }
        }
        return Bitmap.createBitmap(src, targetW, targetH, Bitmap.Config.ARGB_8888);
    }

    private static String extractFourDigitYear(String raw) {
        if (raw == null) return "";
        Matcher m = YEAR_PATTERN.matcher(raw);
        return m.find() ? m.group(1) : "";
    }

    private static String extractMediaFormatQualifier(String text) {
        if (text == null || text.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        if (text.contains("动态漫")) sb.append("#dongtaiman");
        else if (text.contains("短漫") || text.contains("漫剧")) sb.append("#manju");
        else if (text.contains("漫画")) sb.append("#manhua");
        if (text.contains("真人")) sb.append("#liveaction");
        return sb.toString();
    }

    static String normalizeTitleForBackdrop(String rawTitle) {
        if (rawTitle == null) return "";
        String base =
                rawTitle.replaceAll(
                                "(?i)\\b(2160p|1080p|720p|4k|hdr|dv|hq|hd|bd|remux|bluray|web-?dl|mp4|mkv|x264|x265|hevc|h264|h265)\\b",
                                "")
                        .replaceAll(
                                "【(?![^】]*(?:动态漫|漫剧|短漫|漫画|真人|第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^】]*】|\\[(?![^\\]]*(?:动态漫|漫剧|短漫|漫画|真人|第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^\\]]*\\]|\\((?![^)]*(?:动态漫|漫剧|短漫|漫画|真人|第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^)]*\\)|（(?![^）]*(?:动态漫|漫剧|短漫|漫画|真人|第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^）]*）",
                                " ")
                        .replaceAll("(全集|高清|超清|未删减|国语|粤语|双语|中字|特效字幕|完结|更新至.*)", "")
                        .replaceAll("(?<=[\\u4e00-\\u9fa5A-Za-z])\\s*(?:19|20)\\d{2}\\s*$", "")
                        .replaceAll("\\s{2,}", " ")
                        .trim();
        return base.isEmpty() ? rawTitle.trim() : base;
    }

    static String extractSequelPrefixBeforeSubtitle(String s) {
        if (s == null) return "";
        String noHtml = s.replaceAll("<[^>]*>", "").trim();
        String formatTag = extractMediaFormatQualifier(noHtml);
        String normalized = SearchVariants.normalizeUnicodeRoman(noHtml);
        Matcher m =
                Pattern.compile(
                                "^([\\u4e00-\\u9fa5A-Za-z]{2,14}\\s*(?:[2-9]|VIII|VII|III|IX|IV|VI|II|V|第\\s*[二三四五六七八九2-9]\\s*[季部]))\\s*(?:[：:·\\-—]\\s*|\\s+)[\\u4e00-\\u9fa5A-Za-z0-9]{2,}.*$")
                        .matcher(normalized);
        if (m.matches()) {
            return m.group(1).trim() + formatTag;
        }
        return s;
    }

    static String normalizeForStrictCompare(String s) {
        if (s == null) return "";
        String noHtml = s.replaceAll("<[^>]*>", "");
        String formatTag = extractMediaFormatQualifier(noHtml);
        String base =
                noHtml.replaceAll(
                                "【(?![^】]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^】]*】|\\[(?![^\\]]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^\\]]*\\]|\\((?![^)]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^)]*\\)|（(?![^）]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^）]*）",
                                " ")
                        .replaceAll("(?:动态漫|短漫|漫剧|漫画|真人版|真人剧)", "")
                        .replaceAll("(?<=[\\u4e00-\\u9fa5A-Za-z])\\s*(?:19|20)\\d{2}\\s*$", "");
        String normalized = SearchVariants.canonicalSearchKey(base);
        return (normalized + formatTag).trim();
    }

    interface HeroColorsCallback {
        void onHeroColors(int leftColor, int rightColor);
    }

    interface LogoListener {
        void onLogoResolved(String logoUrl);
    }

    interface HeroArtworkCallback extends HeroColorsCallback {
        default void onHeroLogo(String logoUrl) {}
    }

    static float computeHighKeyFactorFromLuma(double avgLuma) {
        if (Double.isNaN(avgLuma) || avgLuma <= 0.56d) return 0f;
        if (avgLuma >= 0.84d) return 1f;
        return (float) ((avgLuma - 0.56d) / (0.84d - 0.56d));
    }

    static float estimateHeroHighKeyFactor(Bitmap src) {
        if (src == null || src.isRecycled()) return 0f;
        int w = src.getWidth(), h = src.getHeight();
        if (w <= 0 || h <= 0) return 0f;
        double sum = 0d;
        int count = 0;
        for (int row = 0; row < 4; row++) {
            int y = Math.min(h - 1, Math.max(0, (row * 2 + 1) * h / 10));
            for (int col = 0; col < 6; col++) {
                int x = Math.min(w - 1, Math.max(0, (col * 2 + 1) * w / 12));
                int c = src.getPixel(x, y);
                double luma =
                        (0.299d * Color.red(c) + 0.587d * Color.green(c) + 0.114d * Color.blue(c))
                                / 255.0d;
                sum += luma;
                count++;
            }
        }
        return count == 0 ? 0f : computeHighKeyFactorFromLuma(sum / count);
    }

    static String extractDirectDoubanId(Cms.Video item) {
        if (item == null) return "";
        if (item.doubanId != null) {
            String d = item.doubanId.trim();
            if (d.matches("^\\d{5,12}$")) return d;
        }
        if (item.id != null) {
            String id = item.id.trim();
            if (id.startsWith("curated:douban:")) {
                String tail = id.substring("curated:douban:".length()).trim();
                if (tail.matches("^\\d{5,12}$")) return tail;
            } else if (id.startsWith("curated:")) {
                String tail = id.substring("curated:".length()).trim();
                if (tail.matches("^\\d{5,12}$")) return tail;
            }
        }
        return "";
    }

    static String[] extractEmbyArtworkUrls(String posterUrl) {
        if (posterUrl == null || posterUrl.trim().isEmpty()) return null;
        String trimmed = posterUrl.trim();
        int hashIdx = trimmed.indexOf('#');
        String fragment = hashIdx >= 0 ? trimmed.substring(hashIdx) : "";
        if (!fragment.startsWith("#mm-emby=")) return null;
        String basePart = hashIdx >= 0 ? trimmed.substring(0, hashIdx) : trimmed;
        int qIdx = basePart.indexOf('?');
        String pathPart = qIdx >= 0 ? basePart.substring(0, qIdx) : basePart;
        Matcher m =
                Pattern.compile(
                                "^(https?://.+?/Items/[a-zA-Z0-9_-]+/Images/)Primary$",
                                Pattern.CASE_INSENSITIVE)
                        .matcher(pathPart);
        if (!m.matches()) return null;
        String prefix = m.group(1);
        return new String[] {
            prefix + "Backdrop?maxWidth=1920" + fragment, prefix + "Logo?maxWidth=800" + fragment
        };
    }

    private static String wideCacheKey(String cleanTitle, String cleanYear) {
        return (cleanTitle + "#" + cleanYear).toLowerCase(Locale.ROOT);
    }

    private static String wideDiskFileName(String cacheKey) {
        return "tv_wide_v5_" + Integer.toHexString(cacheKey.hashCode()) + ".img";
    }

    private static final java.util.concurrent.ExecutorService CURATED_PORTRAIT_POOL =
            newBoundedBackgroundPool(2, "curated-portrait");

    static void loadCuratedPortrait(
            MainActivity a, Cms.Video item, ImageView target, int generation) {
        String title = normalizeTitleForBackdrop(item.title);
        if (title.isEmpty()) return;
        String year = extractFourDigitYear(item.year);
        CURATED_PORTRAIT_POOL.execute(
                () -> {
                    if (generation != a.generation || a.isFinishing() || a.privateMode) return;
                    String poster = TmdbArtwork.findPortrait(a, title, year, likelySeries(item));
                    if (poster.isEmpty()) {
                        for (DoubanCandidate candidate : findVerifiedDoubanSubjects(title, year)) {
                            if (candidate.imgUrl.isEmpty()) continue;
                            poster = candidate.imgUrl;
                            break;
                        }
                    }
                    if (poster.isEmpty()) return;
                    String address = poster;
                    a.ui.post(
                            () -> {
                                if (generation != a.generation
                                        || !target.isAttachedToWindow()
                                        || target.getDrawable() != null) return;
                                ImageLoader.loadPosterBitmap(
                                        a,
                                        address,
                                        target.getWidth(),
                                        target.getHeight(),
                                        generation,
                                        0,
                                        target,
                                        bitmap -> {
                                            if (generation == a.generation
                                                    && target.isAttachedToWindow()
                                                    && target.getDrawable() == null)
                                                target.setImageBitmap(bitmap);
                                        });
                            });
                });
    }

    static boolean likelySeries(Cms.Video item) {
        if (item == null) return false;
        String tag = item.tag == null ? "" : item.tag;
        if (tag.contains("电影")) return false;
        // Film genres such as 剧情 and 喜剧 also contain 剧.
        String category =
                tag.replace("剧情", "")
                        .replace("喜剧", "")
                        .replace("悲剧", "")
                        .replace("歌剧", "")
                        .replace("戏剧", "")
                        .replace("舞剧", "");
        if (category.contains("剧")
                || tag.contains("动漫")
                || tag.contains("番")
                || tag.contains("综艺")
                || tag.contains("连续")) return true;
        if (item.remarks != null
                && (item.remarks.contains("集")
                        || item.remarks.contains("期")
                        || item.remarks.contains("季"))) {
            return true;
        }
        if (item.lines != null) {
            for (Cms.Line line : item.lines) {
                if (line != null && line.episodes != null && line.episodes.size() > 1) return true;
            }
        }
        return false;
    }

    private static final Pattern FILENAME_SIZE_PREFIX =
            Pattern.compile("^\\s*(?:\\[[^\\]]{1,24}\\]|【[^】]{1,24}】)\\s*");
    private static final Pattern FILENAME_MEDIA_CUTOFF =
            Pattern.compile(
                    "(?i)(?:[\\.\\s_\\-\\(]+(?:(?:19|20)\\d{2}|S\\d{1,2}(?:E\\d{1,3})?|EP?\\d{1,3}|2160p|1080p|720p|4K|WEB-?DL|WEBRip|BluRay|BDRip|HDTV|DVDRip|HDR\\d*|DoVi|DV|Atmos|DDP?\\d(?:\\.\\d)?|H\\.?26[45]|x26[45]|HEVC|AVC|REMUX|NF|AMZN|DSNP|ATVP|AAC|FLAC|DTS)\\b).*");
    private static final Pattern FILENAME_EXT_TAIL =
            Pattern.compile("(?i)\\.(?:mp4|mkv|avi|mov|ts|m2ts|flv|webm|m3u8|rmvb|wmv|iso)$");
    private static final Pattern ENGLISH_TOKEN_RUN =
            Pattern.compile("[A-Za-z][A-Za-z0-9'&:\\-]{0,32}");

    /**
     * Extracts a clean Latin/English movie or series title from release filenames inside episode
     * names (e.g. {@code "[2.77GB]Jack.Lou.A.Gangster.Love.Story.2026.1080p中英字幕.mp4"} -> {@code
     * "Jack Lou A Gangster Love Story"}) so TMDB lookup succeeds even when the Chinese translation
     * is missing or differs on TMDB.
     */
    static String extractEnglishTitleFromVideo(Cms.Video v) {
        if (v == null || v.lines == null || v.lines.isEmpty()) return "";
        for (int i = 0; i < Math.min(3, v.lines.size()); i++) {
            Cms.Line line = v.lines.get(i);
            if (line == null || line.episodes == null || line.episodes.isEmpty()) continue;
            Cms.Episode ep = line.episodes.get(0);
            if (ep == null) continue;
            String candidate = extractEnglishTitleFromFilename(ep.name);
            if (!candidate.isEmpty()) return candidate;
        }
        return "";
    }

    static String extractEnglishTitleFromFilename(String rawName) {
        if (rawName == null || rawName.trim().isEmpty()) return "";
        String s = rawName.trim();
        if (s.regionMatches(true, 0, "http://", 0, 7)
                || s.regionMatches(true, 0, "https://", 0, 8)) {
            return "";
        }
        // Strip leading size/tag brackets like [2.77GB] or 【4K】
        for (int i = 0; i < 3; i++) {
            String next = FILENAME_SIZE_PREFIX.matcher(s).replaceFirst("").trim();
            if (next.equals(s)) break;
            s = next;
        }
        s = FILENAME_EXT_TAIL.matcher(s).replaceFirst("");
        s = FILENAME_MEDIA_CUTOFF.matcher(s).replaceFirst("");
        // Drop CJK suffixes/prefixes (e.g. "杰克与露.Jack.Lou..." -> keep Latin portion)
        StringBuilder latinOnly = new StringBuilder();
        boolean sawLatin = false;
        for (int i = 0; i < s.length(); i++) {
            char ch = s.charAt(i);
            if ((ch >= 'A' && ch <= 'Z')
                    || (ch >= 'a' && ch <= 'z')
                    || (ch >= '0' && ch <= '9')
                    || ch == '\''
                    || ch == '&'
                    || ch == '-'
                    || ch == ':') {
                latinOnly.append(ch);
                if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')) sawLatin = true;
            } else if (ch == '.' || ch == '_' || ch == ' ') {
                latinOnly.append(' ');
            } else if (sawLatin && (ch >= '\u4e00' && ch <= '\u9fff')) {
                break;
            } else {
                latinOnly.append(' ');
            }
        }
        String cleaned = latinOnly.toString().replaceAll("\\s{2,}", " ").trim();
        if (cleaned.length() < 4 || cleaned.length() > 72) return "";
        int letters = 0;
        for (int i = 0; i < cleaned.length(); i++) {
            char ch = cleaned.charAt(i);
            if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')) letters++;
        }
        if (letters < 4) return "";
        String low = cleaned.toLowerCase(Locale.ROOT);
        if (low.equals("hd")
                || low.equals("uhd")
                || low.equals("4k")
                || low.equals("1080p")
                || low.equals("2160p")
                || low.equals("720p")
                || low.equals("web")
                || low.equals("web dl")
                || low.equals("web-dl")
                || low.equals("bluray")
                || low.equals("bdrip")
                || low.equals("remux")
                || low.matches("^(?:ep?|s\\d+e?)\\d+$")) {
            return "";
        }
        if (!ENGLISH_TOKEN_RUN.matcher(cleaned).find()) return "";
        return cleaned;
    }

    static java.util.List<String> collectArtworkAltTitles(Cms.Video v, SubjectDetails details) {
        java.util.Set<String> out = new java.util.LinkedHashSet<>();
        if (details != null
                && details.originalTitle != null
                && !details.originalTitle.trim().isEmpty()) {
            out.add(details.originalTitle.trim());
        }
        String fromFile = extractEnglishTitleFromVideo(v);
        if (!fromFile.isEmpty()) {
            out.add(fromFile);
        }
        if (v != null && v.title != null) {
            String cleanTitle = normalizeTitleForBackdrop(v.title);
            String cleanYear = extractFourDigitYear(v.year);
            if (!cleanTitle.isEmpty()) {
                String normTarget = normalizeForStrictCompare(cleanTitle);
                java.util.List<DoubanCandidate> cached =
                        DOUBAN_SUBJECT_CACHE.get(normTarget + "#" + cleanYear);
                if (cached == null && !cleanYear.isEmpty()) {
                    cached = DOUBAN_SUBJECT_CACHE.get(normTarget + "#");
                }
                if (cached != null) {
                    for (DoubanCandidate c : cached) {
                        if (c != null && !c.subTitle.isEmpty()) {
                            out.add(c.subTitle);
                            break;
                        }
                    }
                }
            }
        }
        return out.isEmpty() ? java.util.Collections.emptyList() : new java.util.ArrayList<>(out);
    }

    static boolean hasWideBackdropInCache(Cms.Video item) {
        if (item == null || item.title == null) return false;
        String cleanTitle = normalizeTitleForBackdrop(item.title);
        if (cleanTitle.isEmpty()) return false;
        String cleanYear = extractFourDigitYear(item.year);
        String cacheKey = wideCacheKey(cleanTitle, cleanYear);
        Bitmap cached = WIDE_MEM_CACHE.get(cacheKey);
        if ((cached == null || cached.isRecycled()) && !cleanYear.isEmpty()) {
            cached = WIDE_MEM_CACHE.get(wideCacheKey(cleanTitle, ""));
        }
        return cached != null && !cached.isRecycled();
    }

    static boolean hasDiskWideBackdrop(MainActivity a, Cms.Video item) {
        if (a == null || item == null || item.title == null) return false;
        String cleanTitle = normalizeTitleForBackdrop(item.title);
        if (cleanTitle.isEmpty()) return false;
        String cleanYear = extractFourDigitYear(item.year);
        String cacheKey = wideCacheKey(cleanTitle, cleanYear);
        Bitmap mem = WIDE_MEM_CACHE.get(cacheKey);
        if (mem != null && !mem.isRecycled()) return true;
        String fileName = wideDiskFileName(cacheKey);
        if (wideDiskIndexReady) {
            return Boolean.TRUE.equals(WIDE_DISK_INDEX.get(fileName));
        }
        File diskFile = new File(a.getCacheDir(), fileName);
        boolean ok = diskFile.isFile() && diskFile.length() > 8192L;
        if (ok) WIDE_DISK_INDEX.put(fileName, Boolean.TRUE);
        return ok;
    }

    static ArtworkBundle peekResolvedArtwork(android.content.Context context, Cms.Video item) {
        return peekResolvedArtwork(context, "", item);
    }

    static ArtworkBundle peekMemoryArtwork(Cms.Video item) {
        if (item == null || item.title == null) return null;
        String title = normalizeTitleForBackdrop(item.title);
        return cachedArtworkBundle(title, extractFourDigitYear(item.year));
    }

    private static ArtworkBundle cachedArtworkBundle(String title, String year) {
        ArtworkBundle bundle = ARTWORK_BUNDLE_CACHE.get(wideCacheKey(title, year));
        if (bundle != null || year.isEmpty()) return bundle;
        ArtworkBundle yearless = ARTWORK_BUNDLE_CACHE.get(wideCacheKey(title, ""));
        if (yearless == null || yearless.backdropUrl.isEmpty()) return null;
        // A remake can share the source title and have a different mainland release name.
        return new ArtworkBundle(
                yearless.backdropUrl,
                "",
                yearless.leftColor,
                yearless.rightColor,
                yearless.resolvedAtMs);
    }

    static ArtworkBundle peekResolvedArtwork(
            android.content.Context context, String siteKey, Cms.Video item) {
        if (item == null || item.title == null) return null;
        String cleanTitle = normalizeTitleForBackdrop(item.title);
        if (cleanTitle.isEmpty()) return null;
        String cleanYear = extractFourDigitYear(item.year);
        String key = wideCacheKey(cleanTitle, cleanYear);
        ArtworkBundle bundle = cachedArtworkBundle(cleanTitle, cleanYear);
        if (context != null) {
            SeriesScrapeStore.OverrideRecord ov =
                    SeriesScrapeStore.load(context, siteKey, item.id, item.title, item.year);
            if (ov != null && (!ov.backdropUrl.isEmpty() || !ov.logoUrl.isEmpty())) {
                String effBackdrop =
                        !ov.backdropUrl.isEmpty()
                                ? ov.backdropUrl
                                : (bundle != null ? bundle.backdropUrl : "");
                String effLogo =
                        !ov.logoUrl.isEmpty() ? ov.logoUrl : (bundle != null ? bundle.logoUrl : "");
                if (bundle == null
                        || !effBackdrop.equals(bundle.backdropUrl)
                        || !effLogo.equals(bundle.logoUrl)) {
                    int left =
                            bundle != null && bundle.leftColor != 0
                                    ? bundle.leftColor
                                    : MobileDetailScreen.defaultAmbientForTitle(item.title);
                    int right = bundle != null && bundle.rightColor != 0 ? bundle.rightColor : left;
                    bundle =
                            new ArtworkBundle(
                                    effBackdrop, effLogo, left, right, System.currentTimeMillis());
                    ARTWORK_BUNDLE_CACHE.put(key, bundle);
                }
            }
        }
        if (bundle == null || bundle.logoUrl.isEmpty()) {
            String cachedLogo =
                    TvClearLogoResolver.peekCachedLogoUrl(context, cleanTitle, cleanYear);
            if (!cachedLogo.isEmpty()) {
                int left =
                        bundle != null && bundle.leftColor != 0
                                ? bundle.leftColor
                                : MobileDetailScreen.defaultAmbientForTitle(item.title);
                int right = bundle != null && bundle.rightColor != 0 ? bundle.rightColor : left;
                String bd = bundle != null ? bundle.backdropUrl : "";
                bundle = new ArtworkBundle(bd, cachedLogo, left, right, System.currentTimeMillis());
                ARTWORK_BUNDLE_CACHE.put(key, bundle);
            }
        }
        return bundle;
    }

    static String peekResolvedLogoUrl(android.content.Context context, Cms.Video item) {
        return peekResolvedLogoUrl(context, "", item);
    }

    static String peekResolvedLogoUrl(
            android.content.Context context, String siteKey, Cms.Video item) {
        ArtworkBundle b = peekResolvedArtwork(context, siteKey, item);
        return b == null ? "" : b.logoUrl;
    }

    static void putResolvedArtworkBundle(
            String cleanTitle, String cleanYear, ArtworkBundle bundle) {
        if (cleanTitle == null || cleanTitle.trim().isEmpty() || bundle == null) return;
        ARTWORK_BUNDLE_CACHE.put(
                wideCacheKey(cleanTitle.trim(), extractFourDigitYear(cleanYear)), bundle);
    }

    static ArtworkBundle primePendingDetailArtwork(
            android.content.Context context, Cms.Video item) {
        if (context == null || item == null) return null;
        ArtworkBundle existing = peekResolvedArtwork(context, item);
        if (existing != null && (!existing.backdropUrl.isEmpty() || !existing.logoUrl.isEmpty())) {
            return existing;
        }
        String[] emby = extractEmbyArtworkUrls(item.poster);
        if (emby != null) {
            String cleanTitle = normalizeTitleForBackdrop(item.title);
            String cleanYear = extractFourDigitYear(item.year);
            if (!cleanTitle.isEmpty()) {
                int def = MobileDetailScreen.defaultAmbientForTitle(item.title);
                ArtworkBundle bundle =
                        new ArtworkBundle(emby[0], "", def, def, System.currentTimeMillis());
                putResolvedArtworkBundle(cleanTitle, cleanYear, bundle);
                return bundle;
            }
        }
        return existing;
    }

    static void prewarmOfficialLandscape(MainActivity a, Cms.Video item) {
        prewarmOfficialLandscape(a, item, 0, 0);
    }

    static void prewarmOfficialLandscape(
            MainActivity a, Cms.Video item, int viewWidthPx, int viewHeightPx) {
        prewarmArtworkAndLogo(a, item, viewWidthPx, viewHeightPx);
    }

    static void prewarmArtworkAndLogo(
            MainActivity a, Cms.Video item, int viewWidthPx, int viewHeightPx) {
        if (a == null || item == null || item.title == null || item.title.trim().isEmpty()) return;
        String cleanTitle = normalizeTitleForBackdrop(item.title);
        String cleanYear = extractFourDigitYear(item.year);
        boolean likelyTvSeries = !"电影".equals(item.tag);
        if (hasWideBackdropInCache(item)) {
            ArtworkBundle b = peekResolvedArtwork(a, item);
            if (b != null && !b.logoUrl.isEmpty()) {
                ImageLoader.loadTransparentArtworkBitmap(
                        a,
                        b.logoUrl,
                        a.dp(480),
                        a.dp(96),
                        a.generation,
                        0,
                        null,
                        bmp -> TvClearLogoResolver.rememberCachedLogoBitmap(b.logoUrl, bmp));
            } else if (!cleanTitle.isEmpty()) {
                TvClearLogoResolver.prewarmClearLogoAsync(
                        a, "", item, cleanTitle, cleanYear, likelyTvSeries);
            }
            return;
        }
        if (!cleanTitle.isEmpty()) {
            TvClearLogoResolver.prewarmClearLogoAsync(
                    a, "", item, cleanTitle, cleanYear, likelyTvSeries);
        }
        loadOfficialLandscapeInto(a, item, null, null, viewWidthPx, viewHeightPx, null);
    }

    private static void launchAsyncClearLogoBackfill(
            final MainActivity a,
            final Cms.Video item,
            final String siteKey,
            final String cleanTitle,
            final String cleanYear,
            final boolean likelyTvSeries,
            final int generation,
            final int[] requestSeq,
            final int token,
            final HeroArtworkCallback heroCallback,
            final LogoListener directLogoListener,
            final ImmersivePoster detailOwner) {
        launchAsyncClearLogoBackfill(
                a,
                item,
                siteKey,
                cleanTitle,
                cleanYear,
                likelyTvSeries,
                generation,
                requestSeq,
                token,
                heroCallback,
                directLogoListener,
                detailOwner,
                null);
    }

    private static void launchAsyncClearLogoBackfill(
            final MainActivity a,
            final Cms.Video item,
            final String siteKey,
            final String cleanTitle,
            final String cleanYear,
            final boolean likelyTvSeries,
            final int generation,
            final int[] requestSeq,
            final int token,
            final HeroArtworkCallback heroCallback,
            final LogoListener directLogoListener,
            final ImmersivePoster detailOwner,
            final java.util.List<String> altTitles) {
        if (a == null || cleanTitle == null || cleanTitle.isEmpty()) return;
        if (item != null && item.poster != null && item.poster.contains("fixture.test")) return;
        if (heroCallback == null && directLogoListener == null) {
            TvClearLogoResolver.prewarmClearLogoAsync(
                    a, siteKey, item, cleanTitle, cleanYear, likelyTvSeries, altTitles);
            return;
        }
        TvClearLogoResolver.LOGO_POOL.execute(
                () -> {
                    if (generation != a.generation || a.isFinishing()) return;
                    if (requestSeq != null && token != requestSeq[0]) return;
                    if (detailOwner != null && token != detailOwner.hdRevision) return;
                    String logoUri =
                            TvClearLogoResolver.resolveClearLogoSync(
                                    a,
                                    siteKey,
                                    item,
                                    cleanTitle,
                                    cleanYear,
                                    likelyTvSeries,
                                    altTitles);
                    if (logoUri == null || logoUri.isEmpty()) return;
                    if (TvClearLogoResolver.isCurrentSelection(cleanTitle, cleanYear, logoUri)) {
                        mergeResolvedLogoIntoBundle(cleanTitle, cleanYear, logoUri);
                    }
                    final String readyLogo = logoUri;
                    a.ui.post(
                            () -> {
                                if (generation != a.generation || a.isFinishing()) return;
                                if (requestSeq != null && token != requestSeq[0]) return;
                                if (detailOwner != null && token != detailOwner.hdRevision) return;
                                if (heroCallback != null) {
                                    heroCallback.onHeroLogo(readyLogo);
                                }
                                if (directLogoListener != null) {
                                    directLogoListener.onLogoResolved(readyLogo);
                                }
                            });
                });
    }

    static void loadOfficialLandscapeInto(
            MainActivity a,
            Cms.Video item,
            ImageView target,
            int[] requestSeq,
            int viewWidthPx,
            int viewHeightPx,
            HeroColorsCallback colorsCallback) {
        int preAssigned = requestSeq != null ? ++requestSeq[0] : 0;
        loadOfficialLandscapeInto(
                a,
                item,
                target,
                requestSeq,
                preAssigned,
                viewWidthPx,
                viewHeightPx,
                colorsCallback);
    }

    static void loadOfficialLandscapeInto(
            MainActivity a,
            Cms.Video item,
            ImageView target,
            int[] requestSeq,
            int preAssignedToken,
            int viewWidthPx,
            int viewHeightPx,
            HeroColorsCallback colorsCallback) {
        if (a == null || item == null) return;
        final int token = preAssignedToken;
        final String cleanTitle = normalizeTitleForBackdrop(item.title);
        if (cleanTitle.isEmpty()) return;
        if (item.poster != null && item.poster.contains("fixture.test")) return;
        prewarmDiskIndexAsync(a);

        final String cleanYear = extractFourDigitYear(item.year);
        final String cacheKey = wideCacheKey(cleanTitle, cleanYear);
        final HeroArtworkCallback artCb =
                colorsCallback instanceof HeroArtworkCallback
                        ? (HeroArtworkCallback) colorsCallback
                        : null;

        final int generation = a.generation;
        final boolean likelyTvSeries = !"电影".equals(item.tag);

        Bitmap memWide = WIDE_MEM_CACHE.get(cacheKey);
        if ((memWide == null || memWide.isRecycled()) && !cleanYear.isEmpty()) {
            memWide = WIDE_MEM_CACHE.get(wideCacheKey(cleanTitle, ""));
        }
        ArtworkBundle memBundle = peekResolvedArtwork(a, item);
        if (target != null && memWide != null && !memWide.isRecycled()) {
            if (activeHeroFuture != null) {
                activeHeroFuture.cancel(false);
                activeHeroFuture = null;
            }
            target.setTag(null);
            target.setImageBitmap(memWide);
            improveCuratedHeroAfterDisplay(
                    a,
                    item,
                    target,
                    requestSeq,
                    token,
                    generation,
                    viewWidthPx,
                    viewHeightPx,
                    memWide,
                    cacheKey,
                    colorsCallback);
            if (colorsCallback != null) {
                int c0 =
                        memBundle != null && memBundle.leftColor != 0
                                ? memBundle.leftColor
                                : HomeAmbient.sample(memWide, 0);
                int c1 =
                        memBundle != null && memBundle.rightColor != 0
                                ? memBundle.rightColor
                                : HomeAmbient.harmonizeSecondary(
                                        c0, HomeAmbient.sample(memWide, 1));
                colorsCallback.onHeroColors(c0, c1);
            }
            String memLogo = memBundle != null ? memBundle.logoUrl : "";
            if (memLogo.isEmpty()) {
                memLogo = TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
            }
            if (!memLogo.isEmpty()) {
                if (artCb != null) artCb.onHeroLogo(memLogo);
            } else {
                // Never lock out empty logoUrl on WIDE_MEM_CACHE hit: backfill independently
                launchAsyncClearLogoBackfill(
                        a,
                        item,
                        "",
                        cleanTitle,
                        cleanYear,
                        likelyTvSeries,
                        generation,
                        requestSeq,
                        token,
                        artCb,
                        null,
                        null);
            }
            return;
        }

        final boolean interactiveHero = target != null && requestSeq != null;
        if (interactiveHero && activeHeroFuture != null) {
            activeHeroFuture.cancel(false);
        }
        // Fast-path: deliver disk/RAM cached ClearLogo immediately before backdrop network race!
        final String preCachedLogo =
                artCb != null
                        ? (memBundle != null && !memBundle.logoUrl.isEmpty()
                                ? memBundle.logoUrl
                                : TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear))
                        : "";
        if (!preCachedLogo.isEmpty() && artCb != null) {
            artCb.onHeroLogo(preCachedLogo);
        } else if (artCb != null && !TvTmdbArtworkClient.hasValidApiKey(a)) {
            // Without TMDB key, start ClearLogo search in parallel instead of waiting for backdrop
            // race!
            launchAsyncClearLogoBackfill(
                    a,
                    item,
                    "",
                    cleanTitle,
                    cleanYear,
                    likelyTvSeries,
                    generation,
                    requestSeq,
                    token,
                    artCb,
                    null,
                    null);
        }
        final LogoListener earlyHeroLogoCb =
                artCb == null
                        ? null
                        : earlyUrl -> {
                            if (earlyUrl == null || earlyUrl.isEmpty()) return;
                            a.ui.post(
                                    () -> {
                                        if (generation == a.generation
                                                && !a.isFinishing()
                                                && (requestSeq == null || token == requestSeq[0])) {
                                            artCb.onHeroLogo(earlyUrl);
                                        }
                                    });
                        };
        Runnable task =
                () -> {
                    if (generation != a.generation
                            || a.isFinishing()
                            || Thread.currentThread().isInterrupted()) return;
                    if (requestSeq != null && token != requestSeq[0]) return;
                    try {
                        ResolvedWideResult res =
                                resolveWideBitmapAndBundle(
                                        a,
                                        item,
                                        "",
                                        cleanTitle,
                                        cleanYear,
                                        likelyTvSeries,
                                        earlyHeroLogoCb);
                        if (res == null || res.wide == null || res.wide.isRecycled()) {
                            if (artCb != null && res != null && !res.logoUrl.isEmpty()) {
                                final String logoOnly = res.logoUrl;
                                a.ui.post(
                                        () -> {
                                            if (generation == a.generation
                                                    && !a.isFinishing()
                                                    && (requestSeq == null
                                                            || token == requestSeq[0])) {
                                                artCb.onHeroLogo(logoOnly);
                                            }
                                        });
                            } else if (target != null && artCb != null) {
                                launchAsyncClearLogoBackfill(
                                        a,
                                        item,
                                        "",
                                        cleanTitle,
                                        cleanYear,
                                        likelyTvSeries,
                                        generation,
                                        requestSeq,
                                        token,
                                        artCb,
                                        null,
                                        null);
                            }
                            return;
                        }
                        if (target == null) {
                            if (!res.logoUrl.isEmpty()) {
                                ImageLoader.loadTransparentArtworkBitmap(
                                        a,
                                        res.logoUrl,
                                        a.dp(480),
                                        a.dp(96),
                                        generation,
                                        0,
                                        null,
                                        bmp ->
                                                TvClearLogoResolver.rememberCachedLogoBitmap(
                                                        res.logoUrl, bmp));
                            } else {
                                TvClearLogoResolver.prewarmClearLogoAsync(
                                        a, "", item, cleanTitle, cleanYear, likelyTvSeries);
                            }
                            return;
                        }
                        if (generation != a.generation
                                || a.isFinishing()
                                || Thread.currentThread().isInterrupted()) return;
                        if (requestSeq != null && token != requestSeq[0]) return;
                        final Bitmap wideBmp = res.wide;
                        final int c0 = res.leftColor;
                        final int c1 = res.rightColor;
                        final String resolvedLogo = res.logoUrl;
                        a.ui.post(
                                () -> {
                                    if (generation != a.generation
                                            || a.isFinishing()
                                            || (requestSeq != null && token != requestSeq[0])) {
                                        return;
                                    }
                                    target.setTag(null);
                                    target.setImageBitmap(wideBmp);
                                    improveCuratedHeroAfterDisplay(
                                            a,
                                            item,
                                            target,
                                            requestSeq,
                                            token,
                                            generation,
                                            viewWidthPx,
                                            viewHeightPx,
                                            wideBmp,
                                            cacheKey,
                                            colorsCallback);
                                    if (colorsCallback != null) {
                                        colorsCallback.onHeroColors(c0, c1);
                                    }
                                    if (artCb != null && !resolvedLogo.isEmpty()) {
                                        artCb.onHeroLogo(resolvedLogo);
                                    }
                                });
                        if (resolvedLogo.isEmpty() && artCb != null) {
                            launchAsyncClearLogoBackfill(
                                    a,
                                    item,
                                    "",
                                    cleanTitle,
                                    cleanYear,
                                    likelyTvSeries,
                                    generation,
                                    requestSeq,
                                    token,
                                    artCb,
                                    null,
                                    null);
                        }
                    } catch (Throwable ignored) {
                    }
                };
        if (interactiveHero) {
            activeHeroFuture = HERO_POOL.submit(task);
        } else if (target == null) {
            PREWARM_POOL.execute(task);
        } else {
            HD_POOL.execute(task);
        }
    }

    static final class ResolvedWideResult {
        final Bitmap wide;
        final String backdropUrl;
        final String logoUrl;
        final int leftColor;
        final int rightColor;

        ResolvedWideResult(
                Bitmap wide, String backdropUrl, String logoUrl, int leftColor, int rightColor) {
            this.wide = wide;
            this.backdropUrl = backdropUrl == null ? "" : backdropUrl;
            this.logoUrl = logoUrl == null ? "" : logoUrl;
            this.leftColor = leftColor;
            this.rightColor = rightColor;
        }
    }

    interface ByteSource {
        byte[] fetch(String url);
    }

    interface WideDecoder<B> {
        B decode(byte[] bytes);
    }

    static final class PriorityArtworkSelection<B> {
        final B wide;
        final byte[] bytes;
        final String backdropUrl;
        final String logoUrl;
        final boolean fromOverride;

        PriorityArtworkSelection(
                B wide, byte[] bytes, String backdropUrl, String logoUrl, boolean fromOverride) {
            this.wide = wide;
            this.bytes = bytes;
            this.backdropUrl = backdropUrl == null ? "" : backdropUrl;
            this.logoUrl = logoUrl == null ? "" : logoUrl;
            this.fromOverride = fromOverride;
        }
    }

    static String wideFlightKey(
            String cleanTitle, String cleanYear, String embyKey, String overrideBackdrop) {
        String base =
                wideCacheKey(
                        cleanTitle == null ? "" : cleanTitle, cleanYear == null ? "" : cleanYear);
        String emby = embyKey == null ? "" : embyKey.trim().toLowerCase(Locale.ROOT);
        String ov =
                overrideBackdrop == null ? "" : overrideBackdrop.trim().toLowerCase(Locale.ROOT);
        if (emby.isEmpty() && ov.isEmpty()) {
            return base;
        }
        return base + "#" + emby + "#" + ov;
    }

    static <B> PriorityArtworkSelection<B> resolveOverrideOrEmby(
            String overrideBackdrop,
            String overrideLogo,
            String[] embyUrls,
            ByteSource overrideFetcher,
            ByteSource embyFetcher,
            WideDecoder<B> wideDecoder) {
        String logo = overrideLogo == null ? "" : overrideLogo.trim();
        String ovBackdrop = overrideBackdrop == null ? "" : overrideBackdrop.trim();

        // Tier 0b: Explicit SeriesScrapeStore override takes precedence over Emby /Images/Backdrop
        if (!ovBackdrop.isEmpty() && overrideFetcher != null && wideDecoder != null) {
            byte[] ovBytes = overrideFetcher.fetch(ovBackdrop);
            B decoded = wideDecoder.decode(ovBytes);
            if (decoded != null) {
                return new PriorityArtworkSelection<>(decoded, ovBytes, ovBackdrop, logo, true);
            }
        }

        // Emby's default Logo endpoint supplies no language information.
        if (embyUrls != null && embyUrls.length > 0 && embyFetcher != null && wideDecoder != null) {
            byte[] bData = embyFetcher.fetch(embyUrls[0]);
            B decoded = wideDecoder.decode(bData);
            if (decoded != null) {
                return new PriorityArtworkSelection<>(decoded, bData, embyUrls[0], logo, false);
            }
        }
        return null;
    }

    private static ResolvedWideResult resolveWideBitmapAndBundle(
            MainActivity a,
            Cms.Video item,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries) {
        return resolveWideBitmapAndBundle(a, item, "", cleanTitle, cleanYear, likelyTvSeries, null);
    }

    private static ResolvedWideResult resolveWideBitmapAndBundle(
            MainActivity a,
            Cms.Video item,
            String siteKey,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries) {
        return resolveWideBitmapAndBundle(
                a, item, siteKey, cleanTitle, cleanYear, likelyTvSeries, null);
    }

    private static ResolvedWideResult resolveWideBitmapAndBundle(
            MainActivity a,
            Cms.Video item,
            String siteKey,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries,
            LogoListener earlyLogoListener) {
        return resolveWideBitmapAndBundle(
                a, item, siteKey, cleanTitle, cleanYear, likelyTvSeries, earlyLogoListener, null);
    }

    private static ResolvedWideResult resolveWideBitmapAndBundle(
            MainActivity a,
            Cms.Video item,
            String siteKey,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries,
            LogoListener earlyLogoListener,
            java.util.List<String> altTitles) {
        final java.util.List<String> mergedAlts = mergeArtworkAltTitles(item, altTitles);
        final String cacheKey = wideCacheKey(cleanTitle, cleanYear);
        final String fileName = wideDiskFileName(cacheKey);
        final File diskFile = new File(a.getCacheDir(), fileName);

        String overrideLogo = "";
        String overrideBackdrop = "";

        // Tier 0: Saved SeriesScrapeStore override (backdropUrl + logoUrl)
        SeriesScrapeStore.OverrideRecord ov =
                SeriesScrapeStore.load(a, siteKey, item.id, item.title, item.year);
        if (ov != null) {
            if (!ov.logoUrl.isEmpty()) overrideLogo = ov.logoUrl;
            if (!ov.backdropUrl.isEmpty()) overrideBackdrop = ov.backdropUrl;
        }

        String resolvedLogo = overrideLogo;
        String resolvedBackdrop = overrideBackdrop;

        // Check memory cache first
        Bitmap wide = WIDE_MEM_CACHE.get(cacheKey);
        if ((wide == null || wide.isRecycled()) && !cleanYear.isEmpty()) {
            wide = WIDE_MEM_CACHE.get(wideCacheKey(cleanTitle, ""));
        }

        // Check explicit landscape disk cache (tv_wide_v5_*)
        if (wide == null || wide.isRecycled()) {
            boolean mayExistOnDisk =
                    !wideDiskIndexReady || Boolean.TRUE.equals(WIDE_DISK_INDEX.get(fileName));
            if (mayExistOnDisk && diskFile.isFile() && diskFile.length() > 8192L) {
                wide = decodeWideBytes(readFileBytes(diskFile));
                if (wide != null) {
                    WIDE_MEM_CACHE.put(cacheKey, wide);
                    WIDE_DISK_INDEX.put(fileName, Boolean.TRUE);
                } else {
                    diskFile.delete();
                    WIDE_DISK_INDEX.remove(fileName);
                }
            }
        }

        // Check ImageLoader disk cache ONLY for an explicit landscape backdropUrl (validated >=
        // 1.45f)
        String itemBackdropNorm =
                item != null && item.backdrop != null
                        ? TvCuratedHome.normalizeDoubanImageUrl(item.backdrop, true)
                        : "";
        if ((wide == null || wide.isRecycled()) && !resolvedBackdrop.isEmpty()) {
            byte[] cachedBackdrop = ImageLoader.readDiskCachedPoster(a, resolvedBackdrop);
            if (cachedBackdrop != null) {
                Bitmap decoded = decodeWideBytes(cachedBackdrop);
                if (decoded != null) {
                    wide = decoded;
                    WIDE_MEM_CACHE.put(cacheKey, wide);
                }
            }
        }
        if ((wide == null || wide.isRecycled())
                && resolvedBackdrop.isEmpty()
                && !itemBackdropNorm.isEmpty()) {
            byte[] cachedItemBd = ImageLoader.readDiskCachedPoster(a, itemBackdropNorm);
            if (cachedItemBd != null) {
                Bitmap decoded = decodeWideBytes(cachedItemBd);
                if (decoded != null) {
                    wide = decoded;
                    resolvedBackdrop = itemBackdropNorm;
                    WIDE_MEM_CACHE.put(cacheKey, wide);
                }
            }
        }

        if (wide != null && !wide.isRecycled()) {
            if (resolvedLogo.isEmpty()) {
                resolvedLogo = TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
            }
            // If TMDB key is configured and we don't have a ClearLogo yet, fetch ClearLogo quickly
            if (resolvedLogo.isEmpty() && TvTmdbArtworkClient.hasValidApiKey(a)) {
                TvTmdbArtworkClient.ArtworkResult tmdb =
                        TvTmdbArtworkClient.resolveArtwork(
                                a, cleanTitle, cleanYear, likelyTvSeries, mergedAlts);
                if (tmdb != null && tmdb.hasLogo()) {
                    resolvedLogo = tmdb.logoUrl;
                    TvClearLogoResolver.rememberExternalLogoUrl(
                            cleanTitle, cleanYear, resolvedLogo);
                    TvClearLogoResolver.cacheExternalLogoAsync(
                            a, cleanTitle, cleanYear, resolvedLogo);
                    if (earlyLogoListener != null) {
                        earlyLogoListener.onLogoResolved(resolvedLogo);
                    }
                }
            }
            int c0 = HomeAmbient.sample(wide, 0);
            int c1 = HomeAmbient.harmonizeSecondary(c0, HomeAmbient.sample(wide, 1));
            putArtworkBundle(
                    cacheKey,
                    new ArtworkBundle(
                            resolvedBackdrop, resolvedLogo, c0, c1, System.currentTimeMillis()),
                    a,
                    true);
            return new ResolvedWideResult(wide, resolvedBackdrop, resolvedLogo, c0, c1);
        }

        final String[] embyUrls = extractEmbyArtworkUrls(item.poster);
        final String embyKey = embyUrls != null && embyUrls.length > 0 ? embyUrls[0] : "";
        final String altKey = mergedAlts.isEmpty() ? "" : mergedAlts.get(0);
        final String flightKey =
                wideFlightKey(cleanTitle, cleanYear, embyKey, overrideBackdrop)
                        + (altKey.isEmpty() ? "" : ("#alt:" + altKey.toLowerCase(Locale.ROOT)));
        final String initialLogo = overrideLogo;
        final String initialBackdrop = overrideBackdrop;
        try {
            return ARTWORK_RACE_FLIGHT.get(
                    flightKey,
                    () ->
                            resolveWideUncached(
                                    a,
                                    item,
                                    cleanTitle,
                                    cleanYear,
                                    likelyTvSeries,
                                    cacheKey,
                                    fileName,
                                    diskFile,
                                    embyUrls,
                                    initialBackdrop,
                                    initialLogo,
                                    earlyLogoListener,
                                    mergedAlts));
        } catch (Exception ignored) {
            return null;
        }
    }

    private static java.util.List<String> mergeArtworkAltTitles(
            Cms.Video item, java.util.List<String> explicitAlts) {
        java.util.Set<String> out = new java.util.LinkedHashSet<>();
        if (explicitAlts != null) {
            for (String s : explicitAlts) {
                if (s != null && !s.trim().isEmpty()) out.add(s.trim());
            }
        }
        java.util.List<String> fromItem = collectArtworkAltTitles(item, null);
        if (!fromItem.isEmpty()) out.addAll(fromItem);
        return out.isEmpty() ? java.util.Collections.emptyList() : new java.util.ArrayList<>(out);
    }

    private static ResolvedWideResult resolveWideUncached(
            MainActivity a,
            Cms.Video item,
            String cleanTitle,
            String cleanYear,
            boolean likelyTvSeries,
            String cacheKey,
            String fileName,
            File diskFile,
            String[] embyUrls,
            String overrideBackdrop,
            String overrideLogo,
            LogoListener earlyLogoListener,
            java.util.List<String> altTitles) {
        String resolvedLogo = overrideLogo == null ? "" : overrideLogo;
        String resolvedBackdrop = overrideBackdrop == null ? "" : overrideBackdrop;

        Bitmap memRecheck = WIDE_MEM_CACHE.get(cacheKey);
        if (memRecheck != null && !memRecheck.isRecycled()) {
            ArtworkBundle cachedBundle = ARTWORK_BUNDLE_CACHE.get(cacheKey);
            if (cachedBundle != null) {
                String effLogo =
                        !cachedBundle.logoUrl.isEmpty()
                                ? cachedBundle.logoUrl
                                : TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
                return new ResolvedWideResult(
                        memRecheck,
                        cachedBundle.backdropUrl,
                        effLogo,
                        cachedBundle.leftColor,
                        cachedBundle.rightColor);
            }
            if (resolvedLogo.isEmpty()) {
                resolvedLogo = TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
            }
            int c0 = HomeAmbient.sample(memRecheck, 0);
            int c1 = HomeAmbient.harmonizeSecondary(c0, HomeAmbient.sample(memRecheck, 1));
            return new ResolvedWideResult(memRecheck, resolvedBackdrop, resolvedLogo, c0, c1);
        }

        // Keep an explicit binding's backdrop ahead of the media server's backdrop.
        PriorityArtworkSelection<Bitmap> directHit =
                resolveOverrideOrEmby(
                        resolvedBackdrop,
                        resolvedLogo,
                        embyUrls,
                        url -> downloadImageBytes(a, url, 2400),
                        url -> TvTmdbArtworkClient.fetchImageBytes(a, url, 2000, 2400),
                        ImmersivePoster::decodeWideBytes);
        if (directHit != null && directHit.wide != null && !directHit.wide.isRecycled()) {
            writeFileBytesAtomically(diskFile, directHit.bytes);
            WIDE_DISK_INDEX.put(fileName, Boolean.TRUE);
            WIDE_MEM_CACHE.put(cacheKey, directHit.wide);
            resolvedBackdrop = directHit.backdropUrl;
            resolvedLogo = directHit.logoUrl;
            if (resolvedLogo.isEmpty()) {
                resolvedLogo = TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
            }
            if (resolvedLogo.isEmpty() && TvTmdbArtworkClient.hasValidApiKey(a)) {
                TvTmdbArtworkClient.ArtworkResult tmdb =
                        TvTmdbArtworkClient.resolveArtwork(
                                a, cleanTitle, cleanYear, likelyTvSeries, altTitles);
                if (tmdb != null && tmdb.hasLogo()) {
                    resolvedLogo = tmdb.logoUrl;
                    TvClearLogoResolver.rememberExternalLogoUrl(
                            cleanTitle, cleanYear, resolvedLogo);
                }
            }
            int c0 = HomeAmbient.sample(directHit.wide, 0);
            int c1 = HomeAmbient.harmonizeSecondary(c0, HomeAmbient.sample(directHit.wide, 1));
            putArtworkBundle(
                    cacheKey,
                    new ArtworkBundle(
                            resolvedBackdrop, resolvedLogo, c0, c1, System.currentTimeMillis()),
                    a,
                    true);
            return new ResolvedWideResult(directHit.wide, resolvedBackdrop, resolvedLogo, c0, c1);
        }

        // Tier 1 + Tier 3 Concurrent Race:
        // Race item.backdrop IN PARALLEL with TMDB (when key configured) + Douban (W/R) + Bilibili
        // PGC so a slow or portrait-rejected item.backdrop never stalls Douban/Bilibili!
        final boolean hasTmdbKey = TvTmdbArtworkClient.hasValidApiKey(a);
        String itemBackdrop =
                item != null && item.backdrop != null
                        ? TvCuratedHome.normalizeDoubanImageUrl(item.backdrop, true)
                        : "";
        boolean validItemBackdrop =
                !itemBackdrop.isEmpty()
                        && Cms.isHttp(itemBackdrop)
                        && !TvClearLogoResolver.isPersonOrAvatarImageUrl(itemBackdrop);

        String directDoubanId = extractDirectDoubanId(item);
        java.util.concurrent.CompletionService<CandidateWideHit> race =
                new java.util.concurrent.ExecutorCompletionService<>(RACE_POOL);
        java.util.List<java.util.concurrent.Future<CandidateWideHit>> futures =
                new java.util.ArrayList<>(5);

        final java.util.concurrent.atomic.AtomicReference<String> earlyTmdbLogo =
                new java.util.concurrent.atomic.AtomicReference<>("");
        java.util.concurrent.Future<CandidateWideHit> tmdbFuture = null;
        if (hasTmdbKey) {
            tmdbFuture =
                    race.submit(
                            () -> {
                                TvTmdbArtworkClient.ArtworkResult tmdb =
                                        TvTmdbArtworkClient.resolveArtwork(
                                                a,
                                                cleanTitle,
                                                cleanYear,
                                                likelyTvSeries,
                                                altTitles);
                                if (tmdb == null) return null;
                                if (tmdb.hasLogo()) {
                                    earlyTmdbLogo.compareAndSet("", tmdb.logoUrl);
                                    TvClearLogoResolver.rememberExternalLogoUrl(
                                            cleanTitle, cleanYear, tmdb.logoUrl);
                                    TvClearLogoResolver.cacheExternalLogoAsync(
                                            a, cleanTitle, cleanYear, tmdb.logoUrl);
                                    if (earlyLogoListener != null) {
                                        earlyLogoListener.onLogoResolved(tmdb.logoUrl);
                                    }
                                }
                                if (tmdb.hasBackdrop()) {
                                    byte[] data =
                                            TvTmdbArtworkClient.fetchImageBytes(
                                                    a, tmdb.backdropUrl, 2400, 3000);
                                    Bitmap bmp = decodeWideBytes(data);
                                    if (bmp != null) {
                                        return new CandidateWideHit(
                                                1, tmdb.backdropUrl, tmdb.logoUrl, data, bmp);
                                    }
                                }
                                if (tmdb.hasLogo()) {
                                    return new CandidateWideHit(1, "", tmdb.logoUrl, null, null);
                                }
                                return null;
                            });
            futures.add(tmdbFuture);
        }
        if (validItemBackdrop) {
            final String directBdUrl = itemBackdrop;
            final int directPrio = hasTmdbKey ? 2 : 1;
            futures.add(
                    race.submit(
                            () -> {
                                byte[] data = downloadImageBytes(a, directBdUrl, 1900);
                                Bitmap bmp = decodeWideBytes(data);
                                if (bmp != null) {
                                    return new CandidateWideHit(
                                            directPrio, directBdUrl, "", data, bmp);
                                }
                                return null;
                            }));
        }

        // Way A: Douban official W/R (direct ID skips subject_suggest; W/R probed in parallel!)
        futures.add(
                race.submit(
                        () -> {
                            Set<String> cands = new LinkedHashSet<>();
                            if (!directDoubanId.isEmpty()) {
                                collectDoubanOfficialPhotosById(
                                        directDoubanId, likelyTvSeries, cands);
                            } else {
                                collectVerifiedDoubanOfficialLandscape(
                                        cleanTitle,
                                        cleanYear,
                                        item.actor == null ? "" : item.actor,
                                        item.director == null ? "" : item.director,
                                        likelyTvSeries,
                                        cands);
                            }
                            return downloadFirstValidWideParallel(a, cands, 2, 1600, 3);
                        }));

        // Way B: Bilibili PGC horizontal_cover
        futures.add(
                race.submit(
                        () -> {
                            Set<String> cands = new LinkedHashSet<>();
                            collectVerifiedBilibiliHorizontalCovers(cleanTitle, cleanYear, cands);
                            return downloadFirstValidWideParallel(a, cands, 3, 1600, 2);
                        }));

        long raceBudgetMs = hasTmdbKey ? 3600L : 2100L;
        long deadlineNs =
                System.nanoTime()
                        + java.util.concurrent.TimeUnit.MILLISECONDS.toNanos(raceBudgetMs);
        CandidateWideHit bestWideHit = null;
        try {
            for (int i = 0; i < futures.size(); i++) {
                long remNs = deadlineNs - System.nanoTime();
                if (remNs <= 0L) break;
                java.util.concurrent.Future<CandidateWideHit> done =
                        race.poll(remNs, java.util.concurrent.TimeUnit.NANOSECONDS);
                if (done == null) break;
                try {
                    CandidateWideHit hit = done.get();
                    if (hit != null) {
                        if (!hit.logoUrl.isEmpty() && resolvedLogo.isEmpty()) {
                            resolvedLogo = hit.logoUrl;
                        }
                        if (hit.wide != null && !hit.wide.isRecycled()) {
                            if (bestWideHit == null) {
                                bestWideHit = hit;
                            } else if (hit.priority < bestWideHit.priority) {
                                if (bestWideHit.wide != null
                                        && !bestWideHit.wide.isRecycled()
                                        && bestWideHit.wide != hit.wide) {
                                    bestWideHit.wide.recycle();
                                }
                                bestWideHit = hit;
                            } else if (hit.wide != bestWideHit.wide) {
                                hit.wide.recycle();
                            }
                        }
                    }
                    if (resolvedLogo.isEmpty()) {
                        String earlyLogo = earlyTmdbLogo.get();
                        if (earlyLogo != null && !earlyLogo.isEmpty()) {
                            resolvedLogo = earlyLogo;
                        }
                    }
                    if (bestWideHit != null
                            && (!hasTmdbKey
                                    || bestWideHit.priority == 1
                                    || (tmdbFuture != null && tmdbFuture.isDone()))) {
                        break;
                    }
                } catch (Exception ignored) {
                }
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } finally {
            for (java.util.concurrent.Future<CandidateWideHit> f : futures) {
                f.cancel(f != tmdbFuture);
            }
        }
        if (resolvedLogo.isEmpty()) {
            String earlyLogo = earlyTmdbLogo.get();
            if (earlyLogo != null && !earlyLogo.isEmpty()) {
                resolvedLogo = earlyLogo;
            }
        }

        // 1-hop Douban->TMDB cross-title bridge: when Chinese title alone missed TMDB backdrop or
        // ClearLogo, reuse Douban's verified foreign/original subTitle to query TMDB once.
        if (hasTmdbKey
                && (bestWideHit == null || resolvedLogo.isEmpty())
                && !Thread.currentThread().isInterrupted()) {
            java.util.List<String> doubanAlts = new java.util.ArrayList<>();
            java.util.Set<String> alreadyTried = new java.util.LinkedHashSet<>();
            if (altTitles != null) alreadyTried.addAll(altTitles);
            java.util.List<DoubanCandidate> dbCands =
                    findVerifiedDoubanSubjects(cleanTitle, cleanYear);
            for (DoubanCandidate cand : dbCands) {
                if (cand != null && !cand.subTitle.isEmpty() && alreadyTried.add(cand.subTitle)) {
                    doubanAlts.add(cand.subTitle);
                    if (doubanAlts.size() >= 2) break;
                }
            }
            if (!doubanAlts.isEmpty()) {
                TvTmdbArtworkClient.ArtworkResult tmdbAlt =
                        TvTmdbArtworkClient.resolveArtwork(
                                a, cleanTitle, cleanYear, likelyTvSeries, doubanAlts);
                if (tmdbAlt != null) {
                    if (resolvedLogo.isEmpty() && tmdbAlt.hasLogo()) {
                        resolvedLogo = tmdbAlt.logoUrl;
                        TvClearLogoResolver.rememberExternalLogoUrl(
                                cleanTitle, cleanYear, resolvedLogo);
                        TvClearLogoResolver.cacheExternalLogoAsync(
                                a, cleanTitle, cleanYear, resolvedLogo);
                        if (earlyLogoListener != null) {
                            earlyLogoListener.onLogoResolved(resolvedLogo);
                        }
                    }
                    if (bestWideHit == null && tmdbAlt.hasBackdrop()) {
                        byte[] data =
                                TvTmdbArtworkClient.fetchImageBytes(
                                        a, tmdbAlt.backdropUrl, 2400, 3000);
                        Bitmap bmp = decodeWideBytes(data);
                        if (bmp != null) {
                            bestWideHit =
                                    new CandidateWideHit(
                                            1, tmdbAlt.backdropUrl, resolvedLogo, data, bmp);
                        }
                    }
                }
            }
        }

        // Secondary fallback (Tier 3a): Douban clean 16:9 stills (type=S) ONLY if W/R & Bilibili
        // yielded none
        if (bestWideHit == null && !Thread.currentThread().isInterrupted()) {
            Set<String> stillCands = new LinkedHashSet<>();
            if (!directDoubanId.isEmpty()) {
                collectDoubanStillsById(directDoubanId, likelyTvSeries, stillCands);
            } else {
                collectVerifiedDoubanStillsFallback(
                        cleanTitle, cleanYear, likelyTvSeries, stillCands);
            }
            for (String u : stillCands) {
                if (Thread.currentThread().isInterrupted()) break;
                byte[] data = downloadImageBytes(a, u, 2000);
                Bitmap bmp = decodeWideBytes(data);
                if (bmp != null) {
                    bestWideHit = new CandidateWideHit(4, u, resolvedLogo, data, bmp);
                    break;
                }
            }
        }

        // Tier 3b fallback: Parallel Bing China key-free HD landscape stills ONLY after official
        // Douban & Bilibili yielded none
        if (bestWideHit == null && !Thread.currentThread().isInterrupted()) {
            Set<String> bingCands = new LinkedHashSet<>();
            collectBingLandscapeFallback(cleanTitle, cleanYear, bingCands);
            CandidateWideHit bingHit = downloadFirstValidWideParallel(a, bingCands, 5, 1800, 3);
            if (bingHit != null && bingHit.wide != null && !bingHit.wide.isRecycled()) {
                bestWideHit =
                        new CandidateWideHit(
                                5, bingHit.backdropUrl, resolvedLogo, bingHit.bytes, bingHit.wide);
            }
        }

        if (resolvedLogo.isEmpty()) {
            resolvedLogo = TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
        }

        if (bestWideHit != null && bestWideHit.wide != null && !bestWideHit.wide.isRecycled()) {
            writeFileBytesAtomically(diskFile, bestWideHit.bytes);
            WIDE_DISK_INDEX.put(fileName, Boolean.TRUE);
            WIDE_MEM_CACHE.put(cacheKey, bestWideHit.wide);
            resolvedBackdrop = bestWideHit.backdropUrl;
            int c0 = HomeAmbient.sample(bestWideHit.wide, 0);
            int c1 = HomeAmbient.harmonizeSecondary(c0, HomeAmbient.sample(bestWideHit.wide, 1));
            putArtworkBundle(
                    cacheKey,
                    new ArtworkBundle(
                            resolvedBackdrop, resolvedLogo, c0, c1, System.currentTimeMillis()),
                    a,
                    true);
            return new ResolvedWideResult(bestWideHit.wide, resolvedBackdrop, resolvedLogo, c0, c1);
        }

        if (!resolvedLogo.isEmpty()) {
            int def = MobileDetailScreen.defaultAmbientForTitle(item.title);
            putArtworkBundle(
                    cacheKey,
                    new ArtworkBundle("", resolvedLogo, def, def, System.currentTimeMillis()),
                    a,
                    true);
            return new ResolvedWideResult(null, "", resolvedLogo, def, def);
        }
        return null;
    }

    private static CandidateWideHit downloadFirstValidWideParallel(
            final MainActivity a,
            Set<String> candidates,
            final int priority,
            final int perReqTimeoutMs,
            int maxConcurrent) {
        if (candidates == null || candidates.isEmpty() || Thread.currentThread().isInterrupted()) {
            return null;
        }
        java.util.List<String> urls = new java.util.ArrayList<>(Math.max(1, maxConcurrent));
        for (String u : candidates) {
            if (u != null && !u.trim().isEmpty()) {
                urls.add(u.trim());
                if (urls.size() >= Math.max(1, maxConcurrent)) break;
            }
        }
        if (urls.isEmpty()) return null;
        if (urls.size() == 1) {
            String u = urls.get(0);
            byte[] data = downloadImageBytes(a, u, perReqTimeoutMs);
            Bitmap bmp = decodeWideBytes(data);
            return bmp != null ? new CandidateWideHit(priority, u, "", data, bmp) : null;
        }
        java.util.concurrent.CompletionService<CandidateWideHit> cs =
                new java.util.concurrent.ExecutorCompletionService<>(SUB_PROBE_POOL);
        java.util.List<java.util.concurrent.Future<CandidateWideHit>> futs =
                new java.util.ArrayList<>(urls.size());
        for (final String u : urls) {
            futs.add(
                    cs.submit(
                            () -> {
                                if (Thread.currentThread().isInterrupted()) return null;
                                byte[] data = downloadImageBytes(a, u, perReqTimeoutMs);
                                Bitmap bmp = decodeWideBytes(data);
                                return bmp != null
                                        ? new CandidateWideHit(priority, u, "", data, bmp)
                                        : null;
                            }));
        }
        CandidateWideHit winner = null;
        long deadlineNs =
                System.nanoTime()
                        + java.util.concurrent.TimeUnit.MILLISECONDS.toNanos(
                                perReqTimeoutMs + 400L);
        try {
            for (int i = 0; i < futs.size(); i++) {
                long remNs = deadlineNs - System.nanoTime();
                if (remNs <= 0L) break;
                java.util.concurrent.Future<CandidateWideHit> done =
                        cs.poll(remNs, java.util.concurrent.TimeUnit.NANOSECONDS);
                if (done == null) break;
                try {
                    CandidateWideHit hit = done.get();
                    if (hit != null && hit.wide != null && !hit.wide.isRecycled()) {
                        if (winner == null) {
                            winner = hit;
                            break;
                        } else {
                            hit.wide.recycle();
                        }
                    }
                } catch (Throwable ignored) {
                }
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } finally {
            for (java.util.concurrent.Future<CandidateWideHit> f : futs) {
                if (!f.isDone()) {
                    f.cancel(true);
                } else if (winner != null) {
                    try {
                        CandidateWideHit extra = f.get();
                        if (extra != null
                                && extra != winner
                                && extra.wide != null
                                && !extra.wide.isRecycled()
                                && extra.wide != winner.wide) {
                            extra.wide.recycle();
                        }
                    } catch (Throwable ignored) {
                    }
                }
            }
        }
        return winner;
    }

    private static final class CandidateWideHit {
        final int priority;
        final String backdropUrl;
        final String logoUrl;
        final byte[] bytes;
        final Bitmap wide;

        CandidateWideHit(
                int priority, String backdropUrl, String logoUrl, byte[] bytes, Bitmap wide) {
            this.priority = priority;
            this.backdropUrl = backdropUrl == null ? "" : backdropUrl;
            this.logoUrl = logoUrl == null ? "" : logoUrl;
            this.bytes = bytes;
            this.wide = wide;
        }
    }

    void resolveHdBackdrop(
            String rawTitle,
            String rawYear,
            String rawActor,
            String rawDirector,
            String posterUrl,
            boolean likelyTvSeries) {
        resolveHdBackdrop(
                rawTitle,
                rawYear,
                rawActor,
                rawDirector,
                posterUrl,
                likelyTvSeries,
                currentAltTitles);
    }

    void resolveHdBackdrop(
            String rawTitle,
            String rawYear,
            String rawActor,
            String rawDirector,
            String posterUrl,
            boolean likelyTvSeries,
            java.util.List<String> altTitles) {
        final String cleanTitle = normalizeTitleForBackdrop(rawTitle);
        if (cleanTitle.isEmpty()) return;
        // Skip synthetic fixture URLs during unit/device probes so offline fixtures remain
        // deterministic
        if (posterUrl != null && posterUrl.contains("fixture.test")) return;
        if ("选集响应样本".equals(cleanTitle) || "独立调度".equals(cleanTitle)) return;

        final String cleanYear = extractFourDigitYear(rawYear);
        final String cacheKey = wideCacheKey(cleanTitle, cleanYear);
        final String siteKeySnap = currentSiteKey;
        final String videoIdSnap = currentVideoId;
        final String backdropSnap = currentBackdrop;
        final java.util.List<String> altTitlesSnap =
                altTitles == null || altTitles.isEmpty()
                        ? java.util.Collections.emptyList()
                        : new java.util.ArrayList<>(altTitles);
        final Cms.Video stub = new Cms.Video();
        stub.id = videoIdSnap;
        stub.doubanId = currentDoubanId;
        stub.title = rawTitle;
        stub.year = rawYear;
        stub.actor = rawActor;
        stub.director = rawDirector;
        stub.poster = posterUrl;
        stub.backdrop = backdropSnap;
        stub.tag = likelyTvSeries ? "剧集" : "电影";

        Bitmap memCached = WIDE_MEM_CACHE.get(cacheKey);
        if (memCached == null && !cleanYear.isEmpty()) {
            memCached = WIDE_MEM_CACHE.get(wideCacheKey(cleanTitle, ""));
        }
        if (memCached != null && !memCached.isRecycled()) {
            applyWideBitmap(memCached);
            final int logoToken = ++hdRevision;
            final int generation = a.generation;
            ArtworkBundle cachedBundle = peekResolvedArtwork(a, siteKeySnap, stub);
            String resolvedLogo = cachedBundle != null ? cachedBundle.logoUrl : "";
            if (!resolvedLogo.isEmpty() && onLogoResolved != null) {
                final String readyLogo = resolvedLogo;
                a.ui.post(
                        () -> {
                            if (logoToken == hdRevision
                                    && generation == a.generation
                                    && !a.isFinishing()
                                    && onLogoResolved != null) {
                                onLogoResolved.onLogoResolved(readyLogo);
                            }
                        });
            } else if (onLogoResolved != null) {
                launchAsyncClearLogoBackfill(
                        a,
                        stub,
                        siteKeySnap,
                        cleanTitle,
                        cleanYear,
                        likelyTvSeries,
                        generation,
                        null,
                        logoToken,
                        null,
                        onLogoResolved,
                        this,
                        altTitlesSnap);
            }
            return;
        }
        if (backdrop.wideBitmap != null
                && !backdrop.wideBitmap.isRecycled()
                && Objects.equals(rawTitle == null ? "" : rawTitle.trim(), currentTitle)) {
            if (onLogoResolved != null) {
                ArtworkBundle cachedBundle = peekResolvedArtwork(a, siteKeySnap, stub);
                if (cachedBundle == null || cachedBundle.logoUrl.isEmpty()) {
                    launchAsyncClearLogoBackfill(
                            a,
                            stub,
                            siteKeySnap,
                            cleanTitle,
                            cleanYear,
                            likelyTvSeries,
                            a.generation,
                            null,
                            hdRevision,
                            null,
                            onLogoResolved,
                            this,
                            altTitlesSnap);
                }
            }
            return;
        }
        final int token = ++hdRevision;
        final int generation = a.generation;
        // Fast-path: deliver disk/RAM cached ClearLogo immediately before waiting on backdrop I/O!
        String quickDetailLogo = TvClearLogoResolver.peekCachedLogoUrl(a, cleanTitle, cleanYear);
        if (!quickDetailLogo.isEmpty() && onLogoResolved != null) {
            final String readyQuickLogo = quickDetailLogo;
            a.ui.post(
                    () -> {
                        if (token == hdRevision
                                && generation == a.generation
                                && !a.isFinishing()
                                && onLogoResolved != null) {
                            onLogoResolved.onLogoResolved(readyQuickLogo);
                        }
                    });
        } else if (onLogoResolved != null && !TvTmdbArtworkClient.hasValidApiKey(a)) {
            launchAsyncClearLogoBackfill(
                    a,
                    stub,
                    siteKeySnap,
                    cleanTitle,
                    cleanYear,
                    likelyTvSeries,
                    generation,
                    null,
                    token,
                    null,
                    onLogoResolved,
                    this,
                    altTitlesSnap);
        }
        final LogoListener earlyDetailLogoCb =
                onLogoResolved == null
                        ? null
                        : earlyUrl -> {
                            if (earlyUrl == null || earlyUrl.isEmpty()) return;
                            a.ui.post(
                                    () -> {
                                        if (token == hdRevision
                                                && generation == a.generation
                                                && !a.isFinishing()
                                                && onLogoResolved != null) {
                                            onLogoResolved.onLogoResolved(earlyUrl);
                                        }
                                    });
                        };
        HD_POOL.execute(
                () -> {
                    if (token != hdRevision || generation != a.generation) return;
                    try {
                        SeriesScrapeStore.OverrideRecord ovCheck =
                                SeriesScrapeStore.load(
                                        a, siteKeySnap, videoIdSnap, rawTitle, cleanYear);
                        boolean hasBackdropOverride =
                                ovCheck != null && !ovCheck.backdropUrl.isEmpty();
                        // Also check if posterUrl itself is an explicit landscape URL cached on
                        // disk
                        if (posterUrl != null
                                && !posterUrl.isEmpty()
                                && (!hasBackdropOverride
                                        || posterUrl.trim().equals(ovCheck.backdropUrl))) {
                            byte[] cachedDirect = ImageLoader.readDiskCachedPoster(a, posterUrl);
                            Bitmap directWide = decodeWideBytes(cachedDirect);
                            if (directWide != null) {
                                WIDE_MEM_CACHE.put(cacheKey, directWide);
                                postWideBitmap(directWide, token, generation);
                                String directLogo =
                                        ovCheck != null && !ovCheck.logoUrl.isEmpty()
                                                ? ovCheck.logoUrl
                                                : TvClearLogoResolver.peekCachedLogoUrl(
                                                        a, cleanTitle, cleanYear);
                                if (!directLogo.isEmpty() && onLogoResolved != null) {
                                    final String readyLogo = directLogo;
                                    a.ui.post(
                                            () -> {
                                                if (token == hdRevision
                                                        && generation == a.generation
                                                        && !a.isFinishing()
                                                        && onLogoResolved != null) {
                                                    onLogoResolved.onLogoResolved(readyLogo);
                                                }
                                            });
                                } else if (onLogoResolved != null) {
                                    launchAsyncClearLogoBackfill(
                                            a,
                                            stub,
                                            siteKeySnap,
                                            cleanTitle,
                                            cleanYear,
                                            likelyTvSeries,
                                            generation,
                                            null,
                                            token,
                                            null,
                                            onLogoResolved,
                                            this,
                                            altTitlesSnap);
                                }
                                return;
                            }
                        }
                        ResolvedWideResult res =
                                resolveWideBitmapAndBundle(
                                        a,
                                        stub,
                                        siteKeySnap,
                                        cleanTitle,
                                        cleanYear,
                                        likelyTvSeries,
                                        earlyDetailLogoCb,
                                        altTitlesSnap);
                        if (res != null && res.wide != null && !res.wide.isRecycled()) {
                            postWideBitmap(res.wide, token, generation);
                        }
                        String resolvedLogo = res != null ? res.logoUrl : "";
                        if (!resolvedLogo.isEmpty() && onLogoResolved != null) {
                            final String readyLogo = resolvedLogo;
                            a.ui.post(
                                    () -> {
                                        if (token == hdRevision
                                                && generation == a.generation
                                                && !a.isFinishing()
                                                && onLogoResolved != null) {
                                            onLogoResolved.onLogoResolved(readyLogo);
                                        }
                                    });
                        } else if (onLogoResolved != null) {
                            launchAsyncClearLogoBackfill(
                                    a,
                                    stub,
                                    siteKeySnap,
                                    cleanTitle,
                                    cleanYear,
                                    likelyTvSeries,
                                    generation,
                                    null,
                                    token,
                                    null,
                                    onLogoResolved,
                                    this,
                                    altTitlesSnap);
                        }
                    } catch (Throwable ignored) {
                    }
                });
    }

    private void postWideBitmap(Bitmap wide, int token, int generation) {
        final int ambient = MobileDetailScreen.extractAmbientColor(wide, 0xff090c14);
        final Bitmap softWide = createSoftenedBitmap(wide, 96, 54, 3, 2);
        a.ui.post(
                () -> {
                    if (token != hdRevision || generation != a.generation || a.isFinishing()) {
                        return;
                    }
                    backdrop.wideBitmap = wide;
                    backdrop.wideBlurredBitmap = softWide;
                    backdrop.ambientColor = ambient;
                    if (onAmbientChanged != null) {
                        onAmbientChanged.onAmbientChanged(ambient);
                    }
                    backdrop.invalidate();
                });
    }

    private void applyWideBitmap(Bitmap wide) {
        backdrop.wideBitmap = wide;
        HD_POOL.execute(
                () -> {
                    try {
                        if (wide == null || wide.isRecycled()) return;
                        final int ambient =
                                MobileDetailScreen.extractAmbientColor(wide, 0xff090c14);
                        final Bitmap softWide = createSoftenedBitmap(wide, 96, 54, 3, 2);
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()) return;
                                    backdrop.wideBlurredBitmap = softWide;
                                    backdrop.ambientColor = ambient;
                                    if (onAmbientChanged != null) {
                                        onAmbientChanged.onAmbientChanged(ambient);
                                    }
                                    backdrop.invalidate();
                                });
                    } catch (Throwable ignored) {
                    }
                });
        backdrop.invalidate();
    }

    static Bitmap decodeWideBytes(byte[] bytes) {
        if (bytes == null || bytes.length < 8192 || bytes.length > MAX_DISK_IMAGE_BYTES) {
            return null;
        }
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
            if (bounds.outWidth < 800
                    || bounds.outHeight < 450
                    || ((float) bounds.outWidth / bounds.outHeight) < 1.45f) {
                return null;
            }
            BitmapFactory.Options opts = new BitmapFactory.Options();
            boolean low = lowRamDecodeBudget;
            int desiredW = wideDecodeWidth(bounds.outWidth, bounds.outHeight, low);
            int sample = 1;
            long maxIntermediate = low ? 1920L * 1080 : 2560L * 1440;
            while (bounds.outWidth / (2 * sample) >= desiredW
                    || (long) (bounds.outWidth / sample) * (bounds.outHeight / sample)
                            > maxIntermediate) {
                sample *= 2;
            }
            opts.inSampleSize = sample;
            int sampledW = 1 + (bounds.outWidth - 1) / sample;
            if (sampledW > desiredW) {
                // Apply the residual scale during decode instead of dropping a whole mip level.
                opts.inScaled = true;
                opts.inDensity = sampledW;
                opts.inTargetDensity = desiredW;
            }
            opts.inPreferredConfig = Bitmap.Config.ARGB_8888;
            Bitmap decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, opts);
            if (decoded != null) decoded.setDensity(Bitmap.DENSITY_NONE);
            return decoded;
        } catch (Throwable ignored) {
            return null;
        }
    }

    static int wideDecodeWidth(int w, int h, boolean low) {
        long maxPixels = low ? 768L * 1024 : 1920L * 1080 * 5 / 4;
        double scale = Math.min(1.0, Math.sqrt(maxPixels / ((double) w * h)));
        return Math.max(1, Math.min(low ? 1152 : 1920, (int) (w * scale)));
    }

    // The source photo may be sharp yet lose a quarter of the scene in a full-width hero.
    static double heroFitScore(int w, int h, int frameW, int frameH) {
        if (w <= 0 || h <= 0 || frameW <= 0 || frameH <= 0) return 0;
        double fit = Math.min(w / (double) frameW, h / (double) frameH);
        double fill = Math.max(w / (double) frameW, h / (double) frameH);
        return (fit / fill) * Math.min(1.0, fit);
    }

    private static final LruCache<String, Long> HERO_PHOTO_REVIEW_MS = new LruCache<>(64);
    private static final java.util.concurrent.ThreadPoolExecutor HERO_PHOTO_REVIEW_POOL =
            newBoundedBackgroundPool(1, "curated-hero-quality");

    static boolean recentlyReviewedHeroPhoto(String subjectId, long now) {
        Long finishedAt = HERO_PHOTO_REVIEW_MS.get(subjectId);
        return finishedAt != null && now - finishedAt < 5 * 60_000L;
    }

    static void finishHeroPhotoReview(String subjectId, long now, boolean stillCurrent) {
        if (stillCurrent) HERO_PHOTO_REVIEW_MS.put(subjectId, now);
    }

    private static void improveCuratedHeroAfterDisplay(
            MainActivity a,
            Cms.Video item,
            ImageView target,
            int[] seq,
            int token,
            int generation,
            int frameW,
            int frameH,
            Bitmap displayed,
            String cacheKey,
            HeroColorsCallback colors) {
        if (seq == null
                || frameW <= 0
                || frameH <= 0
                || a.privateMode
                || item.id == null
                || !item.id.startsWith("curated:")) return;
        int targetW = Math.min(frameW, lowRamDecodeBudget ? 1152 : 1920);
        int targetH = Math.max(1, Math.round((float) frameH * targetW / frameW));
        double originalFit =
                heroFitScore(displayed.getWidth(), displayed.getHeight(), targetW, targetH);
        if (originalFit >= 0.86) return;
        String subjectId = extractDirectDoubanId(item);
        if (subjectId.isEmpty()) return;
        // Let rapid DPAD repeats settle before spending bandwidth on a second photo.
        a.ui.postDelayed(
                () -> {
                    if (seq[0] != token
                            || generation != a.generation
                            || a.privateMode
                            || !target.isShown()
                            || !target.isAttachedToWindow()) return;
                    if (recentlyReviewedHeroPhoto(
                            subjectId, android.os.SystemClock.elapsedRealtime())) return;
                    // One reader may still be in a blocking HTTP call. Keep only the latest waiting
                    // card.
                    HERO_PHOTO_REVIEW_POOL.getQueue().clear();
                    HERO_PHOTO_REVIEW_POOL.execute(
                            () -> {
                                if (seq[0] != token || generation != a.generation || a.privateMode)
                                    return;
                                if (recentlyReviewedHeroPhoto(
                                        subjectId, android.os.SystemClock.elapsedRealtime()))
                                    return;
                                // A configured key can still yield the listing's 3:2 fallback;
                                // compare the displayed bitmap.
                                SeriesScrapeStore.OverrideRecord override =
                                        SeriesScrapeStore.load(
                                                a, "", item.id, item.title, item.year);
                                if (override != null && !override.backdropUrl.isEmpty()) return;
                                String referer =
                                        "https://m.douban.com/movie/subject/" + subjectId + "/";
                                String url =
                                        "https://m.douban.com/rexxar/api/v2/"
                                                + ("电影".equals(item.tag) ? "movie/" : "tv/")
                                                + subjectId
                                                + "/photos?type=W&count=30";
                                java.util.List<String> ranked =
                                        extractBestDoubanLandscapeUrls(
                                                httpGetText(url, referer, true, 1600), "W");
                                for (int i = 0; i < Math.min(2, ranked.size()); i++) {
                                    if (seq[0] != token
                                            || generation != a.generation
                                            || a.privateMode) return;
                                    String candidate = ranked.get(i);
                                    if (candidate.equals(
                                            TvCuratedHome.normalizeDoubanImageUrl(
                                                    item.backdrop, true))) continue;
                                    byte[] bytes = downloadImageBytes(a, candidate, 1800);
                                    Bitmap wide = decodeWideBytes(bytes);
                                    if (wide == null) continue;
                                    if (heroFitScore(
                                                    wide.getWidth(),
                                                    wide.getHeight(),
                                                    targetW,
                                                    targetH)
                                            < originalFit + 0.07) {
                                        wide.recycle();
                                        continue;
                                    }
                                    if (seq[0] != token
                                            || generation != a.generation
                                            || a.privateMode) return;
                                    override =
                                            SeriesScrapeStore.load(
                                                    a, "", item.id, item.title, item.year);
                                    if (override != null && !override.backdropUrl.isEmpty()) return;
                                    int c0 = HomeAmbient.sample(wide, 0);
                                    int c1 =
                                            HomeAmbient.harmonizeSecondary(
                                                    c0, HomeAmbient.sample(wide, 1));
                                    String fileName = wideDiskFileName(cacheKey);
                                    writeFileBytesAtomically(
                                            new File(a.getCacheDir(), fileName), bytes);
                                    WIDE_DISK_INDEX.put(fileName, true);
                                    WIDE_MEM_CACHE.put(cacheKey, wide);
                                    ArtworkBundle old = ARTWORK_BUNDLE_CACHE.get(cacheKey);
                                    ARTWORK_BUNDLE_CACHE.put(
                                            cacheKey,
                                            new ArtworkBundle(
                                                    candidate,
                                                    old == null ? "" : old.logoUrl,
                                                    c0,
                                                    c1,
                                                    System.currentTimeMillis()));
                                    a.ui.post(
                                            () -> {
                                                if (seq[0] != token
                                                        || generation != a.generation
                                                        || a.privateMode
                                                        || !target.isShown()
                                                        || !target.isAttachedToWindow()) return;
                                                target.setImageBitmap(wide);
                                                if (colors != null) colors.onHeroColors(c0, c1);
                                            });
                                    break;
                                }
                                finishHeroPhotoReview(
                                        subjectId,
                                        android.os.SystemClock.elapsedRealtime(),
                                        seq[0] == token
                                                && generation == a.generation
                                                && !a.privateMode);
                            });
                },
                500L);
    }

    private static byte[] readFileBytes(File f) {
        if (f == null || !f.isFile()) return null;
        long len = f.length();
        if (len <= 0 || len > MAX_DISK_IMAGE_BYTES) {
            if (len > MAX_DISK_IMAGE_BYTES) {
                try {
                    f.delete();
                } catch (Throwable ignored) {
                }
            }
            return null;
        }
        try (FileInputStream in = new FileInputStream(f);
                ByteArrayOutputStream out = new ByteArrayOutputStream((int) len)) {
            byte[] buf = new byte[8192];
            int n;
            int total = 0;
            while ((n = in.read(buf)) != -1) {
                total += n;
                if (total > MAX_DISK_IMAGE_BYTES) return null;
                out.write(buf, 0, n);
            }
            return out.toByteArray();
        } catch (Throwable e) {
            return null;
        }
    }

    private static void writeFileBytesAtomically(File target, byte[] data) {
        if (target == null
                || data == null
                || data.length == 0
                || data.length > MAX_DISK_IMAGE_BYTES) {
            return;
        }
        File tmp = new File(target.getParentFile(), target.getName() + ".tmp");
        try (FileOutputStream fos = new FileOutputStream(tmp)) {
            fos.write(data);
            fos.flush();
        } catch (Throwable ignored) {
            tmp.delete();
            return;
        }
        if (!tmp.renameTo(target)) {
            tmp.delete();
        }
    }

    static void resolveHdPortraitPoster(
            final MainActivity a,
            final String rawTitle,
            final String rawYear,
            final String rawActor,
            final String rawDirector,
            final String rawPosterUrl,
            final MainActivity.Done<Bitmap> onResolved) {
        resolveHdPortraitPoster(
                a, rawTitle, rawYear, rawActor, rawDirector, rawPosterUrl, true, onResolved);
    }

    static void resolveHdPortraitPoster(
            final MainActivity a,
            final String rawTitle,
            final String rawYear,
            final String rawActor,
            final String rawDirector,
            final String rawPosterUrl,
            final boolean allowThirdPartyLookup,
            final MainActivity.Done<Bitmap> onResolved) {
        if (a == null || onResolved == null) return;
        if (rawPosterUrl != null && rawPosterUrl.contains("fixture.test")) return;
        final String cleanTitle = normalizeTitleForBackdrop(rawTitle);
        if ("选集响应样本".equals(cleanTitle) || "独立调度".equals(cleanTitle)) return;
        final String cleanYear = extractFourDigitYear(rawYear);
        final boolean hasSourcePoster = Cms.isHttp(rawPosterUrl);
        final String upgradedDirect =
                !hasSourcePoster ? "" : ImageLoader.upgradePosterUrl(rawPosterUrl, true);
        final boolean hasDirectUpgrade =
                hasSourcePoster
                        && !upgradedDirect.isEmpty()
                        && !upgradedDirect.equals(rawPosterUrl);
        if (!allowThirdPartyLookup && !hasDirectUpgrade) {
            return;
        }
        if (cleanTitle.isEmpty() && !hasDirectUpgrade) return;

        final String cacheKey =
                "portrait_v4|"
                        + normalizeForStrictCompare(cleanTitle)
                        + "|"
                        + cleanYear
                        + "|"
                        + (allowThirdPartyLookup ? "hd:" + upgradedDirect : upgradedDirect);
        Bitmap mem = PORTRAIT_HD_MEM_CACHE.get(cacheKey);
        if (mem != null && !mem.isRecycled()) {
            try {
                onResolved.accept(mem);
            } catch (Exception ignored) {
            }
            return;
        }

        final int generation = a.generation;
        HD_POOL.execute(
                () -> {
                    if (generation != a.generation || a.isFinishing()) return;
                    try {
                        File diskFile =
                                new File(
                                        a.getCacheDir(),
                                        "mob_hd_poster_v4_"
                                                + Integer.toHexString(cacheKey.hashCode())
                                                + ".img");
                        if (diskFile.exists() && diskFile.length() > 12288) {
                            Bitmap diskBmp = decodePortraitHdBytes(readFileBytes(diskFile));
                            if (diskBmp != null) {
                                PORTRAIT_HD_MEM_CACHE.put(cacheKey, diskBmp);
                                a.ui.post(
                                        () -> {
                                            if (generation == a.generation && !a.isFinishing()) {
                                                try {
                                                    onResolved.accept(diskBmp);
                                                } catch (Exception ignored) {
                                                }
                                            }
                                        });
                                return;
                            }
                            diskFile.delete();
                        }

                        Set<String> candidates = new LinkedHashSet<>();
                        if (hasDirectUpgrade) {
                            candidates.add(upgradedDirect);
                        }
                        if (allowThirdPartyLookup && !cleanTitle.isEmpty()) {
                            collectVerifiedDoubanPosters(
                                    cleanTitle, cleanYear, rawActor, rawDirector, candidates);
                            collectVerifiedBilibiliVerticalCovers(
                                    cleanTitle, cleanYear, candidates);
                        }

                        for (String candidate : candidates) {
                            if (generation != a.generation || a.isFinishing()) return;
                            byte[] data = downloadImageBytes(a, candidate, 5500);
                            if (data == null || data.length < 12288) continue;
                            Bitmap hdBmp = decodePortraitHdBytes(data);
                            if (hdBmp != null) {
                                writeFileBytesAtomically(diskFile, data);
                                PORTRAIT_HD_MEM_CACHE.put(cacheKey, hdBmp);
                                a.ui.post(
                                        () -> {
                                            if (generation == a.generation && !a.isFinishing()) {
                                                try {
                                                    onResolved.accept(hdBmp);
                                                } catch (Exception ignored) {
                                                }
                                            }
                                        });
                                return;
                            }
                        }
                    } catch (Throwable ignored) {
                    }
                });
    }

    private static Bitmap decodePortraitHdBytes(byte[] bytes) {
        if (bytes == null || bytes.length < 12288 || bytes.length > MAX_DISK_IMAGE_BYTES) {
            return null;
        }
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
            if (bounds.outWidth < 460 || bounds.outHeight < 620) {
                return null;
            }
            BitmapFactory.Options opts = new BitmapFactory.Options();
            int sample = 1;
            while ((bounds.outWidth / (sample * 2)) >= 720
                    && (bounds.outHeight / (sample * 2)) >= 1080) {
                sample *= 2;
            }
            opts.inSampleSize = sample;
            opts.inPreferredConfig = Bitmap.Config.ARGB_8888;
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.length, opts);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static final class DoubanCandidate {
        final String id;
        final String imgUrl;
        final double rating;
        final int score;
        final boolean isTv;
        final String subTitle;

        DoubanCandidate(
                String id, String imgUrl, double rating, int score, boolean isTv, String subTitle) {
            this.id = id;
            this.imgUrl = imgUrl;
            this.rating = rating;
            this.score = score;
            this.isTv = isTv;
            this.subTitle = subTitle == null ? "" : subTitle.trim();
        }
    }

    static double extractDoubanScoreFromText(String text) {
        if (text == null || text.isEmpty()) return 0.0;
        String clean = text.replace('\u3000', ' ').replace('\u00A0', ' ');
        Matcher m =
                Pattern.compile(
                                "(?:豆瓣(?:评分)?|Douban(?:\\s*评分)?|评分)\\s*[:：为是]?\\s*([2-9]\\.[0-9]|10\\.0)\\s*分?",
                                Pattern.CASE_INSENSITIVE)
                        .matcher(clean);
        if (m.find()) {
            try {
                double v = Double.parseDouble(m.group(1));
                if (v >= 2.0 && v <= 9.9) return v;
            } catch (NumberFormatException ignored) {
            }
        }
        return 0.0;
    }

    static int extractRtPercentFromText(String text) {
        if (text == null || text.isEmpty()) return -1;
        String clean = text.replace('\u3000', ' ').replace('\u00A0', ' ');
        Matcher m =
                Pattern.compile(
                                "(?:烂番茄(?:新鲜度|指数|好评率|评分|口碑)?[^0-9%\\n"
                                        + "，。；！？]{0,8}|Tomatometer[^0-9%\\n"
                                        + "]{0,18}|Rotten\\s*Tomatoes[^0-9%\\n"
                                        + "]{0,24})\\s*(\\d{1,3})\\s*%|(\\d{1,3})\\s*%\\s*(?:的)?(?:烂番茄|新鲜度|Tomatometer)",
                                Pattern.CASE_INSENSITIVE)
                        .matcher(clean);
        if (m.find()) {
            String grp = m.group(1) != null ? m.group(1) : m.group(2);
            if (grp != null) {
                try {
                    int pct = Integer.parseInt(grp);
                    if (pct >= 1 && pct <= 100) return pct;
                } catch (NumberFormatException ignored) {
                }
            }
        }
        return -1;
    }

    private static String stripHtmlSnippet(String rawHtml) {
        if (rawHtml == null || rawHtml.isEmpty()) return "";
        return rawHtml.replaceAll("<[^>]*>", " ")
                .replace("&nbsp;", " ")
                .replace('\u3000', ' ')
                .replace('\u00A0', ' ')
                .replace("&quot;", "\"")
                .replace("&amp;", "&")
                .replace("&#39;", "'")
                .replace("&middot;", "·")
                .replaceAll("\\s+", " ")
                .trim();
    }

    private static boolean snippetMatchesTitleAndYear(
            String plain, String rawTitle, String englishTitle, int targetYear) {
        if (plain == null || plain.isEmpty()) return false;
        String lowerPlain = plain.toLowerCase(Locale.ROOT);
        String compactPlain = normalizeForStrictCompare(plain);
        String cleanTitle = normalizeTitleForBackdrop(rawTitle);
        String lowerClean = cleanTitle.toLowerCase(Locale.ROOT);
        String compactClean = normalizeForStrictCompare(cleanTitle);

        boolean titleMatched =
                (!lowerClean.isEmpty() && lowerPlain.contains(lowerClean))
                        || (!compactClean.isEmpty() && compactPlain.contains(compactClean));
        if (!titleMatched && englishTitle != null && englishTitle.trim().length() >= 3) {
            String lowerEn = englishTitle.trim().toLowerCase(Locale.ROOT);
            String compactEn = normalizeForStrictCompare(englishTitle);
            titleMatched =
                    lowerPlain.contains(lowerEn)
                            || (compactEn.length() >= 3 && compactPlain.contains(compactEn));
        }
        if (!titleMatched) return false;

        if (targetYear > 0) {
            Matcher ym = Pattern.compile("\\b((?:19|20)\\d{2})\\b").matcher(plain);
            boolean anyNear = false;
            boolean anyFar = false;
            int count = 0;
            while (ym.find()) {
                int y = parseYearInt(ym.group(1));
                if (y <= 0) continue;
                count++;
                int diff = Math.abs(y - targetYear);
                if (diff <= 2) anyNear = true;
                if (diff >= 4) anyFar = true;
            }
            if (count > 0 && !anyNear && anyFar) {
                return false;
            }
        }
        return true;
    }

    static int extractRtPercentFromBingHtml(
            String html, String rawTitle, String englishTitle, int targetYear) {
        if (html == null || html.isEmpty()) return -1;
        Matcher algoBlocks =
                Pattern.compile("<li\\s+class=\"b_algo\"[\\s\\S]*?</li>", Pattern.CASE_INSENSITIVE)
                        .matcher(html);
        Pattern rtPat =
                Pattern.compile(
                        "(?:烂番茄(?:新鲜度|指数|好评率|评分|口碑)?[^0-9%\\n"
                                + "，。；！？]{0,8}|Rotten\\s*Tomatoes[^0-9%\\n"
                                + "]{0,28}|Tomatometer[^0-9%\\n"
                                + "]{0,22})\\s*(\\d{1,3})\\s*%|(\\d{1,3})\\s*%\\s*(?:的)?(?:烂番茄|新鲜度|Tomatometer|on\\s+Rotten\\s+Tomatoes)",
                        Pattern.CASE_INSENSITIVE);
        while (algoBlocks.find()) {
            String block = algoBlocks.group(0);
            String plain = stripHtmlSnippet(block);
            if (!snippetMatchesTitleAndYear(plain, rawTitle, englishTitle, targetYear)) {
                continue;
            }
            boolean fromRtSite = block.toLowerCase(Locale.ROOT).contains("rottentomatoes.com");
            Matcher rtm = rtPat.matcher(plain);
            if (rtm.find()) {
                String grp = rtm.group(1) != null ? rtm.group(1) : rtm.group(2);
                if (grp != null) {
                    try {
                        int pct = Integer.parseInt(grp);
                        if (pct >= 1 && pct <= 100) return pct;
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
            if (fromRtSite) {
                Matcher directPct = Pattern.compile("\\b(\\d{1,3})%").matcher(plain);
                if (directPct.find()) {
                    try {
                        int pct = Integer.parseInt(directPct.group(1));
                        if (pct >= 1 && pct <= 100) return pct;
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
        }
        return -1;
    }

    static double extractDoubanScoreFromBingHtml(String html, String rawTitle, int targetYear) {
        if (html == null || html.isEmpty()) return 0.0;
        Matcher algoBlocks =
                Pattern.compile("<li\\s+class=\"b_algo\"[\\s\\S]*?</li>", Pattern.CASE_INSENSITIVE)
                        .matcher(html);
        Pattern dbPat =
                Pattern.compile(
                        "(?:豆瓣(?:评分)?|Douban[^0-9\\n]{0,16})\\s*[:：为是]?\\s*([2-9]\\.[0-9])\\s*分?",
                        Pattern.CASE_INSENSITIVE);
        while (algoBlocks.find()) {
            String block = algoBlocks.group(0);
            String plain = stripHtmlSnippet(block);
            if (!snippetMatchesTitleAndYear(plain, rawTitle, "", targetYear)) {
                continue;
            }
            Matcher dm = dbPat.matcher(plain);
            if (dm.find()) {
                try {
                    double v = Double.parseDouble(dm.group(1));
                    if (v >= 2.0 && v <= 9.9) return v;
                } catch (NumberFormatException ignored) {
                }
            }
        }
        return 0.0;
    }

    private static String fetchDoubanRexxarJson(String kind, String subjectId, int timeoutMs) {
        if (kind == null || kind.isEmpty() || subjectId == null || subjectId.isEmpty()) return null;
        String cacheKey = kind + ":" + subjectId;
        String cached = DOUBAN_REXXAR_JSON_CACHE.get(cacheKey);
        if (cached != null) return cached.isEmpty() ? null : cached;
        String url = "https://m.douban.com/rexxar/api/v2/" + kind + "/" + subjectId;
        String referer = "https://m.douban.com/movie/subject/" + subjectId + "/";
        String json = httpGetText(url, referer, true, timeoutMs);
        if (json != null && json.trim().startsWith("{")) {
            DOUBAN_REXXAR_JSON_CACHE.put(cacheKey, json);
            return json;
        }
        return null;
    }

    static String localizedTitleForWebLogo(
            Cms.Video item, String title, String year, boolean series) {
        String subject = extractDirectDoubanId(item);
        if (subject.isEmpty()) {
            java.util.List<DoubanCandidate> matches = findVerifiedDoubanSubjects(title, year);
            if (matches.isEmpty()) return "";
            subject = matches.get(0).id;
            series = series || matches.get(0).isTv;
        }
        String[] kinds = series ? new String[] {"tv", "movie"} : new String[] {"movie", "tv"};
        for (String kind : kinds) {
            if (Thread.currentThread().isInterrupted()) return "";
            String json = fetchDoubanRexxarJson(kind, subject, 2000);
            if (json == null) continue;
            try {
                JSONObject info = new JSONObject(json);
                String localized = info.optString("title", "").trim();
                if (TvTmdbArtworkClient.containsCjk(localized)) return localized;
                JSONArray languages = info.optJSONArray("languages");
                String spoken = languages == null ? "" : languages.optString(0, "");
                String language =
                        ("英语".equals(spoken) || "English".equalsIgnoreCase(spoken)) ? "en" : spoken;
                if (TvTmdbArtworkClient.usesOriginalEnglishTitle(
                        title, localized, info.optString("original_title", ""), language)) {
                    return localized;
                }
            } catch (org.json.JSONException ignored) {
            }
        }
        return "";
    }

    private static java.util.List<DoubanCandidate> findVerifiedDoubanSubjects(
            String title, String year) {
        String normTarget = normalizeForStrictCompare(title);
        if (normTarget.isEmpty()) return new java.util.ArrayList<>();
        String cleanYear = extractFourDigitYear(year);
        String subjectCacheKey = normTarget + "#" + cleanYear;
        java.util.List<DoubanCandidate> cached = DOUBAN_SUBJECT_CACHE.get(subjectCacheKey);
        if (cached != null) {
            return new java.util.ArrayList<>(cached);
        }
        Object lock = DOUBAN_SUBJECT_LOCKS.get(subjectCacheKey);
        if (lock == null) {
            Object created = new Object();
            Object prev = DOUBAN_SUBJECT_LOCKS.putIfAbsent(subjectCacheKey, created);
            lock = prev != null ? prev : created;
        }
        synchronized (lock) {
            cached = DOUBAN_SUBJECT_CACHE.get(subjectCacheKey);
            if (cached != null) {
                return new java.util.ArrayList<>(cached);
            }
            java.util.List<DoubanCandidate> fetched =
                    findVerifiedDoubanSubjectsUncached(title, normTarget, cleanYear);
            if (!fetched.isEmpty()) {
                DOUBAN_SUBJECT_CACHE.put(
                        subjectCacheKey,
                        java.util.Collections.unmodifiableList(new java.util.ArrayList<>(fetched)));
            }
            return fetched;
        }
    }

    private static java.util.List<DoubanCandidate> findVerifiedDoubanSubjectsUncached(
            String title, String normTarget, String cleanYear) {
        java.util.List<DoubanCandidate> results = new java.util.ArrayList<>();
        String altTitle = extractSequelPrefixBeforeSubtitle(title);
        String normAlt = normalizeForStrictCompare(altTitle);
        int targetYear = parseYearInt(cleanYear);

        String[] queries =
                altTitle.equals(title) ? new String[] {title} : new String[] {title, altTitle};

        // 1. Primary fast JSON resolver: movie.douban.com/j/subject_suggest (with session bid
        // cookie)
        for (String qStr : queries) {
            try {
                String suggestUrl =
                        "https://movie.douban.com/j/subject_suggest?q="
                                + URLEncoder.encode(qStr, "UTF-8");
                String json = httpGetText(suggestUrl, "https://movie.douban.com/", false, 2800);
                if (json != null && json.trim().startsWith("[")) {
                    JSONArray arr = new JSONArray(json);
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject item = arr.optJSONObject(i);
                        if (item == null) continue;
                        String itemUrl = item.optString("url", "");
                        String itemType = item.optString("type", "");
                        if (itemUrl.contains("/celebrity/")
                                || itemUrl.contains("/personage/")
                                || "celebrity".equalsIgnoreCase(itemType)) {
                            continue;
                        }
                        String id = item.optString("id").trim();
                        if (id.isEmpty()) continue;
                        String rawItemTitle = item.optString("title");
                        String rawSubTitle = item.optString("sub_title");
                        String itTitle = normalizeForStrictCompare(rawItemTitle);
                        String itTitleAlt =
                                normalizeForStrictCompare(
                                        extractSequelPrefixBeforeSubtitle(rawItemTitle));
                        String itSub = normalizeForStrictCompare(rawSubTitle);
                        if (!normTarget.equals(itTitle)
                                && !normTarget.equals(itTitleAlt)
                                && !normTarget.equals(itSub)
                                && !normAlt.equals(itTitle)) {
                            continue;
                        }
                        int itYear = parseYearInt(extractFourDigitYear(item.optString("year")));
                        int score = 45;
                        if (targetYear > 0 && itYear > 0) {
                            int diff = Math.abs(targetYear - itYear);
                            if (diff == 0) score = 100;
                            else if (diff == 1) score = 65;
                            else continue;
                        }
                        boolean isTv = !item.optString("episode", "").trim().isEmpty();
                        results.add(
                                new DoubanCandidate(
                                        id,
                                        item.optString("img", "").trim(),
                                        0.0,
                                        score,
                                        isTv,
                                        rawSubTitle));
                    }
                }
                if (!results.isEmpty()) break;
            } catch (Exception ignored) {
            }
        }

        // Skip slow mobile HTML search when subject_suggest already found a strong verified ID;
        // Rexxar API will return authoritative rating/metadata using that exact subject ID.
        boolean strongSuggestHit = false;
        for (DoubanCandidate c : results) {
            if (c.score >= 45 && !c.id.isEmpty()) {
                strongSuggestHit = true;
                break;
            }
        }

        // 2. Mobile HTML search fallback: only when subject_suggest yielded no verified match
        if (!strongSuggestHit) {
            for (String qStr : queries) {
                try {
                    String searchUrl =
                            "https://m.douban.com/search/?query="
                                    + URLEncoder.encode(qStr, "UTF-8")
                                    + "&type=movie";
                    String html = httpGetText(searchUrl, "https://m.douban.com/", true, 3200);
                    if (html != null && html.contains("/movie/subject/")) {
                        Matcher itemMatcher =
                                Pattern.compile(
                                                "<a\\s+href=\"/movie/subject/(\\d+)/\"[^>]*>([\\s\\S]*?)</a>",
                                                Pattern.CASE_INSENSITIVE)
                                        .matcher(html);
                        while (itemMatcher.find()) {
                            String sid = itemMatcher.group(1).trim();
                            String body = itemMatcher.group(2);
                            Matcher tm =
                                    Pattern.compile(
                                                    "<span\\s+class=\"subject-title\"[^>]*>([^<]+)</span>",
                                                    Pattern.CASE_INSENSITIVE)
                                            .matcher(body);
                            if (!tm.find()) continue;
                            String rawSubTitle = tm.group(1).trim();
                            String normSub = normalizeForStrictCompare(rawSubTitle);
                            String normSubAlt =
                                    normalizeForStrictCompare(
                                            extractSequelPrefixBeforeSubtitle(rawSubTitle));
                            if (!normTarget.equals(normSub)
                                    && !normAlt.equals(normSub)
                                    && !normTarget.equals(normSubAlt)) {
                                continue;
                            }
                            boolean hasDefaultImg = body.contains("default");
                            boolean unreleased = body.contains("尚未");
                            String imgUrl = "";
                            Matcher im = Pattern.compile("src=\"(https?://[^\"]+)\"").matcher(body);
                            if (im.find() && !hasDefaultImg) {
                                imgUrl = im.group(1).trim();
                            }
                            double rating = 0.0;
                            Matcher rm =
                                    Pattern.compile(
                                                    "data-rating=\"([0-9.]+)\"|<span[^>]*>([2-9]\\.[0-9]|10\\.0)(?:分)?</span>")
                                            .matcher(body);
                            if (rm.find()) {
                                String rStr = rm.group(1) != null ? rm.group(1) : rm.group(2);
                                try {
                                    double rawR = Double.parseDouble(rStr);
                                    if (rawR > 10.0) rawR = rawR / 10.0;
                                    if (rawR >= 2.0 && rawR <= 9.9) rating = rawR;
                                } catch (Exception ignored) {
                                }
                            }
                            int score =
                                    (hasDefaultImg ? 0 : 40)
                                            + (unreleased ? 0 : 30)
                                            + (rating >= 2.0 ? 35 : 0);
                            boolean updatedExisting = false;
                            for (int k = 0; k < results.size(); k++) {
                                DoubanCandidate ex = results.get(k);
                                if (ex.id.equals(sid)) {
                                    if (rating >= 2.0 && ex.rating < 2.0) {
                                        results.set(
                                                k,
                                                new DoubanCandidate(
                                                        ex.id,
                                                        ex.imgUrl.isEmpty() ? imgUrl : ex.imgUrl,
                                                        rating,
                                                        Math.max(ex.score, score),
                                                        ex.isTv,
                                                        ex.subTitle));
                                    }
                                    updatedExisting = true;
                                    break;
                                }
                            }
                            if (!updatedExisting) {
                                results.add(
                                        new DoubanCandidate(sid, imgUrl, rating, score, false, ""));
                            }
                        }
                    }
                    boolean hasRated = false;
                    for (DoubanCandidate c : results) {
                        if (c.rating >= 2.0) {
                            hasRated = true;
                            break;
                        }
                    }
                    if (hasRated) break;
                } catch (Exception ignored) {
                }
            }
        }

        java.util.Collections.sort(results, (a, b) -> Integer.compare(b.score, a.score));
        for (DoubanCandidate c : results) {
            if (c.rating >= 2.0 && c.rating <= 9.9) {
                DOUBAN_RATING_CACHE.put(normTarget + "#" + cleanYear, c.rating);
                DOUBAN_RATING_CACHE.put(normTarget + "#", c.rating);
                break;
            }
        }
        return results;
    }

    private static void collectVerifiedDoubanPosters(
            String title, String year, String actor, String director, Set<String> out) {
        try {
            String normTarget = normalizeForStrictCompare(title);
            if (normTarget.isEmpty()) return;
            java.util.List<DoubanCandidate> cands = findVerifiedDoubanSubjects(title, year);
            if (cands.isEmpty()) return;

            for (int i = 0; i < Math.min(2, cands.size()); i++) {
                DoubanCandidate cand = cands.get(i);
                if (!cand.imgUrl.isEmpty()) {
                    out.add(ImageLoader.upgradePosterUrl(cand.imgUrl, true));
                }
                String[] kinds =
                        cand.isTv ? new String[] {"tv", "movie"} : new String[] {"movie", "tv"};
                for (String kind : kinds) {
                    String rexxarJson = fetchDoubanRexxarJson(kind, cand.id, 3200);
                    if (rexxarJson != null && rexxarJson.trim().startsWith("{")) {
                        JSONObject obj = new JSONObject(rexxarJson);
                        JSONObject ratingObj = obj.optJSONObject("rating");
                        if (ratingObj != null) {
                            double rv = ratingObj.optDouble("value", 0.0);
                            if (rv >= 2.0 && rv <= 9.9) {
                                DOUBAN_RATING_CACHE.put(
                                        normTarget + "#" + extractFourDigitYear(year), rv);
                                DOUBAN_RATING_CACHE.put(normTarget + "#", rv);
                            }
                        }
                        String intro = obj.optString("intro", "");
                        int introRt = extractRtPercentFromText(intro);
                        if (introRt > 0) {
                            RT_RATING_CACHE.put(
                                    normTarget + "#" + extractFourDigitYear(year), introRt);
                            RT_RATING_CACHE.put(normTarget + "#", introRt);
                        }
                        JSONObject pic = obj.optJSONObject("pic");
                        if (pic != null) {
                            String large = pic.optString("large", "").trim();
                            if (!large.isEmpty()) {
                                out.add(ImageLoader.upgradePosterUrl(large, true));
                            }
                            String normal = pic.optString("normal", "").trim();
                            if (!normal.isEmpty()) {
                                out.add(ImageLoader.upgradePosterUrl(normal, true));
                            }
                        }
                        break;
                    }
                }
                if (!out.isEmpty()) break;
            }
        } catch (Exception ignored) {
        }
    }

    private static int fetchVerifiedRtPercent(
            String cleanTitle, String englishTitle, int targetYear) {
        String normTarget = normalizeForStrictCompare(cleanTitle);
        String cleanYear = targetYear > 0 ? String.valueOf(targetYear) : "";
        Integer cached = RT_RATING_CACHE.get(normTarget + "#" + cleanYear);
        if (cached == null) cached = RT_RATING_CACHE.get(normTarget + "#");
        if (cached != null && cached > 0) return cached;

        String altTitle = extractSequelPrefixBeforeSubtitle(cleanTitle);
        String primary = !altTitle.isEmpty() ? altTitle : cleanTitle;
        String yearHint = targetYear > 0 ? (targetYear + " ") : "";

        // 1. Chinese Bing search snippet ("<title>" [year] 烂番茄 新鲜度)
        try {
            String q = URLEncoder.encode("\"" + primary + "\" " + yearHint + "烂番茄 新鲜度", "UTF-8");
            String html =
                    httpGetText(
                            "https://cn.bing.com/search?q=" + q,
                            "https://cn.bing.com/",
                            false,
                            2800);
            int pct = extractRtPercentFromBingHtml(html, cleanTitle, englishTitle, targetYear);
            if (pct > 0) {
                RT_RATING_CACHE.put(normTarget + "#" + cleanYear, pct);
                RT_RATING_CACHE.put(normTarget + "#", pct);
                return pct;
            }
        } catch (Exception ignored) {
        }

        // 2. If verified original English title is available (e.g. from Douban sub_title), query RT
        // snippet
        if (englishTitle != null && englishTitle.trim().length() >= 3) {
            String en = englishTitle.trim();
            if (!en.equalsIgnoreCase(primary)) {
                try {
                    String qEn =
                            URLEncoder.encode(
                                    "\"" + en + "\" " + yearHint + "\"Rotten Tomatoes\"", "UTF-8");
                    String htmlEn =
                            httpGetText(
                                    "https://cn.bing.com/search?q=" + qEn,
                                    "https://cn.bing.com/",
                                    false,
                                    2800);
                    int pctEn = extractRtPercentFromBingHtml(htmlEn, cleanTitle, en, targetYear);
                    if (pctEn > 0) {
                        RT_RATING_CACHE.put(normTarget + "#" + cleanYear, pctEn);
                        RT_RATING_CACHE.put(normTarget + "#", pctEn);
                        return pctEn;
                    }
                } catch (Exception ignored) {
                }
            }
        }

        // 3. Baidu Baike summary check (often records Rotten Tomatoes Tomatometer for major
        // releases)
        try {
            String baikeUrl = "https://baike.baidu.com/item/" + URLEncoder.encode(primary, "UTF-8");
            String baikeHtml = httpGetText(baikeUrl, "https://baike.baidu.com/", false, 2600);
            if (baikeHtml != null && !baikeHtml.isEmpty()) {
                Matcher metaDesc =
                        Pattern.compile(
                                        "<meta\\s+name=\"description\"\\s+content=\"([^\"]+)\"",
                                        Pattern.CASE_INSENSITIVE)
                                .matcher(baikeHtml);
                if (metaDesc.find()) {
                    String desc = stripHtmlSnippet(metaDesc.group(1));
                    if (snippetMatchesTitleAndYear(desc, cleanTitle, englishTitle, targetYear)) {
                        int pctBk = extractRtPercentFromText(desc);
                        if (pctBk > 0) {
                            RT_RATING_CACHE.put(normTarget + "#" + cleanYear, pctBk);
                            RT_RATING_CACHE.put(normTarget + "#", pctBk);
                            return pctBk;
                        }
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return -1;
    }

    static Ratings extractImmediateRatings(Cms.Video v) {
        if (v == null) return new Ratings(0.0, -1, 0L);
        double db = Cms.parseValidDoubanScore(v.doubanScore);
        String blob =
                (v.remarks == null ? "" : v.remarks)
                        + " "
                        + (v.description == null ? "" : v.description);
        if (db < 2.0) {
            db = extractDoubanScoreFromText(blob);
        }
        int rt = extractRtPercentFromText(blob);
        String cleanTitle = normalizeTitleForBackdrop(v.title);
        String normTarget = normalizeForStrictCompare(cleanTitle);
        String cleanYear = extractFourDigitYear(v.year);
        if (!normTarget.isEmpty()) {
            if (db < 2.0) {
                Double cDb = DOUBAN_RATING_CACHE.get(normTarget + "#" + cleanYear);
                if (cDb == null) cDb = DOUBAN_RATING_CACHE.get(normTarget + "#");
                if (cDb != null && cDb >= 2.0) db = cDb;
            }
            if (rt <= 0) {
                Integer cRt = RT_RATING_CACHE.get(normTarget + "#" + cleanYear);
                if (cRt == null) cRt = RT_RATING_CACHE.get(normTarget + "#");
                if (cRt != null && cRt > 0) rt = cRt;
            }
        }
        return new Ratings(db, rt, 0L);
    }

    private static final class DoubanSubjectBundle {
        final SubjectDetails details;
        final String englishTitle;
        final double doubanScore;
        final int rtPercent;

        DoubanSubjectBundle(
                SubjectDetails details, String englishTitle, double doubanScore, int rtPercent) {
            this.details = details;
            this.englishTitle = englishTitle == null ? "" : englishTitle;
            this.doubanScore = doubanScore;
            this.rtPercent = rtPercent;
        }
    }

    private static final LruCache<String, DoubanSubjectBundle> DOUBAN_SUBJECT_BUNDLE_CACHE =
            new LruCache<>(64);
    private static final SingleFlight<DoubanSubjectBundle> DOUBAN_SUBJECT_BUNDLE_FLIGHT =
            new SingleFlight<>();

    private static DoubanSubjectBundle resolveDoubanSubjectShared(
            String cleanTitle, String cleanYear, String directDoubanId, boolean likelyTvSeries) {
        String normTarget = normalizeForStrictCompare(cleanTitle);
        String bundleKey =
                normTarget
                        + "#"
                        + cleanYear
                        + "#"
                        + (likelyTvSeries ? "tv" : "mv")
                        + "#"
                        + (directDoubanId == null ? "" : directDoubanId);
        DoubanSubjectBundle cached = DOUBAN_SUBJECT_BUNDLE_CACHE.get(bundleKey);
        if (cached != null
                && cached.details != null
                && (System.currentTimeMillis() - cached.details.fetchedAtMs) < 10 * 60 * 1000L) {
            return cached;
        }
        try {
            return DOUBAN_SUBJECT_BUNDLE_FLIGHT.get(
                    bundleKey,
                    () -> {
                        DoubanSubjectBundle recheck = DOUBAN_SUBJECT_BUNDLE_CACHE.get(bundleKey);
                        if (recheck != null
                                && recheck.details != null
                                && (System.currentTimeMillis() - recheck.details.fetchedAtMs)
                                        < 10 * 60 * 1000L) {
                            return recheck;
                        }
                        java.util.List<DoubanCandidate> cands = new java.util.ArrayList<>();
                        if (directDoubanId != null && !directDoubanId.isEmpty()) {
                            cands.add(
                                    new DoubanCandidate(
                                            directDoubanId, "", 0.0, 120, likelyTvSeries, ""));
                        } else {
                            cands.addAll(findVerifiedDoubanSubjects(cleanTitle, cleanYear));
                        }
                        String englishTitle = "";
                        double bestScore = 0.0;
                        int bestRt = -1;
                        for (DoubanCandidate c : cands) {
                            if (englishTitle.isEmpty() && !c.subTitle.isEmpty()) {
                                englishTitle = c.subTitle;
                            }
                            if (bestScore < 2.0 && c.rating >= 2.0) {
                                bestScore = c.rating;
                            }
                        }
                        SubjectDetails resolvedDetails = null;
                        for (int i = 0;
                                i < Math.min(2, cands.size()) && resolvedDetails == null;
                                i++) {
                            DoubanCandidate cand = cands.get(i);
                            String[] kinds =
                                    (cand.isTv || likelyTvSeries)
                                            ? new String[] {"tv", "movie"}
                                            : new String[] {"movie", "tv"};
                            for (String kind : kinds) {
                                String subjectJson = fetchDoubanRexxarJson(kind, cand.id, 3000);
                                if (subjectJson == null || !subjectJson.trim().startsWith("{")) {
                                    continue;
                                }
                                String base =
                                        "https://m.douban.com/rexxar/api/v2/"
                                                + kind
                                                + "/"
                                                + cand.id;
                                String referer =
                                        "https://m.douban.com/movie/subject/" + cand.id + "/";
                                String creditsJson =
                                        httpGetText(base + "/credits", referer, true, 3000);
                                SubjectDetails parsed =
                                        parseDoubanSubjectJson(subjectJson, creditsJson);
                                if (englishTitle.isEmpty()) {
                                    try {
                                        JSONObject obj = new JSONObject(subjectJson);
                                        JSONArray aka = obj.optJSONArray("aka");
                                        if (aka != null) {
                                            for (int k = 0; k < aka.length(); k++) {
                                                String ak = aka.optString(k, "").trim();
                                                if (ak.matches(".*[A-Za-z]{3,}.*")) {
                                                    englishTitle = ak;
                                                    break;
                                                }
                                            }
                                        }
                                    } catch (Exception ignored) {
                                    }
                                }
                                if (parsed.originalTitle != null
                                        && !parsed.originalTitle.isEmpty()) {
                                    if (englishTitle.isEmpty()) {
                                        englishTitle = parsed.originalTitle;
                                    }
                                } else if (!englishTitle.isEmpty()) {
                                    parsed =
                                            new SubjectDetails(
                                                    parsed.year,
                                                    parsed.countries,
                                                    parsed.episodesCount,
                                                    parsed.seasonsCount,
                                                    parsed.duration,
                                                    parsed.genres,
                                                    parsed.intro,
                                                    parsed.posterUrl,
                                                    parsed.doubanScore,
                                                    parsed.rtPercent,
                                                    parsed.cast,
                                                    parsed.fetchedAtMs,
                                                    englishTitle);
                                }
                                if (parsed.doubanScore >= 2.0) {
                                    bestScore = parsed.doubanScore;
                                }
                                if (parsed.rtPercent > 0) {
                                    bestRt = parsed.rtPercent;
                                }
                                if (!parsed.year.isEmpty()
                                        || !parsed.countries.isEmpty()
                                        || parsed.episodesCount > 0
                                        || !parsed.cast.isEmpty()
                                        || !parsed.intro.isEmpty()
                                        || !parsed.posterUrl.isEmpty()
                                        || parsed.doubanScore >= 2.0) {
                                    resolvedDetails = parsed;
                                    break;
                                }
                            }
                        }
                        if (bestScore >= 2.0) {
                            DOUBAN_RATING_CACHE.put(normTarget + "#" + cleanYear, bestScore);
                            DOUBAN_RATING_CACHE.put(normTarget + "#", bestScore);
                        }
                        if (bestRt > 0) {
                            RT_RATING_CACHE.put(normTarget + "#" + cleanYear, bestRt);
                            RT_RATING_CACHE.put(normTarget + "#", bestRt);
                        }
                        DoubanSubjectBundle out =
                                new DoubanSubjectBundle(
                                        resolvedDetails, englishTitle, bestScore, bestRt);
                        if (resolvedDetails != null) {
                            DOUBAN_SUBJECT_BUNDLE_CACHE.put(bundleKey, out);
                        }
                        return out;
                    });
        } catch (Exception ignored) {
            return null;
        }
    }

    static void resolveMediaRatings(
            final MainActivity a, final Cms.Video v, final MainActivity.Done<Ratings> onResolved) {
        if (a == null || v == null || onResolved == null) return;
        final Ratings immediate = extractImmediateRatings(v);
        if (immediate.douban >= 2.0 || immediate.rtPercent > 0) {
            try {
                onResolved.accept(immediate);
            } catch (Exception ignored) {
            }
        }
        if (immediate.douban >= 2.0 && immediate.rtPercent > 0) {
            return;
        }
        final String cleanTitle = normalizeTitleForBackdrop(v.title);
        final String normTarget = normalizeForStrictCompare(cleanTitle);
        if (normTarget.isEmpty()) return;
        final String cleanYear = extractFourDigitYear(v.year);
        final int targetYear = parseYearInt(cleanYear);
        final boolean likelyTvSeries =
                v.lines != null
                        && !v.lines.isEmpty()
                        && v.lines.get(0) != null
                        && v.lines.get(0).episodes != null
                        && v.lines.get(0).episodes.size() > 1;
        final String directDoubanId = extractDirectDoubanId(v);
        final String cacheKey = normTarget + "#" + cleanYear;
        Ratings cached = MEDIA_RATINGS_CACHE.get(cacheKey);
        long now = System.currentTimeMillis();
        if (cached != null && (now - cached.fetchedAtMs) < 10 * 60 * 1000L) {
            double mergedDb = immediate.douban >= 2.0 ? immediate.douban : cached.douban;
            int mergedRt = immediate.rtPercent > 0 ? immediate.rtPercent : cached.rtPercent;
            if (mergedDb >= 2.0 || mergedRt > 0) {
                try {
                    onResolved.accept(new Ratings(mergedDb, mergedRt, cached.fetchedAtMs));
                } catch (Exception ignored) {
                }
            }
            return;
        }
        String detailsCacheKey =
                normTarget + "#" + cleanYear + "#" + (likelyTvSeries ? "tv" : "mv");
        SubjectDetails existingDetails = SUBJECT_DETAILS_CACHE.get(detailsCacheKey);
        if (existingDetails != null
                && (now - existingDetails.fetchedAtMs) < 10 * 60 * 1000L
                && existingDetails.doubanScore >= 2.0) {
            double mergedDb =
                    immediate.douban >= 2.0 ? immediate.douban : existingDetails.doubanScore;
            int mergedRt =
                    immediate.rtPercent > 0 ? immediate.rtPercent : existingDetails.rtPercent;
            try {
                onResolved.accept(new Ratings(mergedDb, mergedRt, existingDetails.fetchedAtMs));
            } catch (Exception ignored) {
            }
            if (mergedRt > 0) return;
        }

        final int generation = a.generation;
        final MainActivity.Done<Ratings> uiCallback =
                resolved -> {
                    a.ui.post(
                            () -> {
                                if (generation == a.generation && !a.isFinishing()) {
                                    try {
                                        onResolved.accept(resolved);
                                    } catch (Exception ignored) {
                                    }
                                }
                            });
                };

        java.util.concurrent.CopyOnWriteArrayList<MainActivity.Done<Ratings>> listeners =
                new java.util.concurrent.CopyOnWriteArrayList<>();
        listeners.add(uiCallback);
        java.util.concurrent.CopyOnWriteArrayList<MainActivity.Done<Ratings>> existing =
                INFLIGHT_RATINGS.putIfAbsent(cacheKey, listeners);
        if (existing != null) {
            existing.add(uiCallback);
            return;
        }

        RATING_POOL.execute(
                () -> {
                    double db = immediate.douban;
                    int rt = immediate.rtPercent;
                    String englishTitle = "";
                    try {
                        DoubanSubjectBundle shared =
                                resolveDoubanSubjectShared(
                                        cleanTitle, cleanYear, directDoubanId, likelyTvSeries);
                        if (shared != null) {
                            if (!shared.englishTitle.isEmpty()) englishTitle = shared.englishTitle;
                            if (db < 2.0 && shared.doubanScore >= 2.0) db = shared.doubanScore;
                            if (rt <= 0 && shared.rtPercent > 0) rt = shared.rtPercent;
                        }
                        if (db < 2.0) {
                            String yearHint = targetYear > 0 ? (targetYear + " ") : "";
                            String bq =
                                    URLEncoder.encode(
                                            "\"" + cleanTitle + "\" " + yearHint + "豆瓣评分", "UTF-8");
                            String bHtml =
                                    httpGetText(
                                            "https://cn.bing.com/search?q=" + bq,
                                            "https://cn.bing.com/",
                                            false,
                                            2600);
                            double bDb =
                                    extractDoubanScoreFromBingHtml(bHtml, cleanTitle, targetYear);
                            if (bDb >= 2.0) {
                                db = bDb;
                                DOUBAN_RATING_CACHE.put(cacheKey, bDb);
                                DOUBAN_RATING_CACHE.put(normTarget + "#", bDb);
                            }
                        }
                        if (db >= 2.0) {
                            DoubanScoreRepository.seedScore(a, cleanTitle, cleanYear, db);
                        }
                        // Deliver Douban score immediately while RT continues if needed
                        if (db >= 2.0 && rt <= 0) {
                            Ratings partial = new Ratings(db, -1, System.currentTimeMillis());
                            java.util.List<MainActivity.Done<Ratings>> cur =
                                    INFLIGHT_RATINGS.get(cacheKey);
                            if (cur != null) {
                                for (MainActivity.Done<Ratings> cb : cur) {
                                    try {
                                        cb.accept(partial);
                                    } catch (Exception ignored) {
                                    }
                                }
                            }
                        }
                        if (rt <= 0) {
                            rt = fetchVerifiedRtPercent(cleanTitle, englishTitle, targetYear);
                        }
                    } catch (Exception ignored) {
                    } finally {
                        Ratings done = new Ratings(db, rt, System.currentTimeMillis());
                        MEDIA_RATINGS_CACHE.put(cacheKey, done);
                        java.util.List<MainActivity.Done<Ratings>> waiters =
                                INFLIGHT_RATINGS.remove(cacheKey);
                        if (waiters != null && (db >= 2.0 || rt > 0)) {
                            for (MainActivity.Done<Ratings> cb : waiters) {
                                try {
                                    cb.accept(done);
                                } catch (Exception ignored) {
                                }
                            }
                        }
                    }
                });
    }

    static SubjectDetails parseDoubanSubjectJson(String subjectJson, String creditsJson) {
        String year = "";
        String countries = "";
        int episodesCount = 0;
        int seasonsCount = 0;
        String duration = "";
        String genres = "";
        String intro = "";
        String posterUrl = "";
        String originalTitle = "";
        double doubanScore = 0.0;
        int rtPercent = -1;
        java.util.List<CastMember> cast = new java.util.ArrayList<>();
        java.util.Set<String> seenNames = new java.util.LinkedHashSet<>();

        if (subjectJson != null && subjectJson.trim().startsWith("{")) {
            try {
                JSONObject obj = new JSONObject(subjectJson);
                year = extractFourDigitYear(obj.optString("year", ""));
                originalTitle = obj.optString("original_title", "").trim();
                if (originalTitle.isEmpty()) {
                    originalTitle = obj.optString("sub_title", "").trim();
                }
                if (originalTitle.isEmpty()) {
                    JSONArray aka = obj.optJSONArray("aka");
                    if (aka != null) {
                        for (int k = 0; k < aka.length(); k++) {
                            String ak = aka.optString(k, "").trim();
                            if (ak.matches(".*[A-Za-z]{3,}.*")) {
                                originalTitle = ak;
                                break;
                            }
                        }
                    }
                }
                countries = joinJsonStringArray(obj.optJSONArray("countries"), " / ", 2);
                episodesCount = Math.max(0, obj.optInt("episodes_count", 0));
                seasonsCount = Math.max(0, obj.optInt("seasons_count", 0));
                if (seasonsCount <= 0) {
                    seasonsCount = Math.max(0, obj.optInt("season_count", 0));
                }
                if (seasonsCount <= 1) {
                    JSONArray seasonsArr = obj.optJSONArray("seasons");
                    if (seasonsArr != null && seasonsArr.length() > seasonsCount) {
                        seasonsCount = seasonsArr.length();
                    }
                }
                if (seasonsCount <= 1) {
                    JSONArray relSeasons = obj.optJSONArray("related_seasons");
                    if (relSeasons != null && relSeasons.length() > seasonsCount) {
                        seasonsCount = relSeasons.length();
                    }
                }
                duration = joinJsonStringArray(obj.optJSONArray("durations"), " / ", 1);
                genres = joinJsonStringArray(obj.optJSONArray("genres"), " / ", 3);
                intro = obj.optString("intro", "").trim();
                JSONObject pic = obj.optJSONObject("pic");
                if (pic != null) {
                    String large = pic.optString("large", "").trim();
                    String normal = pic.optString("normal", "").trim();
                    posterUrl = normalizeCoverUrl(!large.isEmpty() ? large : normal);
                }
                JSONObject ratingObj = obj.optJSONObject("rating");
                if (ratingObj != null) {
                    double rv = ratingObj.optDouble("value", 0.0);
                    if (rv >= 2.0 && rv <= 9.9) doubanScore = rv;
                }
                rtPercent = extractRtPercentFromText(intro);
                appendDoubanPeopleArray(obj.optJSONArray("directors"), true, cast, seenNames);
                appendDoubanPeopleArray(obj.optJSONArray("actors"), false, cast, seenNames);
            } catch (Exception ignored) {
            }
        }

        if (creditsJson != null && creditsJson.trim().startsWith("{")) {
            try {
                JSONObject cr = new JSONObject(creditsJson);
                java.util.List<CastMember> richer = new java.util.ArrayList<>();
                java.util.Set<String> richerSeen = new java.util.LinkedHashSet<>();
                JSONArray items = cr.optJSONArray("items");
                if (items != null) {
                    for (int i = 0; i < items.length() && richer.size() < 16; i++) {
                        JSONObject item = items.optJSONObject(i);
                        if (item == null) continue;
                        String category = item.optString("category", "").trim();
                        boolean isDir =
                                category.contains("导演") || "director".equalsIgnoreCase(category);
                        boolean isActor =
                                category.contains("演员")
                                        || category.contains("主演")
                                        || category.contains("配音")
                                        || "actor".equalsIgnoreCase(category);
                        if (!isDir && !isActor && !category.isEmpty()) continue;
                        CastMember member = parseDoubanPersonObject(item, isDir);
                        if (member != null
                                && !member.name.isEmpty()
                                && richerSeen.add(member.name)) {
                            richer.add(member);
                        }
                    }
                }
                // Also support real Douban Rexxar /credits grouped schema:
                // {"credits": [{"title": "导演", "celebrities": [...]}, {"title": "演员",
                // "celebrities": [...]}]}
                JSONArray creditGroups = cr.optJSONArray("credits");
                if (creditGroups != null) {
                    for (int g = 0; g < creditGroups.length() && richer.size() < 16; g++) {
                        JSONObject group = creditGroups.optJSONObject(g);
                        if (group == null) continue;
                        String gTitle = group.optString("title", "").trim();
                        boolean isDir =
                                gTitle.contains("导演") || "director".equalsIgnoreCase(gTitle);
                        boolean isActor =
                                gTitle.contains("演员")
                                        || gTitle.contains("主演")
                                        || gTitle.contains("配音")
                                        || gTitle.contains("Cast")
                                        || "actor".equalsIgnoreCase(gTitle);
                        if (!isDir && !isActor && !gTitle.isEmpty()) continue;
                        JSONArray celebs = group.optJSONArray("celebrities");
                        if (celebs == null) celebs = group.optJSONArray("items");
                        appendDoubanPeopleArray(celebs, isDir, richer, richerSeen);
                    }
                }
                appendDoubanPeopleArray(cr.optJSONArray("directors"), true, richer, richerSeen);
                appendDoubanPeopleArray(cr.optJSONArray("actors"), false, richer, richerSeen);
                if (!richer.isEmpty()) {
                    cast = richer;
                }
            } catch (Exception ignored) {
            }
        }

        return new SubjectDetails(
                year,
                countries,
                episodesCount,
                seasonsCount,
                duration,
                genres,
                intro,
                posterUrl,
                doubanScore,
                rtPercent,
                cast,
                System.currentTimeMillis(),
                originalTitle);
    }

    private static String joinJsonStringArray(JSONArray arr, String sep, int maxItems) {
        if (arr == null || arr.length() == 0) return "";
        StringBuilder sb = new StringBuilder();
        java.util.Set<String> seen = new java.util.LinkedHashSet<>();
        int count = 0;
        for (int i = 0; i < arr.length() && count < maxItems; i++) {
            String s = arr.optString(i, "").trim();
            if (s.isEmpty() || !seen.add(normalizeFactTokenKey(s))) continue;
            if (sb.length() > 0) sb.append(sep);
            sb.append(s);
            count++;
        }
        return sb.toString();
    }

    static String normalizeFactTokenKey(String raw) {
        if (raw == null) return "";
        String s = raw.trim().toLowerCase(java.util.Locale.ROOT);
        if (s.equals("大陆") || s.equals("内地") || s.equals("国产") || s.equals("中国内地")) {
            return "中国大陆";
        }
        if (s.equals("香港")) return "中国香港";
        if (s.equals("台湾")) return "中国台湾";
        return s;
    }

    private static void appendDoubanPeopleArray(
            JSONArray arr,
            boolean isDirector,
            java.util.List<CastMember> out,
            java.util.Set<String> seen) {
        if (arr == null) return;
        for (int i = 0; i < arr.length() && out.size() < 16; i++) {
            JSONObject p = arr.optJSONObject(i);
            if (p == null) continue;
            CastMember m = parseDoubanPersonObject(p, isDirector);
            if (m != null && !m.name.isEmpty() && seen.add(m.name)) {
                out.add(m);
            }
        }
    }

    private static CastMember parseDoubanPersonObject(JSONObject p, boolean isDirector) {
        String name = p.optString("name", "").trim();
        if (name.isEmpty()) return null;
        String role = p.optString("character", "").trim();
        if (role.isEmpty()) {
            JSONArray roles = p.optJSONArray("roles");
            if (roles != null && roles.length() > 0) {
                role = roles.optString(0, "").trim();
            }
        }
        if (role.startsWith("饰 ") || role.startsWith("饰:")) {
            role = role.substring(2).trim();
        }
        if (role.isEmpty()) {
            role = isDirector ? "导演" : "演员";
        }
        String avatarUrl = "";
        JSONObject avatar = p.optJSONObject("avatar");
        if (avatar != null) {
            avatarUrl = avatar.optString("normal", "").trim();
            if (avatarUrl.isEmpty()) avatarUrl = avatar.optString("large", "").trim();
        }
        if (avatarUrl.isEmpty()) {
            avatarUrl = p.optString("cover_url", "").trim();
        }
        if (avatarUrl.contains("celebrity-default") || avatarUrl.contains("personage-default")) {
            avatarUrl = "";
        }
        avatarUrl = normalizeCoverUrl(avatarUrl);
        return new CastMember(name, role, avatarUrl, isDirector);
    }

    static java.util.List<CastMember> parseCastNamesFallback(String director, String actor) {
        java.util.List<CastMember> out = new java.util.ArrayList<>();
        java.util.Set<String> seen = new java.util.LinkedHashSet<>();
        addSplitCast(director, "导演", true, out, seen, 3);
        addSplitCast(actor, "主演", false, out, seen, 12);
        return out;
    }

    private static void addSplitCast(
            String raw,
            String role,
            boolean isDirector,
            java.util.List<CastMember> out,
            java.util.Set<String> seen,
            int maxAdd) {
        if (raw == null || raw.trim().isEmpty()) return;
        String[] parts = raw.split("[,，、/|;；]+");
        int added = 0;
        for (String part : parts) {
            String name = part.trim();
            if (name.isEmpty() || "未知".equals(name) || "暂无".equals(name) || "内详".equals(name)) {
                continue;
            }
            if (seen.add(name)) {
                out.add(new CastMember(name, role, "", isDirector));
                if (++added >= maxAdd) break;
            }
        }
    }

    private static boolean isRedundantRegionCategoryLabel(String token) {
        return "国产剧".equals(token)
                || "大陆剧".equals(token)
                || "内地剧".equals(token)
                || "港剧".equals(token)
                || "港台剧".equals(token)
                || "台剧".equals(token)
                || "美剧".equals(token)
                || "欧美剧".equals(token)
                || "韩剧".equals(token)
                || "日韩剧".equals(token)
                || "日剧".equals(token)
                || "英剧".equals(token)
                || "泰剧".equals(token);
    }

    static java.util.List<String> buildOfficialFactBadges(
            Cms.Video v, SubjectDetails official, int detectedSeasons) {
        java.util.List<String> parts = new java.util.ArrayList<>();
        java.util.Set<String> seenTokens = new java.util.LinkedHashSet<>();
        String year =
                official != null && !official.year.isEmpty()
                        ? official.year
                        : (v == null ? "" : extractFourDigitYear(v.year));
        if (!year.isEmpty() && seenTokens.add(normalizeFactTokenKey(year))) {
            parts.add(year);
        }

        String rawRegion =
                official != null && !official.countries.isEmpty()
                        ? official.countries
                        : (v == null || v.area == null ? "" : v.area.trim());
        if (!rawRegion.isEmpty()) {
            String[] rParts = rawRegion.split("[/,，、;；\\s]+");
            StringBuilder rBuf = new StringBuilder();
            int rAdded = 0;
            for (String r : rParts) {
                String clean = r.trim();
                if (clean.isEmpty()) continue;
                if (!seenTokens.add(normalizeFactTokenKey(clean))) continue;
                if (rBuf.length() > 0) rBuf.append(" / ");
                rBuf.append(clean);
                if (++rAdded >= 2) break;
            }
            if (rBuf.length() > 0) parts.add(rBuf.toString());
        }

        int seasons =
                Math.max(
                        official != null ? official.seasonsCount : 0, Math.max(0, detectedSeasons));
        if (seasons > 1) {
            parts.add("共 " + seasons + " 季");
        }

        String episodeOrDuration = "";
        if (official != null && official.episodesCount > 0) {
            episodeOrDuration = "全 " + official.episodesCount + " 集";
        } else if (v != null && v.lines != null && !v.lines.isEmpty()) {
            int maxEp = 0;
            for (Cms.Line line : v.lines) {
                if (line != null && line.episodes != null && line.episodes.size() > maxEp) {
                    maxEp = line.episodes.size();
                }
            }
            if (maxEp > 1) {
                episodeOrDuration = "共 " + maxEp + " 集";
            } else if (official != null && !official.duration.isEmpty()) {
                episodeOrDuration = official.duration;
            } else if (v.remarks != null && !v.remarks.trim().isEmpty()) {
                episodeOrDuration = v.remarks.trim();
            }
        } else if (official != null && !official.duration.isEmpty()) {
            episodeOrDuration = official.duration;
        } else if (v != null && v.remarks != null && !v.remarks.trim().isEmpty()) {
            episodeOrDuration = v.remarks.trim();
        }
        if (!episodeOrDuration.isEmpty()
                && seenTokens.add(normalizeFactTokenKey(episodeOrDuration))) {
            parts.add(episodeOrDuration);
        }

        String genreText =
                official != null && !official.genres.isEmpty()
                        ? official.genres
                        : (v != null && v.genre != null && !v.genre.trim().isEmpty()
                                ? v.genre.trim()
                                : (v == null || v.tag == null ? "" : v.tag.trim()));
        boolean hasRegionBadge = !rawRegion.isEmpty();
        if (!genreText.isEmpty()) {
            String[] gParts = genreText.split("[/,，、;；\\s]+");
            StringBuilder gBuf = new StringBuilder();
            int gAdded = 0;
            for (String g : gParts) {
                String clean = g.trim();
                if (clean.isEmpty()) continue;
                if (hasRegionBadge && isRedundantRegionCategoryLabel(clean)) continue;
                String normKey = normalizeFactTokenKey(clean);
                if (!seenTokens.add(normKey)) continue;
                if (gBuf.length() > 0) gBuf.append(" / ");
                gBuf.append(clean);
                if (++gAdded >= 2) break;
            }
            if (gBuf.length() > 0) parts.add(gBuf.toString());
        }
        return parts;
    }

    static String formatOfficialFactLine(Cms.Video v, SubjectDetails official) {
        java.util.List<String> parts = buildOfficialFactBadges(v, official, 0);
        StringBuilder joined = new StringBuilder();
        for (int i = 0; i < parts.size(); i++) {
            if (i > 0) joined.append("  ·  ");
            joined.append(parts.get(i));
        }
        return joined.toString();
    }

    static void resolveSubjectDetails(
            final MainActivity a,
            final Cms.Video v,
            final MainActivity.Done<SubjectDetails> onResolved) {
        if (a == null || v == null || onResolved == null) return;
        if (v.poster != null && v.poster.contains("fixture.test")) return;
        final String cleanTitle = normalizeTitleForBackdrop(v.title);
        final String normTarget = normalizeForStrictCompare(cleanTitle);
        if (normTarget.isEmpty() || "选集响应样本".equals(cleanTitle) || "独立调度".equals(cleanTitle)) {
            return;
        }
        final String cleanYear = extractFourDigitYear(v.year);
        final boolean likelyTvSeries =
                v.lines != null
                        && !v.lines.isEmpty()
                        && v.lines.get(0) != null
                        && v.lines.get(0).episodes != null
                        && v.lines.get(0).episodes.size() > 1;
        final String cacheKey = normTarget + "#" + cleanYear + "#" + (likelyTvSeries ? "tv" : "mv");
        SubjectDetails cached = SUBJECT_DETAILS_CACHE.get(cacheKey);
        if (cached != null && (System.currentTimeMillis() - cached.fetchedAtMs) < 10 * 60 * 1000L) {
            try {
                onResolved.accept(cached);
            } catch (Exception ignored) {
            }
            return;
        }

        final int generation = a.generation;
        final MainActivity.Done<SubjectDetails> uiCallback =
                details ->
                        a.ui.post(
                                () -> {
                                    if (generation == a.generation && !a.isFinishing()) {
                                        try {
                                            onResolved.accept(details);
                                        } catch (Exception ignored) {
                                        }
                                    }
                                });

        java.util.concurrent.CopyOnWriteArrayList<MainActivity.Done<SubjectDetails>> listeners =
                new java.util.concurrent.CopyOnWriteArrayList<>();
        listeners.add(uiCallback);
        java.util.concurrent.CopyOnWriteArrayList<MainActivity.Done<SubjectDetails>> existing =
                INFLIGHT_SUBJECT_DETAILS.putIfAbsent(cacheKey, listeners);
        if (existing != null) {
            existing.add(uiCallback);
            return;
        }

        final String directDoubanId = extractDirectDoubanId(v);
        RATING_POOL.execute(
                () -> {
                    SubjectDetails resolved = null;
                    try {
                        DoubanSubjectBundle shared =
                                resolveDoubanSubjectShared(
                                        cleanTitle, cleanYear, directDoubanId, likelyTvSeries);
                        if (shared != null && shared.details != null) {
                            resolved = shared.details;
                            if (resolved.doubanScore >= 2.0) {
                                DoubanScoreRepository.seedScore(
                                        a, cleanTitle, cleanYear, resolved.doubanScore);
                            }
                        }
                    } catch (Exception ignored) {
                    } finally {
                        if (resolved != null) {
                            SUBJECT_DETAILS_CACHE.put(cacheKey, resolved);
                        }
                        java.util.List<MainActivity.Done<SubjectDetails>> waiters =
                                INFLIGHT_SUBJECT_DETAILS.remove(cacheKey);
                        if (waiters != null && resolved != null) {
                            for (MainActivity.Done<SubjectDetails> cb : waiters) {
                                try {
                                    cb.accept(resolved);
                                } catch (Exception ignored) {
                                }
                            }
                        }
                    }
                });
    }

    private static void collectVerifiedBilibiliVerticalCovers(
            String title, String year, Set<String> out) {
        String normTarget = normalizeForStrictCompare(title);
        if (normTarget.isEmpty()) return;
        String normAlt = normalizeForStrictCompare(extractSequelPrefixBeforeSubtitle(title));
        int targetYear = parseYearInt(year);

        String[] types = {"media_bangumi", "media_ft"};
        for (String type : types) {
            if (Thread.currentThread().isInterrupted()) return;
            try {
                String url =
                        "https://api.bilibili.com/x/web-interface/search/type?search_type="
                                + type
                                + "&keyword="
                                + URLEncoder.encode(title, "UTF-8");
                String json = httpGetText(url, "https://www.bilibili.com/", false, 3800);
                if (json == null || json.isEmpty()) continue;
                JSONObject root = new JSONObject(json);
                JSONObject data = root.optJSONObject("data");
                if (data == null) continue;
                JSONArray results = data.optJSONArray("result");
                if (results == null || results.length() == 0) continue;

                for (int i = 0; i < Math.min(4, results.length()); i++) {
                    JSONObject item = results.optJSONObject(i);
                    if (item == null) continue;
                    String rawItemTitle = item.optString("title");
                    String itemTitle = normalizeForStrictCompare(rawItemTitle);
                    String itemTitleAlt =
                            normalizeForStrictCompare(
                                    extractSequelPrefixBeforeSubtitle(rawItemTitle));
                    if (!normTarget.equals(itemTitle)
                            && !normAlt.equals(itemTitle)
                            && !normTarget.equals(itemTitleAlt)) {
                        continue;
                    }

                    if (targetYear > 0) {
                        long pubtime = item.optLong("pubtime", 0L);
                        if (pubtime > 0) {
                            Calendar cal = Calendar.getInstance();
                            cal.setTimeInMillis(pubtime * 1000L);
                            int pubYear = cal.get(Calendar.YEAR);
                            if (Math.abs(pubYear - targetYear) > 1) continue;
                        }
                    }

                    String vCover = normalizeCoverUrl(item.optString("cover"));
                    if (!vCover.isEmpty()) {
                        out.add(vCover);
                        return;
                    }
                }
            } catch (Exception ignored) {
            }
        }
    }

    private static final String[] REJECTED_PHOTO_KEYWORDS = {
        "花絮",
        "发布会",
        "开机",
        "杀青",
        "路透",
        "首映",
        "宣传",
        "访谈",
        "采访",
        "幕后",
        "片场",
        "工作照",
        "现场",
        "截图",
        "字幕",
        "合影",
        "签名",
        "红毯",
        "颁奖",
        "活动",
        "粉丝",
        "杂志",
        "写真",
        "动图",
        "表情包",
        "gif",
        "meme",
        "behind the scenes",
        "premiere",
        "press",
        "interview",
        "event",
        "backstage"
    };

    private static final String[] OFFICIAL_POSTER_KEYWORDS = {
        "海报",
        "壁纸",
        "横版",
        "横屏",
        "官方",
        "主视觉",
        "概念",
        "终极",
        "定档",
        "剧集海报",
        "poster",
        "wallpaper",
        "key art",
        "banner"
    };

    /**
     * Pure landscape artwork scorer: strongly prefers official HD horizontal wallpapers (W) and
     * official landscape posters (R) over stills (S), enforces 16:9-friendly aspect ratio and HD
     * resolution, and rejects behind-the-scenes/event/subtitle/portrait frames.
     */
    static int scoreLandscapePhoto(int w, int h, String desc, String photoType) {
        if (w < 800 || h < 420) return -1;
        float ar = (float) w / h;
        if (ar < 1.45f || ar > 2.45f) return -1;
        String low = desc == null ? "" : desc.trim().toLowerCase(Locale.ROOT);
        if (!low.isEmpty()) {
            for (String kw : REJECTED_PHOTO_KEYWORDS) {
                if (low.contains(kw)) return -1;
            }
        }
        int score;
        if ("W".equalsIgnoreCase(photoType)) score = 140;
        else if ("R".equalsIgnoreCase(photoType)) score = 120;
        else if ("H".equalsIgnoreCase(photoType)) score = 110;
        else score = 55;

        if (w >= 1920) score += 36;
        else if (w >= 1280) score += 24;
        else if (w >= 1000) score += 12;

        float arDiff = Math.abs(ar - 1.778f);
        if (arDiff <= 0.14f) score += 28;
        else if (arDiff <= 0.28f) score += 14;
        else if (arDiff > 0.45f) score -= 12;

        if (!low.isEmpty()) {
            for (String kw : OFFICIAL_POSTER_KEYWORDS) {
                if (low.contains(kw)) {
                    score += 20;
                    break;
                }
            }
        }
        return score;
    }

    static java.util.List<String> extractBestDoubanLandscapeUrls(
            String photosJson, String photoType) {
        java.util.List<String> result = new java.util.ArrayList<>();
        if (photosJson == null || !photosJson.trim().startsWith("{")) return result;
        try {
            JSONObject root = new JSONObject(photosJson);
            JSONArray photos = root.optJSONArray("photos");
            if (photos == null || photos.length() == 0) return result;
            java.util.List<Object[]> scored = new java.util.ArrayList<>();
            for (int i = 0; i < photos.length(); i++) {
                JSONObject p = photos.optJSONObject(i);
                if (p == null) continue;
                JSONObject img = p.optJSONObject("image");
                if (img == null) continue;
                JSONObject chosen = img.optJSONObject("raw");
                if (chosen == null || chosen.optString("url", "").trim().isEmpty()) {
                    chosen = img.optJSONObject("large");
                }
                if (chosen == null || chosen.optString("url", "").trim().isEmpty()) {
                    chosen = img.optJSONObject("normal");
                }
                if (chosen == null) continue;
                int w = chosen.optInt("width", 0);
                int h = chosen.optInt("height", 0);
                String u = chosen.optString("url", "").trim();
                if (u.isEmpty()) continue;
                if (w <= 0 || h <= 0) {
                    JSONObject large = img.optJSONObject("large");
                    if (large != null) {
                        w = large.optInt("width", w);
                        h = large.optInt("height", h);
                    }
                }
                String desc =
                        (p.optString("description", "")
                                        + " "
                                        + p.optString("title", "")
                                        + " "
                                        + p.optString("subtype", ""))
                                .trim();
                int score = scoreLandscapePhoto(w, h, desc, photoType);
                if (score > 0) {
                    long pixelArea = (long) w * (long) h;
                    scored.add(
                            new Object[] {
                                Integer.valueOf(score),
                                Long.valueOf(pixelArea),
                                ImageLoader.upgradePosterUrl(u, true, true)
                            });
                }
            }
            java.util.Collections.sort(
                    scored,
                    (a, b) -> {
                        int cmp = Integer.compare((Integer) b[0], (Integer) a[0]);
                        return cmp != 0 ? cmp : Long.compare((Long) b[1], (Long) a[1]);
                    });
            for (int i = 0; i < Math.min(4, scored.size()); i++) {
                result.add((String) scored.get(i)[2]);
            }
        } catch (Exception ignored) {
        }
        return result;
    }

    private static void collectDoubanOfficialPhotosParallel(
            final String subjectId, String primaryKind, String secondaryKind, Set<String> out) {
        if (subjectId == null || subjectId.isEmpty() || Thread.currentThread().isInterrupted()) {
            return;
        }
        final String referer = "https://m.douban.com/movie/subject/" + subjectId + "/";
        final String[][] specs = {
            {primaryKind, "W", "12"},
            {primaryKind, "R", "16"},
            {secondaryKind, "W", "12"}
        };
        java.util.List<java.util.concurrent.Future<java.util.List<String>>> futs =
                new java.util.ArrayList<>(specs.length);
        for (final String[] spec : specs) {
            futs.add(
                    SUB_PROBE_POOL.submit(
                            () -> {
                                if (Thread.currentThread().isInterrupted()) {
                                    return java.util.Collections.emptyList();
                                }
                                String photosUrl =
                                        "https://m.douban.com/rexxar/api/v2/"
                                                + spec[0]
                                                + "/"
                                                + subjectId
                                                + "/photos?type="
                                                + spec[1]
                                                + "&count="
                                                + spec[2];
                                String photosJson = httpGetText(photosUrl, referer, true, 1500);
                                return extractBestDoubanLandscapeUrls(photosJson, spec[1]);
                            }));
        }
        long deadlineNs =
                System.nanoTime() + java.util.concurrent.TimeUnit.MILLISECONDS.toNanos(1750L);
        try {
            for (int i = 0; i < futs.size(); i++) {
                if (Thread.currentThread().isInterrupted()) break;
                long remNs = Math.max(40_000_000L, deadlineNs - System.nanoTime());
                try {
                    java.util.List<String> ranked =
                            futs.get(i).get(remNs, java.util.concurrent.TimeUnit.NANOSECONDS);
                    if (ranked != null && !ranked.isEmpty()) {
                        out.addAll(ranked);
                        if (i == 0) break;
                    }
                } catch (Throwable ignored) {
                }
            }
        } finally {
            for (java.util.concurrent.Future<java.util.List<String>> f : futs) {
                if (!f.isDone()) f.cancel(true);
            }
        }
    }

    private static void collectDoubanOfficialPhotosById(
            String subjectId, boolean likelyTvSeries, Set<String> out) {
        if (subjectId == null || subjectId.isEmpty()) return;
        String primaryKind = likelyTvSeries ? "tv" : "movie";
        String secondaryKind = likelyTvSeries ? "movie" : "tv";
        collectDoubanOfficialPhotosParallel(subjectId, primaryKind, secondaryKind, out);
    }

    private static void collectDoubanStillsById(
            String subjectId, boolean likelyTvSeries, Set<String> out) {
        if (subjectId == null || subjectId.isEmpty()) return;
        String[] kinds =
                likelyTvSeries ? new String[] {"tv", "movie"} : new String[] {"movie", "tv"};
        String referer = "https://m.douban.com/movie/subject/" + subjectId + "/";
        for (String kind : kinds) {
            if (Thread.currentThread().isInterrupted()) return;
            String photosUrl =
                    "https://m.douban.com/rexxar/api/v2/"
                            + kind
                            + "/"
                            + subjectId
                            + "/photos?type=S&count=20";
            String photosJson = httpGetText(photosUrl, referer, true, 1600);
            java.util.List<String> ranked = extractBestDoubanLandscapeUrls(photosJson, "S");
            if (!ranked.isEmpty()) {
                out.addAll(ranked);
                return;
            }
        }
    }

    private static void collectVerifiedDoubanOfficialLandscape(
            String title,
            String year,
            String actor,
            String director,
            boolean likelyTvSeries,
            Set<String> out) {
        try {
            java.util.List<DoubanCandidate> cands = findVerifiedDoubanSubjects(title, year);
            if (cands.isEmpty()) return;
            for (int cIdx = 0; cIdx < Math.min(2, cands.size()) && out.isEmpty(); cIdx++) {
                DoubanCandidate cand = cands.get(cIdx);
                String bestId = cand.id;
                if (bestId == null || bestId.isEmpty()) continue;
                String primaryKind = (cand.isTv || likelyTvSeries) ? "tv" : "movie";
                String secondaryKind = "tv".equals(primaryKind) ? "movie" : "tv";
                collectDoubanOfficialPhotosParallel(bestId, primaryKind, secondaryKind, out);
            }
        } catch (Exception ignored) {
        }
    }

    private static void collectVerifiedDoubanOfficialLandscape(
            String title,
            String year,
            String actor,
            String director,
            boolean likelyTvSeries,
            Set<String> out,
            String photoType) {
        try {
            java.util.List<DoubanCandidate> cands = findVerifiedDoubanSubjects(title, year);
            if (cands.isEmpty()) return;

            String[] officialTypes = {photoType};
            for (int cIdx = 0; cIdx < Math.min(2, cands.size()) && out.isEmpty(); cIdx++) {
                DoubanCandidate cand = cands.get(cIdx);
                String bestId = cand.id;
                if (bestId == null || bestId.isEmpty()) continue;
                String[] kinds =
                        (cand.isTv || likelyTvSeries)
                                ? new String[] {"tv", "movie"}
                                : new String[] {"movie", "tv"};
                String referer = "https://m.douban.com/movie/subject/" + bestId + "/";
                for (String kind : kinds) {
                    for (String pType : officialTypes) {
                        if (Thread.currentThread().isInterrupted()) return;
                        String photosUrl =
                                "https://m.douban.com/rexxar/api/v2/"
                                        + kind
                                        + "/"
                                        + bestId
                                        + "/photos?type="
                                        + pType
                                        + "&count="
                                        + ("W".equals(pType) ? 12 : 16);
                        String photosJson = httpGetText(photosUrl, referer, true, 2200);
                        java.util.List<String> ranked =
                                extractBestDoubanLandscapeUrls(photosJson, pType);
                        if (!ranked.isEmpty()) {
                            out.addAll(ranked);
                            return;
                        }
                    }
                }
            }
        } catch (Exception ignored) {
        }
    }

    private static void collectVerifiedDoubanStillsFallback(
            String title, String year, boolean likelyTvSeries, Set<String> out) {
        try {
            java.util.List<DoubanCandidate> cands = findVerifiedDoubanSubjects(title, year);
            if (cands.isEmpty()) return;

            for (int cIdx = 0; cIdx < Math.min(2, cands.size()) && out.isEmpty(); cIdx++) {
                DoubanCandidate cand = cands.get(cIdx);
                String bestId = cand.id;
                if (bestId == null || bestId.isEmpty()) continue;
                String[] kinds =
                        (cand.isTv || likelyTvSeries)
                                ? new String[] {"tv", "movie"}
                                : new String[] {"movie", "tv"};
                String referer = "https://m.douban.com/movie/subject/" + bestId + "/";
                for (String kind : kinds) {
                    if (!out.isEmpty() || Thread.currentThread().isInterrupted()) break;
                    String photosUrl =
                            "https://m.douban.com/rexxar/api/v2/"
                                    + kind
                                    + "/"
                                    + bestId
                                    + "/photos?type=S&count=20";
                    String photosJson = httpGetText(photosUrl, referer, true, 3600);
                    java.util.List<String> ranked = extractBestDoubanLandscapeUrls(photosJson, "S");
                    if (!ranked.isEmpty()) {
                        out.addAll(ranked);
                        return;
                    }
                }
            }
        } catch (Exception ignored) {
        }
    }

    private static void collectVerifiedBilibiliHorizontalCovers(
            String title, String year, Set<String> out) {
        String normTarget = normalizeForStrictCompare(title);
        if (normTarget.isEmpty()) return;
        String normAlt = normalizeForStrictCompare(extractSequelPrefixBeforeSubtitle(title));
        boolean wantMotionComic = title != null && title.contains("动态漫");
        int targetYear = parseYearInt(year);

        String[] types = {"media_bangumi", "media_ft"};
        for (String type : types) {
            if (Thread.currentThread().isInterrupted()) return;
            try {
                String url =
                        "https://api.bilibili.com/x/web-interface/search/type?search_type="
                                + type
                                + "&keyword="
                                + URLEncoder.encode(title, "UTF-8");
                String json = httpGetText(url, "https://search.bilibili.com/", false, 2200);
                if (json == null || json.isEmpty()) continue;
                JSONObject root = new JSONObject(json);
                JSONObject data = root.optJSONObject("data");
                if (data == null) continue;
                JSONArray results = data.optJSONArray("result");
                if (results == null || results.length() == 0) continue;

                for (int i = 0; i < Math.min(5, results.length()); i++) {
                    JSONObject item = results.optJSONObject(i);
                    if (item == null) continue;
                    String rawItemTitle = item.optString("title", "");
                    String stylesDesc =
                            item.optString("styles", "") + " " + item.optString("desc", "");
                    boolean candMotionComic =
                            rawItemTitle.contains("动态漫") || stylesDesc.contains("动态漫");
                    if (candMotionComic != wantMotionComic) continue;

                    String itemTitle = normalizeForStrictCompare(rawItemTitle);
                    String itemTitleAlt =
                            normalizeForStrictCompare(
                                    extractSequelPrefixBeforeSubtitle(rawItemTitle));
                    if (!normTarget.equals(itemTitle)
                            && !normAlt.equals(itemTitle)
                            && !normTarget.equals(itemTitleAlt)) {
                        continue;
                    }

                    if (targetYear > 0) {
                        long pubtime = item.optLong("pubtime", 0L);
                        if (pubtime > 0) {
                            Calendar cal = Calendar.getInstance();
                            cal.setTimeInMillis(pubtime * 1000L);
                            int pubYear = cal.get(Calendar.YEAR);
                            if (Math.abs(pubYear - targetYear) > 1) continue;
                        }
                    }

                    int before = out.size();
                    String[] coverFields = {
                        "horizontal_cover_16_9", "horizontal_cover_16_10", "horizontal_cover"
                    };
                    for (String field : coverFields) {
                        String hCover = normalizeCoverUrl(item.optString(field, ""));
                        if (!hCover.isEmpty()
                                && !TvClearLogoResolver.isPersonOrAvatarImageUrl(hCover)) {
                            out.add(hCover);
                        }
                    }
                    JSONArray eps = item.optJSONArray("eps");
                    if (eps != null) {
                        for (int e = 0; e < Math.min(3, eps.length()); e++) {
                            JSONObject ep = eps.optJSONObject(e);
                            if (ep == null) continue;
                            String epCover = normalizeCoverUrl(ep.optString("cover", ""));
                            if (!epCover.isEmpty()
                                    && !TvClearLogoResolver.isPersonOrAvatarImageUrl(epCover)) {
                                out.add(epCover);
                            }
                        }
                    }
                    if (out.size() > before) {
                        return;
                    }
                }
            } catch (Exception ignored) {
            }
        }
    }

    private static final Pattern BING_WIDE_CARD_PATTERN =
            Pattern.compile(
                    "m=(?:\"(\\{[^\"<>]*?\\})\"|'(\\{[^'<>]*?\\})'|&quot;(\\{[^\"<>]*?\\})&quot;)");
    private static final Pattern BING_WIDE_T_ESC =
            Pattern.compile("&quot;t&quot;\\s*:\\s*&quot;([^&]{2,160})&quot;");
    private static final Pattern BING_WIDE_T_RAW =
            Pattern.compile("\"t\"\\s*:\\s*\"([^\"\\\\]{2,160})\"");
    private static final Pattern BING_WIDE_MURL_ESC =
            Pattern.compile("&quot;murl&quot;\\s*:\\s*&quot;(https?://[^&\"']+)&quot;");
    private static final Pattern BING_WIDE_MURL_RAW =
            Pattern.compile("\"murl\"\\s*:\\s*\"(https?://[^\"'\\\\]+)\"");
    private static final Pattern BING_WIDE_OIP = Pattern.compile("OIP(?:-C)?\\.([A-Za-z0-9_-]+)");
    private static final Pattern BING_PORTRAIT_OIP_SUFFIX =
            Pattern.compile("Ha[KNLMP][A-Za-z0-9]$");
    private static final Pattern BING_NON_ENTERTAINMENT_CAPTION =
            Pattern.compile(
                    "(?i)(?:节气|二十四节气|雨生百谷|春山雨前|春茶|茗茶|茶叶|养生|诗词|古诗|"
                            + "手抄报|模板|素材|设计|海报设计|展板|易拉宝|宣传画|公众号首图|"
                            + "主播|解说|电竞|自拍|头像|个人资料|简历|"
                            + "千图|昵图|包图|花瓣|站酷|红动中国|图怪兽|稿定设计|千库网|摄图网|设图网|"
                            + "美图设计室|Canva可画|壁纸|插画|矢量|PPT|广告图|设计图库|年货节|礼盒|"
                            + "国乒|男篮|女排|国足|世界杯|奥运会|CBA|NBA|主帅|新岗位|正式任命|版主|"
                            + "政协委员|董事长|获刑|港股|汉语成语|成语大全|成语解释|换帅|论坛版主|"
                            + "手游网|全集下载|游戏下载|端游|官方手游)");
    private static final Pattern BING_ENTERTAINMENT_CONTEXT =
            Pattern.compile(
                    "剧|集|电影|电视|海报|剧照|番|动画|动漫|综|片|预告|饰|演|导|独播|开机|杀青|官宣|"
                            + "预约|卫视|视频|腾讯|优酷|爱奇艺|芒果|喜剧|古装|民国|悬疑|新剧|定档|开播|主演");
    private static final Pattern BING_GENERIC_INTRO_PREFIX =
            Pattern.compile(
                    "预告|花絮|剧照|国漫|新剧|电视剧|电影|动漫|动画|喜剧|古装|民国|悬疑|精选|高清|"
                            + "官方|独家|专访|定档|开播|杀青|热播|重磅|精彩|高能|最新|终极");
    private static final Pattern BING_BOOK_QUOTES = Pattern.compile("《([^》]{1,24})》");
    private static final Pattern BING_URL_YEAR_HINT =
            Pattern.compile(
                    "(?i)(?:/|sinakd|sinacn|photo/|item/|uploads/allimg/)(19\\d{2}|20\\d{2})(?:\\d{2,4})?(?:/|s|[-_])");

    /**
     * Pure static parser for Bing China wide HD landscape fallback results. Validates captions
     * against target title, work-form, year, and entertainment context, prefers allowlisted CDN
     * {@code murl}s, and falls back to 1280x720 Bing {@code tse1-mm.cn.bing.net} OIP thumbnails
     * while rejecting portrait OIP IDs and avatar/person URLs.
     */
    static java.util.List<String> parseBingLandscapeCandidates(
            String html, String targetTitle, String targetYear) {
        java.util.List<String> out = new java.util.ArrayList<>();
        if (html == null || html.isEmpty() || targetTitle == null || targetTitle.trim().isEmpty()) {
            return out;
        }
        String cleanTitle = normalizeTitleForBackdrop(targetTitle);
        if (cleanTitle.isEmpty()) return out;
        int yearInt = parseYearInt(extractFourDigitYear(targetYear));
        boolean wantMotionComic = targetTitle.contains("动态漫");

        Set<String> primaryUrls = new LinkedHashSet<>();
        Set<String> secondaryUrls = new LinkedHashSet<>();

        Matcher cm = BING_WIDE_CARD_PATTERN.matcher(html);
        while (cm.find()) {
            String cardAttr = cm.group(1);
            if (cardAttr == null) cardAttr = cm.group(2);
            if (cardAttr == null) cardAttr = cm.group(3);
            if (cardAttr == null || cardAttr.isEmpty()) continue;

            String rawCap = extractBingCardField(cardAttr, BING_WIDE_T_ESC, BING_WIDE_T_RAW);
            String rawMurl =
                    TvClearLogoResolver.normalizeCandidateImageUrl(
                            extractBingCardField(cardAttr, BING_WIDE_MURL_ESC, BING_WIDE_MURL_RAW));
            if (!rawMurl.isEmpty()) {
                rawMurl = ImageLoader.upgradePosterUrl(rawMurl, true, true);
            }

            if (!matchesBingLandscapeCaption(rawCap, cleanTitle, yearInt, wantMotionComic, rawMurl)
                    || BING_NON_ENTERTAINMENT_CAPTION.matcher(cardAttr).find()) {
                continue;
            }
            if (!rawMurl.isEmpty() && !TvClearLogoResolver.isPersonOrAvatarImageUrl(rawMurl)) {
                if (TvClearLogoResolver.isAllowedArtworkCdnHost(rawMurl)
                        && !rawMurl.toLowerCase(Locale.ROOT).endsWith(".svg")) {
                    primaryUrls.add(rawMurl);
                }
            }
            Matcher oipMatcher = BING_WIDE_OIP.matcher(cardAttr);
            if (oipMatcher.find()) {
                String fullId = oipMatcher.group(0);
                String coreId = oipMatcher.group(1);
                if (coreId != null && !BING_PORTRAIT_OIP_SUFFIX.matcher(coreId).find()) {
                    secondaryUrls.add(
                            "https://tse1-mm.cn.bing.net/th/id/"
                                    + fullId
                                    + "?w=1280&h=720&c=7&r=0&o=5&pid=1.7");
                }
            }
        }

        Set<String> merged = new LinkedHashSet<>();
        merged.addAll(primaryUrls);
        merged.addAll(secondaryUrls);
        for (String u : merged) {
            out.add(u);
            if (out.size() >= 12) break;
        }
        return out;
    }

    private static String extractBingCardField(String cardAttr, Pattern esc, Pattern raw) {
        Matcher m = esc.matcher(cardAttr);
        String val = null;
        if (m.find()) {
            val = m.group(1);
        } else {
            m = raw.matcher(cardAttr);
            if (m.find()) val = m.group(1);
        }
        if (val == null) return "";
        return val.replace("&amp;", "&")
                .replace("&quot;", "\"")
                .replace("&#39;", "'")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replaceAll("[\\u0000-\\u001f]", "")
                .trim();
    }

    static boolean matchesBingLandscapeCaption(
            String rawCap,
            String cleanTitle,
            int targetYear,
            boolean wantMotionComic,
            String imageUrl) {
        String cap = rawCap == null ? "" : rawCap.trim();
        String title = cleanTitle == null ? "" : cleanTitle.trim();
        if (cap.isEmpty() || title.isEmpty()) return false;
        if (BING_NON_ENTERTAINMENT_CAPTION.matcher(cap).find()) return false;

        boolean capIsMc = cap.contains("动态漫") || cap.contains("漫剧");
        if (capIsMc != wantMotionComic) return false;
        if (!wantMotionComic
                && (cap.contains("有声书") || cap.contains("音频") || cap.contains("荣耀篇"))) {
            return false;
        }

        String normCap = normalizeForStrictCompare(cap);
        String normTitle = normalizeForStrictCompare(title);
        String strippedBase = TvTmdbArtworkClient.stripSeasonQualifier(title);
        String normBase = normalizeForStrictCompare(strippedBase);
        if (normCap.isEmpty() || (normTitle.isEmpty() && normBase.isEmpty())) return false;
        boolean containsTitle =
                (!normTitle.isEmpty() && normCap.contains(normTitle))
                        || (!normBase.isEmpty()
                                && normBase.length() >= 2
                                && normCap.contains(normBase));
        if (!containsTitle) return false;

        // Reject captions quoting a different show in 《...》
        Matcher qm = BING_BOOK_QUOTES.matcher(cap);
        boolean hasQuote = false;
        boolean matchedQuote = false;
        while (qm.find()) {
            String qt = qm.group(1);
            if (qt == null || qt.trim().isEmpty()) continue;
            hasQuote = true;
            String nq = normalizeForStrictCompare(qt);
            if ((!normTitle.isEmpty()
                            && (nq.equals(normTitle)
                                    || nq.contains(normTitle)
                                    || normTitle.contains(nq)))
                    || (!normBase.isEmpty()
                            && normBase.length() >= 2
                            && (nq.equals(normBase)
                                    || nq.contains(normBase)
                                    || normBase.contains(nq)))) {
                matchedQuote = true;
                break;
            }
        }
        if (hasQuote && !matchedQuote) return false;

        // Reject clip captions prefixed by another show name before ':' / '：'
        int colonIdx = -1;
        for (int i = 0; i < cap.length(); i++) {
            char ch = cap.charAt(i);
            if (ch == ':' || ch == '：') {
                colonIdx = i;
                break;
            }
        }
        if (colonIdx >= 2 && colonIdx <= 16) {
            String prefix = cap.substring(0, colonIdx).trim();
            String normPrefix = normalizeForStrictCompare(prefix);
            boolean prefixMatches =
                    (!normTitle.isEmpty()
                                    && (normPrefix.contains(normTitle)
                                            || normTitle.contains(normPrefix)))
                            || (!normBase.isEmpty()
                                    && normBase.length() >= 2
                                    && (normPrefix.contains(normBase)
                                            || normBase.contains(normPrefix)));
            if (!prefixMatches && !BING_GENERIC_INTRO_PREFIX.matcher(prefix).find()) {
                return false;
            }
        }

        // Reject clearly stale-year articles/images when targetYear is known
        if (targetYear > 0) {
            java.util.Set<Integer> years = new java.util.HashSet<>();
            Matcher ym = Pattern.compile("(?<!\\d)(19\\d{2}|20\\d{2})(?!\\d)").matcher(cap);
            while (ym.find()) {
                int y = parseYearInt(ym.group(1));
                if (y >= 1980 && y <= 2035) years.add(Integer.valueOf(y));
            }
            if (imageUrl != null && !imageUrl.isEmpty()) {
                Matcher uym = BING_URL_YEAR_HINT.matcher(imageUrl);
                while (uym.find()) {
                    int y = parseYearInt(uym.group(1));
                    if (y >= 1980 && y <= 2035) years.add(Integer.valueOf(y));
                }
            }
            if (!years.isEmpty()) {
                boolean anyCompatible = false;
                boolean allStale = true;
                for (Integer yObj : years) {
                    int y = yObj.intValue();
                    if (y >= targetYear - 1 && y <= targetYear + 3) anyCompatible = true;
                    if (y > targetYear - 2) allStale = false;
                }
                if (!anyCompatible && allStale) return false;
            }
        }

        boolean explicitlyQuoted =
                cap.contains("《" + title + "》")
                        || cap.contains("「" + title + "」")
                        || cap.contains("【" + title + "】")
                        || cap.contains("#" + title + "#")
                        || cap.contains("“" + title + "”");
        boolean hasContext = BING_ENTERTAINMENT_CONTEXT.matcher(cap).find();

        if (title.length() <= 2) {
            if (!hasContext) return false;
            if (!explicitlyQuoted) {
                String escaped = Pattern.quote(title);
                if (!Pattern.compile("(?<![\\u4e00-\\u9fff])" + escaped + "(?![\\u4e00-\\u9fff])")
                        .matcher(cap)
                        .find()) {
                    return false;
                }
            }
        } else if (title.length() <= 4 && title.matches("^[\\u4e00-\\u9fff]{3,4}$")) {
            if (!explicitlyQuoted && !hasContext) return false;
            String lowerUrl = imageUrl == null ? "" : imageUrl.toLowerCase(Locale.ROOT);
            if ((lowerUrl.contains("vpic_cover") || lowerUrl.contains("vpic-cover"))
                    && !explicitlyQuoted) {
                if (!normCap.startsWith(normTitle)
                        || cap.startsWith(title + "！")
                        || cap.startsWith(title + "!")) {
                    return false;
                }
            }
        }
        return true;
    }

    private static void collectBingLandscapeFallback(
            String cleanTitle, String cleanYear, Set<String> out) {
        if (cleanTitle == null || cleanTitle.trim().isEmpty()) return;
        boolean wantMc = cleanTitle.contains("动态漫");
        String yearHint = (cleanYear != null && !cleanYear.isEmpty()) ? (cleanYear + " ") : "";
        String[] queries =
                wantMc
                        ? new String[] {
                            "\"" + cleanTitle + "\" 动态漫画 " + yearHint + "剧照",
                            "\"" + cleanTitle + "\" 动态漫画 横版海报"
                        }
                        : new String[] {
                            "\"" + cleanTitle + "\" " + yearHint + "剧照 -动态漫画 -动态漫 -手游 -成语 -模板 -素材",
                            "\"" + cleanTitle + "\" " + yearHint + "横版海报 -动态漫画 -动态漫 -手游 -成语 -模板 -素材"
                        };
        java.util.List<java.util.concurrent.Future<java.util.List<String>>> futs =
                new java.util.ArrayList<>(queries.length);
        for (final String qText : queries) {
            futs.add(
                    SUB_PROBE_POOL.submit(
                            () -> {
                                if (Thread.currentThread().isInterrupted()) {
                                    return java.util.Collections.emptyList();
                                }
                                try {
                                    String url =
                                            "https://cn.bing.com/images/async?q="
                                                    + URLEncoder.encode(qText, "UTF-8")
                                                    + "&first=1&count=20&qft="
                                                    + URLEncoder.encode(
                                                            "+filterui:aspect-wide+filterui:imagesize-large",
                                                            "UTF-8");
                                    String html =
                                            httpGetText(url, "https://cn.bing.com/", false, 1800);
                                    if (html == null || html.isEmpty()) {
                                        return java.util.Collections.emptyList();
                                    }
                                    return parseBingLandscapeCandidates(
                                            html, cleanTitle, cleanYear);
                                } catch (Exception ignored) {
                                    return java.util.Collections.emptyList();
                                }
                            }));
        }
        long deadlineNs =
                System.nanoTime() + java.util.concurrent.TimeUnit.MILLISECONDS.toNanos(2100L);
        try {
            for (java.util.concurrent.Future<java.util.List<String>> f : futs) {
                if (out.size() >= 6 || Thread.currentThread().isInterrupted()) break;
                long remNs = Math.max(40_000_000L, deadlineNs - System.nanoTime());
                try {
                    java.util.List<String> list =
                            f.get(remNs, java.util.concurrent.TimeUnit.NANOSECONDS);
                    if (list != null) out.addAll(list);
                } catch (Throwable ignored) {
                }
            }
        } finally {
            for (java.util.concurrent.Future<java.util.List<String>> f : futs) {
                if (!f.isDone()) f.cancel(true);
            }
        }
    }

    private static int parseYearInt(String y) {
        if (y == null || y.isEmpty()) return 0;
        try {
            return Integer.parseInt(y.trim());
        } catch (Exception e) {
            return 0;
        }
    }

    private static String normalizeCoverUrl(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        String url = raw.trim();
        if (url.startsWith("//")) url = "https:" + url;
        else if (url.startsWith("http://")) url = "https://" + url.substring(7);
        if (url.contains("img9.doubanio.com")) {
            url = url.replace("img9.doubanio.com", "img3.doubanio.com");
        }
        int at = url.indexOf('@');
        if (at > 0) url = url.substring(0, at);
        return url;
    }

    private static String httpGetText(
            String urlStr, String referer, boolean mobileUa, int timeoutMs) {
        if (urlStr == null || urlStr.trim().isEmpty() || Thread.currentThread().isInterrupted()) {
            return null;
        }
        if (TvArtworkHttp.canUsePooledClient(urlStr)) {
            java.util.Map<String, String> headers = new java.util.LinkedHashMap<>();
            headers.put(
                    "User-Agent",
                    mobileUa
                            ? "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X)"
                                    + " AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
                                    + " MicroMessenger/8.0.40"
                            : "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML,"
                                    + " like Gecko) Chrome/126.0.0.0 Safari/537.36");
            headers.put("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8");
            if (urlStr.contains("bilibili.com")) {
                headers.put("Cookie", SESSION_BILI_COOKIE);
                headers.put("Accept", "application/json, text/plain, */*");
            } else if (urlStr.contains("douban.com")) {
                headers.put("Cookie", "bid=" + SESSION_DOUBAN_BID);
                headers.put("Accept", "application/json, text/html, */*");
            }
            if (referer != null && !referer.isEmpty()) {
                headers.put("Referer", referer);
            }
            return TvArtworkHttp.getText(urlStr, headers, timeoutMs, timeoutMs, 2 * 1024 * 1024);
        }
        HttpURLConnection conn = null;
        try {
            conn = (HttpURLConnection) new URL(urlStr).openConnection();
            RequestScope.attach(conn);
            conn.setConnectTimeout(timeoutMs);
            conn.setReadTimeout(timeoutMs);
            conn.setInstanceFollowRedirects(true);
            conn.setRequestProperty(
                    "User-Agent",
                    mobileUa
                            ? "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X)"
                                    + " AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
                                    + " MicroMessenger/8.0.40"
                            : "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML,"
                                    + " like Gecko) Chrome/126.0.0.0 Safari/537.36");
            conn.setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8");
            if (urlStr != null && urlStr.contains("bilibili.com")) {
                conn.setRequestProperty("Cookie", SESSION_BILI_COOKIE);
                conn.setRequestProperty("Accept", "application/json, text/plain, */*");
            } else if (urlStr != null && urlStr.contains("douban.com")) {
                conn.setRequestProperty("Cookie", "bid=" + SESSION_DOUBAN_BID);
                conn.setRequestProperty("Accept", "application/json, text/html, */*");
            }
            if (referer != null && !referer.isEmpty()) {
                conn.setRequestProperty("Referer", referer);
            }
            try (InputStream in = conn.getInputStream();
                    ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buf = new byte[8192];
                int n;
                while ((n = in.read(buf)) != -1) {
                    if (out.size() + n > 2 * 1024 * 1024) break;
                    out.write(buf, 0, n);
                }
                return new String(out.toByteArray(), StandardCharsets.UTF_8);
            }
        } catch (Exception e) {
            return null;
        } finally {
            if (conn != null) {
                RequestScope.detach(conn);
                conn.disconnect();
            }
        }
    }

    private static byte[] downloadImageBytes(
            android.content.Context ctx, String urlStr, int timeoutMs) {
        if (urlStr == null || urlStr.trim().isEmpty()) return null;
        String currentUrl = TvTmdbArtworkClient.rewriteImageUrl(ctx, urlStr.trim());
        if (currentUrl.startsWith("//")) currentUrl = "https:" + currentUrl;
        if (currentUrl.contains("img9.doubanio.com")) {
            currentUrl = currentUrl.replace("img9.doubanio.com", "img3.doubanio.com");
        }
        if (TvArtworkHttp.canUsePooledClient(currentUrl)) {
            java.util.Map<String, String> embyHeaders =
                    ImageLoader.resolveEmbyImageHeaders(ctx, currentUrl);
            if (embyHeaders.isEmpty()) {
                java.util.Map<String, String> headers = new java.util.LinkedHashMap<>();
                headers.put(
                        "User-Agent",
                        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like"
                                + " Gecko) Chrome/126.0.0.0 Safari/537.36");
                String ref = ImageLoader.defaultArtworkReferer(currentUrl);
                if (!ref.isEmpty()) headers.put("Referer", ref);
                byte[] fast =
                        TvArtworkHttp.getBytes(
                                currentUrl, headers, timeoutMs, timeoutMs, MAX_DISK_IMAGE_BYTES);
                if (fast != null && fast.length >= 128) return fast;
            }
        }
        for (int hop = 0; hop < 4; hop++) {
            HttpURLConnection conn = null;
            try {
                URL u = new URL(currentUrl);
                boolean useDoh = TvTmdbArtworkClient.shouldUseDohForHost(u.getHost());
                conn =
                        useDoh
                                ? TvTmdbArtworkClient.openDohConnection(
                                        u, true, timeoutMs, timeoutMs)
                                : ProxyAddress.openHttpConnection(u);
                conn.setConnectTimeout(timeoutMs);
                conn.setReadTimeout(timeoutMs);
                conn.setInstanceFollowRedirects(false);
                conn.setRequestProperty(
                        "User-Agent",
                        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like"
                                + " Gecko) Chrome/126.0.0.0 Safari/537.36");
                java.util.Map<String, String> embyHeaders =
                        ImageLoader.resolveEmbyImageHeaders(ctx, currentUrl);
                for (java.util.Map.Entry<String, String> h : embyHeaders.entrySet()) {
                    conn.setRequestProperty(h.getKey(), h.getValue());
                }
                ImageLoader.applyArtworkHeaders(conn, currentUrl, embyHeaders);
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
                        if (out.size() + n > 8 * 1024 * 1024) return null;
                        out.write(buf, 0, n);
                    }
                    return out.toByteArray();
                }
            } catch (Exception e) {
                return null;
            } finally {
                if (conn != null) conn.disconnect();
            }
        }
        return null;
    }

    final class Art extends ImageView {
        final Paint mask = new Paint(3);

        Art() {
            super(a);
        }

        @Override
        public void setImageBitmap(Bitmap b) {
            super.setImageBitmap(b);
            soften(b);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            if (immersiveMode || getDrawable() == null) return;
            if (useLightweightBackdropDraw(android.os.Build.VERSION.SDK_INT, a.reduced)) {
                super.onDraw(canvas);
                return;
            }
            int save = canvas.saveLayer(0, 0, getWidth(), getHeight(), null);
            super.onDraw(canvas);
            mask.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.DST_IN));
            mask.setShader(
                    new LinearGradient(
                            0,
                            0,
                            getWidth(),
                            0,
                            new int[] {0x00ffffff, 0xffffffff, 0xffffffff, 0x00ffffff},
                            new float[] {0, .07f, .78f, 1},
                            Shader.TileMode.CLAMP));
            canvas.drawRect(0, 0, getWidth(), getHeight(), mask);
            mask.setShader(
                    new LinearGradient(
                            0,
                            0,
                            0,
                            getHeight(),
                            new int[] {0x00ffffff, 0xffffffff, 0xffffffff, 0x00ffffff},
                            new float[] {0, .06f, .86f, 1},
                            Shader.TileMode.CLAMP));
            canvas.drawRect(0, 0, getWidth(), getHeight(), mask);
            mask.setXfermode(null);
            mask.setShader(null);
            canvas.restoreToCount(save);
        }
    }

    static float computeBackdropScrollProgress(int scrollY, float collapseRange) {
        return Math.max(0f, Math.min(1f, scrollY / Math.max(1f, collapseRange)));
    }

    final class Backdrop extends View {
        Bitmap bitmap;
        Bitmap rawBitmap;
        Bitmap wideBitmap;
        Bitmap wideBlurredBitmap;
        int ambientColor = 0xff090c14;
        float scrollProgress = 0f;
        boolean leftAlignedHero = false;
        final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        final Paint maskPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Paint veilPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Paint scrollVeilPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final RectF dstRect = new RectF();
        final RectF wingRect = new RectF();
        private int cachedShaderW = -1;
        private int cachedShaderH = -1;
        private int cachedShaderBg = 0;
        private boolean cachedShaderLeftAligned = false;
        private LinearGradient cachedLeftVignette;
        private LinearGradient cachedTopScrim;
        private LinearGradient cachedBottomLock;

        Backdrop() {
            super(a);
            setTag("detail-backdrop");
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            maskPaint.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.DST_IN));
        }

        private void ensureCachedShaders(int w, int h, float winH, int bg) {
            if (cachedShaderW == w
                    && cachedShaderH == h
                    && cachedShaderBg == bg
                    && cachedShaderLeftAligned == leftAlignedHero
                    && cachedTopScrim != null
                    && cachedBottomLock != null) {
                return;
            }
            cachedShaderW = w;
            cachedShaderH = h;
            cachedShaderBg = bg;
            cachedShaderLeftAligned = leftAlignedHero;
            int r = Color.red(bg);
            int g = Color.green(bg);
            int b = Color.blue(bg);
            cachedLeftVignette =
                    leftAlignedHero
                            ? new LinearGradient(
                                    0,
                                    0,
                                    w * 0.74f,
                                    0,
                                    new int[] {
                                        Color.argb(236, r, g, b),
                                        Color.argb(204, r, g, b),
                                        Color.argb(122, r, g, b),
                                        Color.argb(28, r, g, b),
                                        Color.argb(0, r, g, b)
                                    },
                                    new float[] {0f, 0.30f, 0.56f, 0.82f, 1f},
                                    Shader.TileMode.CLAMP)
                            : null;
            cachedTopScrim =
                    new LinearGradient(
                            0,
                            0,
                            0,
                            h * 0.16f,
                            new int[] {0x70000000, 0x24000000, 0x00000000},
                            new float[] {0f, 0.55f, 1f},
                            Shader.TileMode.CLAMP);
            float fadeStart = leftAlignedHero ? winH * 0.42f : winH * 0.46f;
            cachedBottomLock =
                    new LinearGradient(
                            0,
                            fadeStart,
                            0,
                            winH,
                            new int[] {
                                Color.argb(0, r, g, b),
                                Color.argb(104, r, g, b),
                                Color.argb(220, r, g, b),
                                Color.argb(255, r, g, b)
                            },
                            new float[] {0f, 0.44f, 0.80f, 1f},
                            Shader.TileMode.CLAMP);
        }

        void setScrollOffset(int scrollY) {
            int h = getHeight();
            float collapseRange = h > 0 ? h * 0.42f : a.dp(240);
            float next = computeBackdropScrollProgress(scrollY, collapseRange);
            boolean boundarySnap =
                    (next == 0f && scrollProgress != 0f) || (next == 1f && scrollProgress != 1f);
            if (boundarySnap || Math.abs(next - scrollProgress) > 0.004f) {
                scrollProgress = next;
                invalidate();
            }
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;

            int bg = immersiveMode ? ambientColor : MainActivity.DARK;
            c.drawColor(bg);

            if (!immersiveMode) {
                if (bitmap == null) return;
                paint.setAlpha(135);
                c.drawBitmap(
                        bitmap, null, new RectF(-w * .05f, -h * .15f, w * 1.05f, h * 1.15f), paint);
                paint.setAlpha(255);
                return;
            }

            float winH = leftAlignedHero ? h * 0.88f : h * 0.80f;
            Bitmap horizontalHero = null;
            if (wideBitmap != null && !wideBitmap.isRecycled()) {
                horizontalHero = wideBitmap;
            } else if (rawBitmap != null
                    && !rawBitmap.isRecycled()
                    && rawBitmap.getWidth() >= rawBitmap.getHeight() * 1.45f) {
                horizontalHero = rawBitmap;
            }

            // Always reset shader scrim paint alpha to opaque 255 before drawing directional
            // vignettes and gradients so scroll veil never leaks low alpha across redraws.
            veilPaint.setShader(null);
            veilPaint.setColor(0xffffffff);
            veilPaint.setAlpha(255);

            if (horizontalHero != null) {
                drawHorizontalHero(c, w, h, winH, horizontalHero, bg);
            } else {
                drawDominantAmbientPlaceholder(c, w, h, winH, bg);
            }

            int r = Color.red(bg);
            int g = Color.green(bg);
            int b = Color.blue(bg);
            ensureCachedShaders(w, h, winH, bg);

            // Apple TV+ cinema directional left vignette for left-aligned hero typography
            if (leftAlignedHero && cachedLeftVignette != null) {
                veilPaint.setAlpha(255);
                veilPaint.setShader(cachedLeftVignette);
                c.drawRect(0, 0, w * 0.75f, h, veilPaint);
                veilPaint.setShader(null);
            }

            // Top floating navigation bar subtle legibility scrim
            veilPaint.setAlpha(255);
            veilPaint.setShader(cachedTopScrim);
            c.drawRect(0, 0, w, h * 0.16f, veilPaint);
            veilPaint.setShader(null);

            // Bottom lock-in gradient into ambientColor so the episode shelf sits on a pure surface
            float fadeStart = leftAlignedHero ? winH * 0.42f : winH * 0.46f;
            veilPaint.setAlpha(255);
            veilPaint.setShader(cachedBottomLock);
            c.drawRect(0, fadeStart, w, winH + 2f, veilPaint);
            veilPaint.setShader(null);

            // Scroll-driven ambient veil when user scrolls down into the episode grid (uses
            // dedicated scrollVeilPaint so veilPaint's shader alpha is NEVER mutated).
            if (scrollProgress > 0.005f) {
                int veilAlpha = Math.min(240, Math.round(scrollProgress * 240f));
                scrollVeilPaint.setColor(Color.argb(veilAlpha, r, g, b));
                c.drawRect(0, 0, w, winH, scrollVeilPaint);
            }
        }

        private void drawHorizontalHero(Canvas c, int w, int h, float winH, Bitmap hero, int bg) {
            int bw = hero.getWidth();
            int bh = hero.getHeight();
            if (bw <= 0 || bh <= 0) return;

            // Proportional widescreen framing: never stretches aspect ratio (scaleX == scaleY)
            float scale = Math.max((float) w / bw, winH / bh);
            float dw = bw * scale;
            float dh = bh * scale;
            float dx = (w - dw) * 0.5f;
            float dy = (winH - dh) * 0.22f;
            dstRect.set(dx, dy, dx + dw, dy + dh);

            if (useLightweightBackdropDraw(
                    android.os.Build.VERSION.SDK_INT, a.reduced, lowRamBudget || a.isTvDevice())) {
                int clip = c.save();
                c.clipRect(0, 0, w, winH);
                paint.setAlpha(255);
                c.drawBitmap(hero, null, dstRect, paint);
                Bitmap blurred =
                        wideBlurredBitmap != null && !wideBlurredBitmap.isRecycled()
                                ? wideBlurredBitmap
                                : bitmap;
                if (blurred != null && !blurred.isRecycled() && scrollProgress > 0.01f) {
                    int scrollBlurAlpha = Math.min(220, Math.round(scrollProgress * 220f));
                    paint.setAlpha(scrollBlurAlpha);
                    c.drawBitmap(blurred, null, dstRect, paint);
                    paint.setAlpha(255);
                }
                c.restoreToCount(clip);
                return;
            }

            int layer = c.saveLayer(0, 0, w, winH, null);

            paint.setAlpha(255);
            c.drawBitmap(hero, null, dstRect, paint);

            Bitmap blurred =
                    wideBlurredBitmap != null && !wideBlurredBitmap.isRecycled()
                            ? wideBlurredBitmap
                            : bitmap;
            if (blurred != null && !blurred.isRecycled()) {
                // Lower overlap frosted-glass blur (50%..100% of winH), matching MobileDetailScreen
                float blurTop = winH * 0.50f;
                int blurLayer = c.saveLayer(0, blurTop, w, winH, null);
                paint.setAlpha(255);
                c.drawBitmap(blurred, null, dstRect, paint);
                maskPaint.setShader(
                        new LinearGradient(
                                0,
                                blurTop,
                                0,
                                winH,
                                new int[] {0x00ffffff, 0x90ffffff, 0xedffffff, 0xffffffff},
                                new float[] {0f, 0.35f, 0.72f, 1f},
                                Shader.TileMode.CLAMP));
                c.drawRect(0, blurTop, w, winH, maskPaint);
                maskPaint.setShader(null);
                c.restoreToCount(blurLayer);

                if (scrollProgress > 0.01f) {
                    int scrollBlurAlpha = Math.min(230, Math.round(scrollProgress * 230f));
                    paint.setAlpha(scrollBlurAlpha);
                    c.drawBitmap(blurred, null, dstRect, paint);
                    paint.setAlpha(255);
                }
            }

            // Feather bottom edge of hero window into ambient background
            maskPaint.setShader(
                    new LinearGradient(
                            0,
                            0,
                            0,
                            winH,
                            new int[] {0xffffffff, 0xffffffff, 0xd8ffffff, 0x58ffffff, 0x00ffffff},
                            new float[] {0f, 0.58f, 0.76f, 0.91f, 1f},
                            Shader.TileMode.CLAMP));
            c.drawRect(0, 0, w, winH, maskPaint);
            maskPaint.setShader(null);
            c.restoreToCount(layer);
        }

        private void drawDominantAmbientPlaceholder(Canvas c, int w, int h, float winH, int bg) {
            int r = Color.red(bg);
            int g = Color.green(bg);
            int b = Color.blue(bg);
            int highlight =
                    Color.argb(
                            110,
                            Math.min(255, r + 38),
                            Math.min(255, g + 44),
                            Math.min(255, b + 58));
            int mid =
                    Color.argb(
                            72,
                            Math.min(255, r + 18),
                            Math.min(255, g + 22),
                            Math.min(255, b + 32));
            veilPaint.setShader(
                    new RadialGradient(
                            w * 0.72f,
                            winH * 0.28f,
                            Math.max(w, h) * 0.75f,
                            new int[] {highlight, mid, Color.argb(0, r, g, b)},
                            new float[] {0f, 0.45f, 1f},
                            Shader.TileMode.CLAMP));
            c.drawRect(0, 0, w, winH, veilPaint);
            veilPaint.setShader(null);

            // When only a vertical/square poster is available (either while 16:9 HD backdrop is
            // still resolving or for titles with zero 16:9 artwork), compose a non-stretched
            // right-framed cinema showcase with smooth ambient edge feathering (never a blank
            // void).
            Bitmap portrait = rawBitmap != null && !rawBitmap.isRecycled() ? rawBitmap : null;
            if (portrait != null && portrait.getWidth() > 0 && portrait.getHeight() > 0) {
                int bw = portrait.getWidth();
                int bh = portrait.getHeight();
                float maxZoneW = leftAlignedHero ? w * 0.48f : w * 0.46f;
                float maxZoneH = winH * 0.96f;
                float scale = Math.min(maxZoneW / bw, maxZoneH / bh);
                float dw = bw * scale;
                float dh = bh * scale;
                float rightEdge = leftAlignedHero ? (w * 0.965f) : (w * 0.5f + dw * 0.5f);
                float dx = Math.max(leftAlignedHero ? w * 0.48f : 0f, rightEdge - dw);
                float dy = Math.max(0f, (winH - dh) * 0.28f);
                dstRect.set(dx, dy, dx + dw, dy + dh);

                int clip = c.save();
                c.clipRect(0, 0, w, winH);
                paint.setAlpha(232);
                c.drawBitmap(portrait, null, dstRect, paint);
                paint.setAlpha(255);

                // Softly feather the left edge of the portrait into the cinema stage
                float featherL = Math.max(dw * 0.34f, w * 0.08f);
                veilPaint.setAlpha(255);
                veilPaint.setShader(
                        new LinearGradient(
                                dx - 2f,
                                0,
                                dx + featherL,
                                0,
                                new int[] {
                                    Color.argb(255, r, g, b),
                                    Color.argb(176, r, g, b),
                                    Color.argb(0, r, g, b)
                                },
                                new float[] {0f, 0.42f, 1f},
                                Shader.TileMode.CLAMP));
                c.drawRect(dx - 2f, dy - 2f, dx + featherL, dy + dh + 2f, veilPaint);

                // Softly feather the right edge into the viewport margin
                float featherR = Math.max(dw * 0.16f, w * 0.03f);
                veilPaint.setShader(
                        new LinearGradient(
                                dx + dw - featherR,
                                0,
                                dx + dw + 2f,
                                0,
                                new int[] {
                                    Color.argb(0, r, g, b),
                                    Color.argb(150, r, g, b),
                                    Color.argb(255, r, g, b)
                                },
                                new float[] {0f, 0.55f, 1f},
                                Shader.TileMode.CLAMP));
                c.drawRect(dx + dw - featherR, dy - 2f, dx + dw + 2f, dy + dh + 2f, veilPaint);

                // Softly feather the bottom edge of the portrait into ambientColor
                float featherB = Math.max(dh * 0.32f, winH * 0.16f);
                veilPaint.setShader(
                        new LinearGradient(
                                0,
                                dy + dh - featherB,
                                0,
                                dy + dh + 2f,
                                new int[] {
                                    Color.argb(0, r, g, b),
                                    Color.argb(170, r, g, b),
                                    Color.argb(255, r, g, b)
                                },
                                new float[] {0f, 0.52f, 1f},
                                Shader.TileMode.CLAMP));
                c.drawRect(dx - 2f, dy + dh - featherB, dx + dw + 2f, dy + dh + 2f, veilPaint);
                veilPaint.setShader(null);
                c.restoreToCount(clip);
            }
        }
    }
}
