// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;

/**
 * Pure-JVM verification for Apple TV quality overhaul: - Tiered Liquid Glass resolution across API
 * 23/31, RAM, and preferences - Matte remote focus WAV synthesis & 38ms / fullscreen playback
 * guards - Single-trigger animated first-play guide policy & 6-chapter showcase metadata -
 * Golden-band centered focus reveal math in TvScrollView - Frameless playback loader &
 * Prefs.KEYS.length == 46 invariants
 */
public final class TvAppleOverhaulChecks {
    private static int checks;

    private static void check(boolean condition, String message) {
        checks++;
        if (!condition) {
            throw new AssertionError("FAILED: " + message);
        }
    }

    public static void main(String[] args) throws Exception {
        // 1. TvGlassTier resolution
        check(
                TvGlassTier.resolveEffectiveTier(TvGlassTier.PREF_AUTO, false, false, 31)
                        == TvGlassTier.TIER_CINEMA,
                "AUTO on API 31+ normal RAM selects TIER_CINEMA");
        check(
                TvGlassTier.resolveEffectiveTier(TvGlassTier.PREF_AUTO, false, false, 23)
                        == TvGlassTier.TIER_BALANCED,
                "AUTO on Android 6.0 (API 23) normal RAM selects TIER_BALANCED");
        check(
                TvGlassTier.resolveEffectiveTier(TvGlassTier.PREF_AUTO, false, true, 33)
                        == TvGlassTier.TIER_MINIMAL,
                "AUTO on low-RAM device downgrades to TIER_MINIMAL");
        check(
                TvGlassTier.resolveEffectiveTier(TvGlassTier.PREF_CINEMA, true, false, 33)
                        == TvGlassTier.TIER_MINIMAL,
                "reduceTransparency forces TIER_MINIMAL over manual Cinema selection");
        check(
                TvGlassTier.resolveEffectiveTier(TvGlassTier.PREF_CINEMA, false, true, 23)
                        == TvGlassTier.TIER_BALANCED,
                "Manual Cinema on low-RAM TV safely caps at TIER_BALANCED");

        org.json.JSONArray movies =
                new org.json.JSONArray()
                        .put(
                                new org.json.JSONObject()
                                        .put("id", 7)
                                        .put("media_type", "movie")
                                        .put("title", "同名")
                                        .put("release_date", "2019-01-01"))
                        .put(
                                new org.json.JSONObject()
                                        .put("id", 9)
                                        .put("media_type", "movie")
                                        .put("title", "同名")
                                        .put("release_date", "2024-02-01"));
        check(
                TmdbArtwork.match(movies, "同名", "2024", false).getInt("id") == 9,
                "TMDB matches exact title and release year");
        check(
                TmdbArtwork.match(movies, "同名", "", false) == null,
                "ambiguous remakes without a year are skipped");
        check(
                TmdbArtwork.match(movies, "同名续集", "2024", false) == null,
                "TMDB rejects partial title");
        org.json.JSONArray gallery =
                new org.json.JSONArray()
                        .put(
                                new org.json.JSONObject()
                                        .put("width", 1920)
                                        .put("height", 1080)
                                        .put("iso_639_1", "zh")
                                        .put("file_path", "/cover.jpg"))
                        .put(
                                new org.json.JSONObject()
                                        .put("width", 3840)
                                        .put("height", 2160)
                                        .put("file_path", "/landscape.jpg"))
                        .put(
                                new org.json.JSONObject()
                                        .put("width", 1920)
                                        .put("height", 1080)
                                        .put("file_path", "//other.example/file.jpg"));
        TmdbArtwork.Images images = TmdbArtwork.rank(gallery);
        check(
                images.ranked.size() == 2 && images.ranked.get(0).endsWith("/original/cover.jpg"),
                "TMDB prefers high resolution localized art");
        check(
                images.ranked.get(1).endsWith("/original/landscape.jpg"),
                "TMDB includes textless original backdrops");
        gallery.put(
                new org.json.JSONObject()
                        .put("width", 1280)
                        .put("height", 720)
                        .put("iso_639_1", "zh")
                        .put("file_path", "/small.jpg"));
        gallery.put(
                new org.json.JSONObject()
                        .put("width", 1500)
                        .put("height", 2250)
                        .put("file_path", "/portrait.jpg"));
        images = TmdbArtwork.rank(gallery);
        check(
                images.ranked.size() == 3 && images.ranked.get(2).endsWith("/small.jpg"),
                "HD textless art precedes small localized art and portrait cards are excluded");
        String trace =
                "\"other\" prio=5\n  at other.example.Foo.run(Foo.java:1)\n\"main\" prio=5\n  at app.example.Sample.line(Sample.java:30)\n"
                        + "  at https://invalid.example/secrets(args)\n\"worker\" prio=5\n  at x.Other.run(Native Method)";
        check(
                CrashReportStore.mainThreadFrames(
                                new java.io.ByteArrayInputStream(trace.getBytes("UTF-8")))
                        .equals("\n  at app.example.Sample.line"),
                "ANR excerpts preserve only main-thread method names");

        // 2. TvFocusSound PCM WAV synthesis & throttle
        byte[] tickWav = TvFocusSound.buildTickWavBytes(false);
        byte[] confirmWav = TvFocusSound.buildTickWavBytes(true);
        check(
                tickWav.length > 44
                        && tickWav[0] == 'R'
                        && tickWav[1] == 'I'
                        && tickWav[8] == 'W'
                        && tickWav[36] == 'd',
                "buildTickWavBytes(false) produces valid RIFF/WAVE header");
        check(
                confirmWav.length > tickWav.length && confirmWav[36] == 'd',
                "buildTickWavBytes(true) produces longer confirm WAV");
        boolean nonZero = false;
        for (int i = 44; i < tickWav.length; i++) {
            if (tickWav[i] != 0) {
                nonZero = true;
                break;
            }
        }
        check(nonZero, "Generated focus tick WAV contains audible PCM samples");
        check(
                TvFocusSound.shouldPlayTick(true, true, false, 1000L, 900L),
                "Plays tick when enabled on TV after >= 38ms interval");
        check(
                !TvFocusSound.shouldPlayTick(true, true, false, 1015L, 990L),
                "Throttles rapid key repeats within 38ms");
        check(
                !TvFocusSound.shouldPlayTick(true, true, true, 1000L, 100L),
                "Suppresses focus tick during hidden fullscreen playback");
        check(
                !TvFocusSound.shouldPlayTick(false, true, false, 1000L, 100L),
                "Respects user sound toggle OFF");

        // 3. Single-trigger first-use guide guarantee
        OnboardingScreen.MemoryStore store = new OnboardingScreen.MemoryStore();
        check(
                TvFirstPlayGuideOverlay.shouldShowOnce(store),
                "Fresh TV user sees first-play guide once");
        TvFirstPlayGuideOverlay.markSeen(store);
        check(
                !TvFirstPlayGuideOverlay.shouldShowOnce(store),
                "Second playback never re-triggers guide");
        OnboardingScreen.Controller.resetForReplay(store);
        check(
                TvFirstPlayGuideOverlay.shouldShowOnce(store),
                "Settings onboarding replay resets single-trigger play guide");

        // 4. All 6 animated chapters present & bilingual
        for (int i = 0; i < TvAppleGuideStageView.PLAYER_CHAPTER_COUNT; i++) {
            TvAppleGuideStageView.ChapterInfo zh = TvAppleGuideStageView.getPlayerChapter(i, true);
            TvAppleGuideStageView.ChapterInfo en = TvAppleGuideStageView.getPlayerChapter(i, false);
            check(
                    zh.buttonKey != null
                            && !zh.headline.isEmpty()
                            && !zh.detail.isEmpty()
                            && !en.headline.isEmpty(),
                    "Player guide chapter " + i + " provides complete ZH & EN copy");
        }

        // 5. Golden-band centered TvScrollView reveal math
        check(
                TvScrollView.computeCenteredRevealTarget(0, 1080, 120, 460, 28, 2400) == 0,
                "Top hero/row keeps scrollY=0 stationary");
        check(
                TvScrollView.computeCenteredRevealTarget(600, 1080, 920, 1260, 28, 2400) == 600,
                "Row inside golden middle band avoids unnecessary scroll");
        int downTarget = TvScrollView.computeCenteredRevealTarget(0, 1080, 1400, 1740, 28, 2400);
        int expectedAnchor = 1400 - Math.round((1080 - 340) * 0.43f);
        check(
                downTarget == expectedAnchor,
                "Scrolling down anchors card near 43% golden band (got " + downTarget + ")");

        // Two visible rows at 100..175 and 185..280, with neighbors ending at 88
        // and starting at 310. Touching an edge still counts as a visible row.
        check(
                TvScrollView.ViewportLinearLayout.sameRange(89, 309, 88, 175, 185, 310),
                "Sub-row scrolling reuses the same visible children");
        check(
                TvScrollView.ViewportLinearLayout.sameRange(175, 185, 88, 175, 185, 310),
                "Rows at either viewport edge remain visible");
        check(
                !TvScrollView.ViewportLinearLayout.sameRange(88, 309, 88, 175, 185, 310)
                        && !TvScrollView.ViewportLinearLayout.sameRange(89, 310, 88, 175, 185, 310),
                "Touching an adjacent row from either direction refreshes its display list");
        check(
                !TvScrollView.ViewportLinearLayout.sameRange(176, 309, 88, 175, 185, 310)
                        && !TvScrollView.ViewportLinearLayout.sameRange(89, 184, 88, 175, 185, 310),
                "Leaving the first or last visible row invalidates the cached span");

        // 6. Source wiring & Prefs invariant checks
        check(Prefs.KEYS.length == 46, "Prefs.KEYS.length stays strictly 46");
        check(
                TvSettingsRegistry.resolveCategoryId("setting-" + Prefs.TV_GLASS_TIER)
                        .equals(TvSettingsRegistry.CAT_APPEARANCE_REMOTE),
                "TV_GLASS_TIER registered under Appearance & Remote");
        check(
                TvSettingsRegistry.resolveCategoryId("setting-" + Prefs.TV_FOCUS_SOUND)
                        .equals(TvSettingsRegistry.CAT_APPEARANCE_REMOTE),
                "TV_FOCUS_SOUND registered under Appearance & Remote");

        Path tvSrc = Paths.get("android-tv/src/main/java/com/pilipala/marcomovie");
        String loadingSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("PlaybackLoading.java")),
                        StandardCharsets.UTF_8);
        String chromeSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("PlayerChrome.java")),
                        StandardCharsets.UTF_8);
        check(
                loadingSrc.contains("framelessLoadingScrim") && !loadingSrc.contains("0x30ffffff"),
                "PlaybackLoading removes rectangular border stroke in favor of"
                        + " framelessLoadingScrim");
        check(
                chromeSrc.contains("framelessLoadingScrim")
                        && !chromeSrc.contains("chromeSurface(0xdc141822, 18, 0x30ffffff)"),
                "PlayerChrome loadingPill removes rectangular border stroke in favor of"
                        + " framelessLoadingScrim");

        String focusFrameSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("TvFocusFrame.java")),
                        StandardCharsets.UTF_8);
        check(
                !focusFrameSrc.contains("drawOutwardDropShadow")
                        && !focusFrameSrc.contains("haloPaint"),
                "TvFocusFrame removes stepped concentric shadow strokes and outer halo banding");

        String mainSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("MainActivity.java")),
                        StandardCharsets.UTF_8);
        check(
                !mainSrc.contains("FocusMotion.nudgeBoundary"),
                "MainActivity removes D-pad boundary jitter animations");

        String searchSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("GlobalSearchScreen.java")),
                        StandardCharsets.UTF_8);
        check(
                searchSrc.contains("right.setClipChildren(true)")
                        && searchSrc.contains("filterScrollView.setClipChildren(true)")
                        && searchSrc.contains("suggestionScroll.setClipChildren(true)")
                        && searchSrc.contains("syncTvPinyinBarVisibility()")
                        && ((searchSrc.contains("left.addView(pinyinSlot,")
                                        && searchSrc.contains(
                                                "titleSlot.addView(tvLeftSuggestionScroll,"))
                                || (searchSrc.contains(
                                                "tvReservedSuggestZone.addView(tvLeftSuggestionScroll,")
                                        && searchSrc.contains("tvPinyinSlot = new FrameLayout(")
                                        && searchSrc.contains(
                                                "left.addView(tvReservedSuggestZone,"))),
                "TV search clips horizontal scrollers and keeps fixed candidate slots above the keys");

        String posterCardSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("TvV17PosterCard.java")),
                        StandardCharsets.UTF_8);
        check(
                posterCardSrc.contains("setForeground")
                        && posterCardSrc.contains("ViewOutlineProvider")
                        && posterCardSrc.contains("outline.setAlpha(0f)")
                        && posterCardSrc.contains("PosterRimDrawable")
                        && posterCardSrc.contains("PosterLiftController")
                        && !posterCardSrc.contains("FocusMotion.style"),
                "TvV17PosterCard uses pure Apple TV lift, zero shadow banding, and tight"
                        + " cross-fading PosterRimDrawable");
        String homeSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("HomeScreen.java")),
                        StandardCharsets.UTF_8);
        String favSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("FavoritesScreen.java")),
                        StandardCharsets.UTF_8);
        String mineSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("TvV17MineScreen.java")),
                        StandardCharsets.UTF_8);
        check(
                !homeSrc.contains("TvFocusFrame.attachCard")
                        && !favSrc.contains("TvFocusFrame.attachCard")
                        && !mineSrc.contains("TvFocusFrame.attachCard"),
                "Home, Favorites, and Mine cards detach independent flying TvFocusFrame box");

        String catalogSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("CatalogScreen.java")),
                        StandardCharsets.UTF_8);
        check(
                !catalogSrc.contains("TvHistoryFocusDecoration")
                        && catalogSrc.contains("HISTORY_FOCUS_SCALE")
                        && catalogSrc.contains("focusProgress")
                        && catalogSrc.contains("posterFocusStrokePaint"),
                "Watch History uses pure Apple TV poster lift/settle and tight edge highlight"
                        + " without detached outer box");

        // 7. Cross-source netdisk cookie validation, harvest, fan-out & /file/TV/ sandbox checks
        check(
                NetdiskCookieSync.isValidCredentialForDrive(
                                "quark", "b-user-id=abc123def456; __puus=xyz789")
                        && NetdiskCookieSync.isValidCredentialForDrive(
                                "ali", "0123456789abcdef0123456789abcdef")
                        && !NetdiskCookieSync.isValidCredentialForDrive("quark", "")
                        && !NetdiskCookieSync.isValidCredentialForDrive("quark", "{}")
                        && !NetdiskCookieSync.isValidCredentialForDrive(
                                "quark", "http://127.0.0.1:9978/file/TV/quark.txt"),
                "NetdiskCookieSync validates real cookies/tokens and rejects placeholders or URLs");

        java.util.Map<String, String> sampleVault = new java.util.LinkedHashMap<>();
        sampleVault.put("quark", "b-user-id=quark_cookie_valid_001; __puus=token99");
        sampleVault.put("uc", "uc_cookie=valid_uc_session_value_123");
        sampleVault.put("ali", "ali_refresh_token_abcdef0123456789abcdef");

        String enrichedExt =
                NetdiskCookieSync.enrichExtJson(
                        "{\"quark_cookie\":\"\",\"ucCookie\":\"\",\"extra\":\"keep\"}",
                        "玩偶哥哥",
                        "csp_Wogg",
                        sampleVault);
        org.json.JSONObject enrichedObj = new org.json.JSONObject(enrichedExt);
        check(
                sampleVault.get("quark").equals(enrichedObj.optString("quark_cookie"))
                        && sampleVault.get("uc").equals(enrichedObj.optString("ucCookie"))
                        && "keep".equals(enrichedObj.optString("extra")),
                "NetdiskCookieSync.enrichExtJson fills empty drive fields while preserving existing"
                        + " keys");
        String urlExt = "http://127.0.0.1:9978/file/TV/tokenm.json";
        check(
                urlExt.equals(
                        NetdiskCookieSync.enrichExtJson(urlExt, "玩偶", "csp_Wogg", sampleVault)),
                "NetdiskCookieSync.enrichExtJson leaves loopback URL ext untouched");

        Path syncTmp = Files.createTempDirectory("mm-cookie-sync-");
        try {
            Path srcDir = Files.createDirectories(syncTmp.resolve("src_tv"));
            Path dstDir = Files.createDirectories(syncTmp.resolve("dst_tv"));
            Path cfgDir = Files.createDirectories(syncTmp.resolve("cfg_dir"));
            Files.write(
                    srcDir.resolve("quark.txt"),
                    sampleVault.get("quark").getBytes(StandardCharsets.UTF_8));
            Files.write(
                    srcDir.resolve("token.txt"),
                    sampleVault.get("ali").getBytes(StandardCharsets.UTF_8));
            Files.write(
                    cfgDir.resolve("config.json"),
                    "{\"quark_cookie\":\"\",\"custom_flag\":true}"
                            .getBytes(StandardCharsets.UTF_8));

            java.util.Map<String, String> harvested =
                    NetdiskCookieSync.harvestDirectorySet(
                            java.util.Collections.singletonList(srcDir.toFile()),
                            java.util.Collections.emptyList());
            check(
                    sampleVault.get("quark").equals(harvested.get("quark"))
                            && sampleVault.get("ali").equals(harvested.get("ali")),
                    "NetdiskCookieSync.harvestDirectorySet extracts loose cookie/token files");

            NetdiskCookieSync.mirrorVaultToDirectories(
                    harvested,
                    java.util.Collections.singletonList(dstDir.toFile()),
                    java.util.Collections.emptyList(),
                    java.util.Collections.singletonList(cfgDir.toFile()));

            String mirroredQuark =
                    new String(
                            Files.readAllBytes(dstDir.resolve("quark_cookie.txt")),
                            StandardCharsets.UTF_8);
            org.json.JSONObject tokenm =
                    new org.json.JSONObject(
                            new String(
                                    Files.readAllBytes(dstDir.resolve("tokenm.json")),
                                    StandardCharsets.UTF_8));
            org.json.JSONObject mergedCfg =
                    new org.json.JSONObject(
                            new String(
                                    Files.readAllBytes(cfgDir.resolve("config.json")),
                                    StandardCharsets.UTF_8));
            check(
                    sampleVault.get("quark").equals(mirroredQuark)
                            && sampleVault.get("quark").equals(tokenm.optString("quark_cookie"))
                            && sampleVault.get("ali").equals(tokenm.optString("ali_token"))
                            && sampleVault.get("quark").equals(mergedCfg.optString("quark_cookie"))
                            && mergedCfg.optBoolean("custom_flag", false),
                    "NetdiskCookieSync mirrors credentials to sibling files & merges JSONs"
                            + " non-destructively");

            // LocalProxy /file/TV/ sandbox resolution checks
            java.util.List<java.io.File> roots =
                    java.util.Collections.singletonList(dstDir.toFile());
            check(
                    LocalProxy.resolveSandboxedTvFile("/file/TV/quark.txt", roots) != null
                            && LocalProxy.resolveSandboxedTvFile("/file/TV/tokenm.json", roots)
                                    != null
                            && LocalProxy.resolveSandboxedTvFile("/file/tvfan/quark.txt", roots)
                                    != null
                            && LocalProxy.resolveSandboxedTvFile("/file/TV/../../etc/passwd", roots)
                                    == null
                            && LocalProxy.resolveSandboxedTvFile("/file/TV/bad.sh", roots) == null,
                    "LocalProxy.resolveSandboxedTvFile serves TV credential files safely and"
                            + " blocks traversal");

            // PG .pg cache poisoning sanitization & cookie sync + tokenm.json alias keys
            Path pgPoison = srcDir.resolve(".quark_user.pg");
            Files.write(
                    pgPoison,
                    "{\"cookie\":\"<html><head><title>404 Not Found</title>\"}"
                            .getBytes(StandardCharsets.UTF_8));
            NetdiskCookieSync.sanitizeAndHarvestPgFiles(srcDir.toFile(), null, null);
            check(
                    !Files.exists(pgPoison),
                    "NetdiskCookieSync purges poisoned 404 HTML .pg credential cache files");
            check(
                    !NetdiskCookieSync.isValidCredentialForDrive(
                                    "quark", "<html><head><title>404 Not Found</title>")
                            && !NetdiskCookieSync.isValidCredentialForDrive(
                                    "139", "Basic <html><head><title>404 Not Found</title>"),
                    "NetdiskCookieSync rejects HTML 404 strings in isValidCredentialForDrive");

            Path pgWritten = dstDir.resolve(".quark_user.pg");
            check(
                    Files.exists(pgWritten)
                            && new org.json.JSONObject(
                                            new String(
                                                    Files.readAllBytes(pgWritten),
                                                    StandardCharsets.UTF_8))
                                    .optString("cookie")
                                    .equals(sampleVault.get("quark")),
                    "NetdiskCookieSync writes valid .quark_user.pg for PG/Zhenxin spiders");

            sampleVault.put("115", "UID=123456_A1_abcdef; CID=987654321; SEID=001122334455");
            java.nio.file.Path pan115Dir = Files.createDirectories(syncTmp.resolve("pan115_tv"));
            NetdiskCookieSync.mirrorVaultToDirectories(
                    sampleVault,
                    java.util.Collections.singletonList(pan115Dir.toFile()),
                    java.util.Collections.emptyList(),
                    java.util.Collections.emptyList());
            org.json.JSONObject panTokenm =
                    new org.json.JSONObject(
                            new String(
                                    Files.readAllBytes(pan115Dir.resolve("tokenm.json")),
                                    StandardCharsets.UTF_8));
            check(
                    sampleVault.get("115").equals(panTokenm.optString("115_cookie"))
                            && sampleVault.get("115").equals(panTokenm.optString("pan115_cookie")),
                    "NetdiskCookieSync writes all alias keys including pan115_cookie into"
                            + " tokenm.json");

            check(
                    "http://127.0.0.1:45678/file/TV/tokenm.json"
                                    .equals(
                                            NetdiskCookieSync.rewriteSiteExtForRuntime(
                                                    "./lib/tokenm.json",
                                                    "PG",
                                                    "csp_PG",
                                                    sampleVault,
                                                    45678))
                            && "http://127.0.0.1:45678/file/TV/tokenm.json"
                                    .equals(
                                            NetdiskCookieSync.rewriteSiteExtForRuntime(
                                                    "https://fixture.invalid/p/lib/tokenm.json",
                                                    "PG",
                                                    "csp_PG",
                                                    sampleVault,
                                                    45678))
                            && "http://127.0.0.1:45678/file/tvfan/token.txt"
                                    .equals(
                                            NetdiskCookieSync.rewriteSiteExtForRuntime(
                                                    "http://127.0.0.1:9978/file/tvfan/token.txt",
                                                    "饭太硬",
                                                    "csp_Fan",
                                                    sampleVault,
                                                    45678)),
                    "NetdiskCookieSync rewrites dead remote/9978 tokenm pointers to live"
                            + " LocalProxy");
        } finally {
            // Best-effort cleanup of temp sync test directory
            java.nio.file.Files.walk(syncTmp)
                    .sorted(java.util.Comparator.reverseOrder())
                    .map(Path::toFile)
                    .forEach(java.io.File::delete);
        }

        // 8. Unified FocusMotion spring & search popup suppression + square QR layout checks
        String focusMotionSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("FocusMotion.java")),
                        StandardCharsets.UTF_8);
        String dockSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("HomeDock.java")), StandardCharsets.UTF_8);
        String settingsSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("SettingsScreen.java")),
                        StandardCharsets.UTF_8);
        String bubbleSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("NetdiskQrBubble.java")),
                        StandardCharsets.UTF_8);
        String stylerSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("PluginDialogStyler.java")),
                        StandardCharsets.UTF_8);
        check(
                focusMotionSrc.contains("bindCustomSpring(")
                        && dockSrc.contains("FocusMotion.bindCustomSpring(")
                        && settingsSrc.contains("FocusMotion.bindCustomSpring(")
                        && searchSrc.contains("FocusMotion.bindCustomSpring(")
                        && mineSrc.contains("FocusMotion.bindCustomSpring("),
                "HomeDock, Settings, Search, and Mine unify on FocusMotion.bindCustomSpring");
        check(
                PluginDialogStyler.shouldSuppressUnsolicitedSearchPluginDialog(
                                true, false, false, false)
                        && !PluginDialogStyler.shouldSuppressUnsolicitedSearchPluginDialog(
                                true, true, false, false)
                        && !PluginDialogStyler.shouldSuppressUnsolicitedSearchPluginDialog(
                                true, false, true, false)
                        && !PluginDialogStyler.shouldSuppressUnsolicitedSearchPluginDialog(
                                false, false, false, false),
                "PluginDialogStyler suppresses spontaneous login popups during background search"
                        + " only");
        check(
                bubbleSrc.contains("final int bubbleSide = a.dp(204);")
                        && bubbleSrc.contains("card.setPadding(pad, pad, pad, pad);")
                        && bubbleSrc.contains(
                                "card.addView(qrIv, new LinearLayout.LayoutParams(qrSize, qrSize))")
                        && bubbleSrc.contains("card.addView(statusTv, captionLp)")
                        && bubbleSrc.contains("captionLp.topMargin = captionGap")
                        && stylerSrc.contains("compactStandaloneQrDialogToSquare(")
                        && stylerSrc.contains("final int squareSide = a.dp(212);"),
                "Netdisk QR image stays square with the status in its own row below the code");

        // 9. Unified 10-drive first-class cards, pikpak routing, accurate detection & cleanup
        String accountSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("AccountPanel.java")),
                        StandardCharsets.UTF_8);
        check(
                AccountPanel.DRIVES.length == 10
                        && !accountSrc.contains("showExtendedDrivesPicker")
                        && !accountSrc.contains("account-action:more-drives"),
                "AccountPanel promotes all 10 drives to first-class cards and removes 图1 picker");
        check(
                "pikpak".equals(PluginDialogStyler.detectDriveKeyFromLabel("光鸭网盘"))
                        && "pikpak".equals(PluginDialogStyler.detectDriveKeyFromLabel("PikPak"))
                        && "ali".equals(PluginDialogStyler.detectDriveKeyFromLabel("阿里云盘")),
                "PluginDialogStyler distinguishes pikpak (光鸭/PikPak) from ali");

        Cms.Site myDriveSite = new Cms.Site();
        myDriveSite.key = "mydrive";
        myDriveSite.name = "🗂我的云盘 | 配置";
        myDriveSite.api = "csp_MyDrive";
        Cms.Site panCfgSite = new Cms.Site();
        panCfgSite.key = "pancfg";
        panCfgSite.name = "网盘配置中心";
        panCfgSite.api = "csp_PanConfig";
        check(
                "forward:LoginShow"
                                .equals(AccountPanel.resolveDirectDriveRoute(myDriveSite, "quark"))
                        && AccountPanel.resolveDirectDriveRoute(myDriveSite, "115")
                                .startsWith("unsupported:")
                        && AccountPanel.resolveDirectDriveRoute(myDriveSite, "pikpak")
                                .startsWith("unsupported:")
                        && AccountPanel.resolveDirectDriveRoute(myDriveSite, "thunder")
                                .startsWith("unsupported:")
                        && panCfgSite
                                == AccountPanel.selectBestConfigSiteForDrive(
                                        java.util.Arrays.asList(myDriveSite, panCfgSite),
                                        myDriveSite,
                                        "115"),
                "AccountPanel routes unsupported MyDrive drives cleanly to PanConfig or LAN QR"
                        + " fallback without showing 图2");

        check(
                !AccountPanel.textHasDriveCredentialValue(
                                "{\"quark_cookie\":\"abc189def123xyz:9999999999\"}",
                                new String[] {"189_cookie", "\"189\"", "189"})
                        && AccountPanel.textHasDriveCredentialValue(
                                "{\"115_cookie\":\"UID=123456_A1_abcdef\"}",
                                new String[] {"115_cookie", "\"115\""}),
                "AccountPanel rejects false-positive numeric digits inside unrelated cookie"
                        + " values");

        Cms.Video cardLoginShow = new Cms.Video();
        cardLoginShow.title = "登入自己网盘";
        cardLoginShow.action = "LoginShow";
        Cms.Video cardClearQuark = new Cms.Video();
        cardClearQuark.title = "清除夸父Cookie";
        Cms.Video cardClearAli = new Cms.Video();
        cardClearAli.title = "清除阿狸token";
        Cms.Video cardOrder = new Cms.Video();
        cardOrder.title = "网盘线路前后顺序";
        Cms.Video cardOther = new Cms.Video();
        cardOther.title = "弹幕与画质设置";
        check(
                AccountPanel.isRedundantEmbeddedNetdiskCard(cardLoginShow)
                        && AccountPanel.isRedundantEmbeddedNetdiskCard(cardClearQuark)
                        && AccountPanel.isRedundantEmbeddedNetdiskCard(cardClearAli)
                        && AccountPanel.isRedundantEmbeddedNetdiskCard(cardOrder)
                        && !AccountPanel.isRedundantEmbeddedNetdiskCard(cardOther),
                "AccountPanel hides redundant embedded login/clear/sort cards while preserving"
                        + " general spider settings");

        // 10. Anti-diamond dithering (Item 1) & smooth additive hero crossfade (Item 3)
        String posterSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("ImmersivePoster.java")),
                        StandardCharsets.UTF_8);
        String ambientSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("HomeAmbient.java")),
                        StandardCharsets.UTF_8);
        String catSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("CatalogScreen.java")),
                        StandardCharsets.UTF_8);
        String detailHostSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("TvDetailHost.java")),
                        StandardCharsets.UTF_8);

        check(
                !posterSrc.contains("RGB_565")
                        && !posterSrc.contains("DITHER_FLAG")
                        && !ambientSrc.contains("RGB_565")
                        && !ambientSrc.contains("DITHER_FLAG")
                        && mainSrc.contains("PixelFormat.RGBA_8888")
                        && posterSrc.contains("computeHighKeyFactorFromLuma(")
                        && posterSrc.contains("estimateHeroHighKeyFactor("),
                "ImmersivePoster, HomeAmbient & MainActivity eliminate RGB_565 Bayer dithering and"
                        + " smooth light-poster luminance");

        check(
                homeSrc.contains("class HeroCoverImageView")
                        && homeSrc.contains("PorterDuff.Mode.DST_IN")
                        && !homeSrc.contains("PorterDuff.Mode.ADD")
                        && !homeSrc.contains("clearToPlaceholder")
                        && homeSrc.contains("class HeroFeatherScrimView")
                        && !homeSrc.contains("ImageLoader.cachedPosterBitmap(a, item.poster")
                        && posterSrc.contains("WIDE_MEM_CACHE.put(cacheKey"),
                "Home Hero uses smooth non-additive crossfade transitions and DST_IN true alpha"
                        + " hardware feather stage without black or portrait-crop flashes");

        // 11. Side-by-side "未完待续" 2-item recent history shelf & direct resume (Item 2)
        WatchHistory.Entry h1 = new WatchHistory.Entry();
        h1.site = "quark";
        h1.id = "v1";
        h1.title = "凡人修仙传";
        h1.episode = "凡人修仙传.S01E15.2160p.DV.H265.mkv";
        h1.position = 420000;
        WatchHistory.Entry h2 = new WatchHistory.Entry();
        h2.site = "ali";
        h2.id = "v2";
        h2.title = "庆余年";
        h2.episode = "第08集";
        WatchHistory.Entry h3 = new WatchHistory.Entry();
        h3.site = "ali";
        h3.id = "v3";
        h3.title = "三体";
        java.util.List<WatchHistory.Entry> recentTwo =
                HomeScreen.selectCuratedRecentHistory(java.util.Arrays.asList(h1, h2, h3), false);
        check(
                "未完待续".equals(HomeScreen.CURATED_HISTORY_SHELF_TITLE)
                        && !"继续播放".equals(HomeScreen.CURATED_HISTORY_SHELF_TITLE)
                        && recentTwo.size() == 2
                        && "v1".equals(recentTwo.get(0).id)
                        && "v2".equals(recentTwo.get(1).id)
                        && HomeScreen.selectCuratedRecentHistory(
                                        java.util.Arrays.asList(h1, h2), true)
                                .isEmpty()
                        && "▶ 第15集".equals(HomeScreen.formatCuratedHistoryBadge(h1))
                        && catSrc.contains("a.detail(selected, listing)")
                        && homeSrc.contains("a.resumeHistory(entry)"),
                "Home side-by-side 未完待续 shelf displays at most 2 recent records and opens"
                        + " the saved detail");

        // 12. Shelf & catalog clicks always open Detail screen directly, never Search (Item 4)
        Cms.Site doubanSite = new Cms.Site();
        doubanSite.key = "douban";
        doubanSite.api = "csp_DouBan";
        doubanSite.searchable = false;
        Cms.Site normalSite = new Cms.Site();
        normalSite.key = "normal";
        normalSite.api = "csp_Wogg";
        normalSite.searchable = true;
        Cms.Video msearchCard = new Cms.Video();
        msearchCard.id = "msearch:36809913###折月亮###https://img.example/1.jpg";
        msearchCard.title = "折月亮 2025";
        Cms.Video normalCard = new Cms.Video();
        normalCard.id = "vod_999";
        normalCard.title = "藏海传";
        Cms.Video extractedCurated = MainActivity.toCuratedDetailVideo(msearchCard);
        check(
                MainActivity.shouldOpenAsTvCuratedDetail(true, normalSite, msearchCard)
                        && MainActivity.shouldOpenAsTvCuratedDetail(true, doubanSite, normalCard)
                        && !MainActivity.shouldOpenAsTvCuratedDetail(false, doubanSite, msearchCard)
                        && !MainActivity.shouldOpenAsTvCuratedDetail(true, normalSite, normalCard)
                        && "36809913".equals(extractedCurated.doubanId)
                        && !extractedCurated.title.isEmpty()
                        && !detailHostSrc.contains(".openSearch("),
                "TV Home shelf and Catalog clicks route directly to TvDetailHost detail view"
                        + " without jumping to Search");

        System.out.println("PASS TvAppleOverhaulChecks (" + checks + " assertions)");
    }
}
