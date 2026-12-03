package com.pilipala.marcomovie;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Pure JVM regression tests for M3-R4:
 *
 * <ul>
 *   <li>(a) 3-tier workbench state, 100/110/120% scale top clearance, and DPAD focus chain
 *   <li>(b) TvMultiSourceStore warehouse/depot listing, label resolution, and atomic switching
 *   <li>(c) Concurrent multi-source streaming pre-search (never stops on first hit)
 *   <li>(d) DetailScreen.renderEpisodes preserving detail-play resume state
 *   <li>(e) TvSeriesScraper cross-line / cross-source alignment & cleaning helpers
 *   <li>(f) TvInPlayerSourceSwitcher in-place target resolution & playback timestamp preservation
 * </ul>
 */
public final class R4DetailWorkbenchChecks {

    private static int passed = 0;

    private static void check(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("FAIL: " + label);
        }
        passed++;
        System.out.println("PASS: " + label);
    }

    private static Cms.Episode ep(String name, String url) {
        Cms.Episode e = new Cms.Episode();
        e.name = name;
        e.url = url;
        return e;
    }

    private static Cms.Line line(String name, Cms.Episode... eps) {
        Cms.Line l = new Cms.Line();
        l.name = name;
        if (eps != null) {
            l.episodes.addAll(Arrays.asList(eps));
        }
        return l;
    }

    private static Cms.Site site(String key, String name, int type, String api) {
        Cms.Site s = new Cms.Site();
        s.key = key;
        s.name = name;
        s.type = type;
        s.api = api;
        s.searchable = true;
        return s;
    }

    private static void testTopClearanceAndWorkbenchFocusChain() {
        // 1. Scale clearance at 100%, 110%, 120% (1920x1080 TV panel)
        int b100 = TvV17DetailScreen.computeBreathingHeightPx(1080, 132, 2.0f);
        int b110 = TvV17DetailScreen.computeBreathingHeightPx(1080, 145, 2.2f);
        int b120 = TvV17DetailScreen.computeBreathingHeightPx(1080, 158, 2.4f);
        int bTallTopBar = TvV17DetailScreen.computeBreathingHeightPx(1080, 340, 2.4f);
        check(
                b100 >= 132 + 24 && b110 >= 145 + 26 && b120 >= 158 + 29,
                "Top breathing height clears pinned back bar at 100%/110%/120% UI scale");
        check(
                bTallTopBar >= 340 + Math.round(12f * 2.4f),
                "Large topBarSafeInsetPx dynamically pushes breathing room below top bar");

        // 2. WorkbenchState DPAD focus chain & edge trapping
        TvV17DetailScreen.WorkbenchState ws = new TvV17DetailScreen.WorkbenchState();
        ws.setSources(Arrays.asList("site_a", "site_b"), 0);
        ws.bindSource(0, 3, 0, 120, 5);
        check("detail-play".equals(ws.currentFocusTag()), "Initial focus starts on detail-play");

        ws.moveDown();
        check(
                "detail-source:site_a".equals(ws.currentFocusTag()),
                "DPAD_DOWN from detail-play lands on active Tier 1 source pill");
        ws.moveLeft();
        check(
                "detail-warehouse-switch".equals(ws.currentFocusTag()),
                "DPAD_LEFT in Tier 1 lands on warehouse switch pill");
        ws.moveLeft();
        check(
                "detail-warehouse-switch".equals(ws.currentFocusTag()),
                "DPAD_LEFT at Tier 1 start traps focus cleanly");
        ws.moveRight();
        ws.moveRight();
        check(
                "detail-source:site_b".equals(ws.currentFocusTag()),
                "DPAD_RIGHT moves across Tier 1 source pills");
        ws.moveRight();
        check(
                "detail-source:site_b".equals(ws.currentFocusTag()),
                "DPAD_RIGHT at Tier 1 end traps focus cleanly");

        ws.moveDown();
        check(
                "detail-line:0".equals(ws.currentFocusTag()),
                "DPAD_DOWN from Tier 1 lands on active Tier 2 line pill");
        ws.moveRight();
        check(
                "detail-line:1".equals(ws.currentFocusTag()),
                "DPAD_RIGHT moves across Tier 2 line pills");

        ws.moveDown();
        check(
                "episodes-range:0".equals(ws.currentFocusTag()),
                "DPAD_DOWN from Tier 2 lands on Tier 3 segment/control strip");
        ws.moveRight();
        ws.moveRight();
        ws.moveRight();
        check(
                "episodes-order".equals(ws.currentFocusTag()),
                "DPAD_RIGHT reaches episodes-order pill on Tier 3 control strip");

        ws.moveDown();
        check(
                "episode:0:0".equals(ws.currentFocusTag()),
                "DPAD_DOWN from Tier 3 control strip enters episode grid row 0");
        ws.moveDown();
        check(
                "episode:0:5".equals(ws.currentFocusTag()),
                "DPAD_DOWN inside episode grid advances by column stride");
        ws.moveUp();
        ws.moveUp();
        check(
                "episodes-order".equals(ws.currentFocusTag()),
                "DPAD_UP from grid row 0 returns to Tier 3 control strip");
        ws.moveUp();
        check(
                "detail-line:1".equals(ws.currentFocusTag()),
                "DPAD_UP from Tier 3 control strip returns to Tier 2");
        ws.moveUp();
        check(
                "detail-source:site_b".equals(ws.currentFocusTag()),
                "DPAD_UP from Tier 2 returns to Tier 1");
        ws.moveUp();
        check(
                "detail-play".equals(ws.currentFocusTag()),
                "DPAD_UP from Tier 1 returns to detail-play");
        ws.moveUp();
        check(
                "detail-back".equals(ws.currentFocusTag()),
                "DPAD_UP from detail-play reaches detail-back");

        // 3. Empty-line selection resets totalEpisodes so stale episode count never lingers
        ws.moveDown(); // SECTION_PRIMARY
        ws.moveDown(); // SECTION_TIER1
        ws.moveDown(); // SECTION_TIER2
        ws.selectLine(1, 0, 0, 5);
        ws.moveDown(); // no episodes on line 1 -> stays cleanly on detail-line:1
        check(
                ws.activeLineIdx == 1
                        && ws.totalEpisodes == 0
                        && ws.currentPageItemCount() == 0
                        && "detail-line:1".equals(ws.currentFocusTag()),
                "WorkbenchState.selectLine resets totalEpisodes to 0 on empty line");
    }

    private static void testMultiWarehouseListingAndSwitching(File storeDir) throws Exception {
        if (!storeDir.exists()) storeDir.mkdirs();
        File libDir = new File(storeDir, "lib");
        File msDir = new File(storeDir, "ms");
        libDir.mkdirs();
        msDir.mkdirs();

        ConfigLibrary lib = new ConfigLibrary(libDir);
        TvMultiSourceStore store = new TvMultiSourceStore(msDir);

        String subARaw =
                "{"
                        + "\"_marco_warehouse\":\"https://hub.example/root.json\","
                        + "\"_marco_origin\":\"https://hub.example/4k.json\","
                        + "\"_marco_depots\":["
                        + "{\"name\":\"4K仓\",\"url\":\"https://hub.example/4k.json\"},"
                        + "{\"name\":\"备用仓\",\"url\":\"https://hub.example/backup.json\"}"
                        + "],"
                        + "\"sites\":[{\"key\":\"s4k\",\"name\":\"4K站\",\"type\":1,\"api\":\"https://s4k.example/api\",\"searchable\":1}]"
                        + "}";
        String subBRaw =
                "{"
                        + "\"sites\":[{\"key\":\"sub_b_site\",\"name\":\"B仓站\",\"type\":1,\"api\":\"https://sb.example/api\",\"searchable\":1}]"
                        + "}";
        String backupLeafRaw =
                "{"
                        + "\"sites\":[{\"key\":\"sbak\",\"name\":\"备用站\",\"type\":1,\"api\":\"https://sbak.example/api\",\"searchable\":1}]"
                        + "}";

        TvMultiSourceStore.SubscriptionRecord subA =
                store.importSubscriptionAtomic(
                        lib,
                        subARaw,
                        "https://hub.example/root.json",
                        "主仓",
                        true,
                        true,
                        1000L);
        TvMultiSourceStore.SubscriptionRecord subB =
                store.importSubscriptionAtomic(
                        lib,
                        subBRaw,
                        "https://b.example/sub.json",
                        "B订阅",
                        true,
                        false,
                        1001L);
        store.setSubscriptionEnabled(subB.id, false);

        TvMultiSourceStore.EffectiveBuild initialBuilt =
                store.buildEffectiveConfig(lib, "", (cfg, s) -> true);
        List<TvMultiSourceStore.WarehouseOption> options =
                store.listSwitchableWarehouses(lib, initialBuilt.config);
        check(options.size() == 4, "listSwitchableWarehouses returns 2 subscriptions + 2 depots");
        boolean found4kCurrent = false;
        boolean foundBackupNotCurrent = false;
        boolean foundSubBDisabled = false;
        for (TvMultiSourceStore.WarehouseOption opt : options) {
            if ("4K仓".equals(opt.depotName) && opt.current) found4kCurrent = true;
            if ("备用仓".equals(opt.depotName) && !opt.current) foundBackupNotCurrent = true;
            if (subB.id.equals(opt.subscriptionId)
                    && opt.kind == TvMultiSourceStore.WarehouseOption.KIND_SUBSCRIPTION
                    && !opt.enabled) {
                foundSubBDisabled = true;
            }
        }
        check(
                found4kCurrent && foundBackupNotCurrent && foundSubBDisabled,
                "WarehouseOption flags accurately reflect active depot and disabled subscription");
        check(
                "主仓 · 4K仓".equals(store.resolveActiveWarehouseLabel(lib, initialBuilt.config)),
                "resolveActiveWarehouseLabel formats active subscription and child depot");

        Cms.Config backupCfg = Cms.parseConfig(backupLeafRaw, "https://hub.example/backup.json");
        TvMultiSourceStore.EffectiveBuild afterDepotSwitch =
                store.switchDepotAndBuild(
                        lib,
                        subA.id,
                        "https://hub.example/root.json",
                        backupCfg,
                        "",
                        (cfg, s) -> true,
                        2000L);
        check(
                !afterDepotSwitch.stale
                        && afterDepotSwitch.config.sites.size() == 1
                        && "备用站".equals(afterDepotSwitch.config.sites.get(0).name)
                        && afterDepotSwitch.config.depots != null
                        && afterDepotSwitch.config.depots.length() == 2,
                "switchDepotAndBuild updates active sites while retaining _marco_depots");
        check(
                "主仓 · 备用仓".equals(store.resolveActiveWarehouseLabel(lib, afterDepotSwitch.config)),
                "resolveActiveWarehouseLabel reflects switched depot name");

        TvMultiSourceStore.EffectiveBuild afterSubActivate =
                store.activateSubscriptionAndBuild(lib, subB.id, "", (cfg, s) -> true);
        check(
                !afterSubActivate.stale
                        && subB.id.equals(store.readState().currentSubscriptionId)
                        && afterSubActivate.config.sites.size() == 2,
                "activateSubscriptionAndBuild enables target subscription and rebuilds config");

        // All sites disabled in target subscription (while subA is also enabled AND when subA is disabled)
        File emptySubDir = new File(storeDir, "empty-sub");
        File emptyLibDir = new File(emptySubDir, "lib");
        File emptyMsDir = new File(emptySubDir, "ms");
        emptyLibDir.mkdirs();
        emptyMsDir.mkdirs();
        ConfigLibrary emptyLib = new ConfigLibrary(emptyLibDir);
        TvMultiSourceStore emptyStore = new TvMultiSourceStore(emptyMsDir);
        String r1Raw =
                "{\"sites\":[{\"key\":\"s1\",\"name\":\"站1\",\"type\":1,\"api\":\"https://s1.example/api\",\"searchable\":1}]}";
        String r2Raw =
                "{\"sites\":[{\"key\":\"s2a\",\"name\":\"站2A\",\"type\":1,\"api\":\"https://s2a.example/api\",\"searchable\":1},"
                        + "{\"key\":\"s2b\",\"name\":\"站2B\",\"type\":1,\"api\":\"https://s2b.example/api\",\"searchable\":1}]}";
        TvMultiSourceStore.SubscriptionRecord r1 =
                emptyStore.importSubscriptionAtomic(
                        emptyLib, r1Raw, "https://r1.example/c.json", "R1", true, true, 100L);
        TvMultiSourceStore.SubscriptionRecord r2 =
                emptyStore.importSubscriptionAtomic(
                        emptyLib, r2Raw, "https://r2.example/c.json", "R2", true, false, 101L);
        emptyStore.setSubscriptionEnabled(r2.id, false);
        emptyStore.setSiteDisabled(r2.id, "s2a", true);
        emptyStore.setSiteDisabled(r2.id, "s2b", true);

        // Multi-sub active: r1 still enabled, activate r2 whose sites are all disabled (with preferredSiteKey pointing at r1's site)
        String r1StableKey = TvMultiSourceStore.stableSiteKey(r1.id, "s1");
        TvMultiSourceStore.EffectiveBuild r2MultiBuilt =
                emptyStore.activateSubscriptionAndBuild(emptyLib, r2.id, r1StableKey, (cfg, s) -> true);
        check(
                !r2MultiBuilt.stale
                        && r2.id.equals(emptyStore.readState().currentSubscriptionId)
                        && r2.id.equals(r2MultiBuilt.resolvedCurrentSubscriptionId)
                        && emptyStore.readState().currentStableSiteKey.isEmpty(),
                "activateSubscriptionAndBuild preserves currentSubscriptionId when target sub has all sites disabled while another sub is enabled");

        // 1b: Subsequent buildEffectiveConfig right after 1a must STILL preserve r2.id
        TvMultiSourceStore.EffectiveBuild r2SubsequentBuilt =
                emptyStore.buildEffectiveConfig(emptyLib, "", (cfg, s) -> true);
        check(
                !r2SubsequentBuilt.stale
                        && r2.id.equals(emptyStore.readState().currentSubscriptionId)
                        && r2.id.equals(r2SubsequentBuilt.resolvedCurrentSubscriptionId),
                "Subsequent buildEffectiveConfig preserves currentSubscriptionId when active sub has 0 available sites");

        // 1e & 1f: Multi-sub switchDepotAndBuild to live-only leaf and disabled/unavailable leaf preserves whSub.id while otherSub is enabled
        File depotEdgeDir = new File(storeDir, "depot-edge");
        File depotLibDir = new File(depotEdgeDir, "lib");
        File depotMsDir = new File(depotEdgeDir, "ms");
        depotLibDir.mkdirs();
        depotMsDir.mkdirs();
        ConfigLibrary depotLib = new ConfigLibrary(depotLibDir);
        TvMultiSourceStore depotStore = new TvMultiSourceStore(depotMsDir);
        String whRootRaw =
                "{"
                        + "\"_marco_warehouse\":\"https://wh.example/root.json\","
                        + "\"_marco_origin\":\"https://wh.example/vod.json\","
                        + "\"_marco_depots\":["
                        + "{\"name\":\"点播仓\",\"url\":\"https://wh.example/vod.json\"},"
                        + "{\"name\":\"纯直播仓\",\"url\":\"https://wh.example/live.json\"},"
                        + "{\"name\":\"禁用仓\",\"url\":\"https://wh.example/disabled.json\"}"
                        + "],"
                        + "\"sites\":[{\"key\":\"wh_vod\",\"name\":\"点播站\",\"type\":1,\"api\":\"https://wh.example/api\",\"searchable\":1}]"
                        + "}";
        String otherRaw =
                "{\"sites\":[{\"key\":\"other_s1\",\"name\":\"他仓站\",\"type\":1,\"api\":\"https://other.example/api\",\"searchable\":1}]}";
        TvMultiSourceStore.SubscriptionRecord whSub =
                depotStore.importSubscriptionAtomic(
                        depotLib, whRootRaw, "https://wh.example/root.json", "多仓", true, true, 100L);
        TvMultiSourceStore.SubscriptionRecord otherSub =
                depotStore.importSubscriptionAtomic(
                        depotLib, otherRaw, "https://other.example/sub.json", "他仓", true, false, 101L);
        depotStore.setSiteDisabled(whSub.id, "leaf_disabled", true);

        Cms.Config liveOnlyLeaf =
                Cms.parseConfig(
                        "{\"lives\":[{\"name\":\"CCTV1\",\"url\":\"https://live.example/1.m3u8\"}],\"sites\":[]}",
                        "https://wh.example/live.json");
        TvMultiSourceStore.EffectiveBuild liveLeafBuilt =
                depotStore.switchDepotAndBuild(
                        depotLib,
                        whSub.id,
                        "https://wh.example/root.json",
                        liveOnlyLeaf,
                        "",
                        (cfg, s) -> true,
                        200L);
        check(
                !liveLeafBuilt.stale
                        && whSub.id.equals(depotStore.readState().currentSubscriptionId)
                        && whSub.id.equals(liveLeafBuilt.resolvedCurrentSubscriptionId)
                        && depotStore.readState().currentStableSiteKey.isEmpty()
                        && !otherSub.id.equals(depotStore.readState().currentSubscriptionId),
                "switchDepotAndBuild to live-only leaf preserves whSub.id while otherSub is enabled");

        Cms.Config disabledLeaf =
                Cms.parseConfig(
                        "{\"sites\":[{\"key\":\"leaf_disabled\",\"name\":\"禁用站\",\"type\":1,\"api\":\"https://dis.example/api\",\"searchable\":1}]}",
                        "https://wh.example/disabled.json");
        TvMultiSourceStore.EffectiveBuild disabledLeafBuilt =
                depotStore.switchDepotAndBuild(
                        depotLib,
                        whSub.id,
                        "https://wh.example/root.json",
                        disabledLeaf,
                        "",
                        (cfg, s) -> true,
                        201L);
        check(
                !disabledLeafBuilt.stale
                        && whSub.id.equals(depotStore.readState().currentSubscriptionId)
                        && whSub.id.equals(disabledLeafBuilt.resolvedCurrentSubscriptionId)
                        && depotStore.readState().currentStableSiteKey.isEmpty(),
                "switchDepotAndBuild to disabled-site leaf preserves whSub.id while otherSub is enabled");

        Cms.Config availRejectedLeaf =
                Cms.parseConfig(
                        "{\"sites\":[{\"key\":\"leaf_unavail\",\"name\":\"不可用站\",\"type\":1,\"api\":\"https://unavail.example/api\",\"searchable\":1}]}",
                        "https://wh.example/unavail.json");
        TvMultiSourceStore.EffectiveBuild availRejectedBuilt =
                depotStore.switchDepotAndBuild(
                        depotLib,
                        whSub.id,
                        "https://wh.example/root.json",
                        availRejectedLeaf,
                        "",
                        (cfg, s) -> s == null || !s.key.contains("leaf_unavail"),
                        202L);
        check(
                !availRejectedBuilt.stale
                        && whSub.id.equals(depotStore.readState().currentSubscriptionId)
                        && whSub.id.equals(availRejectedBuilt.resolvedCurrentSubscriptionId)
                        && depotStore.readState().currentStableSiteKey.isEmpty(),
                "switchDepotAndBuild to availability-rejected leaf preserves whSub.id while otherSub is enabled");

        // Single-sub active: disable r1 too so built.sites is completely empty
        emptyStore.setSubscriptionEnabled(r1.id, false);
        TvMultiSourceStore.EffectiveBuild r2SoloBuilt =
                emptyStore.activateSubscriptionAndBuild(emptyLib, r2.id, "", (cfg, s) -> true);
        check(
                !r2SoloBuilt.stale
                        && r2.id.equals(emptyStore.readState().currentSubscriptionId)
                        && r2.id.equals(r2SoloBuilt.resolvedCurrentSubscriptionId),
                "activateSubscriptionAndBuild preserves currentSubscriptionId when built.sites is empty");

        // Availability filter: s2a enabled but unavailable, s2b available -> picks s2b
        emptyStore.setSiteDisabled(r2.id, "s2a", false);
        emptyStore.setSiteDisabled(r2.id, "s2b", false);
        TvMultiSourceStore.EffectiveBuild availPickBuilt =
                emptyStore.activateSubscriptionAndBuild(
                        emptyLib,
                        r2.id,
                        "",
                        (cfg, s) -> s != null && !s.key.startsWith("s2a"));
        check(
                !availPickBuilt.stale
                        && r2.id.equals(emptyStore.readState().currentSubscriptionId)
                        && availPickBuilt.resolvedCurrentSiteKey.startsWith("s2b"),
                "activateSubscriptionAndBuild skips unavailable sites and picks first available site");
    }

    private static void testConcurrentPreSearchDoesNotStopOnFirstHit() throws Exception {
        Cms.Video target = new Cms.Video();
        target.title = "庆余年 第二季";
        target.year = "2024";

        List<Cms.Site> sites = new ArrayList<>();
        for (int i = 0; i < 5; i++) {
            sites.add(
                    site(
                            "http_site_" + i,
                            "站点" + i,
                            1,
                            "https://demo.example/s" + i + "/api.php/provide/vod/"));
        }

        final AtomicInteger hitsCount = new AtomicInteger(0);
        final CountDownLatch doneLatch = new CountDownLatch(5);
        SearchCoordinator.configureThreads(TvDetailHost.INLINE_PRE_SEARCH_CONCURRENCY);
        try (SearchCoordinator coord =
                new SearchCoordinator(
                        (s, q) -> {
                            if ("http_site_0".equals(s.key)) {
                                Thread.sleep(10L);
                            } else {
                                Thread.sleep(50L);
                            }
                            if ("http_site_4".equals(s.key)) {
                                return Collections.emptyList();
                            }
                            Cms.Video v = new Cms.Video();
                            v.id = "vid_" + s.key;
                            v.title = "庆余年 第二季";
                            v.year = "2024";
                            v.remarks = "4K";
                            return Collections.singletonList(v);
                        },
                        (s, videos, outcome) -> {
                            if (videos != null && !videos.isEmpty()) {
                                int sc = TvCuratedHome.scoreSourceMatch(target, videos.get(0));
                                if (sc >= 40) {
                                    hitsCount.incrementAndGet();
                                    TvDetailHost.publishAggregatedSource(
                                            101,
                                            target.title,
                                            new TvDetailHost.SourceCandidate(
                                                    s, videos.get(0), null, sc, 45L));
                                }
                            }
                            doneLatch.countDown();
                        },
                        3000,
                        6000,
                        8,
                        TvDetailHost.INLINE_PRE_SEARCH_CONCURRENCY)) {
            coord.start(sites, target.title);
            check(
                    doneLatch.await(5, TimeUnit.SECONDS),
                    "Concurrent SearchCoordinator finishes all 5 sites within timeout");
        }
        List<TvDetailHost.SourceCandidate> cached =
                TvDetailHost.getCachedAggregatedSources(101, target.title);
        check(
                hitsCount.get() == 4 && cached.size() == 4,
                "Concurrent pre-search collects all 4 matching sources without stopping on first hit");
        check(
                TvDetailHost.getCachedAggregatedSources(102, target.title).isEmpty(),
                "Aggregated source cache invalidates cleanly when engineEpoch changes");
        check(
                TvDetailHost.CURATED_MAX_SOURCES == 4 && TvDetailHost.CURATED_MAX_CONCURRENCY == 1,
                "Curated baseline constants remain preserved for TvUxOptimizationChecks");

        // Title-variant session cache symmetry ("庆余年 第二季" <-> "庆余年2" <-> "庆余年S2", "三体S02" <-> "三体2")
        String kSeasonCn = TvDetailHost.buildSessionSourceKey(888, "庆余年 第二季");
        String kSeasonNum = TvDetailHost.buildSessionSourceKey(888, "庆余年2");
        String kSeasonCompactS = TvDetailHost.buildSessionSourceKey(888, "庆余年S2");
        String kSantiCompact = TvDetailHost.buildSessionSourceKey(888, "三体S02");
        String kSantiNum = TvDetailHost.buildSessionSourceKey(888, "三体2");
        String kNoSeason = TvDetailHost.buildSessionSourceKey(888, "庆余年");
        String kYearTitle = TvDetailHost.buildSessionSourceKey(888, "请回答1988");
        String k2001 = TvDetailHost.buildSessionSourceKey(888, "2001太空漫游");
        String k007 = TvDetailHost.buildSessionSourceKey(888, "007");
        String kNo9 = TvDetailHost.buildSessionSourceKey(888, "9号秘事");
        check(
                "888|庆余年|S2".equals(kSeasonCn)
                        && kSeasonCn.equals(kSeasonNum)
                        && kSeasonCn.equals(kSeasonCompactS)
                        && "888|三体|S2".equals(kSantiCompact)
                        && kSantiCompact.equals(kSantiNum)
                        && kNoSeason.endsWith("|S-1")
                        && kYearTitle.endsWith("|S-1")
                        && "888|2001太空漫游|S-1".equals(k2001)
                        && "888|007|S-1".equals(k007)
                        && "888|9号秘事|S-1".equals(kNo9),
                "buildSessionSourceKey normalizes 第X季, trailing numerals, and no-space S<num> markers without corrupting title characters or years");
        Cms.Site testSite = site("qyn_s1", "庆余年测试站", 1, "https://qyn.example/api");
        Cms.Video testVid = new Cms.Video();
        testVid.id = "qyn2";
        testVid.title = "庆余年2";
        TvDetailHost.publishAggregatedSource(
                888,
                "庆余年 第二季",
                new TvDetailHost.SourceCandidate(testSite, testVid, null, 95, 18L));
        List<TvDetailHost.SourceCandidate> variantLookup =
                TvDetailHost.getCachedAggregatedSources(888, "庆余年2");
        List<TvDetailHost.SourceCandidate> compactLookup =
                TvDetailHost.getCachedAggregatedSources(888, "庆余年S2");
        check(
                variantLookup.size() == 1
                        && "qyn_s1".equals(variantLookup.get(0).site.key)
                        && compactLookup.size() == 1
                        && "qyn_s1".equals(compactLookup.get(0).site.key),
                "getCachedAggregatedSources finds candidates across 第X季, trailing numeral, and no-space S<num> title variants");
    }

    private static void testEpisodeSelectionPreservesBookmarkResume() {
        Cms.Video video = new Cms.Video();
        video.id = "v1";
        video.title = "三体";
        Cms.Line l1 = line("线路A", ep("第1集", "https://a.example/1.m3u8"), ep("第2集", "https://a.example/2.m3u8"));
        Cms.Line l2 = line("线路B", ep("第1集", "https://b.example/1.m3u8"), ep("第2集", "https://b.example/2.m3u8"));
        video.lines.add(l1);
        video.lines.add(l2);

        WatchHistory.Entry bm = new WatchHistory.Entry();
        bm.site = "site1";
        bm.id = "v1";
        bm.line = "线路A";
        bm.episode = "第2集";
        bm.position = 450_000;
        bm.duration = 2_700_000;

        EpisodeSelection sel = new EpisodeSelection();
        sel.select("线路B", 0, 2);
        int[] resolved = TvDetailHost.initialSelection(video, bm, "", sel, false);
        check(
                resolved[0] == 1 && bm.position == 450_000,
                "Browsing to 线路B updates EpisodeSelection independently while preserving bookmark position");
        String subtitle = TvV17DetailScreen.formatContinuePlaySubtitle(bm, "", "");
        check(
                subtitle.contains("第2集") && subtitle.contains("07:30"),
                "Continue play subtitle keeps original bookmark episode and progress");
    }

    private static void testCrossLineAndSourceEpisodeAlignment() {
        // 1. Forward -> Reversed
        Cms.Line forward =
                line(
                        "正序线",
                        ep("第01集", "https://a.example/1.mp4"),
                        ep("第02集", "https://a.example/2.mp4"),
                        ep("第03集", "https://a.example/3.mp4"),
                        ep("第04集", "https://a.example/4.mp4"));
        Cms.Line reversed =
                line(
                        "倒序线",
                        ep("第04集", "https://b.example/4.mp4"),
                        ep("第03集", "https://b.example/3.mp4"),
                        ep("第02集", "https://b.example/2.mp4"),
                        ep("第01集", "https://b.example/1.mp4"));
        Cms.Episode matchedRev =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "庆余年", reversed, forward, forward.episodes.get(3), null);
        check(
                matchedRev != null && "第04集".equals(matchedRev.name),
                "Forward -> Reversed aligns 第04集 accurately");

        // 2. Copied noisy netdisk episode with fromLine == null
        Cms.Episode copiedNetdisk =
                ep("庆余年.S02E05.2160p.WEB-DL.mkv【夸克(1)】", "https://pan.quark.cn/s/5");
        Cms.Line targetCms =
                line(
                        "高速直连",
                        ep("第01集", "https://c.example/1.m3u8"),
                        ep("第02集", "https://c.example/2.m3u8"),
                        ep("第03集", "https://c.example/3.m3u8"),
                        ep("第04集", "https://c.example/4.m3u8"),
                        ep("第05集", "https://c.example/5.m3u8"));
        Cms.Episode matchedCopied =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "庆余年 第二季", targetCms, null, copiedNetdisk, null);
        check(
                matchedCopied != null && "第05集".equals(matchedCopied.name),
                "Copied noisy netdisk episode with fromLine == null aligns to 第05集");

        // 3. Multi-season S02E03
        Cms.Line multiSeason =
                line(
                        "全季合集",
                        ep("S01E03", "https://d.example/s1e3.mkv"),
                        ep("S02E03", "https://d.example/s2e3.mkv"));
        Cms.Episode s2e3 = ep("第3集", "https://e.example/s2e3.mkv");
        Cms.Line srcS2 = line("第二季线", ep("S02E01", ""), ep("S02E02", ""), ep("S02E03", ""));
        Cms.Episode matchedS2 =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "庆余年", multiSeason, srcS2, srcS2.episodes.get(2), null);
        check(
                matchedS2 != null && "S02E03".equals(matchedS2.name),
                "Multi-season S02E03 aligns strictly to S02E03 instead of S01E03");

        // 4. Dated variety
        Cms.Line varietyFrom =
                line("芒果线", ep("2026.10.22 加更版", "https://v.example/1"), ep("2026.10.29", "https://v.example/2"));
        Cms.Line varietyTo =
                line("备用线", ep("20261015期", "https://v.example/0"), ep("20261022期 加更", "https://v.example/1b"));
        Cms.Episode matchedVariety =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "大侦探", varietyTo, varietyFrom, varietyFrom.episodes.get(0), null);
        check(
                matchedVariety != null && "20261022期 加更".equals(matchedVariety.name),
                "Dated variety show aligns across date formats and variant tags");

        // 5. Special SP01
        Cms.Line specFrom = line("线1", ep("第01集", ""), ep("SP01 番外", ""));
        Cms.Line specTo = line("线2", ep("第01集", ""), ep("第02集", ""), ep("SP01", ""));
        Cms.Episode matchedSpecial =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "某动漫", specTo, specFrom, specFrom.episodes.get(1), null);
        check(
                matchedSpecial != null && "SP01".equals(matchedSpecial.name),
                "Special SP01 aligns to SP01 instead of positional 第02集");

        // 5b. Numbered Chinese specials ("番外1 幕后" matches "番外1", not "番外2")
        Cms.Line cnSpecFrom =
                line("特辑线1", ep("第01集", ""), ep("番外1 幕后", ""), ep("花絮2", ""), ep("先导1", ""));
        Cms.Line cnSpecTo =
                line(
                        "特辑线2",
                        ep("番外2", ""),
                        ep("番外1", ""),
                        ep("花絮1", ""),
                        ep("花絮2 现场", ""),
                        ep("先导2", ""),
                        ep("先导1", ""));
        Cms.Episode matchedFw1 =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "某剧", cnSpecTo, cnSpecFrom, cnSpecFrom.episodes.get(1), null);
        Cms.Episode matchedHx2 =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "某剧", cnSpecTo, cnSpecFrom, cnSpecFrom.episodes.get(2), null);
        Cms.Episode matchedXd1 =
                TvSeriesScraper.findMatchingEpisodeAcrossLines(
                        "某剧", cnSpecTo, cnSpecFrom, cnSpecFrom.episodes.get(3), null);
        check(
                matchedFw1 != null && "番外1".equals(matchedFw1.name),
                "Numbered Chinese special 番外1 幕后 matches 番外1 over 番外2");
        check(
                matchedHx2 != null && "花絮2 现场".equals(matchedHx2.name),
                "Numbered Chinese special 花絮2 matches 花絮2 现场 over 花絮1");
        check(
                matchedXd1 != null && "先导1".equals(matchedXd1.name),
                "Numbered Chinese special 先导1 matches 先导1 over 先导2");
        check(
                "先导片".equals(TvSeriesScraper.extractSpecialLabel("先导片_斗罗大陆2_4K_60fps.mkv"))
                        && "特别篇1".equals(TvSeriesScraper.extractSpecialLabel("特别篇1"))
                        && "特典1".equals(TvSeriesScraper.extractSpecialLabel("特典1"))
                        && "预告1".equals(TvSeriesScraper.extractSpecialLabel("预告1")),
                "extractSpecialLabel preserves unnumbered franchise title and disambiguates numbered Chinese specials");

        // 6. Cleaning & tag helpers
        check(
                "夸克4K".equals(TvSeriesScraper.cleanLineDisplayName("夸克4K【分享合集/2026】")),
                "cleanLineDisplayName strips redundant trailing lenticular share noise");
        Cms.Site qkSite = site("qk1", "夸克资源", 3, "csp_Quark");
        check(
                "网盘".equals(TvSeriesScraper.detectSourceDeliveryTag(qkSite, targetCms, null))
                        && "4K".equals(
                                TvSeriesScraper.extractLineAndSourceQualityTag(
                                        "极速站", "2160P HDR", line("夸克4K"))),
                "Delivery & quality tag helpers detect 网盘 and 4K cleanly");
    }

    private static void testInPlayerSourceSwitcherTargetAndTimestamp() {
        Cms.Line fromLine =
                line(
                        "原线",
                        ep("第01集", ""),
                        ep("第02集", ""),
                        ep("第03集", ""),
                        ep("第04集", ""),
                        ep("第05集", ""),
                        ep("第06集", ""),
                        ep("第07集", ""));
        Cms.Episode copiedResolved = ep("第07集", "https://srca.example/7.m3u8");

        Cms.Video targetVideo = new Cms.Video();
        targetVideo.id = "tb_vid";
        targetVideo.title = "测试剧集";
        Cms.Line sdLine = line("标清线", ep("第01集", "https://b.example/sd1.m3u8"));
        Cms.Line uhdReversed =
                line(
                        "夸克4K",
                        ep("第10集", "https://b.example/10.mkv"),
                        ep("第09集", "https://b.example/9.mkv"),
                        ep("第08集", "https://b.example/8.mkv"),
                        ep("第07集", "https://b.example/7.mkv"),
                        ep("第06集", "https://b.example/6.mkv"));
        targetVideo.lines.add(sdLine);
        targetVideo.lines.add(uhdReversed);

        TvInPlayerSourceSwitcher.TargetResolution res =
                TvInPlayerSourceSwitcher.resolveInPlaceSourceTarget(
                        "测试剧集",
                        targetVideo,
                        "夸克4K",
                        fromLine,
                        copiedResolved,
                        null,
                        null,
                        1_234_567);
        check(
                res != null
                        && res.line == uhdReversed
                        && res.episode != null
                        && "第07集".equals(res.episode.name)
                        && res.resumePosMs == 1_234_567,
                "TvInPlayerSourceSwitcher resolves preferred 4K line, aligns 第07集 on reversed list, and preserves 1,234,567ms timestamp");
    }

    public static void main(String[] args) throws Exception {
        File storeDir =
                args != null && args.length > 0
                        ? new File(args[0])
                        : Files.createTempDirectory("r4-workbench-test-").toFile();
        testTopClearanceAndWorkbenchFocusChain();
        testMultiWarehouseListingAndSwitching(storeDir);
        testConcurrentPreSearchDoesNotStopOnFirstHit();
        testEpisodeSelectionPreservesBookmarkResume();
        testCrossLineAndSourceEpisodeAlignment();
        testInPlayerSourceSwitcherTargetAndTimestamp();
        System.out.println("ALL R4 DETAIL WORKBENCH CHECKS PASSED (" + passed + " checks)");
    }
}
