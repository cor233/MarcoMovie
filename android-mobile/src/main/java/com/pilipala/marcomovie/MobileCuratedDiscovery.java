package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Random;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;
import okhttp3.Call;
import okhttp3.ConnectionPool;
import okhttp3.Dispatcher;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Zero-config curated discovery &amp; global trending billboard catalog service for Android Mobile.
 *
 * <p>Architectural boundary:
 *
 * <ul>
 *   <li>Supplies ONLY public metadata charts from stable Douban &amp; Bilibili trending endpoints
 *       across <b>电影 / 电视剧 / 动漫 / 综艺</b> unrestricted by country or region — requires ZERO
 *       TMDB or IMDb API keys.
 *   <li>Drives BOTH the top Immersive Hero billboard (decoupled from the active CMS source's
 *       default listing) and all dynamic below-hero curated topic sections so recommendations
 *       automatically stay fresh with recent trending releases.
 *   <li>NEVER ships or plays built-in stream URLs. Tapping any curated item opens {@link
 *       MobileDetailScreen} with {@link #curatedSiteSentinel()}, which searches ONLY the user's own
 *       added subscription sources to resolve playable lines &amp; episodes.
 * </ul>
 */
final class MobileCuratedDiscovery {
    static final String SENTINEL_SITE_KEY = "__curated_discovery__";
    static final String ID_CN_HOT = "cn_hot";
    static final String ID_WEEKLY_TRENDING = "weekly_trending";
    static final String ID_CN_VARIETY = "cn_variety";
    static final String ID_DOUBAN_TOP = "douban_top";
    static final String ID_ROTTEN_TOMATOES = "rotten_tomatoes";
    static final String ID_DISNEY = "disney";
    static final String ID_MARVEL = "marvel";
    static final String ID_DC = "dc";
    static final String ID_HOT_ANIME = "hot_anime";

    static final String CAT_MOVIE = "电影";
    static final String CAT_DRAMA = "电视剧";
    static final String CAT_ANIME = "动漫";
    static final String CAT_VARIETY = "综艺";

    private static final int SRC_DOUBAN = 0;
    private static final int SRC_BILIBILI_PGC = 1;

    private static final long CACHE_TTL_MS = 2L * 60L * 60L * 1000L;
    private static final String DISK_CACHE_V2 = "curated_discovery_v2.json";
    private static final String DISK_CACHE_V1 = "curated_discovery_v1.json";
    private static final String MOBILE_UA =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"
                    + " (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
    private static final String DESKTOP_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko)"
                    + " Chrome/126.0.0.0 Safari/537.36";

    private static final Pattern TAG_NOISE =
            Pattern.compile(
                    "(?i)[\\(\\[（【].*?(?:4k|hdr|臻彩|杜比|蓝光|国语|粤语|中字|未删减|完整版|高清|hd|1080p|2160p|抢先|tc|ts).*?[\\)\\]）】]");
    private static final Pattern PUNCT_NOISE = Pattern.compile("[\\s:：·\\-—_,.，。!！?？《》「」]+");
    private static final Pattern MOTION_COMIC = Pattern.compile("(?:动态漫|动态漫画|有声漫|解说|沙雕动画)");

    static final class Endpoint {
        final String url;
        final String referer;
        final int sourceType;
        final String categoryTag;

        Endpoint(String url, String referer, int sourceType, String categoryTag) {
            this.url = url;
            this.referer = referer;
            this.sourceType = sourceType;
            this.categoryTag = categoryTag;
        }
    }

    static final class ModuleSpec {
        final String id;
        final String title;
        final String subtitle;
        final String badgeText;
        final int iconId;
        final int accentColor;
        final String liveUrl;
        final String referer;
        final String defaultCategory;
        final List<Endpoint> endpoints;
        final List<Cms.Video> seedItems;

        ModuleSpec(
                String id,
                String title,
                String subtitle,
                String badgeText,
                int iconId,
                int accentColor,
                String defaultCategory,
                List<Endpoint> endpoints,
                List<Cms.Video> seedItems) {
            this.id = id;
            this.title = title;
            this.subtitle = subtitle;
            this.badgeText = badgeText;
            this.iconId = iconId;
            this.accentColor = accentColor;
            this.defaultCategory = defaultCategory == null ? "" : defaultCategory;
            this.endpoints =
                    endpoints == null
                            ? Collections.<Endpoint>emptyList()
                            : Collections.unmodifiableList(endpoints);
            this.liveUrl = this.endpoints.isEmpty() ? "" : this.endpoints.get(0).url;
            this.referer =
                    this.endpoints.isEmpty()
                            ? "https://m.douban.com/"
                            : this.endpoints.get(0).referer;
            this.seedItems = Collections.unmodifiableList(seedItems);
        }
    }

    private static final class CacheEntry {
        final long fetchedAtMs;
        final List<Cms.Video> items;

        CacheEntry(long fetchedAtMs, List<Cms.Video> items) {
            this.fetchedAtMs = fetchedAtMs;
            this.items = items;
        }
    }

    private static final Map<String, CacheEntry> CACHE = new ConcurrentHashMap<>();
    private static final Map<String, String> BACKDROP_BY_ID = new ConcurrentHashMap<>();
    private static final Map<String, String> GENRE_BY_ID = new ConcurrentHashMap<>();
    private static final Map<String, String> CATEGORY_BY_ID = new ConcurrentHashMap<>();
    private static final Object DISK_LOCK = new Object();
    private static final String SESSION_DOUBAN_BID = generateDoubanBid();
    private static final String SESSION_BILI_COOKIE = generateBiliSessionCookie();
    private static volatile boolean diskHydrated = false;
    private static volatile OkHttpClient sharedHttpClient;

    private static final ExecutorService COORDINATOR_POOL =
            newDaemonPool(2, "mobile-curated-coord");
    private static final ExecutorService FETCH_POOL = newDaemonPool(10, "mobile-curated-fetch");

    /** 8 canonical curated discovery modules preserved for Home &amp; parity invariants. */
    static final List<ModuleSpec> MODULES = buildModules();

    /** Dedicated global recent Anime module (Douban tv_animation + Bilibili PGC rank). */
    static final ModuleSpec ANIME_SPEC = buildAnimeModule();

    /** All live modules fetched, cached, and persisted together (8 canonical + Anime). */
    static final List<ModuleSpec> ALL_MODULES = buildAllModules();

    private MobileCuratedDiscovery() {}

    private static ExecutorService newDaemonPool(int threads, final String name) {
        ThreadPoolExecutor pool =
                new ThreadPoolExecutor(
                        threads,
                        threads,
                        25L,
                        TimeUnit.SECONDS,
                        new LinkedBlockingQueue<Runnable>(),
                        r -> {
                            Thread t = new Thread(r, name);
                            t.setDaemon(true);
                            return t;
                        });
        pool.allowCoreThreadTimeOut(true);
        return pool;
    }

    private static OkHttpClient httpClient() {
        OkHttpClient existing = sharedHttpClient;
        if (existing != null) return existing;
        synchronized (MobileCuratedDiscovery.class) {
            if (sharedHttpClient != null) return sharedHttpClient;
            ThreadPoolExecutor exec =
                    new ThreadPoolExecutor(
                            6,
                            20,
                            45L,
                            TimeUnit.SECONDS,
                            new LinkedBlockingQueue<Runnable>(),
                            r -> {
                                Thread t = new Thread(r, "mobile-curated-http");
                                t.setDaemon(true);
                                return t;
                            });
            exec.allowCoreThreadTimeOut(true);
            Dispatcher dispatcher = new Dispatcher(exec);
            dispatcher.setMaxRequests(32);
            dispatcher.setMaxRequestsPerHost(8);
            sharedHttpClient =
                    new OkHttpClient.Builder()
                            .connectionPool(new ConnectionPool(16, 5, TimeUnit.MINUTES))
                            .dispatcher(dispatcher)
                            .connectTimeout(3000, TimeUnit.MILLISECONDS)
                            .readTimeout(4000, TimeUnit.MILLISECONDS)
                            .callTimeout(5500, TimeUnit.MILLISECONDS)
                            .followRedirects(true)
                            .followSslRedirects(true)
                            .retryOnConnectionFailure(true)
                            .build();
            return sharedHttpClient;
        }
    }

    private static String generateDoubanBid() {
        final String chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
        Random rnd = new Random();
        StringBuilder sb = new StringBuilder(11);
        for (int i = 0; i < 11; i++) {
            sb.append(chars.charAt(rnd.nextInt(chars.length())));
        }
        return sb.toString();
    }

    private static String generateBiliSessionCookie() {
        String uuid = UUID.randomUUID().toString().toUpperCase(Locale.ROOT);
        int tail = 10000 + new Random().nextInt(90000);
        long bNut = System.currentTimeMillis() / 1000L;
        return "buvid3=" + uuid + tail + "infoc; b_nut=" + bNut;
    }

    private static List<ModuleSpec> buildAllModules() {
        List<ModuleSpec> all = new ArrayList<>(MODULES.size() + 1);
        all.addAll(MODULES);
        all.add(ANIME_SPEC);
        return Collections.unmodifiableList(all);
    }

    /**
     * Hydrates cached curated module posters &amp; items from disk once on cold start so frame 1
     * displays last session's posters immediately before background refresh completes.
     */
    static void hydrateFromDiskIfNeeded(MainActivity a) {
        if (diskHydrated || a == null || a.privateMode) return;
        diskHydrated = true;
        synchronized (DISK_LOCK) {
            try {
                File f = new File(a.getCacheDir(), DISK_CACHE_V2);
                if (!f.isFile() || f.length() <= 2) {
                    f = new File(a.getCacheDir(), DISK_CACHE_V1);
                }
                if (!f.isFile() || f.length() <= 2 || f.length() > 1536 * 1024) return;
                if (System.currentTimeMillis() - f.lastModified() > 7L * 24 * 3600 * 1000L) return;
                String raw;
                try (FileInputStream in = new FileInputStream(f)) {
                    raw = Cms.read(in, 1536 * 1024);
                }
                JSONObject root = new JSONObject(raw);
                JSONObject mods = root.optJSONObject("modules");
                if (mods == null) return;
                for (ModuleSpec spec : ALL_MODULES) {
                    if (CACHE.containsKey(spec.id)) continue;
                    JSONArray arr = mods.optJSONArray(spec.id);
                    if (arr == null || arr.length() == 0) continue;
                    List<Cms.Video> items = new ArrayList<>();
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject vj = arr.optJSONObject(i);
                        if (vj == null) continue;
                        Cms.Video v = new Cms.Video();
                        v.id = vj.optString("id", "");
                        v.title = vj.optString("title", "");
                        v.poster = normalizePosterUrl(vj.optString("poster", ""));
                        v.remarks = vj.optString("remarks", "");
                        v.year = vj.optString("year", "");
                        v.area = vj.optString("area", "");
                        v.genre = vj.optString("genre", "");
                        v.description = vj.optString("description", "");
                        String cat = vj.optString("category", spec.defaultCategory);
                        String bd = normalizePosterUrl(vj.optString("backdrop", ""));
                        if (!v.id.isEmpty() && !bd.isEmpty()) BACKDROP_BY_ID.put(v.id, bd);
                        if (!v.id.isEmpty() && !v.genre.isEmpty()) GENRE_BY_ID.put(v.id, v.genre);
                        if (!v.id.isEmpty() && cat != null && !cat.isEmpty()) {
                            CATEGORY_BY_ID.put(v.id, cat);
                        }
                        if (!v.id.isEmpty() && !v.title.isEmpty()) items.add(v);
                    }
                    if (!items.isEmpty()) {
                        // Mark fetchedAtMs = 0 so fetchAllAsync silently refreshes in background.
                        CACHE.put(spec.id, new CacheEntry(0L, items));
                    }
                }
            } catch (Throwable ignored) {
            }
        }
    }

    private static void saveToDisk(MainActivity a) {
        if (a == null || a.privateMode || CACHE.isEmpty()) return;
        synchronized (DISK_LOCK) {
            try {
                JSONObject root = new JSONObject();
                root.put("savedAt", System.currentTimeMillis());
                JSONObject mods = new JSONObject();
                for (ModuleSpec spec : ALL_MODULES) {
                    CacheEntry entry = CACHE.get(spec.id);
                    if (entry == null || entry.items == null || entry.items.isEmpty()) continue;
                    JSONArray arr = new JSONArray();
                    int limit = Math.min(24, entry.items.size());
                    for (int i = 0; i < limit; i++) {
                        Cms.Video v = entry.items.get(i);
                        if (v == null) continue;
                        JSONObject vj = new JSONObject();
                        vj.put("id", v.id == null ? "" : v.id);
                        vj.put("title", v.title == null ? "" : v.title);
                        vj.put("poster", v.poster == null ? "" : v.poster);
                        vj.put("remarks", v.remarks == null ? "" : v.remarks);
                        vj.put("year", v.year == null ? "" : v.year);
                        vj.put("area", v.area == null ? "" : v.area);
                        vj.put("genre", v.genre == null ? "" : v.genre);
                        vj.put("description", v.description == null ? "" : v.description);
                        String cat = v.id != null ? CATEGORY_BY_ID.get(v.id) : null;
                        if (cat != null && !cat.isEmpty()) vj.put("category", cat);
                        String bd = v.id != null ? BACKDROP_BY_ID.get(v.id) : null;
                        if (bd != null && !bd.isEmpty()) vj.put("backdrop", bd);
                        arr.put(vj);
                    }
                    mods.put(spec.id, arr);
                }
                root.put("modules", mods);
                File target = new File(a.getCacheDir(), DISK_CACHE_V2);
                File tmp = new File(a.getCacheDir(), DISK_CACHE_V2 + ".tmp");
                try (FileOutputStream out = new FileOutputStream(tmp)) {
                    out.write(root.toString().getBytes(StandardCharsets.UTF_8));
                    out.flush();
                }
                if (target.exists()) target.delete();
                if (!tmp.renameTo(target)) {
                    tmp.delete();
                }
            } catch (Throwable ignored) {
            }
        }
    }

    static Cms.Site curatedSiteSentinel() {
        Cms.Site s = new Cms.Site();
        s.key = SENTINEL_SITE_KEY;
        s.name = "近期热榜";
        s.type = 1;
        s.api = "";
        s.searchable = false;
        return s;
    }

    static boolean isCuratedSite(Cms.Site site) {
        return site != null && SENTINEL_SITE_KEY.equals(site.key);
    }

    static ModuleSpec moduleById(String id) {
        if (id != null) {
            for (ModuleSpec spec : ALL_MODULES) {
                if (id.equals(spec.id)) return spec;
            }
        }
        return MODULES.get(0);
    }

    static String backdropFor(Cms.Video video) {
        if (video == null) return "";
        String hit = video.id != null ? BACKDROP_BY_ID.get(video.id) : null;
        if (hit != null && !hit.isEmpty()) return hit;
        return video.poster == null ? "" : video.poster;
    }

    static String genreFor(Cms.Video video) {
        if (video == null || video.id == null) return "";
        String g = GENRE_BY_ID.get(video.id);
        if (g != null && !g.isEmpty()) return g;
        return video.genre == null ? "" : video.genre;
    }

    static String categoryLabelFor(Cms.Video video) {
        if (video == null) return CAT_MOVIE;
        if (video.id != null) {
            String mapped = CATEGORY_BY_ID.get(video.id);
            if (mapped != null && !mapped.isEmpty()) return mapped;
            String lid = video.id.toLowerCase(Locale.ROOT);
            if (lid.contains("hot_anime") || lid.contains(":an:") || lid.contains("bili")) {
                return CAT_ANIME;
            }
            if (lid.contains("variety") || lid.contains(":vr:")) {
                return CAT_VARIETY;
            }
            if (lid.contains("cn_hot") || lid.contains(":cn:")) {
                return CAT_DRAMA;
            }
            if (lid.contains("weekly_trending") || lid.contains(":tr:")) {
                return CAT_MOVIE;
            }
        }
        String g = genreFor(video);
        if (g.contains("动画") || g.contains("动漫") || g.contains("番剧")) return CAT_ANIME;
        if (g.contains("真人秀") || g.contains("脱口秀") || g.contains("综艺")) return CAT_VARIETY;
        return CAT_MOVIE;
    }

    /**
     * Platform-chart eyebrow badge for Mobile top Immersive Hero cards (e.g. {@code 豆瓣近期热榜 ·
     * 电影}, {@code 豆瓣近期热榜 · 电视剧}, {@code B站近期热榜 · 动漫}, {@code 豆瓣近期热榜 · 综艺}).
     */
    static String heroEyebrowFor(Cms.Video video) {
        String cat = categoryLabelFor(video);
        if (video != null && video.id != null && video.id.contains("bili")) {
            return "B站近期热榜 · " + cat;
        }
        if (CAT_ANIME.equals(cat)) {
            return "豆瓣/B站近期热榜 · 动漫";
        }
        return "豆瓣近期热榜 · " + cat;
    }

    static void clearCache() {
        CACHE.clear();
        BACKDROP_BY_ID.clear();
        GENRE_BY_ID.clear();
        CATEGORY_BY_ID.clear();
        diskHydrated = false;
    }

    static List<Cms.Video> peekModule(ModuleSpec spec) {
        if (spec == null) return Collections.emptyList();
        CacheEntry hit = CACHE.get(spec.id);
        if (hit != null && !hit.items.isEmpty()) return hit.items;
        return spec.seedItems;
    }

    static List<Cms.Video> peekById(String id) {
        return peekModule(moduleById(id));
    }

    static boolean hasLivePostersForHero() {
        String[] heroIds = {ID_WEEKLY_TRENDING, ID_CN_HOT, ID_HOT_ANIME, ID_CN_VARIETY};
        for (String id : heroIds) {
            List<Cms.Video> list = peekById(id);
            for (Cms.Video v : list) {
                if (v != null && v.poster != null && !v.poster.trim().isEmpty()) {
                    return true;
                }
            }
        }
        return false;
    }

    /**
     * Builds the top Immersive Hero billboard list across ALL 4 global categories (电影 / 电视剧 /
     * 动漫 / 综艺), unrestricted by country or region, strictly independent of the user's active CMS
     * source listing.
     */
    static List<Cms.Video> buildMultiCategoryHeroItems() {
        return buildMultiCategoryHeroItems(
                peekById(ID_WEEKLY_TRENDING),
                peekById(ID_CN_HOT),
                peekById(ID_HOT_ANIME),
                peekById(ID_CN_VARIETY),
                8);
    }

    static List<Cms.Video> buildMultiCategoryHeroItems(
            List<Cms.Video> movies,
            List<Cms.Video> dramas,
            List<Cms.Video> anime,
            List<Cms.Video> variety,
            int maxItems) {
        int cap = Math.max(4, Math.min(12, maxItems));
        List<List<Cms.Video>> pools = new ArrayList<>(4);
        pools.add(movies == null ? Collections.<Cms.Video>emptyList() : movies);
        pools.add(dramas == null ? Collections.<Cms.Video>emptyList() : dramas);
        pools.add(anime == null ? Collections.<Cms.Video>emptyList() : anime);
        pools.add(variety == null ? Collections.<Cms.Video>emptyList() : variety);

        // Pass 1: Prefer items with live HD posters, round-robin across all 4 categories
        List<Cms.Video> out = new ArrayList<>(cap);
        Set<String> seen = new LinkedHashSet<>();
        int maxPoolLen = 0;
        for (List<Cms.Video> p : pools) {
            if (p.size() > maxPoolLen) maxPoolLen = p.size();
        }
        for (int round = 0; round < maxPoolLen && out.size() < cap; round++) {
            for (List<Cms.Video> p : pools) {
                if (out.size() >= cap) break;
                if (round >= p.size()) continue;
                Cms.Video v = p.get(round);
                if (v == null || v.title == null || v.title.trim().isEmpty()) continue;
                if (v.poster == null || v.poster.trim().isEmpty()) continue;
                String key = normalizeMatchKey(v.title);
                if (!key.isEmpty() && seen.add(key)) {
                    out.add(v);
                }
            }
        }
        // Pass 2: Offline cold-start seed fallback (still balanced across all 4 categories)
        if (out.isEmpty()) {
            for (int round = 0; round < maxPoolLen && out.size() < cap; round++) {
                for (List<Cms.Video> p : pools) {
                    if (out.size() >= cap) break;
                    if (round >= p.size()) continue;
                    Cms.Video v = p.get(round);
                    if (v == null || v.title == null || v.title.trim().isEmpty()) continue;
                    String key = normalizeMatchKey(v.title);
                    if (!key.isEmpty() && seen.add(key)) {
                        out.add(v);
                    }
                }
            }
        }
        return out;
    }

    /**
     * Builds a dynamic multi-category trending mix for the widescreen spotlight shelf so below-hero
     * recommendations rotate automatically across recent trending movies, dramas, anime &amp;
     * variety.
     */
    static List<Cms.Video> buildDynamicSpotlightItems() {
        return interleaveVideoLists(
                Arrays.asList(
                        peekById(ID_WEEKLY_TRENDING),
                        peekById(ID_CN_HOT),
                        peekById(ID_HOT_ANIME),
                        peekById(ID_CN_VARIETY)),
                16);
    }

    /**
     * Builds a dynamic ranked stream combining recent global dramas and movies for the ranked
     * portrait shelf.
     */
    static List<Cms.Video> buildDynamicRankedItems() {
        return interleaveVideoLists(
                Arrays.asList(
                        peekById(ID_CN_HOT), peekById(ID_WEEKLY_TRENDING), peekById(ID_HOT_ANIME)),
                16);
    }

    static List<Cms.Video> interleaveVideoLists(List<List<Cms.Video>> lists, int maxItems) {
        if (lists == null || lists.isEmpty() || maxItems <= 0) return Collections.emptyList();
        List<Cms.Video> out = new ArrayList<>(Math.min(24, maxItems));
        Set<String> seen = new LinkedHashSet<>();
        int maxLen = 0;
        for (List<Cms.Video> l : lists) {
            if (l != null && l.size() > maxLen) maxLen = l.size();
        }
        for (int i = 0; i < maxLen && out.size() < maxItems; i++) {
            for (List<Cms.Video> l : lists) {
                if (out.size() >= maxItems) break;
                if (l == null || i >= l.size()) continue;
                Cms.Video v = l.get(i);
                if (v == null || v.title == null || v.title.trim().isEmpty()) continue;
                String key = normalizeMatchKey(v.title);
                if (!key.isEmpty() && seen.add(key)) {
                    out.add(v);
                }
            }
        }
        return out;
    }

    private static String fetchTextPooled(Endpoint ep) {
        if (ep == null || ep.url == null || ep.url.isEmpty()) return null;
        if (Thread.currentThread().isInterrupted()) return null;
        Call call = null;
        try {
            Request.Builder rb =
                    new Request.Builder()
                            .url(ep.url)
                            .header("Accept", "application/json, text/plain, */*")
                            .header("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8");
            if (ep.referer != null && !ep.referer.isEmpty()) {
                rb.header("Referer", ep.referer);
            }
            if (ep.sourceType == SRC_BILIBILI_PGC || ep.url.contains("bilibili.com")) {
                rb.header("User-Agent", DESKTOP_UA);
                rb.header("Cookie", SESSION_BILI_COOKIE);
            } else {
                rb.header("User-Agent", MOBILE_UA);
                if (ep.url.contains("douban.com")) {
                    rb.header("Cookie", "bid=" + SESSION_DOUBAN_BID);
                }
            }
            call = httpClient().newCall(rb.build());
            try (Response resp = call.execute()) {
                if (!resp.isSuccessful()) return null;
                ResponseBody body = resp.body();
                if (body == null) return null;
                try (InputStream in = body.byteStream();
                        ByteArrayOutputStream out = new ByteArrayOutputStream(16384)) {
                    byte[] buf = new byte[8192];
                    int n;
                    int total = 0;
                    while ((n = in.read(buf)) != -1) {
                        if (Thread.currentThread().isInterrupted()) return null;
                        total += n;
                        if (total > 2 * 1024 * 1024) break;
                        out.write(buf, 0, n);
                    }
                    return new String(out.toByteArray(), StandardCharsets.UTF_8);
                }
            }
        } catch (Throwable ignored) {
            if (call != null) {
                try {
                    call.cancel();
                } catch (Throwable ignored2) {
                }
            }
            return null;
        }
    }

    static List<Cms.Video> fetchModuleSync(ModuleSpec spec, boolean forceRefresh) {
        if (spec == null) return Collections.emptyList();
        CacheEntry hit = CACHE.get(spec.id);
        if (!forceRefresh
                && hit != null
                && !hit.items.isEmpty()
                && (System.currentTimeMillis() - hit.fetchedAtMs) < CACHE_TTL_MS) {
            return hit.items;
        }
        if (spec.endpoints.isEmpty()) {
            return spec.seedItems;
        }
        List<Future<List<Cms.Video>>> futs = new ArrayList<>(spec.endpoints.size());
        for (final Endpoint ep : spec.endpoints) {
            futs.add(
                    FETCH_POOL.submit(
                            () -> {
                                String body = fetchTextPooled(ep);
                                if (body == null || body.isEmpty()) {
                                    return Collections.<Cms.Video>emptyList();
                                }
                                List<Cms.Video> parsed =
                                        ep.sourceType == SRC_BILIBILI_PGC
                                                ? parseBilibiliPgcRankJson(body, spec.id)
                                                : parseDoubanDiscoveryJson(body, spec.id);
                                if (!parsed.isEmpty()
                                        && ep.categoryTag != null
                                        && !ep.categoryTag.isEmpty()) {
                                    for (Cms.Video v : parsed) {
                                        if (v != null && v.id != null && !v.id.isEmpty()) {
                                            CATEGORY_BY_ID.put(v.id, ep.categoryTag);
                                        }
                                    }
                                }
                                return parsed;
                            }));
        }
        List<List<Cms.Video>> batches = new ArrayList<>(futs.size());
        long deadlineNs = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(5200L);
        for (Future<List<Cms.Video>> f : futs) {
            try {
                long remNs = Math.max(80_000_000L, deadlineNs - System.nanoTime());
                List<Cms.Video> batch = f.get(remNs, TimeUnit.NANOSECONDS);
                if (batch != null && !batch.isEmpty()) {
                    batches.add(batch);
                }
            } catch (Throwable ignored) {
                f.cancel(true);
            }
        }
        List<Cms.Video> merged = interleaveVideoLists(batches, 20);
        if (!merged.isEmpty()) {
            CACHE.put(spec.id, new CacheEntry(System.currentTimeMillis(), merged));
            return merged;
        }
        return hit != null && !hit.items.isEmpty() ? hit.items : spec.seedItems;
    }

    /**
     * Fetches all global trending &amp; curated topic modules on dedicated daemon pools (never
     * cancelled by unrelated tab/source switches) and notifies UI cleanly as fresh charts arrive.
     */
    static void fetchAllAsync(
            final MainActivity a, final int ticket, final Runnable onModuleUpdated) {
        if (a == null) return;
        COORDINATOR_POOL.execute(
                () -> {
                    if (a.isFinishing() || ticket != a.generation) return;
                    // Fetch the 4 Hero-driving category modules first in parallel so Hero updates
                    // fastest!
                    final List<ModuleSpec> priorityHero =
                            Arrays.asList(
                                    moduleById(ID_WEEKLY_TRENDING),
                                    moduleById(ID_CN_HOT),
                                    ANIME_SPEC,
                                    moduleById(ID_CN_VARIETY));
                    final List<ModuleSpec> secondaryTopics = new ArrayList<>();
                    for (ModuleSpec spec : ALL_MODULES) {
                        if (!priorityHero.contains(spec)) {
                            secondaryTopics.add(spec);
                        }
                    }
                    runModuleBatch(a, ticket, priorityHero, onModuleUpdated);
                    if (a.isFinishing() || ticket != a.generation) return;
                    runModuleBatch(a, ticket, secondaryTopics, onModuleUpdated);
                });
    }

    private static void runModuleBatch(
            final MainActivity a,
            final int ticket,
            List<ModuleSpec> specs,
            final Runnable onModuleUpdated) {
        List<Future<?>> futs = new ArrayList<>(specs.size());
        for (final ModuleSpec spec : specs) {
            futs.add(
                    FETCH_POOL.submit(
                            () -> {
                                if (a.isFinishing() || ticket != a.generation) return;
                                CacheEntry before = CACHE.get(spec.id);
                                long beforeTs = before == null ? -1L : before.fetchedAtMs;
                                List<Cms.Video> items = fetchModuleSync(spec, false);
                                CacheEntry after = CACHE.get(spec.id);
                                boolean refreshed =
                                        after != null
                                                && after.fetchedAtMs > 0L
                                                && after.fetchedAtMs != beforeTs;
                                if (refreshed && items != null && !items.isEmpty()) {
                                    saveToDisk(a);
                                    a.ui.post(
                                            () -> {
                                                if (!a.isFinishing()
                                                        && ticket == a.generation
                                                        && onModuleUpdated != null) {
                                                    onModuleUpdated.run();
                                                }
                                            });
                                }
                            }));
        }
        for (Future<?> f : futs) {
            try {
                f.get(6000L, TimeUnit.MILLISECONDS);
            } catch (Throwable ignored) {
                f.cancel(true);
            }
        }
    }

    static String normalizePosterUrl(String raw) {
        if (raw == null || raw.trim().isEmpty()) return "";
        String url = raw.trim();
        if (url.startsWith("//")) url = "https:" + url;
        else if (url.startsWith("http://")) url = "https://" + url.substring(7);
        if (url.contains("img9.doubanio.com")) {
            url = url.replace("img9.doubanio.com", "img3.doubanio.com");
        }
        if (url.contains("/s_ratio_poster/")) {
            url = url.replace("/s_ratio_poster/", "/m_ratio_poster/");
        }
        return url;
    }

    /**
     * Pure-JVM parser for Douban Rexxar {@code subject_collection_items} and {@code
     * new_search_subjects} JSON payloads into {@link Cms.Video} metadata items.
     */
    static List<Cms.Video> parseDoubanDiscoveryJson(String jsonText, String moduleId) {
        if (jsonText == null || jsonText.trim().isEmpty()) return Collections.emptyList();
        try {
            JSONObject root = new JSONObject(jsonText);
            JSONArray rawList = root.optJSONArray("subject_collection_items");
            if (rawList == null) rawList = root.optJSONArray("data");
            if (rawList == null || rawList.length() == 0) return Collections.emptyList();

            List<Cms.Video> out = new ArrayList<>();
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < rawList.length(); i++) {
                JSONObject raw = rawList.optJSONObject(i);
                if (raw == null) continue;
                String title = raw.optString("title", "").trim();
                if (title.isEmpty() || !seen.add(title)) continue;

                String id = raw.optString("id", "").trim();
                String poster = "";
                JSONObject pic = raw.optJSONObject("pic");
                if (pic != null) {
                    poster = pic.optString("large", "").trim();
                    if (poster.isEmpty()) poster = pic.optString("normal", "").trim();
                }
                if (poster.isEmpty()) {
                    JSONObject coverObj = raw.optJSONObject("cover");
                    if (coverObj != null) {
                        poster = coverObj.optString("url", "").trim();
                    } else {
                        poster = raw.optString("cover", "").trim();
                    }
                }
                poster = normalizePosterUrl(poster);

                String backdrop = "";
                JSONArray photos = raw.optJSONArray("photos");
                if (photos != null) {
                    for (int pi = 0; pi < photos.length(); pi++) {
                        Object entry = photos.opt(pi);
                        String u = "";
                        if (entry instanceof String) {
                            u = ((String) entry).trim();
                        } else if (entry instanceof JSONObject) {
                            u = ((JSONObject) entry).optString("url", "").trim();
                        }
                        if (!u.isEmpty()) {
                            backdrop = normalizePosterUrl(u);
                            break;
                        }
                    }
                }

                double score = 0.0;
                JSONObject rating = raw.optJSONObject("rating");
                if (rating != null) {
                    double v = rating.optDouble("value", 0.0);
                    if (!Double.isNaN(v) && v > 0.0) score = v;
                } else {
                    String rateStr = raw.optString("rate", "").trim();
                    if (!rateStr.isEmpty()) {
                        try {
                            double v = Double.parseDouble(rateStr);
                            if (v > 0.0) score = v;
                        } catch (NumberFormatException ignored) {
                        }
                    }
                }

                String year = raw.optString("year", "").trim();
                String cardSub = raw.optString("card_subtitle", "").trim();
                String parsedArea = "";
                String parsedGenre = "";
                if (!cardSub.isEmpty()) {
                    String[] parts = cardSub.split("/");
                    List<String> cleanParts = new ArrayList<>();
                    for (String p : parts) {
                        String t = p.trim();
                        if (!t.isEmpty()) cleanParts.add(t);
                    }
                    if (year.isEmpty()
                            && !cleanParts.isEmpty()
                            && cleanParts.get(0).matches("^(19|20)\\d{2}$")) {
                        year = cleanParts.get(0);
                    }
                    if (cleanParts.size() >= 2) parsedArea = cleanParts.get(1);
                    if (cleanParts.size() >= 3) {
                        String[] gTokens = cleanParts.get(2).split("\\s+");
                        StringBuilder gb = new StringBuilder();
                        int gCount = 0;
                        for (String gt : gTokens) {
                            if (gt.isEmpty()) continue;
                            if (gCount > 0) gb.append(" / ");
                            gb.append(gt);
                            gCount++;
                            if (gCount >= 2) break;
                        }
                        parsedGenre = gb.toString();
                    }
                }

                StringBuilder actorSb = new StringBuilder();
                JSONArray actorsRaw = raw.optJSONArray("actors");
                if (actorsRaw == null) actorsRaw = raw.optJSONArray("casts");
                if (actorsRaw != null) {
                    for (int ai = 0; ai < actorsRaw.length() && ai < 5; ai++) {
                        String act = actorsRaw.optString(ai, "").trim();
                        if (act.isEmpty()) continue;
                        if (actorSb.length() > 0) actorSb.append(", ");
                        actorSb.append(act);
                    }
                }

                String remarks;
                if (score > 0.0) {
                    remarks = String.format(Locale.US, "豆瓣 %.1f", score);
                } else if (!parsedGenre.isEmpty()) {
                    remarks = parsedGenre;
                } else {
                    remarks = year;
                }

                String videoId =
                        !id.isEmpty()
                                ? ("curated:" + moduleId + ":" + id)
                                : ("curated:" + moduleId + ":" + out.size());
                if (!backdrop.isEmpty()) {
                    BACKDROP_BY_ID.put(videoId, backdrop);
                }
                if (!parsedGenre.isEmpty()) {
                    GENRE_BY_ID.put(videoId, parsedGenre);
                }

                Cms.Video v = new Cms.Video();
                v.id = videoId;
                v.title = title;
                v.poster = poster;
                v.remarks = remarks;
                v.year = year;
                v.area = parsedArea;
                v.genre = parsedGenre;
                v.actor = actorSb.toString();
                v.description = cardSub;
                out.add(v);
                if (out.size() >= 16) break;
            }
            return out;
        } catch (Throwable ignored) {
            return Collections.emptyList();
        }
    }

    /** Pure-JVM parser for Bilibili PGC public ranking API (番剧 / 国创近期热榜). */
    static List<Cms.Video> parseBilibiliPgcRankJson(String jsonText, String moduleId) {
        if (jsonText == null || jsonText.trim().isEmpty()) return Collections.emptyList();
        try {
            JSONObject root = new JSONObject(jsonText);
            JSONObject data = root.optJSONObject("data");
            if (data == null) data = root.optJSONObject("result");
            if (data == null) return Collections.emptyList();
            JSONArray rawList = data.optJSONArray("list");
            if (rawList == null || rawList.length() == 0) return Collections.emptyList();

            List<Cms.Video> out = new ArrayList<>();
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < rawList.length(); i++) {
                JSONObject raw = rawList.optJSONObject(i);
                if (raw == null) continue;
                String title = raw.optString("title", "").trim();
                if (title.isEmpty() || MOTION_COMIC.matcher(title).find() || !seen.add(title)) {
                    continue;
                }
                String sid = raw.optString("season_id", "").trim();
                String poster = normalizePosterUrl(raw.optString("cover", ""));
                String backdrop = normalizePosterUrl(raw.optString("horizontal_cover", ""));
                if (backdrop.isEmpty()) {
                    backdrop = normalizePosterUrl(raw.optString("ss_horizontal_cover", ""));
                }
                double score = 0.0;
                JSONObject rating = raw.optJSONObject("rating");
                if (rating != null) {
                    double v = rating.optDouble("score", 0.0);
                    if (!Double.isNaN(v) && v > 0.0) score = v;
                }
                String epShow = "";
                JSONObject newEp = raw.optJSONObject("new_ep");
                if (newEp != null) {
                    epShow = newEp.optString("index_show", "").trim();
                }
                String remarks;
                if (score > 0.0) {
                    remarks = String.format(Locale.US, "B站 %.1f", score);
                } else if (!epShow.isEmpty()) {
                    remarks = epShow;
                } else {
                    remarks = "B站热番";
                }
                String videoId =
                        !sid.isEmpty()
                                ? ("curated:" + moduleId + ":bili_" + sid)
                                : ("curated:" + moduleId + ":bili_" + out.size());
                if (!backdrop.isEmpty()) {
                    BACKDROP_BY_ID.put(videoId, backdrop);
                }
                GENRE_BY_ID.put(videoId, "动漫");
                CATEGORY_BY_ID.put(videoId, CAT_ANIME);

                Cms.Video v = new Cms.Video();
                v.id = videoId;
                v.title = title;
                v.poster = poster;
                v.remarks = remarks;
                v.genre = "动漫";
                v.description = epShow;
                out.add(v);
                if (out.size() >= 14) break;
            }
            return out;
        } catch (Throwable ignored) {
            return Collections.emptyList();
        }
    }

    /** Pure-JVM fuzzy key normalizer matching iOS {@code CuratedDiscoveryService.normalizeMatchKey}. */
    static String normalizeMatchKey(String title) {
        if (title == null) return "";
        String s = title.trim().toLowerCase(Locale.ROOT);
        s =
                s.replace("第一季", "1")
                        .replace("第二季", "2")
                        .replace("第三季", "3")
                        .replace("第四季", "4")
                        .replace("第五季", "5")
                        .replace("第一部", "1")
                        .replace("第二部", "2")
                        .replace("第三部", "3");
        s = TAG_NOISE.matcher(s).replaceAll("");
        s = PUNCT_NOISE.matcher(s).replaceAll("");
        return s;
    }

    /**
     * Pure-JVM title relevance scorer (0..100) so resolving a curated item against the user's added
     * subscription sources picks the exact movie or series first.
     */
    static int titleMatchScore(String targetTitle, String candidateTitle) {
        if (targetTitle == null || candidateTitle == null) return 0;
        boolean targetMc = MOTION_COMIC.matcher(targetTitle).find();
        boolean candMc = MOTION_COMIC.matcher(candidateTitle).find();
        if (targetMc != candMc) return 0;
        String a = normalizeMatchKey(targetTitle);
        String b = normalizeMatchKey(candidateTitle);
        if (a.isEmpty() || b.isEmpty()) return 0;
        if (a.equals(b)) return 100;
        if (b.startsWith(a) || a.startsWith(b)) return 80;
        if (b.contains(a) || a.contains(b)) return 60;
        // Handle franchise subtitle variations like "蜘蛛侠：英雄无归" vs "蜘蛛侠3：英雄无归"
        // or "蝙蝠侠：黑暗骑士" vs "蝙蝠侠前传2：黑暗骑士".
        int colon = targetTitle.indexOf('：');
        if (colon < 0) colon = targetTitle.indexOf(':');
        if (colon > 0 && colon < targetTitle.length() - 1) {
            String pref = normalizeMatchKey(targetTitle.substring(0, colon));
            String suff = normalizeMatchKey(targetTitle.substring(colon + 1));
            if (pref.length() >= 2 && suff.length() >= 3 && b.contains(pref) && b.contains(suff)) {
                return 85;
            }
        }
        return 0;
    }

    private static Cms.Video seed(
            String id,
            String title,
            String year,
            String area,
            String remarks,
            String actor,
            String category) {
        Cms.Video v = new Cms.Video();
        v.id = id;
        v.title = title;
        v.year = year;
        v.area = area;
        v.remarks = remarks;
        v.actor = actor;
        if (category != null && !category.isEmpty()) {
            CATEGORY_BY_ID.put(id, category);
        }
        return v;
    }

    private static Endpoint douban(String collection, String referer, String categoryTag) {
        return new Endpoint(
                "https://m.douban.com/rexxar/api/v2/subject_collection/"
                        + collection
                        + "/items?start=0&count=16",
                referer,
                SRC_DOUBAN,
                categoryTag);
    }

    private static Endpoint doubanSearchRecent(
            String encodedTag, String range, String categoryTag) {
        return new Endpoint(
                "https://movie.douban.com/j/new_search_subjects?sort=R&range="
                        + range
                        + "&tags="
                        + encodedTag
                        + "&start=0&limit=16",
                "https://movie.douban.com/",
                SRC_DOUBAN,
                categoryTag);
    }

    private static Endpoint bilibiliRank(int seasonType) {
        return new Endpoint(
                "https://api.bilibili.com/pgc/web/rank/list?day=3&season_type=" + seasonType,
                "https://www.bilibili.com/anime/",
                SRC_BILIBILI_PGC,
                CAT_ANIME);
    }

    private static ModuleSpec buildAnimeModule() {
        return new ModuleSpec(
                ID_HOT_ANIME,
                "近期热门动漫",
                "豆瓣与B站近期高人气番剧国创",
                "动漫",
                MobileIcons.IC_SPARKLE,
                0xFF32ADE6,
                CAT_ANIME,
                Arrays.asList(
                        douban("tv_animation", "https://m.douban.com/tv/animation", CAT_ANIME),
                        bilibiliRank(1),
                        bilibiliRank(4)),
                Arrays.asList(
                        seed("curated:an:1", "葬送的芙莉莲", "2023", "日本", "豆瓣 9.5", "种崎敦美", CAT_ANIME),
                        seed("curated:an:2", "迷宫饭", "2024", "日本", "豆瓣 9.1", "熊谷健太郎", CAT_ANIME),
                        seed("curated:an:3", "胆大党", "2024", "日本", "豆瓣 8.7", "若山诗音", CAT_ANIME),
                        seed("curated:an:4", "凡人修仙传", "2020", "中国大陆", "豆瓣 9.5", "钱文青", CAT_ANIME),
                        seed("curated:an:5", "鬼灭之刃", "2019", "日本", "豆瓣 9.1", "花江夏树", CAT_ANIME),
                        seed("curated:an:6", "咒术回战", "2020", "日本", "豆瓣 8.7", "榎木淳弥", CAT_ANIME)));
    }

    private static List<ModuleSpec> buildModules() {
        return Collections.unmodifiableList(
                Arrays.asList(
                        new ModuleSpec(
                                ID_CN_HOT,
                                "近期热门剧集",
                                "全球热播剧集 · 华语欧美日韩同步更新",
                                "热剧",
                                MobileIcons.IC_SPARKLE,
                                0xFFFF5E3A,
                                CAT_DRAMA,
                                Arrays.asList(
                                        douban("tv_hot", "https://m.douban.com/tv/", CAT_DRAMA),
                                        douban(
                                                "tv_global_best_weekly",
                                                "https://m.douban.com/tv/",
                                                CAT_DRAMA),
                                        douban(
                                                "tv_american",
                                                "https://m.douban.com/tv/",
                                                CAT_DRAMA),
                                        douban("tv_korean", "https://m.douban.com/tv/", CAT_DRAMA),
                                        douban(
                                                "tv_japanese",
                                                "https://m.douban.com/tv/",
                                                CAT_DRAMA)),
                                Arrays.asList(
                                        seed(
                                                "curated:cn:1",
                                                "漫长的季节",
                                                "2023",
                                                "中国大陆",
                                                "豆瓣 9.4",
                                                "范伟, 秦昊",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:2",
                                                "幕府将军",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.1",
                                                "真田广之",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:3",
                                                "山花烂漫时",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 9.6",
                                                "宋佳",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:4",
                                                "我的阿勒泰",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 8.9",
                                                "马伊琍, 于适",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:5",
                                                "苦尽柑来遇见你",
                                                "2025",
                                                "韩国",
                                                "豆瓣 9.4",
                                                "IU, 朴宝剑",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:6",
                                                "庆余年 第二季",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 7.3",
                                                "张若昀",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:7",
                                                "企鹅人",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.7",
                                                "科林·法瑞尔",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:cn:8",
                                                "繁花",
                                                "2023",
                                                "中国大陆",
                                                "豆瓣 8.7",
                                                "胡歌, 马伊琍",
                                                CAT_DRAMA))),
                        new ModuleSpec(
                                ID_WEEKLY_TRENDING,
                                "近期热门电影",
                                "院线热映与全球近期飙升新片",
                                "电影",
                                MobileIcons.IC_PLAY,
                                0xFFFF9F0A,
                                CAT_MOVIE,
                                Arrays.asList(
                                        douban(
                                                "movie_hot_gaia",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_showing",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_weekly_best",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_real_time_hotest",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE)),
                                Arrays.asList(
                                        seed(
                                                "curated:tr:1",
                                                "沙丘2",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.2",
                                                "提莫西·查拉梅",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:2",
                                                "好东西",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 9.1",
                                                "宋佳, 钟楚曦",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:3",
                                                "荒野机器人",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.0",
                                                "露皮塔·尼永奥",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:4",
                                                "九龙城寨之围城",
                                                "2024",
                                                "中国香港",
                                                "豆瓣 7.3",
                                                "古天乐, 林峯",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:5",
                                                "周处除三害",
                                                "2023",
                                                "中国台湾",
                                                "豆瓣 8.1",
                                                "阮经天",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:6",
                                                "头脑特工队2",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.4",
                                                "艾米·波勒",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:7",
                                                "奥本海默",
                                                "2023",
                                                "美国",
                                                "豆瓣 8.8",
                                                "基里安·墨菲",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:tr:8",
                                                "流浪地球2",
                                                "2023",
                                                "中国大陆",
                                                "豆瓣 8.3",
                                                "吴京, 刘德华",
                                                CAT_MOVIE))),
                        new ModuleSpec(
                                ID_CN_VARIETY,
                                "近期热门综艺",
                                "海内外热播真人秀与口碑综艺",
                                "综艺",
                                MobileIcons.IC_LIVE,
                                0xFFBF5AF2,
                                CAT_VARIETY,
                                Arrays.asList(
                                        douban(
                                                "show_hot",
                                                "https://m.douban.com/tv/variety",
                                                CAT_VARIETY),
                                        douban(
                                                "show_foreign",
                                                "https://m.douban.com/tv/variety",
                                                CAT_VARIETY),
                                        douban(
                                                "show_domestic",
                                                "https://m.douban.com/tv/variety",
                                                CAT_VARIETY)),
                                Arrays.asList(
                                        seed(
                                                "curated:vr:1",
                                                "现在就出发",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 8.3",
                                                "沈腾, 白敬亭",
                                                CAT_VARIETY),
                                        seed(
                                                "curated:vr:2",
                                                "花儿与少年·丝路季",
                                                "2023",
                                                "中国大陆",
                                                "豆瓣 9.2",
                                                "秦海璐, 秦岚",
                                                CAT_VARIETY),
                                        seed(
                                                "curated:vr:3",
                                                "黑白大厨",
                                                "2024",
                                                "韩国",
                                                "豆瓣 8.7",
                                                "白种元",
                                                CAT_VARIETY),
                                        seed(
                                                "curated:vr:4",
                                                "喜人奇妙夜",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 8.0",
                                                "马东, 黄渤",
                                                CAT_VARIETY),
                                        seed(
                                                "curated:vr:5",
                                                "种地吧",
                                                "2023",
                                                "中国大陆",
                                                "豆瓣 9.0",
                                                "蒋敦豪, 鹭卓",
                                                CAT_VARIETY),
                                        seed(
                                                "curated:vr:6",
                                                "大侦探",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 8.4",
                                                "何炅, 张若昀",
                                                CAT_VARIETY))),
                        new ModuleSpec(
                                ID_DOUBAN_TOP,
                                "近期口碑高分",
                                "近期高分佳片与全球热议好评榜单",
                                "高分",
                                MobileIcons.IC_STAR,
                                0xFF00B51D,
                                CAT_MOVIE,
                                Arrays.asList(
                                        douban(
                                                "movie_score",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_weekly_best",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "tv_global_best_weekly",
                                                "https://m.douban.com/tv/",
                                                CAT_DRAMA)),
                                Arrays.asList(
                                        seed(
                                                "curated:db:1",
                                                "好东西",
                                                "2024",
                                                "中国大陆",
                                                "豆瓣 9.1",
                                                "宋佳, 钟楚曦",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:db:2",
                                                "荒野机器人",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.0",
                                                "露皮塔·尼永奥",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:db:3",
                                                "沙丘2",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.2",
                                                "提莫西·查拉梅",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:db:4",
                                                "奥本海默",
                                                "2023",
                                                "美国",
                                                "豆瓣 8.8",
                                                "基里安·墨菲",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:db:5",
                                                "蜘蛛侠：纵横宇宙",
                                                "2023",
                                                "美国",
                                                "豆瓣 8.5",
                                                "沙梅克·摩尔",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:db:6",
                                                "肖申克的救赎",
                                                "1994",
                                                "美国",
                                                "豆瓣 9.7",
                                                "蒂姆·罗宾斯",
                                                CAT_MOVIE))),
                        new ModuleSpec(
                                ID_ROTTEN_TOMATOES,
                                "实时热议榜单",
                                "全网实时热度飙升影视风向",
                                "实时",
                                MobileIcons.IC_HEART_FILLED,
                                0xFFFA320A,
                                CAT_MOVIE,
                                Arrays.asList(
                                        douban(
                                                "subject_real_time_hotest",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_real_time_hotest",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_showing",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE)),
                                Arrays.asList(
                                        seed(
                                                "curated:rt:1",
                                                "沙丘2",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.2",
                                                "提莫西·查拉梅",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:rt:2",
                                                "寄生虫",
                                                "2019",
                                                "韩国",
                                                "豆瓣 8.8",
                                                "宋康昊",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:rt:3",
                                                "蜘蛛侠：纵横宇宙",
                                                "2023",
                                                "美国",
                                                "豆瓣 8.5",
                                                "沙梅克·摩尔",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:rt:4",
                                                "荒野机器人",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.0",
                                                "露皮塔·尼永奥",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:rt:5",
                                                "壮志凌云2：独行侠",
                                                "2022",
                                                "美国",
                                                "豆瓣 8.0",
                                                "汤姆·克鲁斯",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:rt:6",
                                                "瞬息全宇宙",
                                                "2022",
                                                "美国",
                                                "豆瓣 7.7",
                                                "杨紫琼",
                                                CAT_MOVIE))),
                        new ModuleSpec(
                                ID_DISNEY,
                                "迪士尼 · 奇幻动画",
                                "近期热门奇幻动画与合家欢精选",
                                "Disney",
                                MobileIcons.IC_SPARKLE,
                                0xFF1D6BFF,
                                CAT_ANIME,
                                Arrays.asList(
                                        doubanSearchRecent(
                                                "%E8%BF%AA%E5%A3%AB%E5%B0%BC", "6,10", CAT_MOVIE),
                                        douban(
                                                "tv_animation",
                                                "https://m.douban.com/tv/animation",
                                                CAT_ANIME),
                                        bilibiliRank(1)),
                                Arrays.asList(
                                        seed(
                                                "curated:ds:1",
                                                "头脑特工队2",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.4",
                                                "艾米·波勒",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:ds:2",
                                                "疯狂动物城",
                                                "2016",
                                                "美国",
                                                "豆瓣 9.2",
                                                "金妮弗·古德温",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:ds:3",
                                                "寻梦环游记",
                                                "2017",
                                                "美国",
                                                "豆瓣 9.1",
                                                "安东尼·冈萨雷斯",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:ds:4",
                                                "心灵奇旅",
                                                "2020",
                                                "美国",
                                                "豆瓣 8.7",
                                                "杰米·福克斯",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:ds:5",
                                                "机器人总动员",
                                                "2008",
                                                "美国",
                                                "豆瓣 9.3",
                                                "本·贝尔特",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:ds:6",
                                                "冰雪奇缘",
                                                "2013",
                                                "美国",
                                                "豆瓣 8.5",
                                                "克里斯汀·贝尔",
                                                CAT_MOVIE))),
                        new ModuleSpec(
                                ID_MARVEL,
                                "漫威 · 热门科幻",
                                "漫威新作与近期高能科幻动作榜",
                                "MARVEL",
                                MobileIcons.IC_STAR,
                                0xFFE62429,
                                CAT_MOVIE,
                                Arrays.asList(
                                        doubanSearchRecent("%E6%BC%AB%E5%A8%81", "5,10", CAT_MOVIE),
                                        douban(
                                                "movie_showing",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE),
                                        douban(
                                                "movie_hot_gaia",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE)),
                                Arrays.asList(
                                        seed(
                                                "curated:mv:1",
                                                "死侍与金刚狼",
                                                "2024",
                                                "美国",
                                                "豆瓣 7.0",
                                                "瑞安·雷诺兹",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:mv:2",
                                                "银河护卫队3",
                                                "2023",
                                                "美国",
                                                "豆瓣 8.4",
                                                "克里斯·帕拉特",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:mv:3",
                                                "洛基 第一季",
                                                "2021",
                                                "美国",
                                                "豆瓣 8.5",
                                                "汤姆·希德勒斯顿",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:mv:4",
                                                "复仇者联盟4：终局之战",
                                                "2019",
                                                "美国",
                                                "豆瓣 8.5",
                                                "小罗伯特·唐尼",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:mv:5",
                                                "钢铁侠",
                                                "2008",
                                                "美国",
                                                "豆瓣 8.4",
                                                "小罗伯特·唐尼",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:mv:6",
                                                "蜘蛛侠：英雄无归",
                                                "2021",
                                                "美国",
                                                "豆瓣 6.6",
                                                "汤姆·赫兰德",
                                                CAT_MOVIE))),
                        new ModuleSpec(
                                ID_DC,
                                "DC · 暗黑悬疑",
                                "DC 宇宙与近期热门悬疑剧影",
                                "DC",
                                MobileIcons.IC_PLAY,
                                0xFF0476F2,
                                CAT_MOVIE,
                                Arrays.asList(
                                        doubanSearchRecent("DC", "5,10", CAT_MOVIE),
                                        douban(
                                                "tv_global_best_weekly",
                                                "https://m.douban.com/tv/",
                                                CAT_DRAMA),
                                        douban(
                                                "movie_weekly_best",
                                                "https://m.douban.com/movie/",
                                                CAT_MOVIE)),
                                Arrays.asList(
                                        seed(
                                                "curated:dc:1",
                                                "企鹅人",
                                                "2024",
                                                "美国",
                                                "豆瓣 8.7",
                                                "科林·法瑞尔",
                                                CAT_DRAMA),
                                        seed(
                                                "curated:dc:2",
                                                "新蝙蝠侠",
                                                "2022",
                                                "美国",
                                                "豆瓣 7.2",
                                                "罗伯特·帕丁森",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:dc:3",
                                                "蝙蝠侠：黑暗骑士",
                                                "2008",
                                                "美国",
                                                "豆瓣 9.2",
                                                "克里斯蒂安·贝尔",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:dc:4",
                                                "小丑",
                                                "2019",
                                                "美国",
                                                "豆瓣 8.7",
                                                "华金·菲尼克斯",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:dc:5",
                                                "守望者",
                                                "2009",
                                                "美国",
                                                "豆瓣 8.6",
                                                "杰基·厄尔·哈利",
                                                CAT_MOVIE),
                                        seed(
                                                "curated:dc:6",
                                                "V字仇杀队",
                                                "2005",
                                                "美国",
                                                "豆瓣 8.9",
                                                "娜塔莉·波特曼",
                                                CAT_MOVIE)))));
    }
}
