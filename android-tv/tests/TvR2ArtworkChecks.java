package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import android.util.LruCache;
import com.sun.net.httpserver.HttpServer;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;

public final class TvR2ArtworkChecks {
    private static int passed = 0;

    private static void check(boolean cond, String label) {
        if (!cond) throw new AssertionError("FAILED: " + label);
        passed++;
    }

    private static String readTvSrc(String fileName) throws Exception {
        Path p =
                Paths.get(
                        "android-tv",
                        "src",
                        "main",
                        "java",
                        "com",
                        "pilipala",
                        "marcomovie",
                        fileName);
        return new String(Files.readAllBytes(p), StandardCharsets.UTF_8);
    }

    private static JSONObject logo(String path, String lang, String region, boolean popular)
            throws Exception {
        return new JSONObject()
                .put("file_path", path)
                .put("iso_639_1", lang == null ? JSONObject.NULL : lang)
                .put("iso_3166_1", region == null ? JSONObject.NULL : region)
                .put("width", popular ? 900 : 260)
                .put("height", popular ? 240 : 210)
                .put("vote_average", popular ? 10 : 0)
                .put("vote_count", popular ? 99999 : 0);
    }

    private static String selectedLogo(JSONObject... candidates) throws Exception {
        return selectedLogo("FROM", "FROM", "FROM", "en", candidates);
    }

    private static JSONObject tvTranslation(String language, String region, String name)
            throws Exception {
        return new JSONObject()
                .put("iso_639_1", language)
                .put("iso_3166_1", region)
                .put("data", new JSONObject().put("name", name));
    }

    private static String selectedLogo(
            String display,
            String localized,
            String original,
            String language,
            JSONObject... candidates)
            throws Exception {
        JSONArray logos = new JSONArray();
        for (JSONObject candidate : candidates) logos.put(candidate);
        String json =
                new JSONObject()
                        .put("id", 1)
                        .put("original_title", original)
                        .put("original_language", language)
                        .put("images", new JSONObject().put("logos", logos))
                        .toString();
        return TvTmdbArtworkClient.parseTmdbDetailsJson("1", "movie", json, "", display, localized)
                .logoUrl;
    }

    private static void testLogoLanguageOrder() throws Exception {
        String[] language = {"zh", "zh", "en-US", "zh"};
        String[] country = {"CN", null, null, "TW"};
        for (int i = 1; i < language.length; i++) {
            JSONObject preferred = logo("/preferred.jpg", language[i - 1], country[i - 1], false);
            JSONObject popular = logo("/popular.png", language[i], country[i], true);
            check(
                    selectedLogo(popular, preferred).endsWith("/preferred.jpg")
                            && selectedLogo(preferred, popular).endsWith("/preferred.jpg"),
                    "Logo language outranks format, size, votes and response order at tier " + i);
        }
        for (String tag : new String[] {"zh-CN", "ZH_sg", "zh-Hans", "zh-Hans-TW", "cn-Hans"}) {
            check(
                    selectedLogo(
                                    logo("/hk.png", "zh", "HK", true),
                                    logo("/mainland.svg", tag, null, false))
                            .endsWith("/mainland.png"),
                    tag + " wins over traditional and requests a TV-decodable PNG rendition");
        }
        for (String tag : new String[] {"zh-TW", "zh_HK", "zh-Hant", "hk", "tw"}) {
            check(
                    selectedLogo(
                                    logo("/generic.png", "zh", null, true),
                                    logo("/traditional.png", tag, null, false))
                            .endsWith("/generic.png"),
                    tag + " ranks below potentially simplified generic Chinese");
        }
        check(
                selectedLogo(logo("/sg.png", "zh", "sg", false), logo("/tw.png", "zh", "TW", true))
                        .endsWith("/sg.png"),
                "Separate SG region promotes a simplified logo");
        check(
                selectedLogo(
                                logo("/cantonese.png", "cn", null, true),
                                logo("/mainland.png", "zh", "CN", false))
                        .endsWith("/mainland.png"),
                "Cantonese without a region or script cannot beat explicit zh-CN");
        check(
                selectedLogo(
                                logo("/generic.png", "zh", null, true),
                                logo("/hk.png", "cn", "HK", false))
                        .endsWith("/generic.png"),
                "Cantonese with an explicit HK region ranks below generic Chinese");
        check(
                selectedLogo(
                                logo("/blank.png", "", "CN", true),
                                logo("/ja.png", "ja-JP", null, false))
                        .isEmpty(),
                "Japanese and a region without language cannot authorize a title logo");
        JSONObject english = logo("/original.png", "en", "US", true);
        check(
                selectedLogo("The Bear", "熊家餐馆", "The Bear", "en", english).isEmpty(),
                "A source's English alias cannot override a mainland translation");
        check(
                selectedLogo("熊家餐馆", "The Bear", "The Bear", "en", english).isEmpty(),
                "A translated display name blocks English despite a missing mainland translation");
        check(
                selectedLogo("Alias", "Alias", "Original", "en", english).isEmpty()
                        && selectedLogo("Original", "", "Original", "en", english).isEmpty()
                        && selectedLogo("Original", "Original", "", "en", english).isEmpty()
                        && selectedLogo("Roma", "Roma", "Roma", "it", english).isEmpty(),
                "English needs the distributor's English original and a matching mainland name");
        check(
                selectedLogo("FROM 第二季", "From", "FROM", "en", english).endsWith("/original.png"),
                "Season qualifiers and case preserve a retained English release title");
        check(
                selectedLogo("1883 第一季", "1883", "1883", "en", english).endsWith("/original.png")
                        && selectedLogo("1923", "黄石前传", "1923", "en", english).isEmpty()
                        && selectedLogo("222", "222", "2:22", "en", english).isEmpty(),
                "Verified numeric release titles qualify while translated and different numeric titles do not");
        JSONObject korean =
                new JSONObject()
                        .put("id", 3)
                        .put("original_language", "ko")
                        .put("original_name", "무빙")
                        .put("images", new JSONObject().put("logos", new JSONArray().put(english)))
                        .put(
                                "translations",
                                new JSONObject()
                                        .put(
                                                "translations",
                                                new JSONArray()
                                                        .put(
                                                                new JSONObject()
                                                                        .put("iso_639_1", "en")
                                                                        .put(
                                                                                "data",
                                                                                new JSONObject()
                                                                                        .put(
                                                                                                "name",
                                                                                                "Moving")))));
        check(
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                                        "3", "tv", korean.toString(), "", "Moving", "Moving")
                                .logoUrl
                                .endsWith("/original.png")
                        && TvTmdbArtworkClient.parseTmdbDetailsJson(
                                        "3", "tv", korean.toString(), "", "Moving", "异能")
                                .logoUrl
                                .isEmpty(),
                "A non-English production needs the mainland title to match its registered English release title");
        JSONArray translations = korean.getJSONObject("translations").getJSONArray("translations");
        translations.put(tvTranslation("zh", "TW", "異能")).put(tvTranslation("zh", "CN", "Moving"));
        check(
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                                "3", "tv", korean.toString(), "", "Moving", "")
                        .logoUrl
                        .endsWith("/original.png"),
                "The mainland release title can confirm a registered English name despite a Taiwanese translation");
        translations.put(tvTranslation("zh", "CN", "异能"));
        TvTmdbArtworkClient.ArtworkResult mainland =
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                        "3", "tv", korean.toString(), "", "Moving", "Moving");
        check(
                mainland.logoUrl.isEmpty() && "异能".equals(mainland.localizedWebLogoTitle),
                "A mainland translation overrides an untranslated search field and redirects the fallback search");
        korean.remove("translations");
        korean.put("name", "异能").put("original_name", "Moving").put("original_language", "en");
        check(
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                                "3", "tv", korean.toString(), "", "Moving", "Moving")
                        .logoUrl
                        .isEmpty(),
                "The localized detail title protects translated works when the translations array is unavailable");
        String bilingualCard =
                "<a m=\"{&quot;t&quot;:&quot;FROM official English logo&quot;,&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.EnglishFixtureId&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;FROM 简体中文片名 logo&quot;,&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.ChineseFixtureId&quot;}\"></a>";
        List<String> chineseOnly =
                TvClearLogoResolver.parseBingClearLogoCandidates(bilingualCard, "FROM");
        List<String> englishEligible =
                TvClearLogoResolver.parseBingClearLogoCandidates(bilingualCard, "FROM", true);
        check(
                chineseOnly.size() == 1
                        && chineseOnly.get(0).contains("ChineseFixtureId")
                        && englishEligible.size() == 2
                        && englishEligible.get(0).contains("ChineseFixtureId"),
                "Key-free search prefers explicitly simplified art and needs confirmation before English is eligible");
        SeriesScrapeStore.OverrideRecord oldRecord =
                SeriesScrapeStore.OverrideRecord.fromJson(
                        "key",
                        new JSONObject()
                                .put("logoUrl", "https://old.example.test/logo.png")
                                .put("matchedTitle", "旧剧名"));
        check(
                oldRecord.logoUrl.isEmpty() && "旧剧名".equals(oldRecord.matchedTitle),
                "Migration drops only the unverified old automatic logo");
        check(
                selectedLogo(
                                "熊家餐馆",
                                "熊家餐馆",
                                "The Bear",
                                "en",
                                english,
                                logo("/chinese.png", "zh-Hant", "TW", false))
                        .endsWith("/chinese.png"),
                "A translated work can use traditional Chinese when no simplified candidate exists");
        check(
                selectedLogo(
                                logo("/low.png", "zh", null, false),
                                logo("/best.png", "zh", null, true))
                        .endsWith("/best.png"),
                "Quality breaks ties between generic Chinese logos");
        check(
                selectedLogo(logo("/kept.png", "zh", null, false), logo("", "zh", "CN", true))
                        .endsWith("/kept.png"),
                "Ignore candidates without art");
    }

    private static void testLocalizedSearchForEnglishSourceTitles() throws Exception {
        HttpServer mock = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        mock.createContext(
                "/3/",
                exchange -> {
                    String path = exchange.getRequestURI().getPath();
                    String query = exchange.getRequestURI().getRawQuery();
                    String json;
                    if (path.equals("/3/search/multi")) {
                        boolean translated = query.contains("The+Bear");
                        String name = translated ? "熊家餐馆" : "FROM";
                        String original = translated ? "The Bear" : "FROM";
                        String id = translated ? "11" : "12";
                        json =
                                query.contains("language=zh-CN")
                                        ? "{\"results\":[{\"id\":"
                                                + id
                                                + ",\"media_type\":\"tv\",\"name\":\""
                                                + name
                                                + "\",\"original_name\":\""
                                                + original
                                                + "\"}]}"
                                        : "{\"results\":[]}";
                    } else {
                        String original = path.endsWith("/11") ? "The Bear" : "FROM";
                        json =
                                "{\"id\":100,\"name\":\""
                                        + original
                                        + "\",\"original_name\":\""
                                        + original
                                        + "\",\"original_language\":\"en\",\"backdrop_path\":\"/scene.jpg\","
                                        + "\"images\":{\"logos\":[{\"file_path\":\"/english.png\",\"iso_639_1\":\"en\",\"width\":600,\"height\":200}]}}";
                    }
                    byte[] body = json.getBytes(StandardCharsets.UTF_8);
                    exchange.sendResponseHeaders(200, body.length);
                    try (OutputStream out = exchange.getResponseBody()) {
                        out.write(body);
                    }
                });
        mock.start();
        try {
            String base = "http://127.0.0.1:" + mock.getAddress().getPort();
            String key = "public-fixture-for-locale-test";
            TvTmdbArtworkClient.ArtworkResult translated =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            key, base, base, "The Bear", "", true);
            TvTmdbArtworkClient.ArtworkResult retained =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(key, base, base, "FROM", "", true);
            check(
                    translated != null
                            && translated.logoUrl.isEmpty()
                            && "熊家餐馆".equals(translated.localizedWebLogoTitle)
                            && retained != null
                            && retained.logoUrl.endsWith("/english.png"),
                    "Localized search and detail distinguish mainland translations from retained English titles");
            AtomicInteger probes = new AtomicInteger();
            TvTmdbArtworkClient.ArtworkResult promoted =
                    TvTmdbArtworkClient.preferSimplifiedLogo(
                            retained,
                            "FROM",
                            query -> {
                                probes.incrementAndGet();
                                return "FROM".equals(query)
                                        ? "https://example.test/simplified.png"
                                        : "";
                            });
            check(
                    promoted.simplifiedLogo
                            && promoted.logoUrl.endsWith("/simplified.png")
                            && promoted.backdropUrl.equals(retained.backdropUrl)
                            && TvTmdbArtworkClient.preferSimplifiedLogo(
                                            retained,
                                            "FROM",
                                            ignored -> {
                                                probes.incrementAndGet();
                                                return "";
                                            })
                                    == promoted
                            && TvTmdbArtworkClient.preferSimplifiedLogo(
                                            promoted,
                                            "FROM",
                                            ignored -> {
                                                probes.incrementAndGet();
                                                return "";
                                            })
                                    == promoted
                            && probes.get() == 1,
                    "A verified simplified web logo outranks eligible English TMDB artwork for every caller with one probe");
            TvTmdbArtworkClient.clearCache();
            AtomicInteger galleryAttempts = new AtomicInteger();
            TvTmdbArtworkClient.GalleryLogoProbe recoveringGallery =
                    (type, id) ->
                            galleryAttempts.incrementAndGet() == 1 ? null : "/recovered-cn.png";
            TvTmdbArtworkClient.ArtworkResult duringOutage =
                    TvTmdbArtworkClient.preferSimplifiedLogo(
                            retained, "FROM", recoveringGallery, ignored -> "");
            TvTmdbArtworkClient.ArtworkResult afterRecovery =
                    TvTmdbArtworkClient.preferSimplifiedLogo(
                            retained, "FROM", recoveringGallery, ignored -> "");
            check(
                    duringOutage != null
                            && !duringOutage.hasLogo()
                            && retained.backdropUrl.equals(duringOutage.backdropUrl)
                            && afterRecovery.simplifiedLogo
                            && "/recovered-cn.png".equals(afterRecovery.logoUrl)
                            && galleryAttempts.get() == 2,
                    "A temporary gallery outage preserves the backdrop and retries the same show before sealing a non-mainland selection");
            TvTmdbArtworkClient.clearCache();
            check(
                    TvTmdbArtworkClient.preferSimplifiedLogo(retained, "FROM", ignored -> "")
                            == retained,
                    "A simplified miss preserves the eligible English TMDB image");
            TvTmdbArtworkClient.clearCache();
            check(
                    TvTmdbArtworkClient.preferSimplifiedLogo(
                                    retained,
                                    "FROM",
                                    ignored -> {
                                        throw new IllegalStateException("image search unavailable");
                                    })
                            == retained,
                    "A failed web probe keeps the official logo and backdrop");
        } finally {
            mock.stop(0);
            TvTmdbArtworkClient.clearCache();
        }
    }

    public static void main(String[] args) throws Exception {
        Path cache = Files.createTempDirectory("tv-logo-locale-");
        String cacheTitle = "测试剧";
        String cacheYear = "2024";
        String currentKey = TvClearLogoResolver.logoCacheKey(cacheTitle, cacheYear);
        String oldKey = TvClearLogoResolver.logoCacheKey(cacheTitle, "");
        Path legacy =
                cache.resolve("tv_clearlogo_v3_" + Integer.toHexString(oldKey.hashCode()) + ".png");
        Path selected = cache.resolve(TvClearLogoResolver.logoDiskFileName(currentKey, true));
        try {
            Files.write(legacy, new byte[600]);
            check(
                    TvClearLogoResolver.findDiskLogo(cache.toFile(), cacheTitle, cacheYear, true)
                            .isEmpty(),
                    "Legacy automatic title logo cannot end a new TMDB lookup");
            check(
                    TvClearLogoResolver.findDiskLogo(cache.toFile(), cacheTitle, cacheYear, false)
                            .isEmpty(),
                    "Key-free display also discards unverified yearless legacy artwork");
            Files.write(selected, new byte[600]);
            check(
                    TvClearLogoResolver.findDiskLogo(cache.toFile(), cacheTitle, cacheYear, true)
                            .endsWith(selected.getFileName().toString()),
                    "A newly selected TMDB title logo is usable from disk on the next start");
        } finally {
            Files.deleteIfExists(selected);
            Files.deleteIfExists(legacy);
            Files.deleteIfExists(cache);
        }
        testLogoLanguageOrder();
        testLocalizedSearchForEnglishSourceTitles();
        // 1. Direct Douban ID propagation in TvCuratedHome & ImmersivePoster
        String curatedJson =
                "{\"subject_collection_items\":[{"
                        + "\"id\":\"35516724\","
                        + "\"title\":\"庆余年 第二季\","
                        + "\"card_subtitle\":\"2024 / 中国大陆 / 古装 剧情 / 张若昀\","
                        + "\"rating\":{\"value\":7.3},"
                        + "\"pic\":{\"large\":\"https://img1.doubanio.com/view/photo/l/public/p1.jpg\"}"
                        + "}]}";
        List<Cms.Video> parsedCurated = TvCuratedHome.parseCollectionVideos(curatedJson, false);
        check(
                parsedCurated.size() == 1
                        && "curated:35516724".equals(parsedCurated.get(0).id)
                        && "35516724".equals(parsedCurated.get(0).doubanId),
                "TvCuratedHome.parseCollectionVideos populates numeric doubanId");
        check(
                "35516724".equals(ImmersivePoster.extractDirectDoubanId(parsedCurated.get(0))),
                "ImmersivePoster.extractDirectDoubanId extracts from curated video");

        Cms.Video prefixId = new Cms.Video();
        prefixId.id = "curated:douban:1292052";
        check(
                "1292052".equals(ImmersivePoster.extractDirectDoubanId(prefixId)),
                "ImmersivePoster.extractDirectDoubanId handles curated:douban:<id>");

        Cms.Video seedItem = new Cms.Video();
        seedItem.id = "curated:seed:t1";
        check(
                "".equals(ImmersivePoster.extractDirectDoubanId(seedItem)),
                "ImmersivePoster.extractDirectDoubanId rejects non-numeric seed ids");

        // 2. 16:9 Gatekeeper & Low-RAM 192MB TV 1080p budget
        check(
                ImmersivePoster.scoreLandscapePhoto(1920, 1080, "官方壁纸", "W") > 150
                        && ImmersivePoster.scoreLandscapePhoto(1024, 768, "4:3截图", "S") < 0
                        && ImmersivePoster.scoreLandscapePhoto(1080, 1600, "竖版海报", "R") < 0
                        && ImmersivePoster.scoreLandscapePhoto(640, 360, "低清", "W") < 0,
                "scoreLandscapePhoto enforces ar >= 1.45f and rejects 4:3/portrait/low-res");

        check(
                ImmersivePoster.isLowRamArtworkBudget(128)
                        && !ImmersivePoster.isLowRamArtworkBudget(192)
                        && !ImmersivePoster.isLowRamArtworkBudget(256),
                "isLowRamArtworkBudget triggers only <= 128MB so 192MB TVs stay 1080p");

        String posterSrc = readTvSrc("ImmersivePoster.java");
        check(
                !posterSrc.contains("composeFeatheredHeroBitmap")
                        && !posterSrc.contains("HERO_FEATHERED_CACHE.")
                        && !posterSrc.contains("HERO_FEATHERED_CACHE =")
                        && !posterSrc.contains("decodeHeroPreviewBytes")
                        && !posterSrc.contains("drawUnstretchedVerticalFallback"),
                "ImmersivePoster genuinely deleted portrait-crop and feathered-downscale code");
        check(
                posterSrc.contains("memoryClassMb > 192")
                        && posterSrc.contains("5 * 1024 * 1024")
                        && posterSrc.contains("ImageLoader.readDiskCachedPoster("),
                "ImmersivePoster preserves required cache budget and explicit landscape disk check");

        // 3. TvTmdbArtworkClient search, image ranking, proxy rewrite & DoH compliance
        String tmdbSearchJson =
                "{\"results\":["
                        + "{\"id\":100,\"media_type\":\"movie\",\"title\":\"三体\",\"release_date\":\"2015-01-01\"},"
                        + "{\"id\":2023,\"media_type\":\"tv\",\"name\":\"三体\",\"first_air_date\":\"2023-01-15\",\"backdrop_path\":\"/bd.jpg\"}"
                        + "]}";
        String[] best = TvTmdbArtworkClient.parseTmdbSearchBest(tmdbSearchJson, "三体", "2023", true);
        check(
                best != null && "tv".equals(best[0]) && "2023".equals(best[1]),
                "TvTmdbArtworkClient.parseTmdbSearchBest selects matching TV series & year");

        String tmdbDetailJson =
                "{\"id\":2023,\"images\":{"
                        + "\"backdrops\":["
                        + "{\"file_path\":\"/too_narrow.jpg\",\"width\":1024,\"height\":768,\"iso_639_1\":null,\"vote_average\":9.0},"
                        + "{\"file_path\":\"/hd_clean.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null,\"vote_average\":8.4},"
                        + "{\"file_path\":\"/hd_en.jpg\",\"width\":1280,\"height\":720,\"iso_639_1\":\"en\",\"vote_average\":8.5}"
                        + "],"
                        + "\"logos\":["
                        + "{\"file_path\":\"/logo_svg.svg\",\"width\":600,\"height\":200,\"iso_639_1\":\"zh\",\"vote_average\":9.9},"
                        + "{\"file_path\":\"/logo_en.png\",\"width\":600,\"height\":200,\"iso_639_1\":\"en\",\"vote_average\":9.0},"
                        + "{\"file_path\":\"/logo_zh.png\",\"width\":640,\"height\":220,\"iso_639_1\":\"zh\",\"vote_average\":7.5}"
                        + "]}}";
        TvTmdbArtworkClient.ArtworkResult tmdbRes =
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                        "2023", "tv", tmdbDetailJson, "https://tmdb-img.example.test");
        check(
                tmdbRes != null
                        && "https://tmdb-img.example.test/t/p/w1280/hd_clean.jpg"
                                .equals(tmdbRes.backdropUrl)
                        && "https://tmdb-img.example.test/t/p/original/hd_clean.jpg"
                                .equals(tmdbRes.backdropOriginalUrl)
                        && "https://tmdb-img.example.test/t/p/original/logo_zh.png"
                                .equals(tmdbRes.logoUrl),
                "TvTmdbArtworkClient ranks 16:9 textless backdrop & zh PNG ClearLogo > en/svg");

        check(
                TvTmdbArtworkClient.shouldUseDohForHost("api.themoviedb.org")
                        && TvTmdbArtworkClient.shouldUseDohForHost("image.tmdb.org")
                        && !TvTmdbArtworkClient.shouldUseDohForHost("img1.doubanio.com"),
                "TvTmdbArtworkClient enables DoH for TMDB domains");

        String tmdbSrc = readTvSrc("TvTmdbArtworkClient.java");
        check(
                !tmdbSrc.contains("223.5.5.5")
                        && !tmdbSrc.contains("1.12.12.12")
                        && tmdbSrc.contains("Cms.resolveViaDoh("),
                "TvTmdbArtworkClient delegates DoH to Cms.resolveViaDoh without literal IPs");

        // 4. Emby direct Logo/Backdrop & /Images/Primary header probe
        String embyPrimary =
                "https://emby.example.test:8096/emby/Items/item42/Images/Primary?maxWidth=500&tag=abc#mm-emby=acc1";
        String[] embyUrls = ImmersivePoster.extractEmbyArtworkUrls(embyPrimary);
        check(
                embyUrls != null
                        && "https://emby.example.test:8096/emby/Items/item42/Images/Backdrop?maxWidth=1920#mm-emby=acc1"
                                .equals(embyUrls[0])
                        && "https://emby.example.test:8096/emby/Items/item42/Images/Logo?maxWidth=800#mm-emby=acc1"
                                .equals(embyUrls[1]),
                "extractEmbyArtworkUrls maps /Images/Primary to Backdrop & Logo preserving #mm-emby");
        check(
                "https://emby.example.test:8096/emby/Items/item42/Images/Primary?maxWidth=800#mm-emby=acc1"
                        .equals(ImageLoader.toEmbyPrimaryProbeUrl(embyUrls[1])),
                "ImageLoader.toEmbyPrimaryProbeUrl probes /Images/Primary for Emby token");

        // 5. SeriesScrapeStore.OverrideRecord backdropUrl + logoUrl JSON round-trip
        SeriesScrapeStore.OverrideRecord ov = new SeriesScrapeStore.OverrideRecord();
        ov.key = "item:site1::v99";
        ov.backdropUrl = "https://img.example.test/backdrop.jpg";
        ov.logoUrl = "https://img.example.test/logo.png";
        JSONObject ovJson = ov.toJson();
        SeriesScrapeStore.OverrideRecord restored =
                SeriesScrapeStore.OverrideRecord.fromJson(ov.key, ovJson);
        check(
                restored != null
                        && ov.backdropUrl.equals(restored.backdropUrl)
                        && ov.logoUrl.equals(restored.logoUrl)
                        && !restored.isEmpty(),
                "SeriesScrapeStore.OverrideRecord persists & restores backdropUrl and logoUrl");

        // 6. ImageLoader: upgradePosterUrl, pool expansion, negative cache, 0x0 reuse, ClearLogo
        // ARGB_8888
        check(
                "https://image.tmdb.org/t/p/w780/p.jpg"
                                .equals(
                                        ImageLoader.upgradePosterUrl(
                                                "https://image.tmdb.org/t/p/w342/p.jpg", false))
                        && "https://image.tmdb.org/t/p/w1280/b.jpg"
                                .equals(
                                        ImageLoader.upgradePosterUrl(
                                                "https://image.tmdb.org/t/p/w500/b.jpg",
                                                false,
                                                true))
                        && "https://image.tmdb.org/t/p/original/b.jpg"
                                .equals(
                                        ImageLoader.upgradePosterUrl(
                                                "https://image.tmdb.org/t/p/w780/b.jpg",
                                                true,
                                                true)),
                "ImageLoader.upgradePosterUrl upgrades TMDB posters to w780 and landscapes to w1280/original");

        ThreadPoolExecutor smallPool =
                new ThreadPoolExecutor(3, 4, 10, TimeUnit.SECONDS, new LinkedBlockingQueue<>());
        ImageLoader.ensureArtworkPoolCapacity(smallPool);
        check(
                smallPool.getCorePoolSize() >= 8 && smallPool.getMaximumPoolSize() >= 10,
                "ImageLoader.ensureArtworkPoolCapacity expands pool to 8..10 threads");
        smallPool.shutdownNow();

        ImageLoader.recordNegativeHost("dead.example.test", 30_000L);
        ImageLoader.recordNegativeUrl("https://dead.example.test/404.jpg", 30_000L);
        check(
                ImageLoader.isNegativeHost("dead.example.test")
                        && !ImageLoader.isNegativeHost("live.example.test")
                        && ImageLoader.isNegativeUrl("https://dead.example.test/404.jpg"),
                "ImageLoader negative host/url caches track failures");

        String loaderSrc = readTvSrc("ImageLoader.java");
        check(
                loaderSrc.contains("loadTransparentArtworkBitmap(")
                        && loaderSrc.contains("POSTER_DISK_INDEX")
                        && loaderSrc.contains("LAST_CACHE_KEY_BY_URL.get(address)"),
                "ImageLoader includes loadTransparentArtworkBitmap, disk index, and LAST_CACHE_KEY_BY_URL reuse");

        // 7. HomeScreen zero delays, HeroCrossfadeDrawable, TvArtisticTitleView,
        // DoubanScoreRepository
        check(
                HomeScreen.curatedCatalogRefreshDelayMs(false, false) == 0L
                        && HomeScreen.curatedCatalogRefreshDelayMs(true, true) == 0L
                        && HomeScreen.acceptHeroRepeat(0, 1)
                        && !HomeScreen.acceptHeroRepeat(3, 1)
                        && HomeScreen.acceptHeroRepeat(4, 140)
                        && HomeScreen.curatedShelfHydrateDelayMs(true) == 0L
                        && HomeScreen.curatedShelfHydrateDelayMs(false) == 0L,
                "HomeScreen handles deliberate carousel presses immediately and paces held repeats");

        String homeSrc = readTvSrc("HomeScreen.java");
        String doubanRepoSrc = readTvSrc("DoubanScoreRepository.java");
        String titleSrc = readTvSrc("TvArtisticTitleView.java");
        check(
                homeSrc.contains("TvArtisticTitleView")
                        && homeSrc.contains("ScaleType.CENTER_CROP")
                        && !homeSrc.contains("ScaleType.FIT_XY")
                        && homeSrc.contains("PorterDuff.Mode.DST_IN")
                        && !homeSrc.contains("PorterDuff.Mode.ADD")
                        && !homeSrc.contains("clearToPlaceholder")
                        && !homeSrc.contains("canvas.drawColor(0xff0b0e14)")
                        && !doubanRepoSrc.contains("2800L"),
                "HomeScreen mounts TvArtisticTitleView + CENTER_CROP + DST_IN alpha feathering without flash-to-black or ADD overexposure, and DoubanScoreRepository drops 2800ms delay");

        Cms.Video subVid = new Cms.Video();
        subVid.title = "沙丘2 Dune: Part Two 4K";
        check(
                "Dune: Part Two".equals(TvArtisticTitleView.extractEnglishSubtitle(subVid)),
                "TvArtisticTitleView.extractEnglishSubtitle extracts clean English subtitle");
        check(
                titleSrc.contains("loadTransparentArtworkBitmap(")
                        && titleSrc.contains("Typeface.SERIF"),
                "TvArtisticTitleView uses ARGB_8888 ClearLogo loader and SERIF calligraphy fallback");

        // 8. SingleFlight global deduplication in ImmersivePoster & daemon pool compliance
        String flightKeyA = ImmersivePoster.wideFlightKey("三体", "2023", "", "");
        String flightKeyB = ImmersivePoster.wideFlightKey("三体", "2023", "emby://1", "");
        check(
                !flightKeyA.equals(flightKeyB)
                        && flightKeyA.equals(ImmersivePoster.wideFlightKey("三体", "2023", "", "")),
                "ImmersivePoster.wideFlightKey deduplicates identical titles while separating Emby keys");

        final AtomicInteger flightExecutions = new AtomicInteger(0);
        final CountDownLatch readyLatch = new CountDownLatch(6);
        final CountDownLatch factoryEntered = new CountDownLatch(1);
        final CountDownLatch releaseFactory = new CountDownLatch(1);
        final CopyOnWriteArrayList<Thread> callerThreads = new CopyOnWriteArrayList<>();
        ExecutorService callers = Executors.newFixedThreadPool(6);
        List<Future<ImmersivePoster.ResolvedWideResult>> flightFutures = new ArrayList<>();
        for (int i = 0; i < 6; i++) {
            flightFutures.add(
                    callers.submit(
                            () -> {
                                callerThreads.add(Thread.currentThread());
                                readyLatch.countDown();
                                readyLatch.await(3, TimeUnit.SECONDS);
                                return ImmersivePoster.ARTWORK_RACE_FLIGHT.get(
                                        flightKeyA,
                                        () -> {
                                            flightExecutions.incrementAndGet();
                                            factoryEntered.countDown();
                                            releaseFactory.await(3, TimeUnit.SECONDS);
                                            return new ImmersivePoster.ResolvedWideResult(
                                                    null,
                                                    "https://img.example.test/3body.jpg",
                                                    "https://img.example.test/3body-logo.png",
                                                    0xff112233,
                                                    0xff223344);
                                        });
                            }));
        }
        check(
                readyLatch.await(3, TimeUnit.SECONDS) && factoryEntered.await(3, TimeUnit.SECONDS),
                "SingleFlight 6 callers aligned and factory started");
        long waitDeadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
        while (System.nanoTime() < waitDeadline) {
            int parked = 0;
            for (Thread t : callerThreads) {
                Thread.State st = t.getState();
                if (st == Thread.State.WAITING || st == Thread.State.TIMED_WAITING) {
                    parked++;
                }
            }
            if (parked >= 6) break;
            Thread.sleep(2L);
        }
        releaseFactory.countDown();
        int sameResultCount = 0;
        for (Future<ImmersivePoster.ResolvedWideResult> f : flightFutures) {
            ImmersivePoster.ResolvedWideResult r = f.get(3, TimeUnit.SECONDS);
            if (r != null && "https://img.example.test/3body.jpg".equals(r.backdropUrl)) {
                sameResultCount++;
            }
        }
        callers.shutdownNow();
        check(
                flightExecutions.get() == 1 && sameResultCount == 6,
                "ImmersivePoster.ARTWORK_RACE_FLIGHT executes race task once across 6 concurrent callers");

        check(
                posterSrc.contains("ARTWORK_RACE_FLIGHT.get(")
                        && posterSrc.contains("activeHeroFuture.cancel(false)")
                        && !posterSrc.contains("activeHeroFuture.cancel(true)")
                        && posterSrc.contains("downloadImageBytes(a, candidate, 5500)")
                        && posterSrc.contains("t.setDaemon(true)")
                        && loaderSrc.contains("t.setDaemon(true)"),
                "ImmersivePoster wires ARTWORK_RACE_FLIGHT, avoids interrupting shared flights on swipe, passes Context to downloadImageBytes, and uses daemon pools");

        // 9. Hero vertical height budget & TvArtisticTitleView bounds at 100%, 110%, 120% UI scale
        int[] winHeightsDp = {540, 491, 450}; // 100%, 110%, 120% on 1080p TV
        for (int winHDp : winHeightsDp) {
            int heroH = HomeScreen.computeCuratedHeroHeightDp(winHDp, true, true);
            int usableInfoH = heroH - 70 - 20;
            int maxInfoH = HomeScreen.estimateCuratedHeroMaxInfoHeightDp(winHDp, true);
            check(
                    maxInfoH <= usableInfoH && (winHDp - heroH) >= 115,
                    "Hero info budget fits below 70dp top bar & leaves shelf visible at winHDp="
                            + winHDp
                            + " (info="
                            + maxInfoH
                            + " <= usable="
                            + usableInfoH
                            + ")");
        }
        check(
                HomeScreen.estimateCuratedHeroMaxInfoHeightDp(540, false)
                                <= (HomeScreen.computeCuratedHeroHeightDp(540, false, false) - 40)
                        && TvArtisticTitleView.estimateMaxTitleHeightDp(54, 64, true) <= 64
                        && homeSrc.contains("artisticTitle.setMaxLogoBoundsDp(logoMaxW, logoMaxH)")
                        && homeSrc.contains("artisticTitle.setMaxTextHeightDp(textMaxH)")
                        && titleSrc.contains("maxTextHeightPx"),
                "Hero non-fullBleed budget and TvArtisticTitleView max logo/text height caps enforced");

        // 10. SeriesScrapeStore override precedence over Emby + TMDB priority-1 upgrade & bundle
        // cache clear
        String[] embyPair =
                new String[] {
                    "https://emby.example.test/emby/Items/9/Images/Backdrop?maxWidth=1920#mm-emby=a1",
                    "https://emby.example.test/emby/Items/9/Images/Logo?maxWidth=800#mm-emby=a1"
                };
        List<String> fetchedUrls = new ArrayList<>();
        ImmersivePoster.PriorityArtworkSelection<String> overrideWin =
                ImmersivePoster.resolveOverrideOrEmby(
                        "https://override.example.test/bd.jpg",
                        "",
                        embyPair,
                        url -> {
                            fetchedUrls.add("ov:" + url);
                            return new byte[] {1, 2, 3, 4};
                        },
                        url -> {
                            fetchedUrls.add("emby:" + url);
                            return new byte[] {5, 6, 7, 8};
                        },
                        bytes -> (bytes != null && bytes.length == 4) ? "decoded" : null);
        check(
                overrideWin != null
                        && overrideWin.fromOverride
                        && "https://override.example.test/bd.jpg".equals(overrideWin.backdropUrl)
                        && overrideWin.logoUrl.isEmpty()
                        && !fetchedUrls.contains("emby:" + embyPair[1])
                        && !fetchedUrls.contains("emby:" + embyPair[0]),
                "An explicit backdrop does not preselect a language-unknown Emby logo");

        ImmersivePoster.PriorityArtworkSelection<String> embyFallback =
                ImmersivePoster.resolveOverrideOrEmby(
                        "",
                        "",
                        embyPair,
                        url -> null,
                        url -> new byte[] {5, 6, 7, 8},
                        bytes -> (bytes != null && bytes.length == 4) ? "decoded" : null);
        check(
                embyFallback != null
                        && !embyFallback.fromOverride
                        && embyPair[0].equals(embyFallback.backdropUrl)
                        && embyFallback.logoUrl.isEmpty(),
                "Emby provides its backdrop while the localized title resolves independently");

        Cms.Video cacheVid = new Cms.Video();
        cacheVid.title = "沙丘2";
        cacheVid.year = "2024";
        ImmersivePoster.putResolvedArtworkBundle(
                "沙丘2",
                "2024",
                new ImmersivePoster.ArtworkBundle(
                        "https://douban.example.test/bd.jpg", "", 0xff111111, 0xff222222, 100L));
        check(
                ImmersivePoster.peekResolvedArtwork(null, cacheVid) != null,
                "ImmersivePoster bundle cache stores resolved artwork before TMDB key change");
        TvTmdbArtworkClient.clearCache();
        check(
                ImmersivePoster.peekResolvedArtwork(null, cacheVid) == null
                        && tmdbSrc.contains("ImmersivePoster.clearBundleCache()")
                        && posterSrc.contains("hit.priority < bestWideHit.priority")
                        && posterSrc.contains("bestWideHit.wide.recycle()"),
                "TvTmdbArtworkClient.clearCache/saveConfig invalidates ImmersivePoster bundle cache & race upgrades priority-1 TMDB hit");

        // 11. Challenger R2 Regression Checks (4 confirmed bugs + TvArtisticTitleView clamp safety)
        // 11a. Interrupted/cancelled or transient-error resolveArtwork must NOT poison
        // NEGATIVE_CACHE_UNTIL
        TvTmdbArtworkClient.clearCache();
        final AtomicInteger searchHits = new AtomicInteger(0);
        final CountDownLatch slowSearchStarted = new CountDownLatch(1);
        final CountDownLatch allowSlowSearchFinish = new CountDownLatch(1);
        final AtomicInteger transientMode = new AtomicInteger(0); // 0=slow-interrupt, 1=503, 2=200
        final AtomicReference<String> detailQuery = new AtomicReference<>("");
        HttpServer tmdbMock = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        tmdbMock.createContext(
                "/3/search/multi",
                ex -> {
                    int call = searchHits.incrementAndGet();
                    int mode = transientMode.get();
                    if (mode == 0 && call == 1) {
                        slowSearchStarted.countDown();
                        try {
                            allowSlowSearchFinish.await(2, TimeUnit.SECONDS);
                        } catch (InterruptedException ignored) {
                        }
                        byte[] resp = "{\"results\":[]}".getBytes(StandardCharsets.UTF_8);
                        ex.sendResponseHeaders(200, resp.length);
                        try (OutputStream os = ex.getResponseBody()) {
                            os.write(resp);
                        }
                        return;
                    }
                    if (mode == 1) {
                        byte[] resp =
                                "{\"status_message\":\"busy\"}".getBytes(StandardCharsets.UTF_8);
                        ex.sendResponseHeaders(503, resp.length);
                        try (OutputStream os = ex.getResponseBody()) {
                            os.write(resp);
                        }
                        return;
                    }
                    byte[] resp =
                            ("{\"results\":[{\"id\":9001,\"media_type\":\"tv\",\"original_language\":\"ko\",\"name\":\"中断恢复剧\","
                                            + "\"first_air_date\":\"2024-05-01\",\"backdrop_path\":\"/ok_bd.jpg\"}]}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        tmdbMock.createContext(
                "/3/tv/9001",
                ex -> {
                    detailQuery.set(ex.getRequestURI().getRawQuery());
                    byte[] resp =
                            ("{\"id\":9001,\"images\":{\"backdrops\":["
                                            + "{\"file_path\":\"/ok_bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}"
                                            + "],\"logos\":["
                                            + "{\"file_path\":\"/ok_logo.png\",\"width\":500,\"height\":180,\"iso_639_1\":\"zh\"}"
                                            + "]}}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        tmdbMock.start();
        ExecutorService cancelExec = Executors.newSingleThreadExecutor();
        try {
            String mockBase = "http://127.0.0.1:" + tmdbMock.getAddress().getPort();
            String testKey = "tmdb-test-key-00000001";
            Future<TvTmdbArtworkClient.ArtworkResult> cancelledFuture =
                    cancelExec.submit(
                            () ->
                                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                                            testKey, mockBase, mockBase, "中断恢复剧", "2024", true));
            check(
                    slowSearchStarted.await(3, TimeUnit.SECONDS),
                    "Mock TMDB slow search entered before cancel(true)");
            cancelledFuture.cancel(true);
            allowSlowSearchFinish.countDown();
            try {
                cancelledFuture.get(2, TimeUnit.SECONDS);
            } catch (Exception ignored) {
            }

            // Transient 503 must also not poison negative cache
            transientMode.set(1);
            TvTmdbArtworkClient.ArtworkResult res503 =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "中断恢复剧", "2024", true);
            check(res503 == null, "Transient HTTP 503 returns null without throwing");

            // Now server returns 200 -> MUST NOT be blocked by NEGATIVE_CACHE_UNTIL!
            transientMode.set(2);
            int hitsBefore = searchHits.get();
            TvTmdbArtworkClient.ArtworkResult recovered =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "中断恢复剧", "2024", true);
            check(
                    recovered != null
                            && searchHits.get() > hitsBefore
                            && (mockBase + "/t/p/w1280/ok_bd.jpg").equals(recovered.backdropUrl)
                            && (mockBase + "/t/p/original/ok_logo.png").equals(recovered.logoUrl),
                    "Cancelled/transient resolveArtwork does NOT poison NEGATIVE_CACHE_UNTIL");
            check(
                    detailQuery.get().contains("append_to_response=images,translations")
                            && detailQuery.get().contains("language=zh-CN")
                            && detailQuery
                                    .get()
                                    .contains("include_image_language=zh,en,null,cn,ko"),
                    "Localized detail requests include Chinese and English logos as well as untagged and original-language backdrops");
        } finally {
            cancelExec.shutdownNow();
            tmdbMock.stop(0);
            TvTmdbArtworkClient.clearCache();
        }
        check(
                posterSrc.contains("f.cancel(f != tmdbFuture)"),
                "ImmersivePoster race finally isolates tmdbFuture with cancel(false)");

        // 11b. ClearLogo strict language hierarchy: zh > en > null regardless of votes/format
        String skewedEnVsNullJson =
                "{\"id\":501,\"images\":{\"logos\":["
                        + "{\"file_path\":\"/logo_null_hot.png\",\"width\":500,\"height\":180,\"iso_639_1\":null,\"vote_average\":9.5,\"vote_count\":20},"
                        + "{\"file_path\":\"/logo_en_low.png\",\"width\":300,\"height\":110,\"iso_639_1\":\"en\",\"vote_average\":0.0,\"vote_count\":0}"
                        + "]}}";
        TvTmdbArtworkClient.ArtworkResult enWinsNull =
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                        "501", "tv", skewedEnVsNullJson, "https://tmdb-img.example.test");
        check(
                enWinsNull != null && enWinsNull.logoUrl.isEmpty(),
                "No title metadata means neither English nor an unlabeled logo can be selected");

        String skewedZhVsEnJson =
                "{\"id\":502,\"images\":{\"logos\":["
                        + "{\"file_path\":\"/logo_en_hot.png\",\"width\":500,\"height\":180,\"iso_639_1\":\"en\",\"vote_average\":10.0,\"vote_count\":30},"
                        + "{\"file_path\":\"/logo_zh_jpg.jpg\",\"width\":300,\"height\":110,\"iso_639_1\":\"zh\",\"vote_average\":0.0,\"vote_count\":0}"
                        + "]}}";
        TvTmdbArtworkClient.ArtworkResult zhWinsEn =
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                        "502", "tv", skewedZhVsEnJson, "https://tmdb-img.example.test");
        check(
                zhWinsEn != null
                        && "https://tmdb-img.example.test/t/p/original/logo_zh_jpg.jpg"
                                .equals(zhWinsEn.logoUrl),
                "ClearLogo priority strictly enforces zh > en despite high-voted en PNG");

        // 11c. normalizeProxyBase handles uppercase schemes and rejects unknown schemes
        check(
                "https://proxy.example.test/tmdb"
                                .equals(
                                        TvTmdbArtworkClient.normalizeProxyBase(
                                                "HTTPS://proxy.example.test/tmdb/"))
                        && "http://proxy.example.test:8080"
                                .equals(
                                        TvTmdbArtworkClient.normalizeProxyBase(
                                                "HTTP://proxy.example.test:8080/"))
                        && "https://proxy.example.test/tmdb"
                                .equals(
                                        TvTmdbArtworkClient.normalizeProxyBase(
                                                "proxy.example.test/tmdb/"))
                        && ""
                                .equals(
                                        TvTmdbArtworkClient.normalizeProxyBase(
                                                "ftp://proxy.example.test"))
                        && "".equals(TvTmdbArtworkClient.normalizeProxyBase("https:///onlypath")),
                "TvTmdbArtworkClient.normalizeProxyBase normalizes uppercase schemes and rejects invalid URLs");

        // 11d. 0x0 -> 320x480 LAST_CACHE_KEY_BY_URL reuse for 500x750 & 600x900 on 240x350 /
        // 200x292 cards
        LruCache<String, Bitmap> posterCache = new LruCache<>(32);
        String url500 = "https://img1.doubanio.com/view/photo/l_ratio_poster/public/p500.jpg";
        Bitmap bmp500 = Bitmap.createBitmap(500, 750, Bitmap.Config.RGB_565);
        String preLayoutCropKey = ImageDecodePolicy.cacheKey(url500, 320, 480, true, false);
        ImageLoader.putCachedBitmap(posterCache, url500, preLayoutCropKey, bmp500);
        check(
                ImageLoader.cachedPosterBitmapFromCache(posterCache, true, url500, 240, 350)
                                == bmp500
                        && ImageLoader.cachedPosterBitmapFromCache(
                                        posterCache, true, url500, 200, 292)
                                == bmp500,
                "500x750 cached under 320x480 reuses cleanly via LAST_CACHE_KEY_BY_URL for 240x350 & 200x292 cards");

        String url600 = "https://img1.doubanio.com/view/photo/l_ratio_poster/public/p600.jpg";
        Bitmap bmp600 = Bitmap.createBitmap(600, 900, Bitmap.Config.RGB_565);
        String preLayoutFitKey = ImageDecodePolicy.cacheKey(url600, 320, 480, false, false);
        ImageLoader.putCachedBitmap(posterCache, url600, preLayoutFitKey, bmp600);
        check(
                ImageLoader.cachedPosterBitmapFromCache(posterCache, true, url600, 240, 350)
                                == bmp600
                        && ImageLoader.cachedPosterBitmapFromCache(
                                        posterCache, true, url600, 200, 292)
                                == bmp600,
                "600x900 cached under 320x480 fit key reuses cleanly for 240x350 & 200x292 cards");

        String urlTiny = "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p100.jpg";
        Bitmap bmpTiny = Bitmap.createBitmap(100, 150, Bitmap.Config.RGB_565);
        String tinyKey = ImageDecodePolicy.cacheKey(urlTiny, 320, 480, true, false);
        ImageLoader.putCachedBitmap(posterCache, urlTiny, tinyKey, bmpTiny);
        check(
                ImageLoader.cachedPosterBitmapFromCache(posterCache, true, urlTiny, 600, 900)
                                == null
                        && ImageLoader.cachedPosterBitmapFromCache(
                                        posterCache, true, urlTiny, 240, 350)
                                == null,
                "Tiny 100x150 thumbnail is never reused for 600x900 or 240x350 targets");

        int startLoadIdx = loaderSrc.indexOf("private static void startPosterLoad(");
        String startLoadBody = startLoadIdx >= 0 ? loaderSrc.substring(startLoadIdx) : "";
        check(
                startLoadBody.contains("downscaleTvCardPosterIfOversized(")
                        && titleSrc.contains("explicitMaxLogoHeight")
                        && titleSrc.contains("resolveLogoHeightCapPx(")
                        && titleSrc.contains("resolveTextHeightCapPx("),
                "ImageLoader.startPosterLoad downscales oversized TV cards and TvArtisticTitleView delegates compact caps cleanly");

        // 12. Iteration 4 Surgical Fix Regressions
        // 12a. [T1-truncated-search-json-poison]: truncated JSON & error envelope without "results"
        // must NOT poison NEGATIVE_CACHE_UNTIL; valid {"results":[]} MUST poison
        TvTmdbArtworkClient.clearCache();
        final AtomicInteger searchPoisonMode = new AtomicInteger(0);
        final AtomicInteger searchPoisonHits = new AtomicInteger(0);
        HttpServer poisonServer = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        poisonServer.createContext(
                "/3/search/multi",
                ex -> {
                    searchPoisonHits.incrementAndGet();
                    int m = searchPoisonMode.get();
                    String body;
                    if (m == 0) {
                        body = "{\"results\":[{\"id\":1";
                    } else if (m == 1) {
                        body = "{\"status_code\":7,\"status_message\":\"Invalid API key\"}";
                    } else if (m == 2) {
                        body = "{\"results\":[]}";
                    } else {
                        String q = ex.getRequestURI().getRawQuery();
                        String showName =
                                (q != null && q.contains("ProxyErrShow"))
                                        ? "ProxyErrShow"
                                        : "TruncShow";
                        body =
                                "{\"results\":[{\"id\":9102,\"media_type\":\"tv\",\"name\":\""
                                        + showName
                                        + "\",\"first_air_date\":\"2024-05-01\",\"backdrop_path\":\"/rec_bd.jpg\"}]}";
                    }
                    byte[] resp = body.getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        poisonServer.createContext(
                "/3/tv/9102",
                ex -> {
                    byte[] resp =
                            ("{\"id\":9102,\"images\":{\"backdrops\":["
                                            + "{\"file_path\":\"/rec_bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}"
                                            + "],\"logos\":["
                                            + "{\"file_path\":\"/rec_logo.png\",\"width\":500,\"height\":180,\"iso_639_1\":\"zh\"}"
                                            + "]}}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        poisonServer.start();
        try {
            String mockBase = "http://127.0.0.1:" + poisonServer.getAddress().getPort();
            String testKey = "tmdb-test-key-00000002";

            // Truncated JSON on HTTP 200
            searchPoisonMode.set(0);
            TvTmdbArtworkClient.ArtworkResult rTrunc =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "TruncShow", "2024", true);
            int hitsAfterTrunc = searchPoisonHits.get();
            searchPoisonMode.set(3);
            TvTmdbArtworkClient.ArtworkResult rAfterTrunc =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "TruncShow", "2024", true);
            check(
                    rTrunc == null
                            && rAfterTrunc != null
                            && searchPoisonHits.get() > hitsAfterTrunc
                            && (mockBase + "/t/p/w1280/rec_bd.jpg").equals(rAfterTrunc.backdropUrl)
                            && (mockBase + "/t/p/original/rec_logo.png")
                                    .equals(rAfterTrunc.logoUrl),
                    "HTTP 200 truncated search JSON does NOT poison NEGATIVE_CACHE_UNTIL");

            // Reverse-proxy error JSON lacking "results" on HTTP 200
            searchPoisonMode.set(1);
            TvTmdbArtworkClient.ArtworkResult rErrEnv =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "ProxyErrShow", "2024", true);
            int hitsAfterErrEnv = searchPoisonHits.get();
            searchPoisonMode.set(3);
            TvTmdbArtworkClient.ArtworkResult rAfterErrEnv =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "ProxyErrShow", "2024", true);
            check(
                    rErrEnv == null
                            && rAfterErrEnv != null
                            && searchPoisonHits.get() > hitsAfterErrEnv
                            && (mockBase + "/t/p/w1280/rec_bd.jpg")
                                    .equals(rAfterErrEnv.backdropUrl),
                    "HTTP 200 error JSON lacking results array does NOT poison NEGATIVE_CACHE_UNTIL");

            // Valid empty {"results":[]} still negative-caches
            searchPoisonMode.set(2);
            TvTmdbArtworkClient.ArtworkResult rEmpty =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "EmptyShow", "2024", true);
            int hitsAfterEmpty = searchPoisonHits.get();
            searchPoisonMode.set(3);
            TvTmdbArtworkClient.ArtworkResult rCachedNeg =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "EmptyShow", "2024", true);
            check(
                    rEmpty == null
                            && rCachedNeg == null
                            && searchPoisonHits.get() == hitsAfterEmpty,
                    "Valid HTTP 200 {\"results\":[]} still populates NEGATIVE_CACHE_UNTIL");
        } finally {
            poisonServer.stop(0);
            TvTmdbArtworkClient.clearCache();
        }

        // 12b. [T1-interrupted-singleflight-overlap]: external f1.cancel(true) must NOT cause
        // overlapping caller f2 to return null
        TvTmdbArtworkClient.clearCache();
        final AtomicInteger overlapSearchHits = new AtomicInteger(0);
        final CountDownLatch overlapFirstStarted = new CountDownLatch(1);
        final CountDownLatch overlapAllowFinish = new CountDownLatch(1);
        HttpServer overlapServer = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        overlapServer.createContext(
                "/3/search/multi",
                ex -> {
                    int hit = overlapSearchHits.incrementAndGet();
                    if (hit == 1) {
                        overlapFirstStarted.countDown();
                        try {
                            overlapAllowFinish.await(3, TimeUnit.SECONDS);
                        } catch (InterruptedException ignored) {
                        }
                        byte[] resp = "{\"results\":[]}".getBytes(StandardCharsets.UTF_8);
                        ex.sendResponseHeaders(200, resp.length);
                        try (OutputStream os = ex.getResponseBody()) {
                            os.write(resp);
                        }
                        return;
                    }
                    byte[] resp =
                            ("{\"results\":[{\"id\":9202,\"media_type\":\"tv\",\"name\":\"OverlapShow\","
                                            + "\"first_air_date\":\"2024-05-01\",\"backdrop_path\":\"/ov_bd.jpg\"}]}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        overlapServer.createContext(
                "/3/tv/9202",
                ex -> {
                    byte[] resp =
                            ("{\"id\":9202,\"images\":{\"backdrops\":["
                                            + "{\"file_path\":\"/ov_bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}"
                                            + "],\"logos\":["
                                            + "{\"file_path\":\"/ov_logo.png\",\"width\":500,\"height\":180,\"iso_639_1\":\"zh\"}"
                                            + "]}}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        overlapServer.start();
        ExecutorService overlapExec = Executors.newFixedThreadPool(2);
        try {
            String mockBase = "http://127.0.0.1:" + overlapServer.getAddress().getPort();
            String testKey = "tmdb-test-key-00000003";
            Future<TvTmdbArtworkClient.ArtworkResult> f1 =
                    overlapExec.submit(
                            () ->
                                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                                            testKey,
                                            mockBase,
                                            mockBase,
                                            "OverlapShow",
                                            "2024",
                                            true));
            check(
                    overlapFirstStarted.await(3, TimeUnit.SECONDS),
                    "Overlap flight f1 entered slow search");

            final AtomicReference<Thread> f2Thread = new AtomicReference<>();
            Future<TvTmdbArtworkClient.ArtworkResult> f2 =
                    overlapExec.submit(
                            () -> {
                                f2Thread.set(Thread.currentThread());
                                return TvTmdbArtworkClient.resolveArtworkWithConfig(
                                        testKey, mockBase, mockBase, "OverlapShow", "2024", true);
                            });

            long overlapWaitDeadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
            while (System.nanoTime() < overlapWaitDeadline) {
                Thread t2 = f2Thread.get();
                if (t2 != null) {
                    Thread.State st = t2.getState();
                    if (st == Thread.State.WAITING || st == Thread.State.TIMED_WAITING) {
                        break;
                    }
                }
                Thread.sleep(2L);
            }

            f1.cancel(true);
            overlapAllowFinish.countDown();
            try {
                f1.get(2, TimeUnit.SECONDS);
            } catch (Exception ignored) {
            }
            TvTmdbArtworkClient.ArtworkResult r2 = f2.get(3, TimeUnit.SECONDS);
            check(
                    r2 != null
                            && overlapSearchHits.get() >= 2
                            && (mockBase + "/t/p/w1280/ov_bd.jpg").equals(r2.backdropUrl)
                            && (mockBase + "/t/p/original/ov_logo.png").equals(r2.logoUrl),
                    "External f1.cancel(true) does NOT cause overlapping caller f2 to return null");

            // Pre-interrupted caller returns null cleanly without touching server
            int hitsBeforePreIntr = overlapSearchHits.get();
            Thread.currentThread().interrupt();
            TvTmdbArtworkClient.ArtworkResult preIntrRes =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "PreIntrShow", "2024", true);
            boolean wasCleared = Thread.interrupted();
            check(
                    preIntrRes == null
                            && wasCleared
                            && overlapSearchHits.get() == hitsBeforePreIntr,
                    "Pre-interrupted caller returns null without initiating IN_FLIGHT request");
        } finally {
            overlapExec.shutdownNow();
            overlapServer.stop(0);
            TvTmdbArtworkClient.clearCache();
        }

        // 12c. TvArtisticTitleView.setCompactMode(true) -> setCompactMode(false) resets
        // non-explicit maxTextHeightPx
        float testDensity = 2f;
        int compactTextPx = TvArtisticTitleView.resolveTextHeightCapPx(0, false, true, testDensity);
        int resetTextPx =
                TvArtisticTitleView.resolveTextHeightCapPx(
                        compactTextPx, false, false, testDensity);
        int compactLogoPx =
                TvArtisticTitleView.resolveLogoHeightCapPx(
                        Math.round(88f * testDensity), false, true, testDensity);
        int resetLogoPx =
                TvArtisticTitleView.resolveLogoHeightCapPx(
                        compactLogoPx, false, false, testDensity);
        int explicitTextPx = 96;
        int explicitAfterCompact =
                TvArtisticTitleView.resolveTextHeightCapPx(explicitTextPx, true, true, testDensity);
        int explicitAfterReset =
                TvArtisticTitleView.resolveTextHeightCapPx(
                        explicitAfterCompact, true, false, testDensity);
        check(
                compactTextPx == Math.round(64f * testDensity)
                        && resetTextPx == 0
                        && compactLogoPx == Math.round(54f * testDensity)
                        && resetLogoPx == Math.round(88f * testDensity)
                        && explicitAfterCompact == explicitTextPx
                        && explicitAfterReset == explicitTextPx,
                "TvArtisticTitleView.setCompactMode(true -> false) resets non-explicit caps and preserves explicit maxTextHeightPx");

        // 13. Iteration 5 Surgical Fix Regressions (1G, 2D, 3D)
        // 13a. [1G] /3/tv/8801 HTTP 200 error envelope without id/images must NOT poison
        // NEGATIVE_CACHE_UNTIL; valid empty detail MUST poison
        check(
                TvTmdbArtworkClient.parseTmdbDetailsJson(
                                "8801",
                                "tv",
                                "{\"status_code\":7,\"status_message\":\"Invalid API key\"}",
                                null)
                        == null,
                "parseTmdbDetailsJson rejects JSON lacking id and images");
        TvTmdbArtworkClient.clearCache();
        final AtomicInteger detailErrMode =
                new AtomicInteger(0); // 0=err200, 1=valid200, 2=empty200
        final AtomicInteger detailErrHits = new AtomicInteger(0);
        final AtomicInteger detailEmptyHits = new AtomicInteger(0);
        HttpServer detailErrServer = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        detailErrServer.createContext(
                "/3/search/multi",
                ex -> {
                    String q = ex.getRequestURI().getRawQuery();
                    boolean isEmptyCase = q != null && q.contains("DetailEmptyShow");
                    int id = isEmptyCase ? 8802 : 8801;
                    String name = isEmptyCase ? "DetailEmptyShow" : "DetailErrShow";
                    byte[] resp =
                            ("{\"results\":[{\"id\":"
                                            + id
                                            + ",\"media_type\":\"tv\",\"name\":\""
                                            + name
                                            + "\",\"first_air_date\":\"2024-05-01\"}]}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        detailErrServer.createContext(
                "/3/tv/8801",
                ex -> {
                    detailErrHits.incrementAndGet();
                    String body =
                            detailErrMode.get() == 0
                                    ? "{\"status_code\":7,\"status_message\":\"Invalid API key\"}"
                                    : "{\"id\":8801,\"images\":{\"backdrops\":["
                                            + "{\"file_path\":\"/d_ok.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}"
                                            + "],\"logos\":["
                                            + "{\"file_path\":\"/d_logo.png\",\"width\":500,\"height\":180,\"iso_639_1\":\"zh\"}"
                                            + "]}}";
                    byte[] resp = body.getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        detailErrServer.createContext(
                "/3/tv/8802",
                ex -> {
                    detailEmptyHits.incrementAndGet();
                    String body =
                            detailErrMode.get() == 2
                                    ? "{\"id\":8802,\"images\":{\"backdrops\":[],\"logos\":[]}}"
                                    : "{\"id\":8802,\"images\":{\"backdrops\":["
                                            + "{\"file_path\":\"/d2_ok.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}"
                                            + "],\"logos\":[]}}";
                    byte[] resp = body.getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        detailErrServer.start();
        try {
            String mockBase = "http://127.0.0.1:" + detailErrServer.getAddress().getPort();
            String testKey = "tmdb-test-key-00000004";

            detailErrMode.set(0);
            TvTmdbArtworkClient.ArtworkResult errDetailRes =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "DetailErrShow", "2024", true);
            int hitsAfterErr = detailErrHits.get();
            detailErrMode.set(1);
            TvTmdbArtworkClient.ArtworkResult recoveredDetailRes =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "DetailErrShow", "2024", true);
            check(
                    errDetailRes == null
                            && recoveredDetailRes != null
                            && detailErrHits.get() > hitsAfterErr
                            && (mockBase + "/t/p/w1280/d_ok.jpg")
                                    .equals(recoveredDetailRes.backdropUrl)
                            && (mockBase + "/t/p/original/d_logo.png")
                                    .equals(recoveredDetailRes.logoUrl),
                    "[1G] HTTP 200 detail error JSON does NOT poison NEGATIVE_CACHE_UNTIL");

            detailErrMode.set(2);
            TvTmdbArtworkClient.ArtworkResult emptyDetailRes =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "DetailEmptyShow", "2024", true);
            int hitsAfterEmptyDetail = detailEmptyHits.get();
            detailErrMode.set(1);
            TvTmdbArtworkClient.ArtworkResult cachedEmptyDetail =
                    TvTmdbArtworkClient.resolveArtworkWithConfig(
                            testKey, mockBase, mockBase, "DetailEmptyShow", "2024", true);
            check(
                    emptyDetailRes == null
                            && cachedEmptyDetail == null
                            && detailEmptyHits.get() == hitsAfterEmptyDetail,
                    "[1G] Valid empty detail JSON {\"id\":8802,\"images\":{\"backdrops\":[],\"logos\":[]}} still negative-caches");
            TvTmdbArtworkClient.ArtworkResult knownIdentity =
                    TvTmdbArtworkClient.resolveMetadataWithConfig(
                            testKey, mockBase, mockBase, "DetailEmptyShow", "2024", true, null);
            AtomicInteger webRequests = new AtomicInteger();
            TvTmdbArtworkClient.ArtworkResult regional =
                    TvTmdbArtworkClient.preferSimplifiedLogo(
                            knownIdentity,
                            "DetailEmptyShow",
                            (kind, id) -> "tv".equals(kind) && "8802".equals(id) ? "/cn.png" : "",
                            ignored -> {
                                webRequests.incrementAndGet();
                                return "/web.png";
                            });
            check(
                    regional != null
                            && regional.simplifiedLogo
                            && "/cn.png".equals(regional.logoUrl)
                            && webRequests.get() == 0
                            && detailEmptyHits.get() == hitsAfterEmptyDetail,
                    "A verified TMDB ID with no API images goes directly to the matching mainland gallery before Bing");
        } finally {
            detailErrServer.stop(0);
            TvTmdbArtworkClient.clearCache();
        }

        // 13b. [2D] RequestScope.submit + cancel(false) disconnects socket without thread
        // interrupt; overlapping caller 2 recovers cleanly
        TvTmdbArtworkClient.clearCache();
        final AtomicInteger scopeSearchHits = new AtomicInteger(0);
        final CountDownLatch scopeReqStarted = new CountDownLatch(1);
        final CountDownLatch scopeAllowRelease = new CountDownLatch(1);
        HttpServer scopeServer = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        ExecutorService scopeServerExec = Executors.newFixedThreadPool(4);
        scopeServer.setExecutor(scopeServerExec);
        scopeServer.createContext(
                "/3/search/multi",
                ex -> {
                    int hit = scopeSearchHits.incrementAndGet();
                    if (hit == 1) {
                        scopeReqStarted.countDown();
                        try {
                            scopeAllowRelease.await(3, TimeUnit.SECONDS);
                        } catch (InterruptedException ignored) {
                        }
                        try {
                            byte[] resp = "{\"results\":[]}".getBytes(StandardCharsets.UTF_8);
                            ex.sendResponseHeaders(200, resp.length);
                            try (OutputStream os = ex.getResponseBody()) {
                                os.write(resp);
                            }
                        } catch (Exception ignored) {
                        }
                        return;
                    }
                    byte[] resp =
                            ("{\"results\":[{\"id\":9301,\"media_type\":\"tv\",\"name\":\"ScopeCancelShow\","
                                            + "\"first_air_date\":\"2024-05-01\",\"backdrop_path\":\"/sc_bd.jpg\"}]}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        scopeServer.createContext(
                "/3/tv/9301",
                ex -> {
                    byte[] resp =
                            ("{\"id\":9301,\"images\":{\"backdrops\":["
                                            + "{\"file_path\":\"/sc_bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}"
                                            + "],\"logos\":["
                                            + "{\"file_path\":\"/sc_logo.png\",\"width\":500,\"height\":180,\"iso_639_1\":\"zh\"}"
                                            + "]}}")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.sendResponseHeaders(200, resp.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(resp);
                    }
                });
        scopeServer.start();
        ExecutorService scopeExec1 = Executors.newSingleThreadExecutor();
        ExecutorService scopeExec2 = Executors.newSingleThreadExecutor();
        try {
            String mockBase = "http://127.0.0.1:" + scopeServer.getAddress().getPort();
            String testKey = "tmdb-test-key-00000005";
            final AtomicReference<TvTmdbArtworkClient.ArtworkResult> r1Ref =
                    new AtomicReference<>();
            Future<?> f1 =
                    RequestScope.submit(
                            scopeExec1,
                            () ->
                                    r1Ref.set(
                                            TvTmdbArtworkClient.resolveArtworkWithConfig(
                                                    testKey,
                                                    mockBase,
                                                    mockBase,
                                                    "ScopeCancelShow",
                                                    "2024",
                                                    true)));
            check(
                    scopeReqStarted.await(3, TimeUnit.SECONDS),
                    "[2D] RequestScope caller 1 entered HTTP request");

            final AtomicReference<Thread> f2Thread = new AtomicReference<>();
            Future<TvTmdbArtworkClient.ArtworkResult> f2 =
                    scopeExec2.submit(
                            () -> {
                                f2Thread.set(Thread.currentThread());
                                return TvTmdbArtworkClient.resolveArtworkWithConfig(
                                        testKey,
                                        mockBase,
                                        mockBase,
                                        "ScopeCancelShow",
                                        "2024",
                                        true);
                            });

            long waitDeadline2d = System.nanoTime() + TimeUnit.SECONDS.toNanos(2);
            while (System.nanoTime() < waitDeadline2d) {
                Thread t2 = f2Thread.get();
                if (t2 != null) {
                    Thread.State st = t2.getState();
                    if (st == Thread.State.WAITING || st == Thread.State.TIMED_WAITING) {
                        break;
                    }
                }
                Thread.sleep(2L);
            }

            f1.cancel(false);
            TvTmdbArtworkClient.ArtworkResult r2 = f2.get(3, TimeUnit.SECONDS);
            scopeAllowRelease.countDown();
            try {
                f1.get(2, TimeUnit.SECONDS);
            } catch (Exception ignored) {
            }
            check(
                    r1Ref.get() == null
                            && r2 != null
                            && scopeSearchHits.get() >= 2
                            && (mockBase + "/t/p/w1280/sc_bd.jpg").equals(r2.backdropUrl)
                            && (mockBase + "/t/p/original/sc_logo.png").equals(r2.logoUrl),
                    "[2D] RequestScope.cancel(false) closes socket & allows overlapping non-cancelled caller 2 to recover");
        } finally {
            scopeAllowRelease.countDown();
            scopeExec1.shutdownNow();
            scopeExec2.shutdownNow();
            scopeServer.stop(0);
            scopeServerExec.shutdownNow();
            TvTmdbArtworkClient.clearCache();
        }

        // 13c. [3D] TvArtisticTitleView explicit large caps (90dp/75dp) clamp on
        // setCompactMode(true) and restore on setCompactMode(false)
        String updatedTitleSrc = readTvSrc("TvArtisticTitleView.java");
        int explicit90TextPx = Math.round(90f * testDensity); // 180px
        int explicit75LogoPx = Math.round(75f * testDensity); // 150px
        int clampedTextPx =
                TvArtisticTitleView.resolveTextHeightCapPx(
                        explicit90TextPx, true, true, testDensity);
        int restoredTextPx =
                TvArtisticTitleView.resolveTextHeightCapPx(
                        explicit90TextPx, true, false, testDensity);
        int clampedLogoPx =
                TvArtisticTitleView.resolveLogoHeightCapPx(
                        explicit75LogoPx, true, true, testDensity);
        int restoredLogoPx =
                TvArtisticTitleView.resolveLogoHeightCapPx(
                        explicit75LogoPx, true, false, testDensity);
        String normTitleSrc = updatedTitleSrc.replaceAll("\\s+", " ");
        check(
                clampedTextPx == Math.round(64f * testDensity)
                        && restoredTextPx == explicit90TextPx
                        && clampedLogoPx == Math.round(54f * testDensity)
                        && restoredLogoPx == explicit75LogoPx
                        && updatedTitleSrc.contains("explicitMaxLogoHeightPx")
                        && updatedTitleSrc.contains("explicitMaxTextHeightPx")
                        && normTitleSrc.contains(
                                "resolveLogoHeightCapPx( explicitMaxLogoHeightPx, explicitMaxLogoHeight, compact, density)")
                        && normTitleSrc.contains(
                                "resolveTextHeightCapPx( explicitMaxTextHeightPx, explicitMaxTextHeight, compact, density)"),
                "[3D] TvArtisticTitleView clamps large explicit caps (90dp/75dp) in compact mode and restores them on setCompactMode(false)");

        System.out.println("{\"ok\":true,\"checks\":" + passed + "}");
    }
}
