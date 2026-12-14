package com.pilipala.marcomovie;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.Arrays;
import java.util.Collections;

/** Offline checks go through the same CMS parser and metadata bindings as the TV detail page. */
public final class TvEpisodeMetadataChecks {
    private static void expect(boolean condition, String reason) {
        if (!condition) throw new AssertionError(reason);
    }

    private static Cms.Video parse(JSONObject video) throws Exception {
        return Cms.listing(new JSONObject().put("list", new JSONArray().put(video)).toString())
                .videos
                .get(0);
    }

    private static JSONObject row(String label, String url) throws Exception {
        return new JSONObject().put("name", label).put("url", url);
    }

    private static JSONObject lane(JSONArray items) throws Exception {
        return new JSONObject().put("from", "TV").put("urls", items);
    }

    private static int[] numbers(String name) {
        Cms.Episode ep = new Cms.Episode();
        ep.name = name;
        ep.url = "https://media.test/v.mp4";
        TvSeriesScraper.ScrapedEpisode scraped =
                TvSeriesScraper.scrapeLine("作品", "TV", Collections.singletonList(ep), null)
                        .atSourceIndex(0);
        return TvEpisodeMetadata.episodeNumbers(ep, scraped);
    }

    private static void sourcePolicyTests() throws Exception {
        parsedSiteAccess();
        Cms.Site site = new Cms.Site();
        site.key = "fixture";
        site.api = "https://media.test/api";
        Cms.Episode ep = new Cms.Episode();
        ep.url = "https://media.test/show.mp4";
        String clip = "https://media.test/scene.mp4";
        ep.details =
                new JSONObject()
                        .put("url", ep.url)
                        .put("preview_clip_url", clip)
                        .put("previewVtt", "/thumbs.vtt");
        TvEpisodeStillFrame.Source found = TvEpisodeStillFrame.sourceFor(site, ep, clip, false);
        expect(
                found.track != null
                        && found.track.index.getPath().equals("/thumbs.vtt")
                        && found.fallback.address.equals(ep.url)
                        && found.fallback.fallback.address.equals(clip),
                "declared same-origin images, then the episode itself, then its distinct declared"
                        + " clip");
        ep.details.put("previewVtt", "https://foreign.test/track.vtt");
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, clip, false).address.equals(ep.url),
                "an unrelated image track cannot replace an episode frame");
        ep.url = "https://media.test/show.m3u8";
        TvEpisodeStillFrame.Source hls = TvEpisodeStillFrame.sourceFor(site, ep, clip, false);
        expect(
                hls != null
                        && hls.hls != null
                        && hls.address.equals(ep.url)
                        && hls.fallback.address.equals(clip)
                        && TvEpisodeStillFrame.sourceFor(
                                                site, ep, "https://media.test/other.mp4", false)
                                        .fallback
                                == null,
                "exact public HLS permits one source frame, only its correctly declared short clip"
                        + " can follow");
        ep.url += "?access=opaque";
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, "", false) == null,
                "signed HLS is not probed from a card");
        ep.url = "https://media.test/show.mp4";
        ep.details = new JSONObject();
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, "", true) == null,
                "private playback never opens remote media for a card");
        ep.headers.put("Cookie", "test");
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, "", false) == null,
                "authenticated episodes remain untouched");
        ep.headers.clear();
        site.headers.put("Referer", "https://media.test/");
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, "", false) == null,
                "custom source headers are not replayed");
        site.headers.clear();
        site.requiresParser = true;
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, "", false) == null,
                "a card never invokes a player resolver");
        site.requiresParser = false;
        for (JSONObject flag :
                java.util.Arrays.asList(
                        new JSONObject().put("drm", "widevine"),
                        new JSONObject()
                                .put("media", new JSONObject().put("drmLicenseUrl", "license")),
                        new JSONObject().put("live", true),
                        new JSONObject().put("header", new JSONObject().put("Cookie", "test")))) {
            ep.details = flag;
            expect(
                    TvEpisodeStillFrame.sourceFor(site, ep, "", false) == null,
                    "protected, live and header-bound rows are excluded");
        }
        ep.details = new JSONObject();
        for (String unsupported :
                Arrays.asList(
                        "https://media.test/v.mp4?token=test",
                        "https://media.test/v.mpd",
                        "https://media.test/proxy/v.mp4",
                        "content://cloud.provider/video/1")) {
            ep.url = unsupported;
            expect(
                    TvEpisodeStillFrame.sourceFor(site, ep, "", false) == null,
                    "no implicit fetch for " + unsupported);
        }
        ep.url = "/sdcard/Movies/Film.mkv";
        expect(
                TvEpisodeStillFrame.sourceFor(site, ep, "", true).local,
                "existing regular local video is eligible");
        cancelledStoryboardRead(site);
    }

    private static void parsedSiteAccess() throws Exception {
        String host = "http://127.0.0.1:18767";
        JSONObject config =
                new JSONObject()
                        .put(
                                "sites",
                                new JSONArray()
                                        .put(
                                                new JSONObject()
                                                        .put("key", "fixture")
                                                        .put("name", "观测站")
                                                        .put("type", 4)
                                                        .put("api", host + "/api")));
        Cms.Site site = Cms.parseConfig(config.toString(), host + "/config.json").sites.get(0);
        expect(
                site.headers.size() == 1 && Cms.USER_AGENT.equals(site.headers.get("User-Agent")),
                "normal configuration parsing supplies the application User-Agent");
        JSONObject ua = new JSONObject().put("user-agent", Cms.USER_AGENT);
        JSONArray episodes =
                new JSONArray()
                        .put(row("第1集", host + "/ridge.mp4").put("headers", ua))
                        .put(
                                row("第2集", host + "/ridge.m3u8")
                                        .put("previewVtt", "ridge.vtt")
                                        .put(
                                                "media",
                                                new JSONObject().put("header", ua.toString())));
        Cms.Line line =
                parse(
                                new JSONObject()
                                        .put("vod_id", "real-config")
                                        .put("vod_name", "观测手记")
                                        .put("vod_play_list", new JSONArray().put(lane(episodes))))
                        .lines
                        .get(0);
        Cms.Episode mp4 = line.episodes.get(0), hls = line.episodes.get(1);
        mp4.headers.put("USER-AGENT", Cms.USER_AGENT);
        TvEpisodeStillFrame.Source file = TvEpisodeStillFrame.sourceFor(site, mp4, "", false);
        TvEpisodeStillFrame.Source track = TvEpisodeStillFrame.sourceFor(site, hls, "", false);
        expect(
                file != null && file.address.equals(host + "/ridge.mp4") && file.track == null,
                "public progressive episode survives the parsed site and episode default headers");
        expect(
                track != null
                        && track.track != null
                        && track.track.index.toString().equals(host + "/ridge.vtt"),
                "public VTT survives a serialized default UA inside structured episode media");
        site.headers.put("User-Agent", "custom-profile");
        expect(
                TvEpisodeStillFrame.sourceFor(site, mp4, "", false) == null,
                "custom site agent remains excluded");
        site.headers.put("User-Agent", Cms.USER_AGENT);
        mp4.headers.put("USER-AGENT", "custom-device");
        expect(
                TvEpisodeStillFrame.sourceFor(site, mp4, "", false) == null,
                "custom episode agent remains excluded");
        hls.details
                .getJSONObject("media")
                .put(
                        "header",
                        new JSONObject()
                                .put("user-agent", Cms.USER_AGENT)
                                .put("Authorization", "test")
                                .toString());
        expect(
                TvEpisodeStillFrame.sourceFor(site, hls, "", false) == null,
                "default agent never masks nested authentication");
        hls.details.getJSONObject("media").put("header", "{bad");
        expect(
                TvEpisodeStillFrame.sourceFor(site, hls, "", false) == null,
                "malformed header data stays excluded");
    }

    private static void cancelledStoryboardRead(Cms.Site site) throws Exception {
        com.sun.net.httpserver.HttpServer server =
                com.sun.net.httpserver.HttpServer.create(
                        new java.net.InetSocketAddress("127.0.0.1", 0), 0);
        java.util.concurrent.CountDownLatch opened = new java.util.concurrent.CountDownLatch(1);
        java.util.concurrent.CountDownLatch release = new java.util.concurrent.CountDownLatch(1);
        java.util.concurrent.atomic.AtomicInteger hits =
                new java.util.concurrent.atomic.AtomicInteger();
        java.util.concurrent.atomic.AtomicReference<String> sentAgent =
                new java.util.concurrent.atomic.AtomicReference<>();
        server.createContext(
                "/bytes.mp4",
                exchange -> {
                    try {
                        if (!Cms.USER_AGENT.equals(
                                exchange.getRequestHeaders().getFirst("User-Agent"))) {
                            exchange.sendResponseHeaders(403, -1);
                            return;
                        }
                        exchange.getResponseHeaders().set("Content-Range", "bytes 0-0/1");
                        exchange.sendResponseHeaders(206, 1);
                        exchange.getResponseBody().write(1);
                    } finally {
                        exchange.close();
                    }
                });
        server.createContext(
                "/thumbs.vtt",
                exchange -> {
                    sentAgent.set(exchange.getRequestHeaders().getFirst("User-Agent"));
                    hits.incrementAndGet();
                    opened.countDown();
                    try {
                        release.await(4, java.util.concurrent.TimeUnit.SECONDS);
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                    } finally {
                        exchange.close();
                    }
                });
        server.start();
        java.util.concurrent.ExecutorService caller =
                java.util.concurrent.Executors.newSingleThreadExecutor();
        try {
            try (TvPreviewRangeFile file =
                    new TvPreviewRangeFile(
                            new java.net.URL(
                                    "http://127.0.0.1:"
                                            + server.getAddress().getPort()
                                            + "/bytes.mp4"),
                            new TvPreviewRangeFile.Budget(Cms.USER_AGENT))) {
                expect(
                        file.size() == 1,
                        "the bounded direct-file request sends the application User-Agent");
            }
            Cms.Episode ep = new Cms.Episode();
            ep.url = "http://127.0.0.1:" + server.getAddress().getPort() + "/series.m3u8";
            ep.details = new JSONObject().put("previewVtt", "thumbs.vtt");
            TvEpisodeStillFrame.Source source = TvEpisodeStillFrame.sourceFor(site, ep, "", false);
            TvEpisodeStillFrame active = new TvEpisodeStillFrame(null, source);
            java.util.concurrent.Future<android.graphics.Bitmap> result =
                    caller.submit(active::read);
            expect(
                    opened.await(3, java.util.concurrent.TimeUnit.SECONDS),
                    "background VTT access started");
            expect(
                    Cms.USER_AGENT.equals(sentAgent.get()),
                    "the public VTT request sends the application User-Agent");
            long now = System.nanoTime();
            expect(
                    new TvEpisodeStillFrame(null, source).read() == null
                            && System.nanoTime() - now < 1_000_000_000L
                            && hits.get() == 1,
                    "a busy decoder cannot queue other cards or open a second remote reader");
            active.cancel();
            expect(
                    result.get(1, java.util.concurrent.TimeUnit.SECONDS) == null,
                    "cancellation promptly frees the card worker");
        } finally {
            release.countDown();
            server.stop(0);
            caller.shutdownNow();
        }
    }

    private static void ordinarySourceMetadata() throws Exception {
        Cms.Video v =
                parse(
                        new JSONObject()
                                .put("vod_id", "sample")
                                .put("vod_name", "夜行者")
                                .put(
                                        "vod_play_list",
                                        new JSONArray()
                                                .put(
                                                        lane(
                                                                new JSONArray()
                                                                        .put(
                                                                                row(
                                                                                                "第1集",
                                                                                                "https://media.test/one.mp4")
                                                                                        .put(
                                                                                                "pic",
                                                                                                "https://img.test/frame")
                                                                                        .put(
                                                                                                "summary",
                                                                                                "<p>本集来源附注</p>"))))));
        Cms.Video declared =
                parse(
                        new JSONObject()
                                .put("vod_id", "ids")
                                .put("vod_name", "资料")
                                .put("tvmaze_series_id", 88582)
                                .put("tvdb_series_id", 123)
                                .put("imdb_series_id", "tt1234567"));
        expect(
                declared.tvmazeSeriesId.equals("88582")
                        && declared.tvdbSeriesId.equals("123")
                        && declared.imdbSeriesId.equals("tt1234567"),
                "source-declared series identities can work without a TMDB key");
        Cms.Episode item = v.lines.get(0).episodes.get(0);
        TvEpisodeMetadata source = TvEpisodeMetadata.fromSource(item);
        expect(
                source.overview.equals("本集来源附注") && source.stillUrl.endsWith("/frame"),
                "structured source aliases");
        TvSeriesScraper.ScrapedEpisode parsed =
                TvSeriesScraper.scrapeLine("夜行者", "第2季", Collections.singletonList(item), null)
                        .atSourceIndex(0);
        expect(
                Arrays.equals(new int[] {2, 1}, TvEpisodeMetadata.episodeNumbers(item, parsed)),
                "explicit line season");
        expect(
                TvEpisodeMetadata.tmdbSearchPath("夜行者", 2, "2026").endsWith("&year=2026")
                        && TvEpisodeMetadata.tmdbSearchPath("夜行者", 1, "2026")
                                .endsWith("&first_air_date_year=2026"),
                "later season release years");
        v.aliases.add("https://private.test/video");
        v.aliases.add("Night Runners");
        expect(
                TvEpisodeMetadata.lookupNames(v).equals(Arrays.asList("夜行者", "Night Runners")),
                "only public work titles");
        Cms.Site site = new Cms.Site();
        site.api = "https://shows.example/api";
        site.key = "public";
        expect(
                TvEpisodeMetadata.externalAllowed(false, false, true, site)
                        && !TvEpisodeMetadata.externalAllowed(true, false, true, site)
                        && !TvEpisodeMetadata.externalAllowed(false, true, true, site)
                        && !TvEpisodeMetadata.externalAllowed(false, false, false, site),
                "explicit switch and private mode");
        site.api = "https://127.0.0.1/library";
        expect(
                !TvEpisodeMetadata.externalAllowed(false, false, true, site),
                "LAN library titles stay private");
        site.api = "https://shows.example/api";
        site.headers.put("Authorization", "fixture");
        expect(
                !TvEpisodeMetadata.externalAllowed(false, false, true, site),
                "authenticated site titles stay private");

        JSONObject hit =
                new JSONObject()
                        .put("id", 88582)
                        .put("name", "Live in this Moment")
                        .put("premiered", "2026-12-03");
        JSONArray hits =
                TvEpisodeMaze.compact(
                                "/search/shows?q=fixture",
                                new JSONArray().put(new JSONObject().put("show", hit)))
                        .getJSONArray("results");
        JSONArray akas =
                TvEpisodeMaze.compact(
                                "/shows/88582/akas",
                                new JSONArray().put(new JSONObject().put("name", "此刻的生活")))
                        .getJSONArray("rows");
        expect(
                TvEpisodeMaze.exactAlias(hits, "此刻的生活", "2026", candidate -> akas).equals("88582")
                        && TvEpisodeMaze.exactAlias(hits, "此刻生活", "2026", candidate -> akas)
                                .isEmpty()
                        && TvEpisodeMaze.exactAlias(hits, "此刻的生活", "2025", candidate -> akas)
                                .isEmpty(),
                "native catalog AKA and release year required, fuzzy and remakes rejected");
        hits.put(new JSONObject().put("id", "99").put("first_air_date", "2026-12-03"));
        expect(
                TvEpisodeMaze.exactAlias(hits, "此刻的生活", "2026", candidate -> akas).isEmpty(),
                "ambiguous localized names rejected");
        JSONArray seasons =
                new JSONArray()
                        .put(
                                new JSONObject()
                                        .put("id", 11)
                                        .put("number", 1)
                                        .put("premiereDate", "2022-01-04"))
                        .put(
                                new JSONObject()
                                        .put("id", 22)
                                        .put("number", 2)
                                        .put("premiereDate", "2024-03-02"));
        expect(
                TvEpisodeMaze.seasonId(seasons, -1, "").isEmpty()
                        && TvEpisodeMaze.seasonId(seasons, 2, "2024").equals("22")
                        && TvEpisodeMaze.seasonId(seasons, 2, "2025").isEmpty(),
                "multi-season mapping");
        JSONObject record =
                new JSONObject()
                        .put("season", 1)
                        .put("number", 2)
                        .put("name", "Episode 2")
                        .put("type", "regular")
                        .put("airdate", "2026-12-03")
                        .put("runtime", 46)
                        .put(
                                "_links",
                                new JSONObject()
                                        .put(
                                                "show",
                                                new JSONObject()
                                                        .put(
                                                                "href",
                                                                "https://api.tvmaze.com/shows/88582")));
        JSONArray noImages =
                TvEpisodeMaze.compact("/seasons/7/episodes", new JSONArray().put(record))
                        .getJSONArray("rows");
        TvEpisodeMetadata empty = TvEpisodeMetadata.fromSource(null);
        TvEpisodeMetadata actual = TvEpisodeMaze.fromRows(empty, noImages, "88582", 1, 2);
        expect(
                actual.title.isEmpty()
                        && actual.stillUrl.isEmpty()
                        && actual.overview.isEmpty()
                        && actual.broadcastFacts.equals("首播 2026-12-03 · 片长 46 分钟")
                        && TvEpisodeFocusCard.synopsisText(actual, false, 1).contains("暂无小结"),
                "verified public broadcast facts remain separate from a missing still and plot");
        record.put("summary", "<p>Episode-specific text.</p>")
                .put(
                        "image",
                        new JSONObject()
                                .put(
                                        "medium",
                                        "https://static.tvmaze.com/uploads/images/medium_landscape/1/77.jpg"));
        JSONArray enriched =
                TvEpisodeMaze.compact("/seasons/7/episodes", new JSONArray().put(record))
                        .getJSONArray("rows");
        actual = TvEpisodeMaze.fromRows(empty, enriched, "88582", 1, 2);
        expect(
                actual.overview.equals("英文简介 · Episode-specific text.")
                        && actual.stillUrl.endsWith("/77.jpg")
                        && TvEpisodeMaze.fromRows(source, enriched, "88582", 1, 2)
                                .overview
                                .equals(source.overview)
                        && TvEpisodeMaze.fromRows(empty, enriched, "999", 1, 2) == empty
                        && TvEpisodeMaze.fromRows(empty, enriched, "88582", 1, 3) == empty
                        && TvEpisodeMaze.fromRows(
                                        empty, enriched.put(enriched.get(0)), "88582", 1, 2)
                                == empty,
                "exact unique normal episode required, source first and language identified");
        JSONObject ids =
                new JSONObject().put("id", 12).put("imdb_id", "tt1234567").put("tvdb_id", 22);
        expect(
                TvEpisodeMaze.externalQuery(ids, "12").endsWith("imdb=tt1234567")
                        && TvEpisodeMaze.externalQuery(ids, "123").isEmpty()
                        && TvEpisodeMaze.externalQuery(ids.put("imdb_id", ""), "12")
                                .endsWith("thetvdb=22"),
                "declared TMDB identity can cross providers only using its verified IDs");
        expect(
                TvEpisodeFocusCard.synopsisText(empty, true, 1).contains("加载")
                        && TvEpisodeFocusCard.synopsisText(empty, false, 1).contains("暂无")
                        && TvEpisodeFocusCard.synopsisText(source, false, 1)
                                .equals(source.overview),
                "loading is distinct from confirmed absence");
    }

    private static void watchedEpisodeIdentity() throws Exception {
        Cms.Video show = new Cms.Video();
        show.id = "work-1";
        Cms.Site site = new Cms.Site();
        site.key = "ordinary";
        site.api = "https://service.test/catalog";
        Cms.Line line = new Cms.Line();
        line.name = "A";
        show.lines.add(line);
        Cms.Episode ep = new Cms.Episode();
        ep.url = "plugin-item-1";
        ep.name = "第1集";
        line.episodes.add(ep);
        String key = TvWatchedEpisodeStill.key(site, show, line, ep);
        expect(
                !key.isEmpty()
                        && !key.contains("plugin")
                        && TvWatchedEpisodeStill.unique(show, line, ep),
                "watched frame matches exact original source identity");
        Cms.Episode next = new Cms.Episode();
        next.url = "plugin-item-2";
        next.name = "第2集";
        line.episodes.add(next);
        expect(
                !key.equals(TvWatchedEpisodeStill.key(site, show, line, next)),
                "other episodes never share the watched frame");
        line.name = "B";
        expect(!key.equals(TvWatchedEpisodeStill.key(site, show, line, ep)), "other line");
        line.name = "A";
        site.api = "https://different.test/catalog";
        expect(
                !key.equals(TvWatchedEpisodeStill.key(site, show, line, ep)),
                "other subscription or source");
        next.name = ep.name;
        next.url = ep.url;
        expect(
                !TvWatchedEpisodeStill.unique(show, line, ep),
                "ambiguous duplicated identifiers rejected");
        expect(
                TvWatchedEpisodeStill.restricted(
                                new JSONObject()
                                        .put("media", new JSONObject().put("drmScheme", "test")))
                        && TvWatchedEpisodeStill.restricted(new JSONObject().put("live", true))
                        && !TvWatchedEpisodeStill.restricted(new JSONObject()),
                "live and protected content excluded");
        TvEpisodeMetadata missing = TvEpisodeMetadata.fromSource(null);
        expect(
                TvEpisodeFocusCard.collapseMissingArt(true, missing, true, false)
                        && !TvEpisodeFocusCard.collapseMissingArt(false, missing, true, false)
                        && !TvEpisodeFocusCard.collapseMissingArt(true, missing, true, true)
                        && !TvEpisodeFocusCard.collapseMissingArt(true, missing, false, false)
                        && !TvEpisodeFocusCard.collapseMissingArt(
                                true, missing.fill("", "剧情", ""), true, false),
                "a missing or failed last picture folds immediately once the request is finished");
        String[] variants = {"第 1 集", "第一集", "EP01", "Episode 1", "1"};
        for (String v : variants) {
            expect(
                    TvEpisodeFocusCard.distinctTitle("第01集", v).isEmpty()
                            && TvEpisodeFocusCard.episodeHeading("第01集", v).equals("第01集"),
                    "equivalent number used once for text and accessibility");
        }
        expect(
                !TvEpisodeFocusCard.distinctTitle("第01集", "第一集的秘密").isEmpty()
                        && !TvEpisodeFocusCard.distinctTitle("第21集", "1").isEmpty()
                        && !TvEpisodeFocusCard.distinctTitle("S02E01", "S01E01").isEmpty()
                        && !TvEpisodeFocusCard.distinctTitle("第01集", "S02E01").isEmpty()
                        && TvEpisodeFocusCard.distinctTitle("第2季 · 第01集", "Episode 1").isEmpty(),
                "preserve genuine titles and extra season information");
    }

    private static void diskCheck(java.io.File directory, boolean seed) throws Exception {
        Cms.Video video = new Cms.Video();
        video.title = "公开的测试剧";
        video.year = "2026";
        video.tmdbSeriesId = "731";
        String still = "https://image.tmdb.org/t/p/w300/exact1.jpg";
        String plot = "这是第一集的已核实剧情。";
        TvEpisodeMetadata empty = TvEpisodeMetadata.EMPTY;
        TvPublicEpisodeCache cache =
                new TvPublicEpisodeCache(
                        directory, () -> true, video, Collections.singletonList(video.title), 1, 1);
        if (seed) {
            JSONObject item =
                    new JSONObject()
                            .put("show_id", 731)
                            .put("season_number", 1)
                            .put("episode_number", 1)
                            .put("name", "开场")
                            .put("overview", plot)
                            .put("still_path", "/exact1.jpg")
                            .put("air_date", "2026-11-06")
                            .put("runtime", 46);
            JSONObject season =
                    new JSONObject()
                            .put("season_number", 1)
                            .put("episodes", new JSONArray().put(item));
            TvEpisodeMetadata original =
                    TvEpisodeMetadata.fromSeason(
                            empty, season, "731", 1, 1, "https://image.tmdb.org");
            cache.save("tmdb", "zh-CN", "731", 1, original);
            Cms.Video mazeShow = new Cms.Video();
            mazeShow.tvmazeSeriesId = "908";
            TvPublicEpisodeCache maze =
                    new TvPublicEpisodeCache(
                            directory, () -> true, mazeShow, Collections.<String>emptyList(), 1, 1);
            JSONObject mazeRow =
                    new JSONObject()
                            .put("showId", "908")
                            .put("season", 1)
                            .put("number", 1)
                            .put("type", "regular")
                            .put("summary", "Real episode one")
                            .put(
                                    "still",
                                    "https://static.tvmaze.com/uploads/images/medium_landscape/1/2.jpg");
            maze.save(
                    "tvmaze",
                    "en-US",
                    "908",
                    1,
                    TvEpisodeMaze.fromRows(empty, new JSONArray().put(mazeRow), "908", 1, 1));
            return;
        }
        // New JVM, with no first-process memory cache and no network access.
        Cms.Video mazeShow = new Cms.Video();
        mazeShow.tvmazeSeriesId = "908";
        TvPublicEpisodeCache maze =
                new TvPublicEpisodeCache(
                        directory, () -> true, mazeShow, Collections.<String>emptyList(), 1, 1);
        TvEpisodeMetadata restoredMaze = maze.remembered(false, TvPublicEpisodeCache.FRESH);
        expect(
                restoredMaze.overview.equals("英文简介 · Real episode one")
                        && restoredMaze.stillUrl.endsWith("/1/2.jpg"),
                "lookup before network also restores TVmaze by exact ID, with English label");
        expect(
                cache.remembered(false, TvPublicEpisodeCache.FRESH) == empty,
                "disabling TMDB prevents its saved rows from being served");
        TvEpisodeMetadata recalled = cache.read("tmdb", "zh-CN", TvPublicEpisodeCache.FRESH);
        expect(
                still.equals(recalled.stillUrl)
                        && plot.equals(recalled.overview)
                        && recalled.broadcastFacts.contains("46 分钟"),
                "cold restart restores exact public episode");
        TvEpisodeMetadata sparse =
                empty.withBroadcastFacts(
                        new JSONObject().put("date", "2026-11-06").put("minutes", 46),
                        "date",
                        "minutes");
        cache.save("tmdb", "zh-CN", "731", 1, sparse);
        TvEpisodeMetadata merged =
                sparse.withFallback(cache.read("tmdb", "zh-CN", TvPublicEpisodeCache.RETAIN));
        expect(
                still.equals(merged.stillUrl) && plot.equals(merged.overview),
                "facts-only refresh cannot erase a real image or plot");
        cache.save("tmdb", "zh-CN", "731", 1, empty.fill("", "更新后的第一集小结。", ""));
        TvEpisodeMetadata updated = cache.read("tmdb", "zh-CN", TvPublicEpisodeCache.FRESH);
        expect(
                updated.overview.equals("更新后的第一集小结。") && updated.stillUrl.equals(still),
                "a confirmed new plot replaces the old plot without dropping its image");
        expect(
                cache.read("tmdb", "en-US", TvPublicEpisodeCache.RETAIN) == empty
                        && cache.read("tvmaze", "en-US", TvPublicEpisodeCache.RETAIN) == empty,
                "language and provider isolation");
        for (int[] pair : Arrays.asList(new int[] {2, 1}, new int[] {1, 2}, new int[] {-1, 1}))
            expect(
                    new TvPublicEpisodeCache(
                                            directory,
                                            () -> true,
                                            video,
                                            Collections.singletonList(video.title),
                                            pair[0],
                                            pair[1])
                                    .read("tmdb", "zh-CN", TvPublicEpisodeCache.FRESH)
                            == empty,
                    "season and episode isolation");
        TvPublicEpisodeCache blocked =
                new TvPublicEpisodeCache(
                        directory,
                        () -> false,
                        video,
                        Collections.singletonList(video.title),
                        1,
                        1);
        expect(
                blocked.read("tmdb", "zh-CN", TvPublicEpisodeCache.RETAIN) == empty,
                "private/disabled cannot read");
        blocked.save("tmdb", "zh-CN", "731", 1, empty.fill("", "blocked", ""));
        cache.save("tmdb", "zh-CN", "999", 1, empty.fill("", "wrong show", ""));
        expect(
                cache.read("tmdb", "zh-CN", TvPublicEpisodeCache.FRESH)
                        .overview
                        .equals(updated.overview),
                "private/disabled and wrong show cannot write");
        String signed = still + "?token=do-not-persist";
        cache.save("tmdb", "en-US", "731", 1, empty.fill("", "", signed));
        expect(
                cache.read("tmdb", "en-US", TvPublicEpisodeCache.FRESH) == empty
                        && TvPublicEpisodeCache.safeStill(
                                        "tvmaze",
                                        "https://static.tvmaze.com/uploads/images/medium_landscape/1/2.jpg?sig=x")
                                .isEmpty()
                        && TvPublicEpisodeCache.safeStill("tmdb", "https://private.invalid/pic.jpg")
                                .isEmpty(),
                "signed, private and nonprovider images are never persisted");
        video.tmdbSeriesId = "";
        TvPublicEpisodeCache nameKey =
                new TvPublicEpisodeCache(
                        directory,
                        () -> true,
                        video,
                        Collections.singletonList(video.title),
                        -1,
                        1);
        nameKey.save("tmdb", "zh-CN", "731", 1, empty.fill("", plot, still));
        expect(
                nameKey.read("tmdb", "zh-CN", TvPublicEpisodeCache.FRESH).overview.equals(plot),
                "verified single-season exact named show can be recalled");
        video.year = "";
        TvPublicEpisodeCache weak =
                new TvPublicEpisodeCache(
                        directory,
                        () -> true,
                        video,
                        Collections.singletonList(video.title),
                        -1,
                        1);
        weak.save("tmdb", "zh-CN", "731", 1, empty.fill("", plot, still));
        expect(
                weak.read("tmdb", "zh-CN", TvPublicEpisodeCache.FRESH) == empty,
                "unqualified title does not persist a mapping");
    }

    public static void main(String[] args) throws Exception {
        if (args.length == 2 && (args[0].equals("--seed") || args[0].equals("--recall"))) {
            diskCheck(new java.io.File(args[1]), args[0].equals("--seed"));
            return;
        }
        watchedEpisodeIdentity();
        JSONObject ep3 =
                row("S01E03", "https://media.test/third.mp4")
                        .put("title", "第三夜")
                        .put("overview", "<p>第三集的小结</p>")
                        .put("still_url", "https://img.test/3.jpg")
                        .put("preview_clip_url", "https://media.test/clip3.mp4")
                        .put(
                                "preview_frames",
                                new JSONArray()
                                        .put("https://img.test/3a.jpg")
                                        .put("https://img.test/3b.jpg"))
                        .put("frame_interval_ms", 450)
                        .put("season_number", 1)
                        .put("episode_number", 3);
        JSONObject ep1 = row("S01E01", "https://media.test/first.mp4?x=1#cut");
        Cms.Episode named = new Cms.Episode();
        named.name = "末班渡船";
        named.details = new JSONObject().put("season_number", 2).put("episode_number", 3);
        expect(
                "第2季 · 第3集".equals(TvEpisodeFocusCard.numberLabel(named.name, named, null)),
                "keep declared episode number alongside a title-only source label");
        named.details.put("season_number", 0);
        expect(
                "特别篇 3".equals(TvEpisodeFocusCard.numberLabel(named.name, named, null)),
                "numbered specials retain their own identity");
        JSONObject doc =
                new JSONObject()
                        .put("vod_id", "demo")
                        .put("vod_name", "作品")
                        .put("tmdb_series_id", 1234)
                        .put(
                                "vod_play_list",
                                new JSONArray().put(lane(new JSONArray().put(ep3).put(ep1))));
        Cms.Video parsed = parse(doc);
        expect("1234".equals(parsed.tmdbSeriesId), "declared TV series id");
        Cms.Line line = parsed.lines.get(0);
        expect(
                line.episodes.size() == 2 && ep1.getString("url").equals(line.episodes.get(1).url),
                "preserve input order and # in structured URL");
        TvEpisodeMetadata third = TvEpisodeMetadata.fromSource(line.episodes.get(0));
        expect(
                third.title.equals("第三夜")
                        && third.overview.equals("第三集的小结")
                        && third.stillUrl.endsWith("/3.jpg"),
                "real title, plot, still");
        expect(
                third.frameUrls.size() == 2 && third.clipUrl.endsWith("/clip3.mp4"),
                "bounded, local episode media");
        Cms.Episode sparse = new Cms.Episode();
        sparse.details =
                new JSONObject()
                        .put(
                                "preview_frames",
                                new JSONArray()
                                        .put("https://img.test/1.jpg")
                                        .put("https://img.test/2.jpg"));
        expect(
                TvEpisodeMetadata.fromSource(sparse).stillUrl.isEmpty()
                        && TvEpisodeMetadata.fromSource(sparse).frameUrls.get(0).endsWith("/1.jpg"),
                "a frame remains a fallback rather than replacing the official episode still");
        sparse.url = "https://media.test/feature.mp4";
        sparse.details.put("preview_clip_url", sparse.url);
        expect(
                TvEpisodeMetadata.fromSource(sparse).clipUrl.isEmpty(),
                "a repeated feature URL is not a supplied short clip");
        sparse.details.put("frame_interval_ms", 20000);
        expect(
                TvEpisodeMetadata.fromSource(sparse).frameUrls.size() == 2,
                "legacy timing does not change the still-image choices");
        sparse.details
                .put("still_url", "https://img.test/primary.jpg")
                .put("preview_frames", new JSONArray().put("https://img.test/one-fallback.jpg"));
        TvEpisodeMetadata single = TvEpisodeMetadata.fromSource(sparse);
        expect(
                single.stillUrl.endsWith("/primary.jpg")
                        && single.frameUrls.size() == 1
                        && single.frameUrls.get(0).endsWith("/one-fallback.jpg"),
                "a single per-episode frame survives alongside the primary still");
        sourcePolicyTests();
        ordinarySourceMetadata();
        expect(
                TvEpisodeMetadata.fromSource(line.episodes.get(1)).overview.isEmpty(),
                "don't borrow the preceding plot");
        expect(
                Arrays.equals(
                        new int[] {1, 3},
                        TvEpisodeMetadata.episodeNumbers(line.episodes.get(0), null)),
                "explicit source identity");
        doc.put("vod_play_from", "TV")
                .put("vod_play_url", "先$https://media.test/one.mp4#后$https://media.test/third.mp4");
        parsed = parse(doc);
        expect(
                parsed.lines.size() == 1 && parsed.lines.get(0).episodes.size() == 2,
                "legacy dual protocol unchanged");
        expect(
                TvEpisodeMetadata.fromSource(parsed.lines.get(0).episodes.get(0)).overview.isEmpty()
                        && TvEpisodeMetadata.fromSource(parsed.lines.get(0).episodes.get(1))
                                .overview
                                .equals(third.overview),
                "bind dual protocol by URL, not index or display label");
        doc.put("vod_play_from", "Other");
        expect(
                TvEpisodeMetadata.fromSource(parse(doc).lines.get(0).episodes.get(1))
                        .overview
                        .isEmpty(),
                "do not attach across lines");
        doc.put("vod_play_from", "TV")
                .put(
                        "vod_play_url",
                        "上$https://media.test/third.mp4#下$https://media.test/third.mp4");
        expect(
                TvEpisodeMetadata.fromSource(parse(doc).lines.get(0).episodes.get(1))
                        .overview
                        .isEmpty(),
                "duplicate playback ID is ambiguous");
        expect(Arrays.equals(new int[] {2, 3}, numbers("S02E03")), "season and episode from file");
        expect(Arrays.equals(new int[] {0, 3}, numbers("S00E03")), "numbered special");
        expect(
                numbers("先导片") == null
                        && numbers("S01E01-E02") == null
                        && numbers("S01E01E02") == null
                        && numbers("1080p 中文字幕") == null,
                "no fabricated slot for extra, range or release label");
        TvEpisodeMetadata empty = TvEpisodeMetadata.fromSource(null);
        JSONObject tmEpisode =
                new JSONObject()
                        .put("season_number", 2)
                        .put("episode_number", 3)
                        .put("show_id", 1234)
                        .put("name", "第三集")
                        .put("overview", "本集概要")
                        .put("still_path", "/ep3.jpg");
        JSONObject season =
                new JSONObject()
                        .put("season_number", 2)
                        .put("episodes", new JSONArray().put(tmEpisode));
        expect(
                TvEpisodeMetadata.fromSeason(empty, season, "1234", 2, 3, "https://image.test")
                        .stillUrl
                        .equals("https://image.test/t/p/w300/ep3.jpg"),
                "TMDB URLs and exact identities");
        expect(
                TvEpisodeMetadata.fromSeason(third, season, "1234", 2, 3, "https://image.test")
                        .overview
                        .equals(third.overview),
                "source fields win");
        expect(
                TvEpisodeMetadata.fromSeason(empty, season, "9876", 2, 3, "https://image.test")
                                == empty
                        && TvEpisodeMetadata.fromSeason(
                                        empty, season, "1234", 1, 3, "https://image.test")
                                == empty
                        && TvEpisodeMetadata.fromSeason(
                                        empty, season, "1234", 2, 1, "https://image.test")
                                == empty,
                "never use wrong series, season or episode");
        JSONObject one =
                new JSONObject()
                        .put("id", 10)
                        .put("name", "作品")
                        .put("first_air_date", "2011-01-11");
        JSONObject two =
                new JSONObject()
                        .put("id", 20)
                        .put("name", "作品")
                        .put("first_air_date", "2020-01-11");
        JSONObject search = new JSONObject().put("results", new JSONArray().put(one).put(two));
        expect(
                TvEpisodeMetadata.exactSeries(search, "作品", "").isEmpty()
                        && TvEpisodeMetadata.exactSeries(search, "作品", "2020").equals("20"),
                "reject ambiguous remakes");
        JSONObject emby =
                new JSONObject()
                        .put(
                                "list",
                                new JSONArray()
                                        .put(
                                                new JSONObject()
                                                        .put("vod_id", "e99")
                                                        .put("vod_name", "第一夜")
                                                        .put("vod_content", "本集简介")
                                                        .put(
                                                                "vod_pic",
                                                                "https://server.test/Items/e99/Images/Primary?maxWidth=500&tag=abc#mm-emby=k")));
        expect(
                TvEpisodeMetadata.fromEmbyDetail(empty, "e99", emby).stillUrl.endsWith("#mm-emby=k")
                        && TvEpisodeMetadata.fromEmbyDetail(empty, "other-item", emby) == empty,
                "Emby keeps account-bound artwork on its own item");
        if (args.length > 0 && "--live".equals(args[0])) {
            for (String name : Arrays.asList("此刻的生活", "Under the Dome")) {
                Cms.Video series = new Cms.Video();
                series.title = name;
                series.year = name.equals("此刻的生活") ? "2026" : "2013";
                int stills = 0, plots = 0, facts = 0;
                for (int n = 1; n <= 4; n++) {
                    TvEpisodeMetadata episode =
                            TvEpisodeMaze.resolve(
                                    empty, series, Collections.singletonList(name), 1, n, null);
                    if (!episode.stillUrl.isEmpty()) stills++;
                    if (!episode.overview.isEmpty()) plots++;
                    if (!episode.broadcastFacts.isEmpty()) facts++;
                }
                System.out.println(
                        name
                                + " images="
                                + stills
                                + "/4 plots="
                                + plots
                                + "/4 broadcast_facts="
                                + facts
                                + "/4");
                expect(
                        facts == 4,
                        "live broadcaster metadata is bound to four exact season/episode records");
                if (name.equals("Under the Dome"))
                    expect(stills == 4 && plots == 4, "catalog with pictures and descriptions");
            }
        }
        System.out.println("TV episode metadata checks passed");
    }
}
