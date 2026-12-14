package com.pilipala.marcomovie;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.File;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Targeted regression suite covering the 7 Android Mobile/Tablet overhaul items:
 * 1 & 2. Search throughput + 影视仓/OK影视 search semantics (quickSearch, ordering, filtering, digest cache).
 * 3. Fast detail page loading (inline playable fast-path, CuratedSourceRace concurrency + early exit).
 * 4. TMDB reverse proxy settings parity with TV (API proxy, image proxy, DoH bypass, connectivity test).
 * 5. Detail synopsis popup/card wrapping & right-edge clipping fixes.
 * 6. "未命名影片" title overwrite prevention (placeholder detection + fallback preservation).
 * 7. Scrollable search lists, append-to-bottom without jump-to-top, and Pause/Resume/Stop controls.
 */
public final class MobileSearchTmdbDetailOverhaulChecks {
    private static int passed;
    private static int failed;

    private static void check(boolean cond, String label) {
        if (cond) {
            passed++;
            System.out.println("PASS: " + label);
        } else {
            failed++;
            System.out.println("FAIL: " + label);
        }
    }

    private static String readUtf8(File file) throws Exception {
        return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
    }

    private static void send(HttpExchange ex, int status, String body) throws java.io.IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        ex.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        ex.sendResponseHeaders(status, bytes.length);
        try (OutputStream os = ex.getResponseBody()) {
            os.write(bytes);
        }
    }

    public static void main(String[] args) throws Exception {
        File srcRoot = new File(args[0]);

        testItem6UnnamedVideoFix(srcRoot);
        testItem5SynopsisClippingFix(srcRoot);
        testItem4TmdbReverseProxy(srcRoot);
        testItems1And2SearchSpeedAndLogic(srcRoot);
        testItem3DetailFastLoading(srcRoot);
        testItem7ScrollAppendAndPauseResumeStop(srcRoot);

        System.out.println(
                "MobileSearchTmdbDetailOverhaulChecks summary: passed="
                        + passed
                        + " failed="
                        + failed);
        if (failed > 0) {
            System.exit(1);
        }
    }

    private static void testItem6UnnamedVideoFix(File srcRoot) throws Exception {
        Cms.Listing l1 =
                Cms.listing(
                        new JSONObject()
                                .put(
                                        "list",
                                        new JSONArray()
                                                .put(
                                                        new JSONObject()
                                                                .put("vod_id", "101")
                                                                .put("vod_name", "")))
                                .toString());
        Cms.Video unnamed = l1.videos.get(0);
        check(
                Cms.PLACEHOLDER_TITLE.equals(unnamed.title)
                        && Cms.isPlaceholderTitle(unnamed.title),
                "#6: empty vod_name defaults to PLACEHOLDER_TITLE and is detected as placeholder");

        Cms.Listing l2 =
                Cms.listing(
                        new JSONObject()
                                .put(
                                        "list",
                                        new JSONArray()
                                                .put(
                                                        new JSONObject()
                                                                .put("vod_id", "102")
                                                                .put("name", "繁花")))
                                .toString());
        check(
                "繁花".equals(l2.videos.get(0).title),
                "#6: Cms.listing falls back to name when vod_name absent");

        Cms.Listing l3 =
                Cms.listing(
                        new JSONObject()
                                .put(
                                        "list",
                                        new JSONArray()
                                                .put(
                                                        new JSONObject()
                                                                .put("vod_id", "103")
                                                                .put("title", "狂飙")))
                                .toString());
        check(
                "狂飙".equals(l3.videos.get(0).title),
                "#6: Cms.listing falls back to title when vod_name/name absent");

        check(
                "漫长的季节".equals(Cms.resolveBestTitle(Cms.PLACEHOLDER_TITLE, "漫长的季节")),
                "#6: resolveBestTitle preserves home/listing title when detail returns 未命名影片");
        check(
                "漫长的季节 4K".equals(Cms.resolveBestTitle("漫长的季节 4K", "漫长的季节")),
                "#6: resolveBestTitle prefers real detail title when present");
        check(
                Cms.PLACEHOLDER_TITLE.equals(Cms.resolveBestTitle("", null)),
                "#6: resolveBestTitle returns 未命名影片 only when both titles are empty");

        String mobileDetail = readUtf8(new File(srcRoot, "MobileDetailScreen.java"));
        String detailScreen = readUtf8(new File(srcRoot, "DetailScreen.java"));
        String tvDetailHost = readUtf8(new File(srcRoot, "TvDetailHost.java"));
        check(
                mobileDetail.contains("Cms.resolveBestTitle(")
                        && detailScreen.contains("Cms.isPlaceholderTitle(")
                        && tvDetailHost.contains("Cms.isPlaceholderTitle("),
                "#6 wiring: MobileDetailScreen/DetailScreen/TvDetailHost guard against 未命名影片 overwrite");
    }

    private static void testItem5SynopsisClippingFix(File srcRoot) throws Exception {
        String cleaned =
                MobileDetailScreen.sanitizeSynopsisText(
                        "第一行&nbsp;第二行\u00A0<br/><b>第三行</b>&amp;第四行");
        check(
                !cleaned.contains("&nbsp;")
                        && !cleaned.contains("\u00A0")
                        && !cleaned.contains("<b>")
                        && cleaned.contains("第一行 第二行")
                        && cleaned.contains("第三行&第四行"),
                "#5: sanitizeSynopsisText strips HTML/NBSP so long synopsis wraps cleanly");

        String mobileDetail = readUtf8(new File(srcRoot, "MobileDetailScreen.java"));
        String appDialog = readUtf8(new File(srcRoot, "AppDialog.java"));
        String bottomSheet = readUtf8(new File(srcRoot, "MobileBottomSheet.java"));

        check(
                !mobileDetail.contains("AlertDialog.Builder")
                        && mobileDetail.contains("showSynopsisBottomSheet(")
                        && mobileDetail.contains("detail-synopsis-sheet-btn")
                        && mobileDetail.contains("Integer.MAX_VALUE"),
                "#5 wiring: MobileDetailScreen uses wrapped BottomSheet + unlimited expand instead of raw AlertDialog");
        check(
                appDialog.contains("w.getDecorView().setPadding(0, 0, 0, 0)")
                        && appDialog.contains("scroller.setFillViewport(true)")
                        && appDialog.contains("message.setHorizontallyScrolling(false)"),
                "#5 wiring: AppDialog clears decor padding, fills viewport, and disables horizontal scrolling");
        check(
                bottomSheet.contains("scroll.setFillViewport(true)")
                        && bottomSheet.contains("getDisplayMetrics().widthPixels"),
                "#5 wiring: MobileBottomSheet clamps width to live viewport and sets fillViewport");
    }

    private static void testItem4TmdbReverseProxy(File srcRoot) throws Exception {
        check(
                "https://tmdb.example".equals(TmdbService.normalizeProxyBase("tmdb.example/")),
                "#4: normalizeProxyBase adds https:// and strips trailing slash");
        check(
                "https://tmdb.example/3".equals(TmdbService.buildApiBase("tmdb.example/3/")),
                "#4: buildApiBase keeps single /3 when user enters trailing /3/");
        check(
                "https://img.example/t/p"
                        .equals(TmdbService.buildImageBase("https://img.example/t/p/")),
                "#4: buildImageBase keeps single /t/p when user enters trailing /t/p/");
        check(
                "http://127.0.0.1:8080"
                        .equals(TmdbService.normalizeProxyBase("http://127.0.0.1:8080/")),
                "#4: normalizeProxyBase preserves http:// localhost proxy");
        check(
                TmdbService.validateProxyInput("") == null
                        && TmdbService.validateProxyInput("tmdb.example") == null
                        && TmdbService.validateProxyInput("ftp://bad.example") != null
                        && TmdbService.validateProxyInput("bad host name") != null,
                "#4: validateProxyInput accepts valid domains/URLs and rejects malformed ones");

        check(
                "https://tmdb.example/3".equals(TmdbService.buildApiBase("tmdb.example")),
                "#4: buildApiBase appends /3 for arbitrary custom proxy domains");
        check(
                "https://img.example/t/p".equals(TmdbService.buildImageBase("img.example")),
                "#4: buildImageBase appends /t/p for arbitrary custom image proxy domains");
        check(
                "https://img.example/t/p/w500/poster.jpg"
                        .equals(
                                TmdbService.rewriteImageUrlWithProxy(
                                        "https://image.tmdb.org/t/p/w500/poster.jpg",
                                        "img.example")),
                "#4: rewriteImageUrlWithProxy rewrites official TMDB image URLs to custom proxy");
        check(
                TmdbService.isOfficialTmdbHost("api.themoviedb.org")
                        && TmdbService.isOfficialTmdbHost("image.tmdb.org")
                        && !TmdbService.isOfficialTmdbHost("tmdb.example")
                        && !TmdbService.isOfficialTmdbHost("127.0.0.1"),
                "#4: isOfficialTmdbHost distinguishes official TMDB endpoints from custom proxies");

        // Live local HttpServer connectivity test for API key + Bearer token + 401 diagnostic
        HttpServer srv = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        srv.createContext(
                "/3/configuration",
                ex -> {
                    String q = ex.getRequestURI().getQuery();
                    String auth = ex.getRequestHeaders().getFirst("Authorization");
                    if ((q != null && q.contains("api_key=demo_v3_key_12345678"))
                            || ("Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig".equals(auth))) {
                        send(
                                ex,
                                200,
                                "{\"images\":{\"secure_base_url\":\"https://image.tmdb.org/t/p/\"}}");
                    } else {
                        send(ex, 401, "{\"status_code\":7,\"status_message\":\"Invalid API key\"}");
                    }
                });
        srv.start();
        try {
            String base = "http://127.0.0.1:" + srv.getAddress().getPort();
            check(
                    TmdbService.testConnectivity("demo_v3_key_12345678", base) == null,
                    "#4: testConnectivity succeeds over custom proxy with v3 API key");
            check(
                    TmdbService.testConnectivity("eyJhbGciOiJIUzI1NiJ9.payload.sig", base) == null,
                    "#4: testConnectivity succeeds over custom proxy with Bearer Read Access Token");
            String badErr = TmdbService.testConnectivity("wrong_key", base);
            check(
                    badErr != null && badErr.contains("401"),
                    "#4: testConnectivity reports HTTP 401 on invalid key");
        } finally {
            srv.stop(0);
        }

        String settingsSrc = readUtf8(new File(srcRoot, "MobileSettingsScreen.java"));
        String indexSrc = readUtf8(new File(srcRoot, "MobileSettingsIndex.java"));
        String imageLoaderSrc = readUtf8(new File(srcRoot, "ImageLoader.java"));
        check(
                settingsSrc.contains("tmdb-api-proxy-input")
                        && settingsSrc.contains("tmdb-image-proxy-input")
                        && settingsSrc.contains("tmdb-test-btn")
                        && settingsSrc.contains("TmdbService.testConnectivity(")
                        && indexSrc.contains("反代")
                        && imageLoaderSrc.contains("TmdbService.rewriteImageUrl(")
                        && imageLoaderSrc.contains("TmdbService.fetchImageBytesWithDoh("),
                "#4 wiring: Settings UI, SettingsIndex, and ImageLoader fully wired to TMDB proxy + DoH");
    }

    private static void testItems1And2SearchSpeedAndLogic(File srcRoot) throws Exception {
        JSONObject cfgJson =
                new JSONObject()
                        .put(
                                "sites",
                                new JSONArray()
                                        .put(
                                                new JSONObject()
                                                        .put("key", "s_quick")
                                                        .put("name", "快搜站")
                                                        .put("type", 1)
                                                        .put(
                                                                "api",
                                                                "https://fast.example/api.php/provide/vod")
                                                        .put("searchable", 1)
                                                        .put("quickSearch", 1)
                                                        .put("changeable", 1)
                                                        .put("timeout", 7))
                                        .put(
                                                new JSONObject()
                                                        .put("key", "s_slow")
                                                        .put("name", "慢搜站")
                                                        .put("type", 3)
                                                        .put("api", "csp_Slow")
                                                        .put("searchable", 1)
                                                        .put("quickSearch", 0)
                                                        .put("changeable", 0)
                                                        .put("timeout", 99))
                                        .put(
                                                new JSONObject()
                                                        .put("key", "csp_Config")
                                                        .put("name", "配置中心")
                                                        .put("type", 3)
                                                        .put("api", "csp_Config")
                                                        .put("searchable", 1)
                                                        .put("quickSearch", 1)));
        Cms.Config cfg = Cms.parseConfig(cfgJson.toString(), "https://cfg.example/c.json");
        check(
                cfg.sites.size() == 3
                        && cfg.sites.get(0).quickSearch
                        && cfg.sites.get(0).changeable
                        && cfg.sites.get(0).timeout == 7
                        && !cfg.sites.get(1).quickSearch
                        && !cfg.sites.get(1).changeable
                        && cfg.sites.get(1).timeout == 60,
                "#1/#2: Cms.parseConfig parses quickSearch, changeable, and clamps per-site timeout (0..60)");

        Cms.Site cspQuick = new Cms.Site();
        cspQuick.key = "s_csp_q";
        cspQuick.name = "CSP快搜";
        cspQuick.type = 3;
        cspQuick.api = "csp_AppYs";
        cspQuick.searchable = true;
        cspQuick.quickSearch = true;

        List<Cms.Site> ordered =
                MobileSearchPage.orderSitesForFastSearch(
                        Arrays.asList(
                                cfg.sites.get(2), cfg.sites.get(1), cspQuick, cfg.sites.get(0)),
                        "s_csp_q",
                        Collections.emptySet(),
                        true);
        check(
                ordered.size() == 3
                        && "s_csp_q".equals(ordered.get(0).key)
                        && "s_quick".equals(ordered.get(1).key)
                        && "s_slow".equals(ordered.get(2).key),
                "#1/#2: orderSitesForFastSearch skips utility sites and ranks preferred -> HTTP/quick -> non-quick");

        // Per-site batch spam filtering + local relevance sort + dedup
        Cms.Video vSpam = new Cms.Video();
        vSpam.id = "1";
        vSpam.title = "完全无关的热门广告影片";
        Cms.Video vSeq = new Cms.Video();
        vSeq.id = "2";
        vSeq.title = "庆余年 第二季";
        Cms.Video vExact = new Cms.Video();
        vExact.id = "3";
        vExact.title = "庆余年";
        Cms.Video vDup = new Cms.Video();
        vDup.id = "3";
        vDup.title = "庆余年";

        List<MobileSearchPage.Hit> rawHits =
                Arrays.asList(
                        new MobileSearchPage.Hit(cfg.sites.get(0), vSpam),
                        new MobileSearchPage.Hit(cfg.sites.get(0), vSeq),
                        new MobileSearchPage.Hit(cfg.sites.get(0), vExact),
                        new MobileSearchPage.Hit(cfg.sites.get(0), vDup));
        List<MobileSearchPage.Hit> filtered =
                MobileSearchPage.prepareIncomingSiteBatch(rawHits, "庆余年", false, true);
        check(
                filtered.size() >= 2
                        && "庆余年".equals(filtered.get(0).video.title)
                        && !"完全无关的热门广告影片".equals(filtered.get(filtered.size() - 1).video.title),
                "#2: prepareIncomingSiteBatch drops unrelated spam and ranks exact title first");
        check(
                !MobileSearchPage.hasAnyKeywordOverlap("完全无关的热门广告影片", "庆余年")
                        && MobileSearchPage.hasAnyKeywordOverlap("庆余年 第二季", "庆余年"),
                "#2: hasAnyKeywordOverlap filters spam while keeping fuzzy sequel hits");

        // CspEngine JAR digest cache validation
        File tmpJar = File.createTempFile("csp-digest-check-", ".jar");
        try {
            Files.write(tmpJar.toPath(), "hello-jar-v1".getBytes(StandardCharsets.UTF_8));
            String d1 = CspEngine.digest(tmpJar, "SHA-256");
            String d2 = CspEngine.digest(tmpJar, "SHA-256");
            Files.write(tmpJar.toPath(), "hello-jar-v2-changed".getBytes(StandardCharsets.UTF_8));
            String d3 = CspEngine.digest(tmpJar, "SHA-256");
            check(
                    d1.equals(d2) && !d1.equals(d3) && d1.length() == 64,
                    "#1: CspEngine.digest caches identical files and invalidates on modification");
        } finally {
            tmpJar.delete();
        }

        // RequestScope search fast-fail budget
        RequestScope scope = new RequestScope();
        scope.configureSearchBudget(1200L);
        boolean[] scopeChecks =
                scope.call(
                        () -> {
                            int bounded = RequestScope.boundedTimeoutMs(18_000, 500);
                            return new boolean[] {
                                RequestScope.isSearchFastFail(), bounded >= 500 && bounded <= 1250
                            };
                        });
        check(
                scopeChecks[0] && scopeChecks[1],
                "#1: RequestScope search budget enforces fast-fail flag and deadline-clamped timeout");

        String cspSrc = readUtf8(new File(srcRoot, "CspEngine.java"));
        String cmsSrc = readUtf8(new File(srcRoot, "Cms.java"));
        String coordSrc = readUtf8(new File(srcRoot, "SearchCoordinator.java"));
        check(
                cspSrc.contains("FILE_DIGEST_CACHE")
                        && cspSrc.contains("READY_LOADER_GEN")
                        && cspSrc.contains("search(String keyword, int page, boolean quick)")
                        && cmsSrc.contains("RequestScope.isSearchFastFail()")
                        && coordSrc.contains("HTTP_CONCURRENCY = 16"),
                "#1/#2 wiring: CspEngine caches, quickSearch pass-through, Cms fast-fail, and 16-way HTTP concurrency");
    }

    private static void testItem3DetailFastLoading(File srcRoot) throws Exception {
        Cms.Video empty = new Cms.Video();
        empty.title = "空剧集";
        Cms.Video playable = new Cms.Video();
        playable.title = "可直出剧集";
        Cms.Line line = new Cms.Line();
        line.name = "默认线路";
        Cms.Episode ep = new Cms.Episode();
        ep.name = "第1集";
        ep.url = "https://stream.example/1.m3u8";
        line.episodes.add(ep);
        playable.lines.add(line);
        check(
                !MobileDetailScreen.hasPlayableLines(empty)
                        && MobileDetailScreen.hasPlayableLines(playable),
                "#3: hasPlayableLines distinguishes inline-ready videos from metadata-only stubs");

        // CuratedSourceRace early-exit on score >= 90 while slow sites are still running
        List<Cms.Site> sites = new ArrayList<>();
        for (int i = 0; i < 6; i++) {
            Cms.Site s = new Cms.Site();
            s.key = "race_" + i;
            s.name = "源" + i;
            sites.add(s);
        }
        java.util.concurrent.ExecutorService pool =
                java.util.concurrent.Executors.newFixedThreadPool(6);
        try {
            long startMs = System.currentTimeMillis();
            CuratedSourceRace.Match m =
                    CuratedSourceRace.find(
                            sites,
                            pool,
                            site -> {
                                if ("race_2".equals(site.key)) {
                                    Thread.sleep(60);
                                    return new CuratedSourceRace.Match(site, playable, 96);
                                }
                                Thread.sleep(2500);
                                return new CuratedSourceRace.Match(site, playable, 50);
                            },
                            5000);
            long elapsed = System.currentTimeMillis() - startMs;
            check(
                    m != null && "race_2".equals(m.site.key) && elapsed < 1200,
                    "#3: CuratedSourceRace early-exits on high-confidence match in "
                            + elapsed
                            + "ms instead of waiting for slow probes");
        } finally {
            pool.shutdownNow();
        }

        String mobileDetail = readUtf8(new File(srcRoot, "MobileDetailScreen.java"));
        String sourceCtrl = readUtf8(new File(srcRoot, "SourceController.java"));
        String mainAct = readUtf8(new File(srcRoot, "MainActivity.java"));
        check(
                mobileDetail.contains("hasPlayableLines(listing)")
                        && mobileDetail.contains("postDelayed(")
                        && sourceCtrl.contains("hasWarmEngine(")
                        && (mainAct.contains("details = Executors.newFixedThreadPool(8)")
                                || mainAct.contains("details = Executors.newFixedThreadPool(12)")),
                "#3 wiring: inline-playable fast-path, staggered secondary enrichment, and >=8-thread details pool");
    }

    private static void testItem7ScrollAppendAndPauseResumeStop(File srcRoot) throws Exception {
        // 1. Live SearchCoordinator pause() / resume() behavior
        final CountDownLatch firstTwoStarted = new CountDownLatch(2);
        final CountDownLatch releaseFirstTwo = new CountDownLatch(1);
        final CountDownLatch allDone = new CountDownLatch(6);
        final AtomicInteger startedCount = new AtomicInteger();
        final AtomicInteger doneCount = new AtomicInteger();

        List<Cms.Site> sites = new ArrayList<>();
        for (int i = 0; i < 6; i++) {
            Cms.Site s = new Cms.Site();
            s.key = "pause_site_" + i;
            s.name = "线路" + i;
            s.type = 3; // plugin pool so max concurrency is controlled by configureThreads
            s.api = "csp_Mock" + i;
            s.searchable = true;
            sites.add(s);
        }

        SearchCoordinator.configureThreads(2);
        SearchCoordinator coord =
                new SearchCoordinator(
                        (site, query) -> {
                            int n = startedCount.incrementAndGet();
                            if (n <= 2) {
                                firstTwoStarted.countDown();
                                releaseFirstTwo.await(3, TimeUnit.SECONDS);
                            } else {
                                Thread.sleep(20);
                            }
                            return Collections.emptyList();
                        },
                        (site, videos, outcome) -> {
                            doneCount.incrementAndGet();
                            allDone.countDown();
                        },
                        5000,
                        15000);
        try {
            coord.start(sites, "测试");
            check(
                    firstTwoStarted.await(3, TimeUnit.SECONDS),
                    "#7: SearchCoordinator dispatched initial batch");
            coord.pause();
            check(coord.isPaused(), "#7: SearchCoordinator enters paused state");
            releaseFirstTwo.countDown();
            Thread.sleep(250);
            int startedWhilePaused = startedCount.get();
            check(
                    startedWhilePaused == 2,
                    "#7: while paused, no queued sites are dispatched (started="
                            + startedWhilePaused
                            + ")");
            coord.resume();
            check(!coord.isPaused(), "#7: SearchCoordinator exits paused state on resume()");
            check(
                    allDone.await(5, TimeUnit.SECONDS) && doneCount.get() == 6,
                    "#7: after resume(), all remaining queued sites finish cleanly (done="
                            + doneCount.get()
                            + ")");
        } finally {
            coord.close();
            SearchCoordinator.configureThreads(10);
        }

        // 2. MobileSearchPage.SearchSession pause / resume / stop state machine
        Object dummyCfg = new Object();
        MobileSearchPage.SearchSession sess =
                new MobileSearchPage.SearchSession(1L, 1L, "庆余年", false, dummyCfg, 1, 1, 5, false);
        check(sess.isActive() && !sess.isComplete(), "#7: fresh SearchSession is active");
        check(
                sess.pause() && sess.paused && sess.status().contains("已暂停"),
                "#7: SearchSession.pause() sets paused state and status text");
        check(
                sess.resume() && !sess.paused && sess.status().contains("已检索"),
                "#7: SearchSession.resume() restores active searching state");
        check(
                sess.stop()
                        && sess.stopped
                        && !sess.isActive()
                        && sess.isComplete()
                        && sess.status().contains("已结束检索"),
                "#7: SearchSession.stop() marks session stopped and complete");
        check(
                !sess.acceptSiteBatch(1L, 1L, false, dummyCfg, 1, 1, Collections.emptyList()),
                "#7: SearchSession rejects late batches after stop()");

        // 3. IncrementalResultPlan appends without rebuild in BOTH fuzzy and exact modes
        MobileSearchPage.IncrementalResultPlan fuzzyPlan =
                new MobileSearchPage.IncrementalResultPlan();
        MobileSearchPage.IncrementalResultPlan.Diff d1 =
                fuzzyPlan.planUpdate(10L, "", true, false, 4);
        MobileSearchPage.IncrementalResultPlan.Diff d2 =
                fuzzyPlan.planUpdate(10L, "", true, false, 9);
        MobileSearchPage.IncrementalResultPlan.Diff d3 =
                fuzzyPlan.planUpdate(10L, "", true, false, 15);
        check(
                d1.fullRebuild
                        && d1.appendFromIndex == 0
                        && !d2.fullRebuild
                        && d2.appendFromIndex == 4
                        && !d3.fullRebuild
                        && d3.appendFromIndex == 9
                        && fuzzyPlan.fullRebuildCount == 1,
                "#7: IncrementalResultPlan appends strictly to bottom in fuzzy mode without scroll reset");

        // 4. Static wiring verification in MobileSearchPage
        String searchSrc = readUtf8(new File(srcRoot, "MobileSearchPage.java"));
        check(
                searchSrc.contains("boolean allowIncremental = !diff.fullRebuild;")
                        && !searchSrc.contains(
                                "boolean allowIncremental = !diff.fullRebuild && session.exactMode;")
                        && searchSrc.contains("search-pause-resume-btn")
                        && searchSrc.contains("search-stop-btn")
                        && searchSrc.contains("search-site-scroll")
                        && searchSrc.contains("mountedStageQuerySeq")
                        && searchSrc.contains("siteFilterChips"),
                "#7 wiring: incremental append enabled in fuzzy+exact modes, Pause/Resume/Stop buttons, and in-place sidebar filter preserving scroll");
    }
}
