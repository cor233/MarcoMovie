package com.pilipala.marcomovie;

import com.pilipala.marcomovie.hud.SpeedLockCapsule;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Comprehensive JVM + static wiring regression suite verifying all 9 Android Mobile enhancements:
 * 1. Curated/gallery & detail fast loading (adaptive grace-window race, smart queries, cache, health)
 * 2. Instant bottom sheets & responsive edge-to-edge status bar (zero cross-window blur lag)
 * 3. Home logo 5-tap Privacy Space & removal of Settings long-press Privacy Space
 * 4. iOS-style 3-button Home top-right cluster & larger Marco Movie brand header
 * 5. Offline download watch-history resume + HLS discontinuity/disguised-TS crash/blue-screen fixes
 * 6. Subscription custom naming across all imports, multi-file select, and batch management
 * 7. Smooth overlapping cross-fade transitions & dead-code cleanup
 * 8. WebDAV cross-device watch-history sync display (null/alt-key fallback, epoch normalization, revision)
 * 9. Borderless plain-text long-press speed HUD (no popup card/icon/detent box)
 */
public final class MobilePerfSyncUxChecks {
    private static int passed;
    private static int failed;

    private static void check(boolean ok, String label) {
        if (ok) {
            passed++;
            System.out.println("PASS: " + label);
        } else {
            failed++;
            System.err.println("FAIL: " + label);
        }
    }

    private static String readUtf8(Path root, String rel) throws Exception {
        return new String(Files.readAllBytes(root.resolve(rel)), StandardCharsets.UTF_8);
    }

    public static void main(String[] args) throws Exception {
        Path root = Paths.get(args.length > 0 ? args[0] : ".").toAbsolutePath().normalize();
        test1_CuratedAndDetailFastLoading(root);
        test2_BottomSheetAndStatusBarResponsiveness(root);
        test3_PrivacySpaceEntryAndIosThreeButtonHeader(root);
        test4_DownloadsHistoryResumeAndPlaybackStability(root);
        test5_SubscriptionCustomNamingAndBatchManagement(root);
        test6_SmoothTransitionsAndDeadCodeCleanup(root);
        test7_WebdavCrossDeviceHistorySync(root);
        test8_PlainTextLongPressSpeedHud(root);
        test9_CrossDeviceHistoryCuratedGuardAndLiveMerge(root);

        System.out.println(
                "MobilePerfSyncUxChecks summary: passed=" + passed + " failed=" + failed);
        if (failed > 0) {
            System.exit(1);
        }
    }

    private static void test1_CuratedAndDetailFastLoading(Path root) throws Exception {
        // Smart superhero/subtitle search query splitting
        List<String> avengersQueries =
                CuratedSourceRace.buildSearchQueries("复仇者联盟4：终局之战");
        check(
                avengersQueries.size() == 2
                        && "复仇者联盟4".equals(avengersQueries.get(0))
                        && "复仇者联盟4：终局之战".equals(avengersQueries.get(1)),
                "#1: CuratedSourceRace.buildSearchQueries prioritizes concise sequel prefix for gallery cards");

        List<String> spideyQueries = CuratedSourceRace.buildSearchQueries("蜘蛛侠：英雄无归");
        check(
                spideyQueries.size() == 2
                        && "英雄无归".equals(spideyQueries.get(0))
                        && "蜘蛛侠：英雄无归".equals(spideyQueries.get(1)),
                "#1: CuratedSourceRace.buildSearchQueries prioritizes distinctive subtitle when prefix is short");

        // Franchise subtitle match score (e.g., 蜘蛛侠：英雄无归 vs 蜘蛛侠3：英雄无归)
        int subScore =
                MobileCuratedDiscovery.titleMatchScore("蜘蛛侠：英雄无归", "蜘蛛侠3：英雄无归");
        check(
                subScore >= 80,
                "#1: MobileCuratedDiscovery.titleMatchScore matches franchise subtitle variant (score="
                        + subScore
                        + ")");

        // Adaptive grace-window early exit on score=80 match (must finish far under slow 5000ms probe)
        CuratedSourceRace.clearCache();
        Cms.Site fastSite = new Cms.Site();
        fastSite.key = "fast_superhero";
        fastSite.name = "极速源";
        Cms.Site slowSite = new Cms.Site();
        slowSite.key = "slow_dead";
        slowSite.name = "慢速源";
        Cms.Video hitVid = new Cms.Video();
        hitVid.id = "av4";
        hitVid.title = "复仇者联盟4：终局之战";
        Cms.Line line = new Cms.Line();
        line.name = "主线";
        Cms.Episode ep = new Cms.Episode();
        ep.name = "HD";
        ep.url = "https://cdn.example/av4.m3u8";
        line.episodes.add(ep);
        hitVid.lines.add(line);

        ExecutorService pool = Executors.newFixedThreadPool(4);
        try {
            long t0 = System.nanoTime();
            CuratedSourceRace.Match res =
                    CuratedSourceRace.find(
                            Arrays.asList(fastSite, slowSite),
                            pool,
                            site -> {
                                if ("fast_superhero".equals(site.key)) {
                                    Thread.sleep(30L);
                                    return new CuratedSourceRace.Match(
                                            site, hitVid, CuratedSourceRace.SCORE_HIGH);
                                }
                                Thread.sleep(4500L);
                                return null;
                            },
                            5000L);
            long elapsedMs = (System.nanoTime() - t0) / 1_000_000L;
            check(
                    res != null
                            && "fast_superhero".equals(res.site.key)
                            && elapsedMs < 900L,
                    "#1: CuratedSourceRace grace-window early exit on score=80 completes in "
                            + elapsedMs
                            + "ms (not 4500ms)");
        } finally {
            pool.shutdownNow();
        }

        // MatchCache 0ms lookup & epoch invalidation
        Cms.Config cfg = new Cms.Config();
        cfg.sites.add(fastSite);
        cfg.sites.add(slowSite);
        CuratedSourceRace.putCached(
                7, "复仇者联盟4：终局之战", new CuratedSourceRace.Match(fastSite, hitVid, 95));
        CuratedSourceRace.Match cached =
                CuratedSourceRace.getCached(7, "复仇者联盟4：终局之战", cfg);
        CuratedSourceRace.Match wrongEpoch =
                CuratedSourceRace.getCached(8, "复仇者联盟4：终局之战", cfg);
        check(
                cached != null
                        && "fast_superhero".equals(cached.site.key)
                        && wrongEpoch == null,
                "#1: CuratedSourceRace MatchCache serves 0ms hit and invalidates on epoch change");

        // Site health ranking puts fast healthy site ahead of slow failing site
        CuratedSourceRace.clearCache();
        CuratedSourceRace.recordOutcome("slow_dead", false, 3500L);
        CuratedSourceRace.recordOutcome("slow_dead", false, 3500L);
        CuratedSourceRace.recordOutcome("fast_superhero", true, 120L);
        List<Cms.Site> ranked =
                CuratedSourceRace.prioritizeHealthy(Arrays.asList(slowSite, fastSite));
        check(
                ranked.size() == 2 && "fast_superhero".equals(ranked.get(0).key),
                "#1: CuratedSourceRace.prioritizeHealthy promotes fast healthy sites ahead of failing ones");
        CuratedSourceRace.clearCache();

        // Static wiring checks
        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String detailSrc = readUtf8(root, javaBase + "MobileDetailScreen.java");
        String wallSrc = readUtf8(root, javaBase + "MobileCuratedWallScreen.java");
        check(
                detailSrc.contains("a.detailCache.get(cacheKey)")
                        && detailSrc.contains("CuratedSourceRace.getCached(")
                        && detailSrc.contains("static void prefetchCuratedItems(")
                        && wallSrc.contains("MobileDetailScreen.prefetchCuratedItems("),
                "#1 wiring: DetailCache sync fast-path, CuratedSourceRace cache, and curated wall prefetch wired");
    }

    private static void test2_BottomSheetAndStatusBarResponsiveness(Path root) throws Exception {
        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String sheetSrc = readUtf8(root, javaBase + "MobileBottomSheet.java");
        String dialogSrc = readUtf8(root, javaBase + "AppDialog.java");
        String danmuSrc = readUtf8(root, javaBase + "DanmuSettingsPanel.java");
        String shellSrc = readUtf8(root, javaBase + "MobileRootShell.java");

        check(
                sheetSrc.contains("Theme_Translucent_NoTitleBar")
                        && !sheetSrc.contains("applyWindowBlurIfSupported(")
                        && sheetSrc.contains("FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS")
                        && sheetSrc.contains("LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES")
                        && sheetSrc.contains("setDecorFitsSystemWindows(false)")
                        && sheetSrc.contains("bindImeInsets(")
                        && sheetSrc.contains("WindowInsets.Type.ime()")
                        && sheetSrc.contains("OnPreDrawListener"),
                "#2 wiring: MobileBottomSheet uses translucent edge-to-edge window, zero blur lag, IME keyboard avoidance, and PreDraw reveal");
        check(
                !dialogSrc.contains("applyWindowBlurIfSupported(")
                        && !danmuSrc.contains("applyWindowBlurIfSupported("),
                "#2 wiring: AppDialog and DanmuSettingsPanel remove slow 24px cross-window blur");
        check(
                shellSrc.contains("cardsHost.post("),
                "#2 wiring: MobileRootShell quick source-switch sheet renders cards incrementally without UI freeze");
    }

    private static void test3_PrivacySpaceEntryAndIosThreeButtonHeader(Path root)
            throws Exception {
        List<MobileRootShell.DockQuickAction> settingsActions =
                MobileRootShell.quickActionsForTab(MobileRootShell.TAB_SETTINGS);
        boolean hasPrivacyQuickAction = false;
        for (MobileRootShell.DockQuickAction act : settingsActions) {
            if ("privacy_space".equals(act.id)) {
                hasPrivacyQuickAction = true;
                break;
            }
        }
        check(
                !hasPrivacyQuickAction && settingsActions.size() >= 2,
                "#3: MobileRootShell.quickActionsForTab(TAB_SETTINGS) removes long-press privacy_space entry");

        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String homeSrc = readUtf8(root, javaBase + "MobileHomePage.java");
        check(
                homeSrc.contains("PrivacySpace.logoTap(a)")
                        && homeSrc.contains("buildIosBrandHeader(")
                        && homeSrc.contains("logo.setBackground(null)")
                        && homeSrc.contains("logo.setSoundEffectsEnabled(false)")
                        && homeSrc.contains("logo.setHapticFeedbackEnabled(false)"),
                "#3/#4 wiring: Home logo is a pure non-button brand display with silent 5-tap PrivacySpace.logoTap trigger");
        check(
                homeSrc.contains("\"home-depot-btn\"")
                        && homeSrc.contains("\"多仓\"")
                        && homeSrc.contains("\"source-switcher\"")
                        && homeSrc.contains("\"换源\"")
                        && homeSrc.contains("\"home-config-center-btn\"")
                        && homeSrc.contains("\"配置\"")
                        && !homeSrc.contains("final TextView srcLabel = a.text(site.name"),
                "#4 wiring: Home top-right header expands into iOS 3-button cluster (多仓 / 换源 / 配置) without displaying active line name");
    }

    private static void test4_DownloadsHistoryResumeAndPlaybackStability(Path root)
            throws Exception {
        // Disguised PNG prefix before valid 188-byte MPEG-TS packets
        byte[] disguised = new byte[12 + 188 * 3];
        disguised[0] = (byte) 0x89;
        disguised[1] = 'P';
        disguised[2] = 'N';
        disguised[3] = 'G';
        disguised[12] = 0x47;
        disguised[12 + 188] = 0x47;
        disguised[12 + 188 * 2] = 0x47;
        byte[] stripped = DownloadManager.stripDisguisedTsPrefix(disguised);
        check(
                stripped.length == 188 * 3 && stripped[0] == 0x47 && stripped[188] == 0x47,
                "#5: DownloadManager.stripDisguisedTsPrefix strips PNG header before 0x47 TS sync packets");

        byte[] cleanTs = new byte[188 * 2];
        cleanTs[0] = 0x47;
        cleanTs[188] = 0x47;
        check(
                DownloadManager.stripDisguisedTsPrefix(cleanTs) == cleanTs,
                "#5: DownloadManager.stripDisguisedTsPrefix leaves clean TS streams untouched");

        // Download bookmark ID & matching
        File tmpFile = File.createTempFile("mm-dl-check-", ".mp4");
        try {
            DownloadManager.Task task = new DownloadManager.Task();
            task.id = "dl_123";
            task.title = "沙丘2";
            task.episode = "第01集";
            task.path = tmpFile.getAbsolutePath();
            task.state = DownloadManager.DONE;
            String bkId = MobileDownloads.downloadBookmarkId(task);
            WatchHistory.Entry hist = new WatchHistory.Entry();
            hist.site = MobileDownloads.DOWNLOAD_SITE_KEY;
            hist.id = bkId;
            hist.title = "沙丘2";
            hist.episode = "第01集";
            DownloadManager.Task found =
                    MobileDownloads.findTaskForHistoryEntry(
                            Collections.singletonList(task), hist);
            check(
                    found == task && !bkId.isEmpty(),
                    "#5: MobileDownloads.findTaskForHistoryEntry resolves cached download from WatchHistory");
        } finally {
            tmpFile.delete();
        }

        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String dlSrc = readUtf8(root, javaBase + "DownloadManager.java");
        String catSrc = readUtf8(root, javaBase + "CatalogScreen.java");
        String playCtrlSrc = readUtf8(root, javaBase + "PlaybackController.java");
        String vidOutSrc = readUtf8(root, javaBase + "VideoOutput.java");
        String moviePlayerSrc = readUtf8(root, javaBase + "MoviePlayer.java");

        int dlBranch = catSrc.indexOf("MobileDownloads.DOWNLOAD_SITE_KEY.equals(e.site)");
        int cfgNullCheck = catSrc.indexOf("if (a.config == null)");
        check(
                dlBranch > 0 && cfgNullCheck > dlBranch,
                "#5 wiring: CatalogScreen.resumeHistory handles offline downloads before requiring active config");
        check(
                dlSrc.contains("hasDiscontinuity(")
                        && dlSrc.contains("stripDisguisedTsPrefix(")
                        && dlSrc.contains("downloadSingleTrackHlsBundle("),
                "#5 wiring: DownloadManager bundles discontinuity HLS streams offline and strips disguised TS prefixes");
        check(
                playCtrlSrc.contains("MobileDownloads.DOWNLOAD_SITE_KEY.equals(s.key)")
                        && vidOutSrc.contains("replaceGlassFrame(")
                        && vidOutSrc.contains("onDetachedFromWindow()")
                        && moviePlayerSrc.contains("FLAG_ALLOW_NON_IDR_KEYFRAMES"),
                "#5 wiring: PlaybackController offline direct-play, VideoOutput bitmap leak fix, and resilient local TS flags");
    }

    private static void test5_SubscriptionCustomNamingAndBatchManagement(Path root)
            throws Exception {
        Path tmpDir = Files.createTempDirectory("mm-sub-batch-");
        try {
            ConfigLibrary lib = new ConfigLibrary(tmpDir.toFile());
            String rawA = "{\"sites\":[{\"key\":\"a\",\"name\":\"A\",\"type\":1,\"api\":\"https://a.test/api\"}]}";
            String rawB = "{\"sites\":[{\"key\":\"b\",\"name\":\"B\",\"type\":1,\"api\":\"https://b.test/api\"}]}";
            String rawC = "{\"sites\":[{\"key\":\"c\",\"name\":\"C\",\"type\":1,\"api\":\"https://c.test/api\"}]}";
            ConfigLibrary.Entry eA = lib.remember(rawA, "https://a.test/cfg.json", "源A", "a");
            ConfigLibrary.Entry eB = lib.remember(rawB, "https://b.test/cfg.json", "源B", "b");
            ConfigLibrary.Entry eC = lib.remember(rawC, "https://c.test/cfg.json", "源C", "c");

            ConfigLibrary.Entry renamed = lib.rename(eB.id, "自定义订阅名");
            List<ConfigLibrary.Entry> afterRename = lib.entries();
            String foundName = "";
            for (ConfigLibrary.Entry e : afterRename) {
                if (e.id.equals(eB.id)) foundName = e.name;
            }
            check(
                    renamed != null
                            && "自定义订阅名".equals(foundName)
                            && afterRename.size() == 3,
                    "#6: ConfigLibrary.rename updates custom subscription name while keeping all entries");

            int removed = lib.removeBatch(Arrays.asList(eA.id, eC.id));
            List<ConfigLibrary.Entry> afterBatch = lib.entries();
            check(
                    removed == 2
                            && afterBatch.size() == 1
                            && afterBatch.get(0).id.equals(eB.id),
                    "#6: ConfigLibrary.removeBatch removes selected entries cleanly");
        } finally {
            File[] children = tmpDir.toFile().listFiles();
            if (children != null) {
                for (File f : children) f.delete();
            }
            tmpDir.toFile().delete();
        }

        check(
                "my_live".equals(SourceController.stripFileExtension("my_live.m3u8"))
                        && "spider_v2".equals(SourceController.stripFileExtension("spider_v2.py"))
                        && "pack".equals(SourceController.stripFileExtension("pack.zip")),
                "#6: SourceController.stripFileExtension strips all subscription/script/live/zip extensions");

        String scriptJson =
                "{\"sites\":[{\"key\":\"s1\",\"name\":\"原名\",\"type\":3,\"api\":\"file:///a.py\"}]}";
        Cms.Config parsed = Cms.parseConfig(scriptJson, "file:///a.py");
        Cms.Config renamedCfg =
                SourceController.withCustomScriptName(parsed, "我的自定义脚本", "file:///a.py");
        check(
                renamedCfg != null
                        && !renamedCfg.sites.isEmpty()
                        && "我的自定义脚本".equals(renamedCfg.sites.get(0).name),
                "#6: SourceController.withCustomScriptName applies custom display name to script imports");

        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String ctrlSrc = readUtf8(root, javaBase + "SourceController.java");
        String uiSrc = readUtf8(root, javaBase + "UiWidgets.java");
        String pickerSrc = readUtf8(root, javaBase + "SourcePicker.java");
        check(
                ctrlSrc.contains("Intent.EXTRA_ALLOW_MULTIPLE")
                        && ctrlSrc.contains("getClipData()")
                        && ctrlSrc.contains("showLocalFileNamingSheet("),
                "#6 wiring: SourceController enables multi-file selection and custom naming for all local imports");
        check(
                uiSrc.contains("\"import-custom-name\"")
                        && pickerSrc.contains("\"批量管理\"")
                        && pickerSrc.contains("showRenameSubscriptionSheet(")
                        && pickerSrc.contains("removeBatch("),
                "#6 wiring: UiWidgets custom name input and SourcePicker batch manage + rename wired");
    }

    private static void test6_SmoothTransitionsAndDeadCodeCleanup(Path root) throws Exception {
        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String motionSrc = readUtf8(root, javaBase + "MobileMotion.java");
        String shellSrc = readUtf8(root, javaBase + "MobileRootShell.java");
        String mainSrc = readUtf8(root, javaBase + "MainActivity.java");
        String homeSrc = readUtf8(root, javaBase + "MobileHomePage.java");
        String settingsSrc = readUtf8(root, javaBase + "MobileSettingsScreen.java");

        check(
                motionSrc.contains("static void animateCrossSwap(")
                        && motionSrc.contains("static void animateScreenReveal(")
                        && shellSrc.contains("MobileMotion.animateCrossSwap(")
                        && mainSrc.contains("MobileMotion.animateScreenReveal("),
                "#7 wiring: overlapping animateCrossSwap for tabs/settings and animateScreenReveal for routes");
        check(
                !homeSrc.contains("renderEmptyWelcome(")
                        && !settingsSrc.contains("private static ScrollView wrapScroll(")
                        && !settingsSrc.contains("private static String buttonDisplayName("),
                "#7 cleanup: unused dead UI methods removed from MobileHomePage and MobileSettingsScreen");
    }

    private static void test7_WebdavCrossDeviceHistorySync(Path root) throws Exception {
        // Cross-device payload containing explicit JSON null fields + alternate keys + 10-digit sec
        // + ISO-8601 date + shareUrl
        WatchHistory.Entry phoneLocal = new WatchHistory.Entry();
        phoneLocal.site = "phone_site";
        phoneLocal.id = "p_1";
        phoneLocal.title = "手机本地记录";
        phoneLocal.position = 45_000;
        phoneLocal.duration = 1_800_000;
        phoneLocal.updated = 1_760_000_005_000L;
        String localHistJson = WatchHistory.upsert("[]", phoneLocal);

        JSONObject tvRemote = new JSONObject();
        tvRemote.put("site", JSONObject.NULL);
        tvRemote.put("siteKey", "tv_site");
        tvRemote.put("id", JSONObject.NULL);
        tvRemote.put("vodId", "ep_101");
        tvRemote.put("title", JSONObject.NULL);
        tvRemote.put("vodName", "电视端纪录片");
        tvRemote.put("position", JSONObject.NULL);
        tvRemote.put("positionMs", 125_000);
        tvRemote.put("duration", JSONObject.NULL);
        tvRemote.put("durationMs", 3_600_000);
        tvRemote.put("updated", 0);
        tvRemote.put("updatedAt", 1_760_000_000L); // 10-digit Unix seconds!
        tvRemote.put("shareUrl", "https://pan.quark.cn/s/abc123def456");

        JSONObject iosRemote = new JSONObject();
        iosRemote.put("site", "ios_site");
        iosRemote.put("id", "ios_202");
        iosRemote.put("vodName", "iOS端热播剧");
        iosRemote.put("episodeName", "第08集");
        iosRemote.put("position", 90_000);
        iosRemote.put("duration", 2_400_000);
        iosRemote.put("updatedAt", "2026-10-15T12:30:00Z");

        JSONObject remotePayload =
                new JSONObject()
                        .put("schema", CloudSync.SCHEMA)
                        .put("version", 2)
                        .put("updated", 1_760_000_010_000L)
                        .put(
                                "watch_history",
                                new JSONArray().put(tvRemote).put(iosRemote));

        CloudSync.MergeResult merged =
                CloudSync.merge(
                        localHistJson,
                        "[]",
                        "",
                        Collections.<CloudSync.SubscriptionItem>emptyList(),
                        false,
                        true,
                        remotePayload.toString(),
                        1_760_000_020_000L);

        List<WatchHistory.Entry> readBack = WatchHistory.read(merged.historyJson);
        Map<String, WatchHistory.Entry> byKey = new LinkedHashMap<>();
        for (WatchHistory.Entry e : readBack) {
            byKey.put(e.key(), e);
        }
        WatchHistory.Entry tvRead = byKey.get("tv_site\nep_101");
        WatchHistory.Entry iosRead = byKey.get("ios_site\nios_202");
        WatchHistory.Entry phoneRead = byKey.get("phone_site\np_1");

        check(
                merged.historyCount == 3 && readBack.size() == 3,
                "#8: All 3 cross-device history items survive CloudSync.merge -> WatchHistory.read (no silent null drops)");
        check(
                tvRead != null
                        && "电视端纪录片".equals(tvRead.title)
                        && tvRead.position == 125_000
                        && tvRead.duration == 3_600_000
                        && tvRead.updated == 1_760_000_000_000L
                        && "https://pan.quark.cn/s/abc123def456".equals(tvRead.shareUrl),
                "#8: Remote JSON null fields fall back to siteKey/vodId/vodName/positionMs, normalize 10-digit sec -> ms, and keep shareUrl");
        check(
                iosRead != null
                        && "iOS端热播剧".equals(iosRead.title)
                        && "第08集".equals(iosRead.episode)
                        && iosRead.updated > 1_700_000_000_000L
                        && phoneRead != null,
                "#8: Remote ISO-8601 timestamp and alternate fields parse cleanly alongside phone record");

        long revBefore = WatchHistory.revision();
        WatchHistory.overwrite(merged.historyJson, null);
        long revAfter = WatchHistory.revision();
        check(
                revAfter > revBefore,
                "#8: WatchHistory.revision() increments on overwrite so UI shells auto-refresh");

        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String syncDlgSrc = readUtf8(root, javaBase + "CloudSyncDialog.java");
        String shellSrc = readUtf8(root, javaBase + "MobileRootShell.java");
        check(
                syncDlgSrc.contains("WatchHistory.isMalformed(currentRaw)")
                        && syncDlgSrc.contains(".commit();")
                        && shellSrc.contains("renderedHistoryRev != WatchHistory.revision()"),
                "#8 wiring: CloudSyncDialog self-heals stale corrupt flag, commits synchronously, and MobileRootShell tracks history revision");
    }

    private static void test8_PlainTextLongPressSpeedHud(Path root) throws Exception {
        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String capsuleSrc = readUtf8(root, javaBase + "hud/SpeedLockCapsule.java");
        check(
                capsuleSrc.contains("setBackground(null)")
                        && capsuleSrc.contains("setElevation(0f)")
                        && capsuleSrc.contains("setShadowLayer(")
                        && !capsuleSrc.contains("GradientDrawable")
                        && !capsuleSrc.contains("detentRow")
                        && !capsuleSrc.contains("primaryIcon"),
                "#9: SpeedLockCapsule renders borderless shadow-backed text only (no popup box, icons, or detent chips)");
        check(
                "2.0×".equals(SpeedLockCapsule.formatSpeed(2.0f))
                        && "1.5×".equals(SpeedLockCapsule.formatSpeed(1.5f))
                        && SpeedLockCapsule.ensureDarkSurfaceContrast(0xFF64748B) != 0xFF64748B,
                "#9: SpeedLockCapsule preserves formatSpeed and ensureDarkSurfaceContrast utilities");
    }

    private static void test9_CrossDeviceHistoryCuratedGuardAndLiveMerge(Path root)
            throws Exception {
        // 1. Rogue spider Activity.finish() suppression during parallel race / grace window / bg / search
        check(
                MainActivity.shouldSuppressPluginFinish(false, 1, false, false, -1L)
                        && MainActivity.shouldSuppressPluginFinish(false, 0, true, false, -1L)
                        && MainActivity.shouldSuppressPluginFinish(false, 0, false, true, -1L)
                        && MainActivity.shouldSuppressPluginFinish(false, 0, false, false, 1200L)
                        && !MainActivity.shouldSuppressPluginFinish(false, 0, false, false, 5000L)
                        && !MainActivity.shouldSuppressPluginFinish(false, 0, false, false, -1L),
                "#10: MainActivity.shouldSuppressPluginFinish suppresses rogue spider finish during races/grace/bg/search");

        // 2. Cross-device watch-history site matching (exact, merged-depot namespace, api, emoji-normalized name)
        String cfgJson =
                "{\"sites\":["
                        + "{\"key\":\"depotA::csp_Wogg\",\"name\":\"👽┃玩偶哥哥┃4K 弹幕\",\"type\":3,\"api\":\"csp_Wogg\"},"
                        + "{\"key\":\"lz_site\",\"name\":\"量子资源\",\"type\":1,\"api\":\"https://lz.test/api\"}"
                        + "]}";
        Cms.Config cfg = Cms.parseConfig(cfgJson, "https://example.test/cfg.json");
        Cms.Site byExact = CatalogScreen.findSiteForHistory(cfg.sites, "depotA::csp_Wogg");
        Cms.Site byStripped = CatalogScreen.findSiteForHistory(cfg.sites, "csp_Wogg");
        Cms.Site byOtherDepot = CatalogScreen.findSiteForHistory(cfg.sites, "tvDepot::csp_Wogg");
        Cms.Site byNormName = CatalogScreen.findSiteForHistory(cfg.sites, "玩偶哥哥");
        Cms.Site byMissing = CatalogScreen.findSiteForHistory(cfg.sites, "nonexistent_site");
        check(
                byExact != null
                        && byStripped == byExact
                        && byOtherDepot == byExact
                        && byNormName == byExact
                        && byMissing == null,
                "#10: CatalogScreen.findSiteForHistory matches cross-device keys across depot namespaces, APIs, and normalized names");

        // 3. Single-source live TV same-name channel merging (exact duplicates, CCTV variants, unspaced HD/高清, case/space)
        String m3u =
                "#EXTM3U\n"
                        + "#EXTINF:-1 group-title=\"央视频道\",CCTV1\n"
                        + "http://live.test/cctv1_a.m3u8\n"
                        + "#EXTINF:-1 group-title=\"央视频道\",CCTV-1 综合\n"
                        + "http://live.test/cctv1_b.m3u8\n"
                        + "#EXTINF:-1 group-title=\"央视频道\",CCTV-1 [IPv6]\n"
                        + "http://v6.live.test/cctv1_v6.m3u8\n"
                        + "#EXTINF:-1 group-title=\"香港台\",凤凰中文\n"
                        + "http://live.test/fh_1.m3u8\n"
                        + "#EXTINF:-1 group-title=\"香港台\",凤凰中文HD\n"
                        + "http://live.test/fh_2.m3u8\n"
                        + "#EXTINF:-1 group-title=\"香港台\",凤凰中文高清\n"
                        + "http://live.test/fh_3.m3u8\n"
                        + "#EXTINF:-1 group-title=\"香港台\",TVB翡翠台\n"
                        + "http://live.test/tvb_1.m3u8\n"
                        + "#EXTINF:-1 group-title=\"香港台\",tvb 翡翠台高清\n"
                        + "http://live.test/tvb_2.m3u8\n";
        LiveCatalog.Catalog parsed =
                LiveCatalog.parse(m3u, "https://live.test/list.m3u", Collections.<String, String>emptyMap());
        LiveCatalog.Catalog merged =
                LiveQualityPolicy.mergeChannelsInCatalog(
                        parsed, "", true, Collections.<String, LiveQualityPolicy.Metrics>emptyMap(), true);
        check(
                parsed.channelCount() == 8
                        && merged.channelCount() == 3
                        && merged.streamCount() == 8,
                "#10: LiveQualityPolicy.mergeChannelsInCatalog coalesces 8 duplicate/variant entries into 3 multi-line channels");
        LiveCatalog.Channel cctv1 = merged.groups.get(0).channels.get(0);
        LiveCatalog.Channel fh = merged.groups.get(1).channels.get(0);
        LiveCatalog.Channel tvb = merged.groups.get(1).channels.get(1);
        check(
                "CCTV-1".equals(cctv1.name)
                        && cctv1.streams.size() == 3
                        && "凤凰中文".equals(fh.name)
                        && fh.streams.size() == 3
                        && "TVB翡翠台".equals(tvb.name)
                        && tvb.streams.size() == 2,
                "#10: Single-source live merge keeps canonical channel names and preserves all unique stream lines");

        // 4. Static wiring verification across CatalogScreen, MobileDetailScreen, LiveController, MobileSettingsScreen, MobileLivePage
        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String catSrc = readUtf8(root, javaBase + "CatalogScreen.java");
        String detSrc = readUtf8(root, javaBase + "MobileDetailScreen.java");
        String liveCtrlSrc = readUtf8(root, javaBase + "LiveController.java");
        String settingsSrc = readUtf8(root, javaBase + "MobileSettingsScreen.java");
        String livePageSrc = readUtf8(root, javaBase + "MobileLivePage.java");
        check(
                MobileDetailScreen.sameHistoryTitle("钢铁侠", "钢铁侠（4K）")
                        && !MobileDetailScreen.sameHistoryTitle("钢铁侠", "峡湾"),
                "#10: MobileDetailScreen.sameHistoryTitle matches cross-site titles while blocking stale cross-title bookmark leaks");
        check(
                catSrc.contains("findSiteForHistory(")
                        && catSrc.contains("MobileCuratedDiscovery.curatedSiteSentinel()")
                        && detSrc.contains("a.beginBackgroundRace()")
                        && detSrc.contains("QUARANTINED_FINISH_SITES.contains(")
                        && detSrc.contains("HistoryResumeMatcher.matchEpisodeForFailover(")
                        && !detSrc.contains("|| MobileCuratedDiscovery.isCuratedSite(s)"),
                "#10 wiring: Cross-device history seamless detail fallback and curated race plugin-finish quarantine wired");
        check(
                liveCtrlSrc.contains("LiveQualityPolicy.mergeChannelsInCatalog(")
                        && liveCtrlSrc.contains("mergeSameName")
                        && settingsSrc.contains("LiveController::clearCatalogCache")
                        && livePageSrc.contains("LiveController.clearCatalogCache();"),
                "#10 wiring: LiveController single-source same-name merge, cache key, Settings cache clear, and refresh wired");
    }
}
