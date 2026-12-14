package com.pilipala.marcomovie;

import android.content.SharedPreferences;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.URI;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509TrustManager;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * User-configured TMDB v3 metadata/artwork client + TheIntroDB automatic intro/outro timestamp
 * lookup. Supports custom API/image reverse proxies and disk caching; zero built-in keys.
 */
final class TmdbService {
    interface Callback<T> {
        void onResult(T value);
    }

    static final class MediaCard {
        final int tmdbId;
        final boolean isTv;
        final String title;
        final String posterUrl;
        final String backdropUrl;
        final String year;
        final double rating;
        final String overview;

        MediaCard(
                int tmdbId,
                boolean isTv,
                String title,
                String posterUrl,
                String backdropUrl,
                String year,
                double rating,
                String overview) {
            this.tmdbId = tmdbId;
            this.isTv = isTv;
            this.title = title;
            this.posterUrl = posterUrl;
            this.backdropUrl = backdropUrl;
            this.year = year;
            this.rating = rating;
            this.overview = overview;
        }
    }

    static final class DiscoveryFeed {
        final List<MediaCard> trending = new ArrayList<>();
        final List<MediaCard> popularMovies = new ArrayList<>();
        final List<MediaCard> popularTv = new ArrayList<>();
        final List<MediaCard> topRated = new ArrayList<>();
    }

    static final class EpisodeStill {
        final int episodeNumber;
        final String name;
        final String overview;
        final String stillUrl;
        final String airDate;
        final int runtimeMinutes;

        EpisodeStill(
                int episodeNumber,
                String name,
                String overview,
                String stillUrl,
                String airDate,
                int runtimeMinutes) {
            this.episodeNumber = episodeNumber;
            this.name = name;
            this.overview = overview;
            this.stillUrl = stillUrl;
            this.airDate = airDate;
            this.runtimeMinutes = runtimeMinutes;
        }
    }

    static final class EnrichedMeta {
        final int tmdbId;
        final boolean isTv;
        final String title;
        final String originalTitle;
        final String originalLanguage;
        final List<String> originCountries;
        final String overview;
        final String posterUrl;
        final String backdropUrl;
        final double voteAverage;
        final String releaseYear;
        final String genres;
        final String castLine;
        final Map<Integer, EpisodeStill> episodes = new HashMap<>();

        EnrichedMeta(
                int tmdbId,
                boolean isTv,
                String title,
                String overview,
                String posterUrl,
                String backdropUrl,
                double voteAverage,
                String releaseYear,
                String genres,
                String castLine) {
            this(
                    tmdbId,
                    isTv,
                    title,
                    "",
                    "",
                    Collections.<String>emptyList(),
                    overview,
                    posterUrl,
                    backdropUrl,
                    voteAverage,
                    releaseYear,
                    genres,
                    castLine);
        }

        EnrichedMeta(
                int tmdbId,
                boolean isTv,
                String title,
                String originalTitle,
                String originalLanguage,
                List<String> originCountries,
                String overview,
                String posterUrl,
                String backdropUrl,
                double voteAverage,
                String releaseYear,
                String genres,
                String castLine) {
            this.tmdbId = tmdbId;
            this.isTv = isTv;
            this.title = title;
            this.originalTitle = originalTitle == null ? "" : originalTitle;
            this.originalLanguage = originalLanguage == null ? "" : originalLanguage;
            this.originCountries =
                    originCountries == null || originCountries.isEmpty()
                            ? Collections.<String>emptyList()
                            : Collections.unmodifiableList(new ArrayList<>(originCountries));
            this.overview = overview;
            this.posterUrl = posterUrl;
            this.backdropUrl = backdropUrl;
            this.voteAverage = voteAverage;
            this.releaseYear = releaseYear;
            this.genres = genres;
            this.castLine = castLine;
        }
    }

    /** One millisecond interval from TheIntroDB ({@code endMs < 0} means open-ended to EOF). */
    static final class TimeRange {
        final long startMs;
        final long endMs;

        TimeRange(long startMs, long endMs) {
            this.startMs = startMs;
            this.endMs = endMs;
        }
    }

    static final class IntroTimestamps {
        final List<TimeRange> intros;
        final List<TimeRange> credits;
        final int introStartSec;
        final int introEndSec;
        final int outroStartSec;

        IntroTimestamps(int introStartSec, int introEndSec, int outroStartSec) {
            List<TimeRange> iList = new ArrayList<>();
            if (introEndSec > Math.max(0, introStartSec)) {
                iList.add(new TimeRange(Math.max(0, introStartSec) * 1000L, introEndSec * 1000L));
            }
            List<TimeRange> cList = new ArrayList<>();
            if (outroStartSec > 0) {
                cList.add(new TimeRange(outroStartSec * 1000L, -1L));
            }
            this.intros = Collections.unmodifiableList(iList);
            this.credits = Collections.unmodifiableList(cList);
            this.introStartSec = introStartSec;
            this.introEndSec = introEndSec;
            this.outroStartSec = outroStartSec;
        }

        IntroTimestamps(List<TimeRange> intros, List<TimeRange> credits) {
            List<TimeRange> cleanIntros =
                    intros == null ? new ArrayList<TimeRange>() : new ArrayList<>(intros);
            List<TimeRange> cleanCredits =
                    credits == null ? new ArrayList<TimeRange>() : new ArrayList<>(credits);
            this.intros = Collections.unmodifiableList(cleanIntros);
            this.credits = Collections.unmodifiableList(cleanCredits);
            if (!this.intros.isEmpty()) {
                TimeRange first = this.intros.get(0);
                this.introStartSec = (int) Math.max(0L, first.startMs / 1000L);
                this.introEndSec = (int) Math.max(0L, first.endMs / 1000L);
            } else {
                this.introStartSec = -1;
                this.introEndSec = -1;
            }
            if (!this.credits.isEmpty()) {
                this.outroStartSec = (int) Math.max(0L, this.credits.get(0).startMs / 1000L);
            } else {
                this.outroStartSec = -1;
            }
        }

        boolean isEmpty() {
            return intros.isEmpty() && credits.isEmpty();
        }
    }

    static final String DEFAULT_API_BASE = "https://api.themoviedb.org/3";
    static final String DEFAULT_IMAGE_BASE = "https://image.tmdb.org/t/p";

    private TmdbService() {}

    static boolean isConfigured(MainActivity a) {
        if (a == null || a.isTvDevice()) return false;
        if (!a.mobilePrefs().getBoolean(Prefs.TMDB_ENABLED, true)) return false;
        String key = a.secretsPrefs().getString(Prefs.SECRET_TMDB_API_KEY, "").trim();
        return !key.isEmpty();
    }

    static boolean isAllowedForArtwork(MainActivity a) {
        return a != null && !a.privateMode && isConfigured(a);
    }

    static JSONObject fetchImagesJsonSync(MainActivity a, int tmdbId, boolean isTv) {
        if (!isAllowedForArtwork(a) || tmdbId <= 0) return null;
        try {
            String prefLang = a.mobilePrefs().getString(Prefs.TMDB_LANGUAGE, "zh-CN");
            StringBuilder langs = new StringBuilder("zh,zh-CN,zh-TW,zh-HK,cn,en,ja,null");
            if (prefLang != null && !prefLang.trim().isEmpty()) {
                String clean = prefLang.trim();
                String shortIso =
                        clean.contains("-") ? clean.substring(0, clean.indexOf('-')) : clean;
                if (!langs.toString().contains(clean)) {
                    langs.append(',').append(URLEncoder.encode(clean, "UTF-8"));
                }
                if (!shortIso.isEmpty() && !langs.toString().contains(shortIso)) {
                    langs.append(',').append(URLEncoder.encode(shortIso, "UTF-8"));
                }
            }
            String path =
                    (isTv ? "/tv/" : "/movie/")
                            + tmdbId
                            + "/images?include_image_language="
                            + langs;
            return getJson(a, path, 86400_000L);
        } catch (Exception e) {
            AppLog.w("TmdbService", "fetchImagesJsonSync failed", e);
            return null;
        }
    }

    static JSONObject searchMultiSync(MainActivity a, String query) {
        if (!isAllowedForArtwork(a) || query == null || query.trim().isEmpty()) return null;
        try {
            String lang = a.mobilePrefs().getString(Prefs.TMDB_LANGUAGE, "zh-CN");
            String safeLang = (lang == null || lang.trim().isEmpty()) ? "zh-CN" : lang.trim();
            String path =
                    "/search/multi?language="
                            + URLEncoder.encode(safeLang, "UTF-8")
                            + "&include_adult=false&query="
                            + URLEncoder.encode(query.trim(), "UTF-8");
            return getJson(a, path, 86400_000L);
        } catch (Exception e) {
            AppLog.w("TmdbService", "searchMultiSync failed", e);
            return null;
        }
    }

    /**
     * Normalizes a user-supplied TMDB API or image reverse proxy base URL (parity with TV edition):
     * auto-prepends "https://" when omitted, strips trailing slashes, and rejects invalid
     * schemes or malformed hosts. Returns {@code ""} for blank or invalid inputs.
     */
    static String normalizeProxyBase(String raw) {
        if (raw == null) return "";
        String s = raw.trim();
        if (s.isEmpty() || s.length() > 512) return "";
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c <= 0x20 || c == 0x7f) return "";
        }
        String lower = s.toLowerCase(Locale.ROOT);
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            if (s.contains("://")) return "";
            s = "https://" + s;
        }
        while (s.endsWith("/")) s = s.substring(0, s.length() - 1);
        try {
            URI uri = URI.create(s);
            String host = uri.getHost();
            if (host == null || host.trim().isEmpty()) return "";
            return s;
        } catch (Exception ignored) {
            return "";
        }
    }

    /** Returns an error message if a non-blank proxy input is malformed, or {@code null} if valid. */
    static String validateProxyInput(String raw) {
        if (raw == null || raw.trim().isEmpty()) return null;
        return normalizeProxyBase(raw).isEmpty() ? "请输入有效的 http(s) 反代域名或地址" : null;
    }

    static String buildApiBase(String customApiProxy) {
        String proxy = normalizeProxyBase(customApiProxy);
        if (proxy.isEmpty()) return DEFAULT_API_BASE;
        if (proxy.endsWith("/3")) return proxy;
        return proxy + "/3";
    }

    static String buildImageBase(String customImageProxy) {
        String proxy = normalizeProxyBase(customImageProxy);
        if (proxy.isEmpty()) return DEFAULT_IMAGE_BASE;
        if (proxy.endsWith("/t/p") || proxy.contains("/t/p/")) return proxy;
        return proxy + "/t/p";
    }

    static String getApiProxy(MainActivity a) {
        if (a == null) return "";
        return normalizeProxyBase(a.mobilePrefs().getString(Prefs.TMDB_API_PROXY, ""));
    }

    static String getImageProxy(MainActivity a) {
        if (a == null) return "";
        return normalizeProxyBase(a.mobilePrefs().getString(Prefs.TMDB_IMAGE_PROXY, ""));
    }

    static String apiBase(MainActivity a) {
        return buildApiBase(getApiProxy(a));
    }

    static String imageUrl(MainActivity a, String path, String size) {
        if (path == null || path.isEmpty() || "null".equals(path)) return "";
        String base = buildImageBase(getImageProxy(a));
        String sz = (size == null || size.trim().isEmpty()) ? "w500" : size.trim();
        return base + "/" + sz + (path.startsWith("/") ? path : ("/" + path));
    }

    static String rewriteImageUrl(MainActivity a, String rawUrl) {
        return rewriteImageUrlWithProxy(rawUrl, getImageProxy(a));
    }

    static String rewriteImageUrlWithProxy(String rawUrl, String customImageProxy) {
        if (rawUrl == null || rawUrl.isEmpty()) return "";
        String proxy = normalizeProxyBase(customImageProxy);
        if (proxy.isEmpty()) return rawUrl;
        String lower = rawUrl.toLowerCase(Locale.ROOT);
        final String httpsPrefix = "https://image.tmdb.org/t/p";
        final String httpPrefix = "http://image.tmdb.org/t/p";
        String suffix = null;
        if (lower.startsWith(httpsPrefix)) {
            suffix = rawUrl.substring(httpsPrefix.length());
        } else if (lower.startsWith(httpPrefix)) {
            suffix = rawUrl.substring(httpPrefix.length());
        }
        if (suffix == null) return rawUrl;
        return buildImageBase(proxy) + suffix;
    }

    static String statusSummary(MainActivity a) {
        if (a == null) return "未填写";
        String key = a.secretsPrefs().getString(Prefs.SECRET_TMDB_API_KEY, "").trim();
        if (key.isEmpty()) return "未填写";
        boolean enabled = a.mobilePrefs().getBoolean(Prefs.TMDB_ENABLED, true);
        if (!enabled) return "已停用";
        boolean hasProxy = !getApiProxy(a).isEmpty() || !getImageProxy(a).isEmpty();
        return hasProxy ? "已启用 · 已设反代" : "已启用 · 直连(DoH)";
    }

    static boolean isOfficialTmdbHost(String host) {
        if (host == null) return false;
        String h = host.toLowerCase(Locale.ROOT);
        return "api.themoviedb.org".equals(h) || "image.tmdb.org".equals(h);
    }

    /**
     * Tests connectivity against {@code /configuration} using either the supplied custom API proxy
     * or direct official API with built-in DoH. Returns {@code null} on success, or a clear Chinese
     * diagnostic message on failure.
     */
    static String testConnectivity(String rawApiKey, String rawApiProxy) {
        String apiKey = rawApiKey == null ? "" : rawApiKey.trim();
        if (apiKey.isEmpty()) return "请先填写 TMDB API Key 或 Read Access Token";
        String proxyErr = validateProxyInput(rawApiProxy);
        if (proxyErr != null) return proxyErr;
        try {
            String base = buildApiBase(rawApiProxy);
            Map<String, String> headers = new HashMap<>();
            String fullUrl;
            if (apiKey.length() > 64 || apiKey.startsWith("eyJ")) {
                fullUrl = base + "/configuration";
                headers.put("Authorization", "Bearer " + apiKey);
            } else {
                fullUrl = base + "/configuration?api_key=" + URLEncoder.encode(apiKey, "UTF-8");
            }
            String body = httpGet(fullUrl, headers);
            if (body != null
                    && body.contains("\"images\"")
                    && body.contains("\"secure_base_url\"")) {
                return null;
            }
            return "返回数据异常，请检查反代地址是否正确";
        } catch (Exception e) {
            String msg = e.getMessage();
            if (msg != null && msg.contains("HTTP 401")) {
                return "密钥无效或已过期 (HTTP 401)";
            }
            if (msg != null && msg.contains("HTTP 403")) {
                return "访问被拒绝 (HTTP 403)，请检查反代或密钥权限";
            }
            if (msg != null && msg.contains("HTTP 404")) {
                return "反代路径无效 (HTTP 404)，请确认反代指向 TMDB API";
            }
            if (e instanceof java.net.SocketTimeoutException) {
                return "连接超时，建议配置 TMDB 反代域名";
            }
            if (e instanceof java.net.UnknownHostException) {
                return "无法解析域名，请检查网络或反代地址";
            }
            if (e instanceof javax.net.ssl.SSLException) {
                return "安全连接失败 (TLS/SSL)，请检查反代证书或网络";
            }
            return msg == null || msg.trim().isEmpty() ? "连接失败，请检查网络与反代设置" : ("连接失败：" + msg.trim());
        }
    }

    static void fetchDiscoveryAsync(final MainActivity a, final Callback<DiscoveryFeed> callback) {
        if (!isConfigured(a) || callback == null) return;
        final int ticket = a.generation;
        final String lang = a.mobilePrefs().getString(Prefs.TMDB_LANGUAGE, "zh-CN");
        a.worker.execute(
                () -> {
                    try {
                        DiscoveryFeed feed = new DiscoveryFeed();
                        parseCardList(
                                a,
                                getJson(a, "/trending/all/day?language=" + lang, 3600_000L),
                                false,
                                feed.trending);
                        parseCardList(
                                a,
                                getJson(a, "/tv/popular?language=" + lang, 7200_000L),
                                true,
                                feed.popularTv);
                        parseCardList(
                                a,
                                getJson(a, "/movie/popular?language=" + lang, 7200_000L),
                                false,
                                feed.popularMovies);
                        parseCardList(
                                a,
                                getJson(a, "/tv/top_rated?language=" + lang, 14400_000L),
                                true,
                                feed.topRated);
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing() && ticket == a.generation) {
                                        callback.onResult(feed);
                                    }
                                });
                    } catch (Exception e) {
                        AppLog.w("TmdbService", "fetchDiscoveryAsync failed", e);
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing() && ticket == a.generation) {
                                        callback.onResult(null);
                                    }
                                });
                    }
                });
    }

    static void enrichDetailAsync(
            final MainActivity a,
            final String rawTitle,
            final int seasonNumber,
            final Callback<EnrichedMeta> callback) {
        if (a == null
                || a.privateMode
                || !isConfigured(a)
                || rawTitle == null
                || callback == null) {
            return;
        }
        final int ticket = a.generation;
        final SeasonParser.SeasonMeta sMeta = SeasonParser.parseSeasonMeta(rawTitle);
        final String query = EpisodeNameCleaner.cleanSearchTitle(sMeta.baseTitle);
        if (query.isEmpty()) return;
        final int targetSeason = Math.max(1, seasonNumber > 0 ? seasonNumber : sMeta.seasonNumber);
        final String lang = a.mobilePrefs().getString(Prefs.TMDB_LANGUAGE, "zh-CN");
        final String wantYear = MobileClearLogoAudit.extractFourDigitYear(rawTitle);
        final String wantType = (seasonNumber > 1 || sMeta.seasonNumber > 1) ? "tv" : "";

        a.worker.execute(
                () -> {
                    try {
                        String searchPath =
                                "/search/multi?language="
                                        + lang
                                        + "&query="
                                        + URLEncoder.encode(query, "UTF-8");
                        JSONObject searchJson = getJson(a, searchPath, 86400_000L);
                        JSONArray results =
                                searchJson == null ? null : searchJson.optJSONArray("results");
                        if (results == null || results.length() == 0) return;

                        JSONObject hit = null;
                        int bestScore = Integer.MIN_VALUE;
                        for (int i = 0; i < results.length(); i++) {
                            JSONObject item = results.optJSONObject(i);
                            if (item == null) continue;
                            String mediaType = item.optString("media_type", "");
                            if (!"movie".equals(mediaType) && !"tv".equals(mediaType)) continue;
                            boolean itemIsTv = "tv".equals(mediaType);
                            String candTitle = item.optString(itemIsTv ? "name" : "title", "");
                            String candOrig =
                                    item.optString(
                                            itemIsTv ? "original_name" : "original_title", "");
                            String candDate =
                                    item.optString(
                                            itemIsTv ? "first_air_date" : "release_date", "");
                            String candYear = MobileClearLogoAudit.extractFourDigitYear(candDate);
                            int score =
                                    MobileClearLogoAudit.scoreTmdbWorkMatch(
                                            query, wantYear, wantType, candTitle, candOrig,
                                            candYear, mediaType);
                            if (score >= 45 && score > bestScore) {
                                bestScore = score;
                                hit = item;
                            }
                        }
                        if (hit == null) return;

                        boolean isTv = "tv".equals(hit.optString("media_type", "tv"));
                        int id = hit.optInt("id", 0);
                        if (id <= 0) return;

                        JSONObject detail =
                                getJson(
                                        a,
                                        (isTv ? "/tv/" : "/movie/")
                                                + id
                                                + "?language="
                                                + lang
                                                + "&append_to_response=credits",
                                        86400_000L);
                        if (detail == null) detail = hit;

                        String title =
                                detail.optString(
                                        isTv ? "name" : "title",
                                        hit.optString(isTv ? "name" : "title", query));
                        String originalTitle =
                                detail.optString(
                                        isTv ? "original_name" : "original_title",
                                        hit.optString(
                                                isTv ? "original_name" : "original_title", ""));
                        String originalLanguage =
                                detail.optString(
                                        "original_language",
                                        hit.optString("original_language", ""));
                        List<String> originCountries = extractOriginCountries(detail, hit);
                        String overview = detail.optString("overview", "");
                        String poster = imageUrl(a, detail.optString("poster_path", ""), "w500");
                        String backdrop =
                                imageUrl(a, detail.optString("backdrop_path", ""), "w780");
                        double vote = detail.optDouble("vote_average", 0.0);
                        String date =
                                detail.optString(isTv ? "first_air_date" : "release_date", "");
                        String year = date.length() >= 4 ? date.substring(0, 4) : "";

                        StringBuilder genreSb = new StringBuilder();
                        JSONArray genresArr = detail.optJSONArray("genres");
                        if (genresArr != null) {
                            for (int i = 0; i < Math.min(3, genresArr.length()); i++) {
                                String g = genresArr.getJSONObject(i).optString("name", "");
                                if (!g.isEmpty()) {
                                    if (genreSb.length() > 0) genreSb.append(" · ");
                                    genreSb.append(g);
                                }
                            }
                        }

                        StringBuilder castSb = new StringBuilder();
                        JSONObject credits = detail.optJSONObject("credits");
                        JSONArray castArr = credits == null ? null : credits.optJSONArray("cast");
                        if (castArr != null) {
                            for (int i = 0; i < Math.min(5, castArr.length()); i++) {
                                String c = castArr.getJSONObject(i).optString("name", "");
                                if (!c.isEmpty()) {
                                    if (castSb.length() > 0) castSb.append(" / ");
                                    castSb.append(c);
                                }
                            }
                        }

                        final EnrichedMeta meta =
                                new EnrichedMeta(
                                        id,
                                        isTv,
                                        title,
                                        originalTitle,
                                        originalLanguage,
                                        originCountries,
                                        overview,
                                        poster,
                                        backdrop,
                                        vote,
                                        year,
                                        genreSb.toString(),
                                        castSb.toString());

                        if (isTv) {
                            try {
                                JSONObject seasonJson =
                                        getJson(
                                                a,
                                                "/tv/"
                                                        + id
                                                        + "/season/"
                                                        + targetSeason
                                                        + "?language="
                                                        + lang,
                                                86400_000L);
                                JSONArray eps =
                                        seasonJson == null
                                                ? null
                                                : seasonJson.optJSONArray("episodes");
                                if (eps != null) {
                                    for (int i = 0; i < eps.length(); i++) {
                                        JSONObject epObj = eps.optJSONObject(i);
                                        if (epObj == null) continue;
                                        int epNum = epObj.optInt("episode_number", i + 1);
                                        meta.episodes.put(
                                                epNum,
                                                new EpisodeStill(
                                                        epNum,
                                                        epObj.optString("name", ""),
                                                        epObj.optString("overview", ""),
                                                        imageUrl(
                                                                a,
                                                                epObj.optString("still_path", ""),
                                                                "w300"),
                                                        epObj.optString("air_date", ""),
                                                        epObj.optInt("runtime", 0)));
                                    }
                                }
                            } catch (Exception ignored) {
                            }
                        }

                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing() && ticket == a.generation) {
                                        callback.onResult(meta);
                                    }
                                });
                    } catch (Exception e) {
                        AppLog.w("TmdbService", "enrichDetailAsync failed", e);
                    }
                });
    }

    /**
     * Parses TheIntroDB v4 (array-based {@code intro[]}/{@code credits[]} in milliseconds) and
     * legacy v1/v2 single-object responses into normalized millisecond {@link TimeRange} lists.
     *
     * <ul>
     *   <li>{@code intro[]}: {@code start_ms == null} defaults to {@code 0}; {@code end_ms == null}
     *       or {@code end_ms <= start_ms} is skipped (unskippable).
     *   <li>{@code credits[]}: {@code start_ms == null} or {@code <= 0} is skipped; {@code end_ms
     *       == null} means until EOF ({@code -1L}).
     * </ul>
     */
    static IntroTimestamps parseIntroDbResponse(String raw) {
        if (raw == null || raw.trim().isEmpty()) return null;
        try {
            JSONObject obj = new JSONObject(raw);
            String kind = obj.optString("kind", "").trim();
            if (!kind.isEmpty() && !"media".equalsIgnoreCase(kind)) {
                return null;
            }
            List<TimeRange> intros = new ArrayList<>();
            List<TimeRange> credits = new ArrayList<>();

            // Official v4 arrays: intro[], credits[]
            parseRanges(obj.optJSONArray("intro"), true, intros);
            if (intros.isEmpty()) {
                parseSingleRange(obj.optJSONObject("intro"), true, intros);
            }
            parseRanges(obj.optJSONArray("credits"), false, credits);
            if (credits.isEmpty()) {
                parseRanges(obj.optJSONArray("outro"), false, credits);
            }
            if (credits.isEmpty()) {
                parseSingleRange(obj.optJSONObject("credits"), false, credits);
            }
            if (credits.isEmpty()) {
                parseSingleRange(obj.optJSONObject("outro"), false, credits);
            }

            if (intros.isEmpty() && credits.isEmpty()) {
                return null;
            }
            return new IntroTimestamps(intros, credits);
        } catch (Exception ignored) {
            return null;
        }
    }

    private static void parseRanges(JSONArray arr, boolean isIntro, List<TimeRange> dest) {
        if (arr == null) return;
        for (int i = 0; i < arr.length(); i++) {
            parseSingleRange(arr.optJSONObject(i), isIntro, dest);
        }
    }

    private static void parseSingleRange(JSONObject item, boolean isIntro, List<TimeRange> dest) {
        if (item == null) return;
        long startMs = readTimestampMs(item, "start_ms", "start");
        long endMs = readTimestampMs(item, "end_ms", "end");
        if (isIntro) {
            long effStart = startMs < 0L ? 0L : startMs;
            if (endMs <= effStart) {
                return;
            }
            dest.add(new TimeRange(effStart, endMs));
        } else {
            if (startMs <= 0L) {
                return;
            }
            long effEnd = endMs < 0L ? -1L : endMs;
            if (effEnd >= 0L && effEnd <= startMs) {
                return;
            }
            dest.add(new TimeRange(startMs, effEnd));
        }
    }

    private static long readTimestampMs(JSONObject obj, String msKey, String secKey) {
        if (obj.has(msKey) && !obj.isNull(msKey)) {
            long v = obj.optLong(msKey, -1L);
            return v >= 0L ? v : -1L;
        }
        if (obj.has(secKey) && !obj.isNull(secKey)) {
            double sec = obj.optDouble(secKey, -1.0);
            if (!Double.isNaN(sec) && !Double.isInfinite(sec) && sec >= 0.0) {
                return Math.round(sec * 1000.0);
            }
        }
        return -1L;
    }

    /** Queries TheIntroDB v4 for community intro/credits timestamps using a matched TMDB ID. */
    static void lookupIntroDbAsync(
            final MainActivity a,
            final int tmdbId,
            final boolean isTv,
            final int season,
            final int episode,
            final Callback<IntroTimestamps> callback) {
        if (a == null
                || a.isTvDevice()
                || tmdbId <= 0
                || callback == null
                || !a.mobilePrefs().getBoolean(Prefs.THEINTRODB_AUTO_SKIP, true)) {
            return;
        }
        final int ticket = a.generation;
        a.worker.execute(
                () -> {
                    try {
                        String query =
                                "?tmdb_id="
                                        + tmdbId
                                        + (isTv
                                                ? ("&season="
                                                        + Math.max(1, season)
                                                        + "&episode="
                                                        + Math.max(1, episode))
                                                : "");
                        String v4Url = "https://api.theintrodb.org/v4/media" + query;
                        String cacheKey = "introdb_v4_" + sha256(v4Url);
                        String raw = readCache(a, cacheKey, 7L * 86400_000L);
                        if (raw == null) {
                            try {
                                raw = httpGet(v4Url, Collections.emptyMap());
                            } catch (Exception v4Err) {
                                // Fallback to frozen legacy v2 wrapper if v4 endpoint rejects query
                                try {
                                    raw =
                                            httpGet(
                                                    "https://api.theintrodb.org/v2/media" + query,
                                                    Collections.emptyMap());
                                } catch (Exception ignored) {
                                    raw = null;
                                }
                            }
                            if (raw != null && !raw.isEmpty()) writeCache(a, cacheKey, raw);
                        }
                        final IntroTimestamps ts = parseIntroDbResponse(raw);
                        if (ts != null && !ts.isEmpty()) {
                            a.ui.post(
                                    () -> {
                                        if (!a.isFinishing()
                                                && !a.isDestroyed()
                                                && ticket == a.generation) {
                                            callback.onResult(ts);
                                        }
                                    });
                        }
                    } catch (Exception ignored) {
                    }
                });
    }

    private static void parseCardList(
            MainActivity a, JSONObject json, boolean defaultTv, List<MediaCard> dest) {
        if (json == null) return;
        JSONArray arr = json.optJSONArray("results");
        if (arr == null) return;
        for (int i = 0; i < Math.min(18, arr.length()); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o == null) continue;
            String mt = o.optString("media_type", defaultTv ? "tv" : "movie");
            if (!"tv".equals(mt) && !"movie".equals(mt)) continue;
            boolean tv = "tv".equals(mt);
            String title = o.optString(tv ? "name" : "title", "").trim();
            if (title.isEmpty()) continue;
            String date = o.optString(tv ? "first_air_date" : "release_date", "");
            dest.add(
                    new MediaCard(
                            o.optInt("id", 0),
                            tv,
                            title,
                            imageUrl(a, o.optString("poster_path", ""), "w342"),
                            imageUrl(a, o.optString("backdrop_path", ""), "w780"),
                            date.length() >= 4 ? date.substring(0, 4) : "",
                            o.optDouble("vote_average", 0.0),
                            o.optString("overview", "")));
        }
    }

    private static volatile okhttp3.OkHttpClient tmdbOkClient;

    private static List<String> extractOriginCountries(JSONObject detail, JSONObject fallback) {
        LinkedHashSet<String> out = new LinkedHashSet<>();
        collectCountryCodes(detail, out);
        if (out.isEmpty() && fallback != null && fallback != detail) {
            collectCountryCodes(fallback, out);
        }
        return out.isEmpty() ? Collections.<String>emptyList() : new ArrayList<>(out);
    }

    private static void collectCountryCodes(JSONObject obj, Set<String> dest) {
        if (obj == null) return;
        JSONArray origin = obj.optJSONArray("origin_country");
        if (origin != null) {
            for (int i = 0; i < origin.length(); i++) {
                String c = origin.optString(i, "").trim().toUpperCase(Locale.ROOT);
                if (!c.isEmpty() && !"NULL".equals(c)) dest.add(c);
            }
        }
        if (dest.isEmpty()) {
            JSONArray prod = obj.optJSONArray("production_countries");
            if (prod != null) {
                for (int i = 0; i < prod.length(); i++) {
                    JSONObject item = prod.optJSONObject(i);
                    if (item == null) continue;
                    String iso = item.optString("iso_3166_1", "").trim().toUpperCase(Locale.ROOT);
                    if (!iso.isEmpty() && !"NULL".equals(iso)) dest.add(iso);
                }
            }
        }
    }

    private static boolean shouldUseDohForHost(String host) {
        if (host == null || host.isEmpty()) return false;
        String lower = host.toLowerCase(Locale.ROOT);
        return lower.equals("api.themoviedb.org")
                || lower.equals("image.tmdb.org")
                || lower.endsWith(".themoviedb.org")
                || lower.endsWith(".tmdb.org");
    }

    private static okhttp3.OkHttpClient getTmdbOkHttpClient() {
        okhttp3.OkHttpClient existing = tmdbOkClient;
        if (existing != null) return existing;
        synchronized (TmdbService.class) {
            if (tmdbOkClient != null) return tmdbOkClient;
            Cms.ensureApi23RootTrust();
            okhttp3.Dns dohDns =
                    hostname -> {
                        if (shouldUseDohForHost(hostname)) {
                            List<InetAddress> doh = Cms.resolveViaDoh(hostname);
                            if (doh != null && !doh.isEmpty()) {
                                return doh;
                            }
                        }
                        return okhttp3.Dns.SYSTEM.lookup(hostname);
                    };
            okhttp3.OkHttpClient.Builder b =
                    new okhttp3.OkHttpClient.Builder()
                            .dns(dohDns)
                            .connectTimeout(6000, TimeUnit.MILLISECONDS)
                            .readTimeout(10000, TimeUnit.MILLISECONDS)
                            .writeTimeout(6000, TimeUnit.MILLISECONDS)
                            .followRedirects(true)
                            .followSslRedirects(true)
                            .retryOnConnectionFailure(true)
                            .connectionPool(new okhttp3.ConnectionPool(6, 3, TimeUnit.MINUTES));
            int sdk = 0;
            try {
                sdk = Class.forName("android.os.Build$VERSION").getField("SDK_INT").getInt(null);
            } catch (Throwable ignored) {
            }
            if (sdk >= 14 && sdk < 24) {
                try {
                    SSLSocketFactory compat = Cms.buildCompositeIsrgSocketFactory();
                    if (compat != null) {
                        TrustManagerFactory tmf =
                                TrustManagerFactory.getInstance(
                                        TrustManagerFactory.getDefaultAlgorithm());
                        tmf.init((java.security.KeyStore) null);
                        for (TrustManager tm : tmf.getTrustManagers()) {
                            if (tm instanceof X509TrustManager) {
                                b.sslSocketFactory(compat, (X509TrustManager) tm);
                                break;
                            }
                        }
                    }
                } catch (Throwable ignored) {
                }
            }
            tmdbOkClient = b.build();
            return tmdbOkClient;
        }
    }

    private static JSONObject getJson(MainActivity a, String pathAndQuery, long maxAgeMs)
            throws Exception {
        SharedPreferences secrets = a.secretsPrefs();
        String apiKey = secrets.getString(Prefs.SECRET_TMDB_API_KEY, "").trim();
        if (apiKey.isEmpty()) return null;

        String cacheKey = "tmdb_" + sha256(pathAndQuery);
        if (!a.privateMode) {
            String cached = readCache(a, cacheKey, maxAgeMs);
            if (cached != null) return new JSONObject(cached);
        }

        String base = apiBase(a);
        Map<String, String> headers = new HashMap<>();
        String fullUrl;
        if (apiKey.length() > 64 || apiKey.startsWith("eyJ")) {
            // TMDB v4 Read Access Bearer Token
            fullUrl = base + pathAndQuery;
            headers.put("Authorization", "Bearer " + apiKey);
        } else {
            String sep = pathAndQuery.contains("?") ? "&" : "?";
            fullUrl = base + pathAndQuery + sep + "api_key=" + URLEncoder.encode(apiKey, "UTF-8");
        }
        String body = httpGet(fullUrl, headers);
        if (body == null || body.isEmpty()) return null;
        JSONObject parsed = new JSONObject(body);
        if (!a.privateMode) {
            writeCache(a, cacheKey, body);
        }
        return parsed;
    }

    static String httpGet(String urlStr, Map<String, String> headers) throws Exception {
        URL u = new URL(urlStr);
        if (shouldUseDohForHost(u.getHost())) {
            okhttp3.Request.Builder rb =
                    new okhttp3.Request.Builder()
                            .url(u)
                            .header("Accept", "application/json")
                            .header("User-Agent", Cms.USER_AGENT);
            if (headers != null) {
                for (Map.Entry<String, String> e : headers.entrySet()) {
                    if (e.getKey() != null && e.getValue() != null) {
                        rb.header(e.getKey(), e.getValue());
                    }
                }
            }
            okhttp3.Call call = getTmdbOkHttpClient().newCall(rb.build());
            Runnable cancelHook = call::cancel;
            RequestScope.onCancel(cancelHook);
            try (okhttp3.Response resp = call.execute()) {
                int code = resp.code();
                if (code < 200 || code >= 300) {
                    throw new IOException("HTTP " + code);
                }
                okhttp3.ResponseBody rbBody = resp.body();
                if (rbBody == null) return "";
                byte[] bytes = rbBody.bytes();
                if (bytes.length > 1024 * 1024) {
                    throw new IOException("Response too large");
                }
                return new String(bytes, StandardCharsets.UTF_8);
            } finally {
                RequestScope.offCancel(cancelHook);
            }
        }
        Cms.ensureApi23RootTrust();
        HttpURLConnection conn = ProxyAddress.openHttpConnection(u);
        conn.setConnectTimeout(10000);
        conn.setReadTimeout(15000);
        conn.setRequestProperty("Accept", "application/json");
        conn.setRequestProperty("User-Agent", Cms.USER_AGENT);
        if (headers != null) {
            for (Map.Entry<String, String> e : headers.entrySet()) {
                conn.setRequestProperty(e.getKey(), e.getValue());
            }
        }
        RequestScope.attach(conn);
        try {
            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) {
                throw new IOException("HTTP " + code);
            }
            try (InputStream in = conn.getInputStream()) {
                return Cms.read(in, 512 * 1024);
            }
        } finally {
            RequestScope.detach(conn);
            conn.disconnect();
        }
    }

    /**
     * Fetches image bytes with TMDB DoH + API 23 TLS support via OkHttp3, or general HTTP(S)
     * redirect & artwork header support for direct CMS/Emby URLs. Returns {@code null} on
     * definitive HTTP 404/410; throws {@link IOException} on transient network/timeout errors.
     */
    static byte[] fetchImageBytesSync(
            MainActivity a, String rawUrl, int connectMs, int readMs, int maxBytes)
            throws IOException {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return null;
        Cms.ImageRequest source = Cms.imageRequest(rawUrl.trim());
        String resolvedUrl;
        try {
            resolvedUrl = Cms.normalizeHttp(source.url);
        } catch (Exception e) {
            throw new IOException("Invalid image URL", e);
        }
        if (resolvedUrl.startsWith("//")) resolvedUrl = "https:" + resolvedUrl;
        if (a != null) resolvedUrl = rewriteImageUrl(a, resolvedUrl);
        if (a != null && resolvedUrl.startsWith("catpaw://")) {
            try {
                resolvedUrl = new com.pilipala.catpaw.CatPawHost(a).resolve(resolvedUrl);
            } catch (Exception e) {
                throw new IOException("catpaw resolve failed", e);
            }
        }
        if (!Cms.isHttp(resolvedUrl)) return null;

        URL initialUrl = new URL(resolvedUrl);
        if (shouldUseDohForHost(initialUrl.getHost())) {
            okhttp3.OkHttpClient client =
                    getTmdbOkHttpClient()
                            .newBuilder()
                            .connectTimeout(connectMs, TimeUnit.MILLISECONDS)
                            .readTimeout(readMs, TimeUnit.MILLISECONDS)
                            .build();
            okhttp3.Request.Builder rb =
                    new okhttp3.Request.Builder()
                            .url(initialUrl)
                            .header("Accept", "image/png,image/webp,image/jpeg,*/*;q=0.8")
                            .header("User-Agent", Cms.USER_AGENT);
            for (Map.Entry<String, String> h : source.headers.entrySet()) {
                if (h.getKey() != null && h.getValue() != null) {
                    rb.header(h.getKey(), h.getValue());
                }
            }
            okhttp3.Call call = client.newCall(rb.build());
            Runnable cancelHook = call::cancel;
            RequestScope.onCancel(cancelHook);
            try (okhttp3.Response resp = call.execute()) {
                int code = resp.code();
                if (code == 404 || code == 410) return null;
                if (code < 200 || code >= 300) {
                    throw new IOException("HTTP " + code);
                }
                okhttp3.ResponseBody body = resp.body();
                if (body == null) return null;
                try (InputStream in = body.byteStream()) {
                    return readBoundedBytes(in, maxBytes);
                }
            } finally {
                RequestScope.offCancel(cancelHook);
            }
        }

        Cms.ensureApi23RootTrust();
        String currentUrl = resolvedUrl;
        for (int hop = 0; hop < 4; hop++) {
            HttpURLConnection conn = null;
            try {
                URL u = new URL(currentUrl);
                conn = ProxyAddress.openHttpConnection(u);
                conn.setInstanceFollowRedirects(false);
                conn.setConnectTimeout(connectMs);
                conn.setReadTimeout(readMs);
                conn.setRequestProperty("Accept", "image/png,image/webp,image/jpeg,*/*;q=0.8");
                conn.setRequestProperty("User-Agent", Cms.USER_AGENT);
                for (Map.Entry<String, String> h : source.headers.entrySet()) {
                    if (h.getKey() != null && h.getValue() != null) {
                        conn.setRequestProperty(h.getKey(), h.getValue());
                    }
                }
                String fragment = u.getRef();
                if (a != null && fragment != null && fragment.startsWith("mm-emby=")) {
                    try {
                        MobileEmbyLibrary library =
                                MobileEmbyAccounts.open(
                                        a, "emby://account/" + fragment.substring(8));
                        for (Map.Entry<String, String> h :
                                library.imageHeaders(currentUrl).entrySet()) {
                            conn.setRequestProperty(h.getKey(), h.getValue());
                        }
                    } catch (Throwable ignored) {
                    }
                }
                ImageLoader.applyArtworkHeaders(conn, currentUrl, source.headers);
                RequestScope.attach(conn);
                int code = conn.getResponseCode();
                if (code >= 300 && code < 400 && code != 304) {
                    String loc = conn.getHeaderField("Location");
                    if (loc == null || loc.trim().isEmpty()) return null;
                    currentUrl = new URL(u, loc.trim()).toString();
                    continue;
                }
                if (code == 404 || code == 410) return null;
                if (code < 200 || code >= 300) {
                    throw new IOException("HTTP " + code);
                }
                try (InputStream in = conn.getInputStream()) {
                    return readBoundedBytes(in, maxBytes);
                }
            } finally {
                if (conn != null) {
                    RequestScope.detach(conn);
                    conn.disconnect();
                }
            }
        }
        return null;
    }

    static byte[] fetchImageBytesWithDoh(String urlStr, Map<String, String> headers, int maxBytes) {
        try {
            URL url = new URL(urlStr);
            if (!isOfficialTmdbHost(url.getHost())) return null;
            List<InetAddress> dohIps =
                    Cms.selectDohRaceCandidates(Cms.resolveViaDoh(url.getHost()), 2);
            for (InetAddress ip : dohIps) {
                HttpURLConnection conn = null;
                try {
                    conn = Cms.openConnectionWithOverride(url, ip, false);
                    conn.setConnectTimeout(4500);
                    conn.setReadTimeout(6000);
                    conn.setRequestProperty("User-Agent", Cms.USER_AGENT);
                    if (headers != null) {
                        for (Map.Entry<String, String> e : headers.entrySet()) {
                            conn.setRequestProperty(e.getKey(), e.getValue());
                        }
                    }
                    RequestScope.attach(conn);
                    if (conn.getResponseCode() != 200) continue;
                    try (InputStream in = conn.getInputStream()) {
                        ByteArrayOutputStream out = new ByteArrayOutputStream();
                        byte[] buf = new byte[8192];
                        int n;
                        while ((n = in.read(buf)) != -1) {
                            RequestScope.checkCurrent();
                            if (out.size() + n > maxBytes) return null;
                            out.write(buf, 0, n);
                        }
                        byte[] bytes = out.toByteArray();
                        if (bytes.length > 128) return bytes;
                    }
                } catch (Throwable ignored) {
                } finally {
                    if (conn != null) {
                        RequestScope.detach(conn);
                        conn.disconnect();
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static byte[] readBoundedBytes(InputStream in, int maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) != -1) {
            RequestScope.checkCurrent();
            if (out.size() + n > maxBytes) {
                throw new IOException("Image exceeds max size");
            }
            out.write(buf, 0, n);
        }
        byte[] data = out.toByteArray();
        return data.length > 0 ? data : null;
    }

    private static File cacheDir(MainActivity a) {
        File d = new File(a.getCacheDir(), "tmdb_cache_v1");
        if (!d.exists()) d.mkdirs();
        return d;
    }

    private static String readCache(MainActivity a, String key, long maxAgeMs) {
        File f = new File(cacheDir(a), key + ".json");
        if (!f.exists() || System.currentTimeMillis() - f.lastModified() > maxAgeMs) return null;
        try (InputStream in = new FileInputStream(f)) {
            return Cms.read(in, 512 * 1024);
        } catch (Exception ignored) {
            return null;
        }
    }

    private static void writeCache(MainActivity a, String key, String data) {
        if (a == null || a.privateMode || data == null) return;
        File dir = cacheDir(a);
        File target = new File(dir, key + ".json");
        File tmp = new File(dir, key + "." + Thread.currentThread().getId() + ".tmp");
        try (OutputStream out = new FileOutputStream(tmp)) {
            out.write(data.getBytes(StandardCharsets.UTF_8));
            out.flush();
        } catch (Exception ignored) {
            try {
                tmp.delete();
            } catch (Throwable ignored2) {
            }
            return;
        }
        if (!tmp.renameTo(target)) {
            try (OutputStream out = new FileOutputStream(target)) {
                out.write(data.getBytes(StandardCharsets.UTF_8));
            } catch (Exception ignored) {
            } finally {
                try {
                    tmp.delete();
                } catch (Throwable ignored2) {
                }
            }
        }
    }

    static long cacheBytes(MainActivity a) {
        File d = new File(a.getCacheDir(), "tmdb_cache_v1");
        File[] files = d.listFiles();
        long sum = 0;
        if (files != null) for (File f : files) sum += f.length();
        return sum;
    }

    static void clearCache(MainActivity a) {
        File d = new File(a.getCacheDir(), "tmdb_cache_v1");
        File[] files = d.listFiles();
        if (files != null) for (File f : files) f.delete();
    }

    private static String sha256(String s) {
        try {
            byte[] d = MessageDigest.getInstance("SHA-256").digest(s.getBytes("UTF-8"));
            StringBuilder sb = new StringBuilder(32);
            for (int i = 0; i < 16; i++) {
                sb.append(String.format(Locale.US, "%02x", d[i] & 0xff));
            }
            return sb.toString();
        } catch (Exception e) {
            return Integer.toHexString(s.hashCode());
        }
    }
}
