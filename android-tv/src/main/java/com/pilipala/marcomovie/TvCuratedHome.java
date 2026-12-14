package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Source-independent curated TV Home recommendations (recent hot dramas & movies).
 *
 * <p>Metadata-only catalog from approved public Douban trending collections plus offline seeds.
 * Never bundles or provides playable stream URLs: selecting any title resolves playable lines
 * strictly from the user's own added sources.
 */
final class TvCuratedHome {
    static final String CURATED_SITE_KEY = "__tv_curated_home__";
    static final String TAG_MOVIE = "电影";
    static final String TAG_DRAMA = "剧集";
    static final String TAG_ANIME = "动漫";
    static final String TAG_VARIETY = "综艺";
    private static final String CACHE_FILE = "tv_curated_home_v2.json";
    private static final String LEGACY_CACHE_FILE = "tv_curated_home_v1.json";
    private static final long CACHE_TTL_MS = 2L * 60L * 60L * 1000L;
    static final long STALE_CACHE_MAX_AGE_MS = 14L * 24L * 60L * 60L * 1000L;
    // Separate coordinator pool from parallel fetch pool to prevent bounded-pool self-starvation.
    private static final java.util.concurrent.ThreadPoolExecutor COORDINATOR_POOL =
            createPool(2, "tv-curated-coord");
    private static final java.util.concurrent.ThreadPoolExecutor CURATED_POOL =
            createPool(10, "tv-curated-io");

    private static java.util.concurrent.ThreadPoolExecutor createPool(int size, String name) {
        java.util.concurrent.ThreadPoolExecutor pool =
                new java.util.concurrent.ThreadPoolExecutor(
                        size,
                        size,
                        20L,
                        java.util.concurrent.TimeUnit.SECONDS,
                        new java.util.concurrent.LinkedBlockingQueue<Runnable>(),
                        r -> {
                            Thread t = new Thread(r, name);
                            t.setDaemon(true);
                            return t;
                        });
        pool.allowCoreThreadTimeOut(true);
        return pool;
    }

    private static final Pattern YEAR_PATTERN = Pattern.compile("\\b((?:19|20)\\d{2})\\b");
    private static final Pattern SEASON_CN_PATTERN =
            Pattern.compile("第\\s*([一二三四五六七八九十\\d]+)\\s*季");
    private static final Pattern SEASON_EN_PATTERN =
            Pattern.compile("(?i)(?:season\\s*|s0?)(\\d{1,2})\\b");
    private static final Pattern DOUBAN_PHOTO_SIZE_PATTERN =
            Pattern.compile("/view/photo/(?:m|s|sqxs|raw|spic|mpic)/");
    private static final Pattern DOUBAN_UNSTABLE_HOST_PATTERN =
            Pattern.compile("img[4-8]\\.doubanio\\.com");
    private static final String SESSION_BID = generateSessionBid();

    private static String generateSessionBid() {
        final String chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
        java.util.Random rnd = new java.util.Random();
        StringBuilder sb = new StringBuilder(11);
        for (int i = 0; i < 11; i++) {
            sb.append(chars.charAt(rnd.nextInt(chars.length())));
        }
        return sb.toString();
    }

    static String normalizeDoubanImageUrl(String raw, boolean upgradeLarge) {
        if (raw == null) return "";
        String url = raw.trim();
        if (url.isEmpty()) return "";
        if (url.startsWith("//")) {
            url = "https:" + url;
        }
        if (url.contains("doubanio.com")) {
            if (url.startsWith("http://")) {
                url = "https://" + url.substring(7);
            }
            boolean signedDouban = url.contains("qnmob") && url.contains("-sign.doubanio.com");
            if (!signedDouban) {
                url = url.replace("img9.doubanio.com", "img3.doubanio.com");
                url = DOUBAN_UNSTABLE_HOST_PATTERN.matcher(url).replaceFirst("img1.doubanio.com");
                if (upgradeLarge) {
                    url = DOUBAN_PHOTO_SIZE_PATTERN.matcher(url).replaceFirst("/view/photo/l/");
                    url =
                            url.replace("/s_ratio_poster/", "/l/")
                                    .replace("/m_ratio_poster/", "/l/")
                                    .replace("/view/photo/large/", "/view/photo/l/");
                    if (url.endsWith(".webp")) {
                        url = url.substring(0, url.length() - 5) + ".jpg";
                    }
                } else {
                    url =
                            url.replace("/s_ratio_poster/", "/m_ratio_poster/")
                                    .replace("/view/photo/spic/", "/view/photo/mpic/");
                }
            }
        }
        return url;
    }

    static final class Catalog {
        final List<Cms.Video> hero;
        final List<Cms.Video> hotDramas;
        final List<Cms.Video> hotMovies;
        final List<Cms.Video> hotAnime;
        final List<Cms.Video> hotVariety;
        final boolean live;
        final boolean stale;

        Catalog(
                List<Cms.Video> hero,
                List<Cms.Video> hotDramas,
                List<Cms.Video> hotMovies,
                boolean live) {
            this(
                    hero,
                    hotDramas,
                    hotMovies,
                    Collections.emptyList(),
                    Collections.emptyList(),
                    live,
                    false);
        }

        Catalog(
                List<Cms.Video> hero,
                List<Cms.Video> hotDramas,
                List<Cms.Video> hotMovies,
                boolean live,
                boolean stale) {
            this(
                    hero,
                    hotDramas,
                    hotMovies,
                    Collections.emptyList(),
                    Collections.emptyList(),
                    live,
                    stale);
        }

        Catalog(
                List<Cms.Video> hero,
                List<Cms.Video> hotDramas,
                List<Cms.Video> hotMovies,
                List<Cms.Video> hotAnime,
                List<Cms.Video> hotVariety,
                boolean live,
                boolean stale) {
            this.hero = Collections.unmodifiableList(hero);
            this.hotDramas = Collections.unmodifiableList(hotDramas);
            this.hotMovies = Collections.unmodifiableList(hotMovies);
            this.hotAnime =
                    Collections.unmodifiableList(
                            hotAnime == null ? Collections.emptyList() : hotAnime);
            this.hotVariety =
                    Collections.unmodifiableList(
                            hotVariety == null ? Collections.emptyList() : hotVariety);
            this.live = live;
            this.stale = stale;
        }
    }

    static String heroEyebrowFor(Cms.Video item) {
        if (item == null || item.tag == null) return "豆瓣近期热榜 · 精选推荐";
        String tag = item.tag.trim();
        if (TAG_MOVIE.equals(tag)) return "豆瓣近期热榜 · 电影";
        if (TAG_DRAMA.equals(tag) || "电视剧".equals(tag)) return "豆瓣近期热榜 · 电视剧";
        if (TAG_ANIME.equals(tag)) {
            if (item.id != null && item.id.startsWith("curated:bili")) {
                return "B站近期热榜 · 动漫";
            }
            return "豆瓣/B站近期热榜 · 动漫";
        }
        if (TAG_VARIETY.equals(tag)) return "豆瓣近期热榜 · 综艺";
        return "豆瓣近期热榜 · 精选推荐";
    }

    static boolean isMemoryCatalogStale() {
        Catalog mem = memoryCatalog;
        if (mem == null || !mem.live || mem.stale) return true;
        long age = System.currentTimeMillis() - memoryLoadedAtMs;
        return age < 0L || age >= CACHE_TTL_MS;
    }

    interface Listener {
        void onReady(Catalog catalog);
    }

    private static volatile Catalog memoryCatalog;
    private static volatile long memoryLoadedAtMs;
    private static volatile boolean fetchInFlight;

    private TvCuratedHome() {}

    static Cms.Site curatedSite() {
        Cms.Site s = new Cms.Site();
        s.key = CURATED_SITE_KEY;
        s.name = "近期热门";
        s.type = 1;
        s.api = "";
        s.searchable = false;
        return s;
    }

    static boolean isCuratedSite(Cms.Site site) {
        return site != null && CURATED_SITE_KEY.equals(site.key);
    }

    static Catalog peekOrSeed() {
        return peekOrSeed(null);
    }

    static Catalog peekOrSeed(MainActivity a) {
        Catalog cached = memoryCatalog;
        if (cached != null && (!cached.hotDramas.isEmpty() || !cached.hotMovies.isEmpty())) {
            return cached;
        }
        if (a != null && !a.privateMode) {
            try {
                long now = System.currentTimeMillis();
                // Allow stale-while-revalidate on cold start so Home immediately renders real
                // posters instead of poster-less offline seeds while fresh rankings load.
                Catalog disk = readDiskCache(new File(a.getCacheDir(), CACHE_FILE), now, true);
                if (disk == null) {
                    Catalog legacy =
                            readDiskCache(new File(a.getCacheDir(), LEGACY_CACHE_FILE), now, true);
                    if (legacy != null) {
                        disk =
                                buildCatalog(
                                        legacy.hotDramas,
                                        legacy.hotMovies,
                                        seedAnime(),
                                        seedVariety(),
                                        true,
                                        true);
                    }
                }
                if (disk != null) {
                    memoryCatalog = disk;
                    memoryLoadedAtMs = disk.stale ? 0L : now;
                    return disk;
                }
            } catch (Throwable ignored) {
            }
        }
        return buildCatalog(seedDramas(), seedMovies(), seedAnime(), seedVariety(), false, false);
    }

    static void loadAsync(final MainActivity a, final Listener listener) {
        if (a == null || a.privateMode || a.isFinishing()) return;
        final long now = System.currentTimeMillis();
        Catalog mem = memoryCatalog;
        if (mem != null && mem.live && !mem.stale && (now - memoryLoadedAtMs) < CACHE_TTL_MS) {
            if (listener != null) a.ui.post(() -> listener.onReady(mem));
            return;
        }
        if (fetchInFlight) return;
        fetchInFlight = true;
        final File cacheFile = new File(a.getCacheDir(), CACHE_FILE);
        COORDINATOR_POOL.execute(
                () -> {
                    try {
                        Catalog disk = readDiskCache(cacheFile, now, false);
                        if (disk != null) {
                            memoryCatalog = disk;
                            memoryLoadedAtMs = now;
                            if (listener != null && !a.isFinishing() && !a.privateMode) {
                                a.ui.post(() -> listener.onReady(disk));
                            }
                            return;
                        }
                        // Fetch global multi-category Douban charts + Bilibili anime rank in
                        // parallel over shared HTTP/2 connection pool (zero self-starvation).
                        final String[][] doubanSpecs = {
                            // Global & regional hot TV dramas (unrestricted region)
                            {"tv_hot", "https://m.douban.com/tv/"},
                            {"tv_global_best_weekly", "https://m.douban.com/tv/"},
                            {"tv_american", "https://m.douban.com/tv/"},
                            {"tv_korean", "https://m.douban.com/tv/"},
                            {"tv_japanese", "https://m.douban.com/tv/"},
                            // Recent hot global movies & in-theater releases
                            {"movie_hot_gaia", "https://m.douban.com/movie/"},
                            {"movie_showing", "https://m.douban.com/movie/"},
                            {"movie_weekly_best", "https://m.douban.com/movie/"},
                            // Global anime
                            {"tv_animation", "https://m.douban.com/tv/"},
                            // Global & domestic variety shows
                            {"show_hot", "https://m.douban.com/tv/"},
                            {"show_foreign", "https://m.douban.com/tv/"}
                        };
                        final String[] bodies = new String[doubanSpecs.length + 2];
                        java.util.List<java.util.concurrent.Future<?>> tasks =
                                new ArrayList<>(bodies.length);
                        for (int i = 0; i < doubanSpecs.length; i++) {
                            final int idx = i;
                            tasks.add(
                                    CURATED_POOL.submit(
                                            () -> {
                                                String url =
                                                        "https://m.douban.com/rexxar/api/v2/subject_collection/"
                                                                + doubanSpecs[idx][0]
                                                                + "/items?start=0&count=24";
                                                bodies[idx] = httpGet(url, doubanSpecs[idx][1]);
                                            }));
                        }
                        // Bilibili PGC anime & guochuang rank as fast fallback/enrichment for Anime
                        final int biliBangumiIdx = doubanSpecs.length;
                        final int biliGuochuangIdx = doubanSpecs.length + 1;
                        tasks.add(
                                CURATED_POOL.submit(
                                        () ->
                                                bodies[biliBangumiIdx] =
                                                        httpGet(
                                                                "https://api.bilibili.com/pgc/web/rank/list?day=3&season_type=1",
                                                                "https://www.bilibili.com/")));
                        tasks.add(
                                CURATED_POOL.submit(
                                        () ->
                                                bodies[biliGuochuangIdx] =
                                                        httpGet(
                                                                "https://api.bilibili.com/pgc/web/rank/list?day=3&season_type=4",
                                                                "https://www.bilibili.com/")));

                        long deadlineMs = System.currentTimeMillis() + 4200L;
                        for (java.util.concurrent.Future<?> f : tasks) {
                            long rem = Math.max(1L, deadlineMs - System.currentTimeMillis());
                            try {
                                f.get(rem, java.util.concurrent.TimeUnit.MILLISECONDS);
                            } catch (Throwable ignored) {
                                f.cancel(true);
                            }
                        }
                        List<Cms.Video> dramas =
                                interleaveVideoLists(
                                        Arrays.asList(
                                                parseCollectionVideos(bodies[0], TAG_DRAMA),
                                                parseCollectionVideos(bodies[1], TAG_DRAMA),
                                                parseCollectionVideos(bodies[2], TAG_DRAMA),
                                                parseCollectionVideos(bodies[3], TAG_DRAMA),
                                                parseCollectionVideos(bodies[4], TAG_DRAMA)),
                                        18);
                        List<Cms.Video> movies =
                                interleaveVideoLists(
                                        Arrays.asList(
                                                parseCollectionVideos(bodies[5], TAG_MOVIE),
                                                parseCollectionVideos(bodies[6], TAG_MOVIE),
                                                parseCollectionVideos(bodies[7], TAG_MOVIE)),
                                        18);
                        List<Cms.Video> anime =
                                interleaveVideoLists(
                                        Arrays.asList(
                                                parseCollectionVideos(bodies[8], TAG_ANIME),
                                                parseBilibiliPgcRankJson(bodies[biliBangumiIdx]),
                                                parseBilibiliPgcRankJson(bodies[biliGuochuangIdx])),
                                        18);
                        List<Cms.Video> variety =
                                interleaveVideoLists(
                                        Arrays.asList(
                                                parseCollectionVideos(bodies[9], TAG_VARIETY),
                                                parseCollectionVideos(bodies[10], TAG_VARIETY)),
                                        18);

                        if (!dramas.isEmpty()
                                || !movies.isEmpty()
                                || !anime.isEmpty()
                                || !variety.isEmpty()) {
                            List<Cms.Video> finalDramas = dramas.isEmpty() ? seedDramas() : dramas;
                            List<Cms.Video> finalMovies = movies.isEmpty() ? seedMovies() : movies;
                            List<Cms.Video> finalAnime = anime.isEmpty() ? seedAnime() : anime;
                            List<Cms.Video> finalVariety =
                                    variety.isEmpty() ? seedVariety() : variety;
                            Catalog fresh =
                                    buildCatalog(
                                            finalDramas,
                                            finalMovies,
                                            finalAnime,
                                            finalVariety,
                                            true,
                                            false);
                            memoryCatalog = fresh;
                            memoryLoadedAtMs = System.currentTimeMillis();
                            writeDiskCache(
                                    cacheFile,
                                    finalDramas,
                                    finalMovies,
                                    finalAnime,
                                    finalVariety,
                                    memoryLoadedAtMs);
                            learnCuratedTitles(
                                    a, finalDramas, finalMovies, finalAnime, finalVariety);
                            if (listener != null && !a.isFinishing() && !a.privateMode) {
                                a.ui.post(() -> listener.onReady(fresh));
                            }
                        }
                    } catch (Throwable ignored) {
                    } finally {
                        fetchInFlight = false;
                    }
                });
    }

    static List<Cms.Video> interleaveVideoLists(List<List<Cms.Video>> sources, int limit) {
        List<Cms.Video> out = new ArrayList<>();
        if (sources == null || sources.isEmpty() || limit <= 0) return out;
        Set<String> seen = new LinkedHashSet<>();
        int maxLen = 0;
        for (List<Cms.Video> list : sources) {
            if (list != null && list.size() > maxLen) maxLen = list.size();
        }
        for (int idx = 0; idx < maxLen && out.size() < limit; idx++) {
            for (List<Cms.Video> list : sources) {
                if (list == null || idx >= list.size()) continue;
                Cms.Video v = list.get(idx);
                if (v == null || v.title == null) continue;
                String key = normalizeTitleForMatch(v.title);
                if (!key.isEmpty() && seen.add(key)) {
                    out.add(v);
                    if (out.size() >= limit) return out;
                }
            }
        }
        return out;
    }

    static List<Cms.Video> parseBilibiliPgcRankJson(String json) {
        List<Cms.Video> out = new ArrayList<>();
        if (json == null || !json.trim().startsWith("{")) return out;
        try {
            JSONObject root = new JSONObject(json);
            if (root.optInt("code", -1) != 0) return out;
            JSONObject res = root.optJSONObject("result");
            if (res == null) res = root.optJSONObject("data");
            JSONArray list = res != null ? res.optJSONArray("list") : null;
            if (list == null) return out;
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < list.length() && out.size() < 18; i++) {
                JSONObject item = list.optJSONObject(i);
                if (item == null) continue;
                String title = HotTitleCatalog.cleanHotTitle(item.optString("title", ""));
                if (title.isEmpty() || !seen.add(title)) continue;
                Cms.Video v = new Cms.Video();
                String sid = item.optString("season_id", "").trim();
                v.id = sid.isEmpty() ? ("curated:bili:" + i) : ("curated:bili:" + sid);
                v.title = title;
                String cover = item.optString("cover", "").trim();
                if (cover.startsWith("http://")) cover = "https://" + cover.substring(7);
                v.poster = cover;
                JSONObject newEp = item.optJSONObject("new_ep");
                String indexShow = newEp != null ? newEp.optString("index_show", "").trim() : "";
                v.remarks = !indexShow.isEmpty() ? indexShow : "热门动漫";
                v.genre = "动画";
                v.tag = TAG_ANIME;
                out.add(v);
            }
        } catch (Throwable ignored) {
        }
        return out;
    }

    static List<Cms.Video> mergeCollectionBodies(String[] bodies, boolean isMovie, int limit) {
        List<Cms.Video> out = new ArrayList<>();
        if (bodies == null || limit <= 0) return out;
        Set<String> seen = new LinkedHashSet<>();
        for (String body : bodies) {
            if (body == null || body.isEmpty()) continue;
            for (Cms.Video v : parseCollectionVideos(body, isMovie)) {
                String key = normalizeTitleForMatch(v.title);
                if (!key.isEmpty() && seen.add(key)) {
                    out.add(v);
                    if (out.size() >= limit) return out;
                }
            }
        }
        return out;
    }

    private static void learnCuratedTitles(
            MainActivity a,
            List<Cms.Video> dramas,
            List<Cms.Video> movies,
            List<Cms.Video> anime,
            List<Cms.Video> variety) {
        if (a == null || a.privateMode) return;
        List<String> titles = new ArrayList<>();
        if (dramas != null) for (Cms.Video v : dramas) if (v.title != null) titles.add(v.title);
        if (movies != null) for (Cms.Video v : movies) if (v.title != null) titles.add(v.title);
        if (anime != null) for (Cms.Video v : anime) if (v.title != null) titles.add(v.title);
        if (variety != null) for (Cms.Video v : variety) if (v.title != null) titles.add(v.title);
        if (titles.isEmpty()) return;
        a.phoneticWork.execute(
                () -> {
                    try {
                        PhoneticSearchIndex idx = a.phonetic;
                        if (idx != null && !a.privateMode) idx.learnHotTitles(titles);
                    } catch (Throwable ignored) {
                    }
                });
    }

    private static List<Cms.Video> mergeCollections(
            String[] collections, String referer, boolean isMovie, int limit) {
        List<Cms.Video> out = new ArrayList<>();
        Set<String> seen = new LinkedHashSet<>();
        for (String col : collections) {
            String url =
                    "https://m.douban.com/rexxar/api/v2/subject_collection/"
                            + col
                            + "/items?start=0&count=24";
            String body = httpGet(url, referer);
            for (Cms.Video v : parseCollectionVideos(body, isMovie)) {
                String key = normalizeTitleForMatch(v.title);
                if (!key.isEmpty() && seen.add(key)) {
                    out.add(v);
                    if (out.size() >= limit) return out;
                }
            }
        }
        return out;
    }

    static List<Cms.Video> parseCollectionVideos(String json, boolean isMovie) {
        return parseCollectionVideos(json, isMovie ? TAG_MOVIE : TAG_DRAMA);
    }

    static List<Cms.Video> parseCollectionVideos(String json, String categoryTag) {
        String safeTag =
                (categoryTag == null || categoryTag.trim().isEmpty())
                        ? TAG_DRAMA
                        : categoryTag.trim();
        boolean isMovie = TAG_MOVIE.equals(safeTag);
        String idPrefix =
                TAG_MOVIE.equals(safeTag)
                        ? "m:"
                        : TAG_ANIME.equals(safeTag)
                                ? "a:"
                                : TAG_VARIETY.equals(safeTag) ? "v:" : "t:";
        String defaultRemark =
                TAG_MOVIE.equals(safeTag)
                        ? "热门电影"
                        : TAG_ANIME.equals(safeTag)
                                ? "热门动漫"
                                : TAG_VARIETY.equals(safeTag) ? "热门综艺" : "近期热剧";
        List<Cms.Video> out = new ArrayList<>();
        if (json == null || !json.trim().startsWith("{")) return out;
        try {
            JSONObject root = new JSONObject(json);
            JSONArray items = root.optJSONArray("subject_collection_items");
            if (items == null) items = root.optJSONArray("items");
            if (items == null) return out;
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < items.length(); i++) {
                JSONObject item = items.optJSONObject(i);
                if (item == null) continue;
                String title = HotTitleCatalog.cleanHotTitle(item.optString("title", ""));
                if (title.isEmpty() || !seen.add(title)) continue;

                Cms.Video v = new Cms.Video();
                String id = item.optString("id", "").trim();
                v.id = id.isEmpty() ? ("curated:" + idPrefix + i) : ("curated:" + id);
                v.doubanId = id.matches("^\\d{5,12}$") ? id : "";
                v.title = title;

                JSONObject pic = item.optJSONObject("pic");
                if (pic != null) {
                    String large = pic.optString("large", "").trim();
                    String normal = pic.optString("normal", "").trim();
                    v.poster = !large.isEmpty() ? large : normal;
                }
                if (v.poster == null || v.poster.isEmpty()) {
                    Object coverObj = item.opt("cover");
                    if (coverObj instanceof JSONObject) {
                        v.poster = ((JSONObject) coverObj).optString("url", "").trim();
                    } else if (coverObj instanceof String) {
                        v.poster = ((String) coverObj).trim();
                    }
                }
                v.poster = normalizeDoubanImageUrl(v.poster, false);

                JSONArray photos = item.optJSONArray("photos");
                if (photos != null) {
                    for (int pIdx = 0; pIdx < photos.length(); pIdx++) {
                        Object entry = photos.opt(pIdx);
                        String rawPhoto = "";
                        if (entry instanceof String) {
                            rawPhoto = ((String) entry).trim();
                        } else if (entry instanceof JSONObject) {
                            JSONObject pObj = (JSONObject) entry;
                            rawPhoto = pObj.optString("url", "").trim();
                            if (rawPhoto.isEmpty()) {
                                JSONObject pImg = pObj.optJSONObject("image");
                                if (pImg != null) {
                                    JSONObject pLarge = pImg.optJSONObject("large");
                                    if (pLarge == null) pLarge = pImg.optJSONObject("normal");
                                    if (pLarge != null) {
                                        rawPhoto = pLarge.optString("url", "").trim();
                                    }
                                }
                            }
                        }
                        if (!rawPhoto.isEmpty()) {
                            v.backdrop = normalizeDoubanImageUrl(rawPhoto, true);
                            break;
                        }
                    }
                }

                JSONObject rating = item.optJSONObject("rating");
                if (rating != null) {
                    double val = rating.optDouble("value", 0.0);
                    if (val > 0.5 && val < 9.95) {
                        v.doubanScore = String.format(Locale.US, "%.1f", val);
                    }
                }

                String cardSub = item.optString("card_subtitle", "").trim();
                String year = item.optString("year", "").trim();
                if (year.isEmpty() && !cardSub.isEmpty()) {
                    Matcher ym = YEAR_PATTERN.matcher(cardSub);
                    if (ym.find()) year = ym.group(1);
                }
                v.year = year;

                if (!cardSub.isEmpty()) {
                    String[] parts = cardSub.split("\\s*/\\s*");
                    int offset = 0;
                    if (parts.length > 0 && YEAR_PATTERN.matcher(parts[0].trim()).matches()) {
                        offset = 1;
                    }
                    if (parts.length > offset) {
                        v.area = deduplicateMetadataSegment(parts[offset], " / ", 2);
                    }
                    if (parts.length > offset + 1) {
                        v.genre = deduplicateMetadataSegment(parts[offset + 1], " ", 3);
                    }
                    if (parts.length > offset + 2) {
                        v.actor = parts[offset + 2].trim();
                    }
                }
                String desc = item.optString("description", "").trim();
                if (desc.isEmpty()) {
                    String info = item.optString("info", "").trim();
                    if (!info.isEmpty() && !looksLikeMetadataSubtitle(info)) {
                        desc = info;
                    }
                }
                if (looksLikeMetadataSubtitle(desc)) {
                    desc = "";
                }
                v.description = desc;

                String episodesInfo = item.optString("episodes_info", "").trim();
                if (!episodesInfo.isEmpty()) {
                    v.remarks = episodesInfo;
                } else if (v.doubanScore != null && !v.doubanScore.isEmpty()) {
                    v.remarks = "豆瓣 " + v.doubanScore;
                } else {
                    v.remarks = defaultRemark;
                }
                v.tag = isMovie ? TAG_MOVIE : safeTag;
                out.add(v);
            }
        } catch (Throwable ignored) {
        }
        return out;
    }

    static String deduplicateMetadataSegment(String raw, String sep, int maxItems) {
        if (raw == null || raw.trim().isEmpty()) return "";
        String[] tokens = raw.trim().split("[,，、/|;；\\s]+");
        java.util.LinkedHashSet<String> seen = new java.util.LinkedHashSet<>();
        StringBuilder out = new StringBuilder();
        int count = 0;
        for (String token : tokens) {
            String clean = token.trim();
            if (clean.isEmpty()) continue;
            if (!seen.add(ImmersivePoster.normalizeFactTokenKey(clean))) continue;
            if (out.length() > 0) out.append(sep);
            out.append(clean);
            if (++count >= maxItems) break;
        }
        return out.toString();
    }

    /**
     * Detects Douban's {@code card_subtitle} metadata strings (e.g. "2025 / 中国大陆 / 古装 权谋 / 演员")
     * so they are never shown a second time as synopsis below the metadata badges.
     */
    static boolean looksLikeMetadataSubtitle(String text) {
        if (text == null) return false;
        String trimmed = text.trim();
        if (trimmed.isEmpty()) return false;
        String[] slashes = trimmed.split("\\s*/\\s*");
        if (slashes.length >= 3 && trimmed.length() <= 140) {
            if (YEAR_PATTERN.matcher(slashes[0].trim()).matches()) {
                return true;
            }
            if (!trimmed.contains("。") && !trimmed.contains("！") && !trimmed.contains("？")) {
                return true;
            }
        }
        return false;
    }

    static Catalog buildCatalog(List<Cms.Video> dramas, List<Cms.Video> movies, boolean live) {
        return buildCatalog(
                dramas, movies, Collections.emptyList(), Collections.emptyList(), live, false);
    }

    static Catalog buildCatalog(
            List<Cms.Video> dramas, List<Cms.Video> movies, boolean live, boolean stale) {
        return buildCatalog(
                dramas, movies, Collections.emptyList(), Collections.emptyList(), live, stale);
    }

    static Catalog buildCatalog(
            List<Cms.Video> dramas,
            List<Cms.Video> movies,
            List<Cms.Video> anime,
            List<Cms.Video> variety,
            boolean live,
            boolean stale) {
        List<Cms.Video> safeDramas = dramas == null ? Collections.emptyList() : dramas;
        List<Cms.Video> safeMovies = movies == null ? Collections.emptyList() : movies;
        List<Cms.Video> safeAnime = anime == null ? Collections.emptyList() : anime;
        List<Cms.Video> safeVariety = variety == null ? Collections.emptyList() : variety;
        boolean hasAllFour = !safeAnime.isEmpty() || !safeVariety.isEmpty();
        int maxHero = hasAllFour ? 8 : 6;
        List<List<Cms.Video>> buckets =
                hasAllFour
                        ? Arrays.asList(safeMovies, safeDramas, safeAnime, safeVariety)
                        : Arrays.asList(safeDramas, safeMovies);
        List<Cms.Video> hero = new ArrayList<>(maxHero);
        Set<String> seenHero = new LinkedHashSet<>();
        int[] ptr = new int[buckets.size()];
        boolean progressed = true;
        while (hero.size() < maxHero && progressed) {
            progressed = false;
            for (int b = 0; b < buckets.size() && hero.size() < maxHero; b++) {
                List<Cms.Video> bucket = buckets.get(b);
                while (ptr[b] < bucket.size()) {
                    Cms.Video cand = bucket.get(ptr[b]++);
                    if (cand == null || cand.title == null) continue;
                    String key = normalizeTitleForMatch(cand.title);
                    if (!key.isEmpty() && seenHero.add(key)) {
                        hero.add(cand);
                        progressed = true;
                        break;
                    }
                }
            }
        }
        return new Catalog(hero, safeDramas, safeMovies, safeAnime, safeVariety, live, stale);
    }

    static boolean sameCatalogVisuals(Catalog a, Catalog b) {
        if (a == b) return true;
        if (a == null || b == null) return false;
        return sameVideoListVisuals(a.hero, b.hero)
                && sameVideoListVisuals(a.hotDramas, b.hotDramas)
                && sameVideoListVisuals(a.hotMovies, b.hotMovies)
                && sameVideoListVisuals(a.hotAnime, b.hotAnime)
                && sameVideoListVisuals(a.hotVariety, b.hotVariety);
    }

    private static boolean sameVideoListVisuals(List<Cms.Video> a, List<Cms.Video> b) {
        if (a == b) return true;
        if (a == null || b == null || a.size() != b.size()) return false;
        for (int i = 0; i < a.size(); i++) {
            Cms.Video va = a.get(i);
            Cms.Video vb = b.get(i);
            if (va == vb) continue;
            if (va == null || vb == null) return false;
            String ta = va.title == null ? "" : va.title;
            String tb = vb.title == null ? "" : vb.title;
            String pa = va.poster == null ? "" : va.poster;
            String pb = vb.poster == null ? "" : vb.poster;
            String ba = va.backdrop == null ? "" : va.backdrop;
            String bb = vb.backdrop == null ? "" : vb.backdrop;
            if (!ta.equals(tb) || !pa.equals(pb) || !ba.equals(bb)) return false;
        }
        return true;
    }

    /** Normalized title key for matching curated titles against user-added CMS sources. */
    static String normalizeTitleForMatch(String raw) {
        if (raw == null) return "";
        String s = raw.trim().toLowerCase(Locale.ROOT);
        s = s.replaceAll("[\\[(（【][^\\])）】]{0,18}[\\])）】]", " ");
        s =
                s.replaceAll(
                        "(?i)\\b(4k|2160p|1080p|720p|hdr|dv|web-dl|bluray|remux|hd|tc|ts)\\b", " ");
        s = s.replaceAll("[\\s·・:：\\-_—~!！?？,，.。'\"《》<>]+", "");
        return s;
    }

    static int extractSeasonNumber(String title) {
        if (title == null || title.isEmpty()) return 0;
        Matcher cn = SEASON_CN_PATTERN.matcher(title);
        if (cn.find()) {
            String token = cn.group(1);
            switch (token) {
                case "一":
                    return 1;
                case "二":
                    return 2;
                case "三":
                    return 3;
                case "四":
                    return 4;
                case "五":
                    return 5;
                case "六":
                    return 6;
                case "七":
                    return 7;
                case "八":
                    return 8;
                case "九":
                    return 9;
                case "十":
                    return 10;
                default:
                    try {
                        return Integer.parseInt(token);
                    } catch (NumberFormatException ignored) {
                    }
            }
        }
        Matcher en = SEASON_EN_PATTERN.matcher(title);
        if (en.find()) {
            try {
                return Integer.parseInt(en.group(1));
            } catch (NumberFormatException ignored) {
            }
        }
        return 0;
    }

    static int extractYearInt(String raw) {
        if (raw == null || raw.isEmpty()) return 0;
        Matcher m = YEAR_PATTERN.matcher(raw);
        if (m.find()) {
            try {
                return Integer.parseInt(m.group(1));
            } catch (NumberFormatException ignored) {
            }
        }
        return 0;
    }

    /**
     * Scores how well a search result from a user-added source matches a curated title. Returns a
     * score <= 0 if the candidate does not plausibly match.
     */
    static int scoreSourceMatch(Cms.Video target, Cms.Video candidate) {
        if (target == null || candidate == null) return -100;
        if (ListingRoute.isRedirect(candidate.action, candidate.tag, candidate.id)) return -100;
        String tNorm = normalizeTitleForMatch(target.title);
        String cNorm = normalizeTitleForMatch(candidate.title);
        if (tNorm.isEmpty() || cNorm.isEmpty()) return -100;

        int score = 0;
        if (tNorm.equals(cNorm)) {
            score += 100;
        } else if (cNorm.startsWith(tNorm) || tNorm.startsWith(cNorm)) {
            int diff = Math.abs(cNorm.length() - tNorm.length());
            score += Math.max(40, 78 - diff * 5);
        } else if (cNorm.contains(tNorm)) {
            int diff = cNorm.length() - tNorm.length();
            score += Math.max(20, 60 - diff * 4);
        } else {
            return -50;
        }

        int tSeason = extractSeasonNumber(target.title);
        int cSeason = extractSeasonNumber(candidate.title);
        if (tSeason > 0 && cSeason > 0) {
            score += (tSeason == cSeason) ? 25 : -70;
        } else if (tSeason > 1 && cSeason == 0) {
            score -= 35;
        } else if (tSeason == 0 && cSeason > 1) {
            score -= 35;
        }

        int tYear = extractYearInt(target.year);
        int cYear = extractYearInt(candidate.year);
        if (tYear > 0 && cYear > 0) {
            int gap = Math.abs(tYear - cYear);
            if (gap == 0) score += 20;
            else if (gap == 1) score += 8;
            else if (gap >= 3) score -= 24;
        }

        String rem = (candidate.remarks == null ? "" : candidate.remarks).toUpperCase(Locale.ROOT);
        if (rem.contains("4K")
                || rem.contains("2160")
                || rem.contains("原画")
                || rem.contains("HDR")) {
            score += 10;
        } else if (rem.contains("1080") || rem.contains("蓝光") || rem.contains("高清")) {
            score += 4;
        }
        return score;
    }

    private static Cms.Video makeSeed(
            String id,
            String title,
            String year,
            String area,
            String genre,
            String score,
            String desc,
            String tag) {
        Cms.Video v = new Cms.Video();
        v.id = id;
        v.title = title;
        v.year = year;
        v.area = area;
        v.genre = genre;
        v.doubanScore = score;
        String fallbackRemark =
                TAG_MOVIE.equals(tag)
                        ? "热门电影"
                        : TAG_ANIME.equals(tag)
                                ? "热门动漫"
                                : TAG_VARIETY.equals(tag) ? "热门综艺" : "近期热剧";
        v.remarks = score != null && !score.isEmpty() ? ("豆瓣 " + score) : fallbackRemark;
        v.description = desc;
        v.tag = tag;
        return v;
    }

    private static Cms.Video makeSeed(
            String id,
            String title,
            String year,
            String area,
            String genre,
            String score,
            String desc,
            boolean movie) {
        return makeSeed(id, title, year, area, genre, score, desc, movie ? TAG_MOVIE : TAG_DRAMA);
    }

    static List<Cms.Video> seedDramas() {
        List<Cms.Video> list = new ArrayList<>();
        list.add(
                makeSeed(
                        "curated:seed:t1",
                        "漫长的季节",
                        "2023",
                        "中国大陆",
                        "剧情 / 悬疑",
                        "9.4",
                        "小城桦林跨越二十年的命运纠葛，几位老友在秋天重新追寻尘封真相。",
                        false));
        list.add(
                makeSeed(
                        "curated:seed:t2",
                        "山花烂漫时",
                        "2024",
                        "中国大陆",
                        "剧情 / 传记",
                        "9.6",
                        "根据张桂梅校长真实事迹改编，讲述大山深处创办免费女子高中的动人故事。",
                        false));
        list.add(
                makeSeed(
                        "curated:seed:t3",
                        "我的阿勒泰",
                        "2024",
                        "中国大陆",
                        "剧情 / 治愈",
                        "8.9",
                        "生长在阿勒泰的汉族少女与牧民少年在辽阔草原间寻找自我与远方。",
                        false));
        list.add(
                makeSeed(
                        "curated:seed:t4",
                        "繁花",
                        "2023",
                        "中国大陆",
                        "剧情 / 爱情",
                        "8.7",
                        "九十年代初上海黄河路商海沉浮，阿宝在时代浪潮中历经风华与起伏。",
                        false));
        list.add(
                makeSeed(
                        "curated:seed:t5",
                        "唐朝诡事录之西行",
                        "2024",
                        "中国大陆",
                        "古装 / 悬疑",
                        "8.6",
                        "卢凌风与苏无名一行西行探案，揭开大唐盛世之下层层诡谲迷案。",
                        false));
        list.add(
                makeSeed(
                        "curated:seed:t6",
                        "三体",
                        "2023",
                        "中国大陆",
                        "科幻 / 悬疑",
                        "8.7",
                        "纳米科学家汪淼与刑警史强联手调查科学界异象，揭开外星文明降临危机。",
                        false));
        return list;
    }

    static List<Cms.Video> seedMovies() {
        List<Cms.Video> list = new ArrayList<>();
        list.add(
                makeSeed(
                        "curated:seed:m1",
                        "奥本海默",
                        "2023",
                        "美国",
                        "剧情 / 传记 / 历史",
                        "8.8",
                        "克里斯托弗·诺兰执导，聚焦理论物理学家奥本海默主导曼哈顿计划的人生抉择。",
                        true));
        list.add(
                makeSeed(
                        "curated:seed:m2",
                        "沙丘2",
                        "2024",
                        "美国",
                        "科幻 / 冒险 / 动作",
                        "8.2",
                        "保罗·厄崔迪与弗雷曼人联手反击哈克南家族，在命运与复仇之间做出抉择。",
                        true));
        list.add(
                makeSeed(
                        "curated:seed:m3",
                        "星际穿越",
                        "2014",
                        "美国",
                        "科幻 / 冒险 / 剧情",
                        "9.4",
                        "穿越虫洞的深空远征，父爱与时间相对论交织的太空史诗。",
                        true));
        list.add(
                makeSeed(
                        "curated:seed:m4",
                        "周处除三害",
                        "2023",
                        "中国台湾",
                        "动作 / 犯罪",
                        "8.1",
                        "通缉犯陈桂林决心在生命最后阶段清除榜上头号与二号恶徒。",
                        true));
        list.add(
                makeSeed(
                        "curated:seed:m5",
                        "流浪地球2",
                        "2023",
                        "中国大陆",
                        "科幻 / 冒险 / 灾难",
                        "8.3",
                        "太阳危机初现，人类启动移山计划与数字生命之争的前传史诗。",
                        true));
        list.add(
                makeSeed(
                        "curated:seed:m6",
                        "荒野机器人",
                        "2024",
                        "美国",
                        "动画 / 科幻 / 冒险",
                        "8.0",
                        "流落荒岛的机器人萝斯学会适应自然并抚养一只孤儿雏雁。",
                        true));
        return list;
    }

    static List<Cms.Video> seedAnime() {
        List<Cms.Video> list = new ArrayList<>();
        list.add(
                makeSeed(
                        "curated:seed:a1",
                        "葬送的芙莉莲",
                        "2023",
                        "日本",
                        "动画 / 奇幻 / 冒险",
                        "9.5",
                        "勇者小队击败魔王之后，长生的精灵魔法使踏上重新理解时间与离别的旅程。",
                        TAG_ANIME));
        list.add(
                makeSeed(
                        "curated:seed:a2",
                        "凡人修仙传",
                        "2020",
                        "中国大陆",
                        "动画 / 奇幻 / 武侠",
                        "9.3",
                        "资质平庸的少年韩立步入修仙世界，凭谨慎与机智在险恶江湖步步成长。",
                        TAG_ANIME));
        list.add(
                makeSeed(
                        "curated:seed:a3",
                        "赛博朋克：边缘行者",
                        "2022",
                        "日本 / 美国",
                        "动画 / 科幻 / 动作",
                        "9.0",
                        "夜之城底层少年大卫在义体改造与黑帮暗潮中拼命燃烧自己的赛博传奇。",
                        TAG_ANIME));
        list.add(
                makeSeed(
                        "curated:seed:a4",
                        "双城之战",
                        "2021",
                        "美国 / 法国",
                        "动画 / 动作 / 奇幻",
                        "9.0",
                        "皮尔特沃夫与祖安双城裂痕加深，蔚与金克丝在宿命风暴中走向对立。",
                        TAG_ANIME));
        return list;
    }

    static List<Cms.Video> seedVariety() {
        List<Cms.Video> list = new ArrayList<>();
        list.add(
                makeSeed(
                        "curated:seed:v1",
                        "现在就出发",
                        "2024",
                        "中国大陆",
                        "真人秀 / 喜剧",
                        "8.2",
                        "老友集结出发自然秘境，在轻松搞笑的互动与游戏挑战中享受治愈旅途。",
                        TAG_VARIETY));
        list.add(
                makeSeed(
                        "curated:seed:v2",
                        "大侦探",
                        "2024",
                        "中国大陆",
                        "悬疑 / 真人秀",
                        "8.6",
                        "高能实景搜证与烧脑剧本推理，众玩家在反转迷案中抽丝剥茧寻找真相。",
                        TAG_VARIETY));
        list.add(
                makeSeed(
                        "curated:seed:v3",
                        "魔鬼的计谋",
                        "2023",
                        "韩国",
                        "真人秀 / 益智",
                        "8.7",
                        "十二位高智商参赛者同场博弈七日，在策略联盟与心理战中角逐终极胜者。",
                        TAG_VARIETY));
        list.add(
                makeSeed(
                        "curated:seed:v4",
                        "地球娱乐室",
                        "2023",
                        "韩国",
                        "真人秀 / 喜剧",
                        "9.3",
                        "四位活力成员奔赴异国追捕月球玉兔，全员爆笑整活停不下来。",
                        TAG_VARIETY));
        return list;
    }

    static Catalog readDiskCache(File file, long now, boolean allowStale) {
        if (file == null || !file.isFile() || file.length() > 2 * 1024 * 1024) return null;
        try (InputStream in = new FileInputStream(file);
                ByteArrayOutputStream bos = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) != -1) bos.write(buf, 0, n);
            JSONObject obj = new JSONObject(new String(bos.toByteArray(), StandardCharsets.UTF_8));
            long savedAt = obj.optLong("savedAt", 0L);
            long age = savedAt > 0L ? (now - savedAt) : Long.MAX_VALUE;
            boolean expired = savedAt <= 0L || age >= CACHE_TTL_MS;
            if (expired && (!allowStale || age < 0L || age >= STALE_CACHE_MAX_AGE_MS)) {
                return null;
            }
            List<Cms.Video> dramas = readVideosArray(obj.optJSONArray("dramas"));
            List<Cms.Video> movies = readVideosArray(obj.optJSONArray("movies"));
            List<Cms.Video> anime = readVideosArray(obj.optJSONArray("anime"));
            List<Cms.Video> variety = readVideosArray(obj.optJSONArray("variety"));
            if (dramas.isEmpty() && movies.isEmpty() && anime.isEmpty() && variety.isEmpty()) {
                return null;
            }
            boolean missingNewCategories = anime.isEmpty() || variety.isEmpty();
            return buildCatalog(
                    dramas.isEmpty() ? seedDramas() : dramas,
                    movies.isEmpty() ? seedMovies() : movies,
                    anime.isEmpty() ? seedAnime() : anime,
                    variety.isEmpty() ? seedVariety() : variety,
                    true,
                    expired || missingNewCategories);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static List<Cms.Video> readVideosArray(JSONArray arr) {
        List<Cms.Video> out = new ArrayList<>();
        if (arr == null) return out;
        for (int i = 0; i < arr.length(); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o == null) continue;
            Cms.Video v = new Cms.Video();
            v.id = o.optString("id", "");
            v.doubanId = o.optString("doubanId", "");
            v.title = o.optString("title", "");
            v.poster = normalizeDoubanImageUrl(o.optString("poster", ""), false);
            v.backdrop = normalizeDoubanImageUrl(o.optString("backdrop", ""), true);
            v.year = o.optString("year", "");
            v.area = o.optString("area", "");
            v.genre = o.optString("genre", "");
            v.actor = o.optString("actor", "");
            v.doubanScore = o.optString("doubanScore", "");
            v.remarks = o.optString("remarks", "");
            v.description = o.optString("description", "");
            v.tag = o.optString("tag", "");
            if (!v.title.isEmpty()) out.add(v);
        }
        return out;
    }

    private static void writeDiskCache(
            File file,
            List<Cms.Video> dramas,
            List<Cms.Video> movies,
            List<Cms.Video> anime,
            List<Cms.Video> variety,
            long savedAt) {
        if (file == null) return;
        try {
            JSONObject obj = new JSONObject();
            obj.put("savedAt", savedAt);
            obj.put("dramas", toJsonArray(dramas));
            obj.put("movies", toJsonArray(movies));
            obj.put("anime", toJsonArray(anime));
            obj.put("variety", toJsonArray(variety));
            try (FileOutputStream fos = new FileOutputStream(file)) {
                fos.write(obj.toString().getBytes(StandardCharsets.UTF_8));
            }
        } catch (Throwable ignored) {
        }
    }

    private static JSONArray toJsonArray(List<Cms.Video> list) {
        JSONArray arr = new JSONArray();
        if (list == null) return arr;
        for (Cms.Video v : list) {
            try {
                JSONObject o = new JSONObject();
                o.put("id", v.id == null ? "" : v.id);
                o.put("doubanId", v.doubanId == null ? "" : v.doubanId);
                o.put("title", v.title == null ? "" : v.title);
                o.put("poster", v.poster == null ? "" : v.poster);
                o.put("backdrop", v.backdrop == null ? "" : v.backdrop);
                o.put("year", v.year == null ? "" : v.year);
                o.put("area", v.area == null ? "" : v.area);
                o.put("genre", v.genre == null ? "" : v.genre);
                o.put("actor", v.actor == null ? "" : v.actor);
                o.put("doubanScore", v.doubanScore == null ? "" : v.doubanScore);
                o.put("remarks", v.remarks == null ? "" : v.remarks);
                o.put("description", v.description == null ? "" : v.description);
                o.put("tag", v.tag == null ? "" : v.tag);
                arr.put(o);
            } catch (Throwable ignored) {
            }
        }
        return arr;
    }

    private static String httpGet(String urlStr, String referer) {
        java.util.Map<String, String> headers = new java.util.LinkedHashMap<>();
        headers.put(
                "User-Agent",
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1");
        headers.put("Accept", "application/json, */*");
        headers.put("Accept-Language", "zh-CN,zh;q=0.9");
        if (urlStr != null && urlStr.contains("douban.com")) {
            headers.put("Cookie", "bid=" + SESSION_BID);
        }
        if (referer != null && !referer.isEmpty()) {
            headers.put("Referer", referer);
        }
        return TvArtworkHttp.getText(urlStr, headers, 2000, 2600, 1024 * 1024);
    }
}
