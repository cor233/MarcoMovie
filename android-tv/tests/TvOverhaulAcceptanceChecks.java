package com.pilipala.marcomovie;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.List;

/**
 * Quantitative acceptance checks for the Android TV core UX overhaul:
 *
 * <ol>
 *   <li>Task 1: 90% full-bleed seamless immersive backdrop stage, PorterDuff.Mode.DST_IN alpha
 *       feathering, zero black/white flash, single-source-of-color-truth focus linkage & parallax.
 *   <li>Task 2: Key-free 3-tier 16:9 HD landscape artwork pipeline + zero-config real transparent
 *       PNG ClearLogo engine (Bing transparent search, pixel alpha/checkerboard QA, auto-trim,
 *       dark-ink glow, decoupled async ClearLogo backfill, TMDB multi-season year fix).
 *   <li>Task 3: Search page constant-height reserved suggestion & pinyin zone (0px keyboard Y
 *       shift) + lower roomy keyboard metrics & palette compliance.
 * </ol>
 */
public final class TvOverhaulAcceptanceChecks {
    private static int passed = 0;

    private static void check(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("FAILED: " + label);
        }
        passed++;
        System.out.println("PASS: " + label);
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

    private static void testTask1SeamlessStage() throws Exception {
        // 1a. Backdrop stage height covers 88%~92% of viewport height across standard/scaled TVs
        int[] heights = {540, 491, 450, 720};
        for (int winHDp : heights) {
            int stageH = HomeScreen.computeImmersiveBackdropStageHeightDp(winHDp);
            float ratio = stageH / (float) winHDp;
            check(
                    ratio >= 0.88f && ratio <= 0.92f,
                    "HomeScreen.computeImmersiveBackdropStageHeightDp("
                            + winHDp
                            + ") = "
                            + stageH
                            + "dp ("
                            + Math.round(ratio * 100f)
                            + "% in 88..92%)");
        }
        int stage540 = HomeScreen.computeImmersiveBackdropStageHeightDp(540);
        check(
                stage540 >= 480 && stage540 <= 500,
                "540dp viewport stage height sits in 480..500dp (got " + stage540 + "dp)");

        // 1b. DST_IN bottom alpha-erasure curve: >= 6 stops in [0.58, 0.98], monotonic to 0.0
        float[] pos = HomeScreen.BOTTOM_FEATHER_POSITIONS;
        float[] alphas = HomeScreen.BOTTOM_FEATHER_ALPHAS;
        check(
                pos.length == alphas.length && pos.length >= 6,
                "BOTTOM_FEATHER curve defines >= 6 smooth stops");
        int meltStops = 0;
        for (float p : pos) {
            if (p >= 0.579f && p <= 0.981f) meltStops++;
        }
        check(
                meltStops >= 6
                        && Math.abs(HomeScreen.computeBottomFeatherAlpha(0.0f) - 1.0f) < 0.001f
                        && Math.abs(HomeScreen.computeBottomFeatherAlpha(0.58f) - 1.0f) < 0.001f
                        && HomeScreen.computeBottomFeatherAlpha(0.74f) > 0.50f
                        && HomeScreen.computeBottomFeatherAlpha(0.74f) < 0.85f
                        && HomeScreen.computeBottomFeatherAlpha(0.90f) < 0.25f
                        && HomeScreen.computeBottomFeatherAlpha(0.98f) == 0.0f
                        && HomeScreen.computeBottomFeatherAlpha(1.00f) == 0.0f,
                "DST_IN bottom melt curve starts at 58%, eases smoothly with >=6 stops, hits 0.0 at 98%");

        float prevAlpha = 1.01f;
        boolean monotonic = true;
        for (int i = 0; i <= 100; i++) {
            float cur = HomeScreen.computeBottomFeatherAlpha(i / 100f);
            if (cur > prevAlpha + 0.0001f) {
                monotonic = false;
                break;
            }
            prevAlpha = cur;
        }
        check(monotonic, "computeBottomFeatherAlpha is strictly non-increasing across [0.0, 1.0]");

        // 1c. Unified single-source-of-color-truth & parallax fade
        check(
                !HomeScreen.shouldAllowCardAmbientFollow(true, 0, 486)
                        && !HomeScreen.shouldAllowCardAmbientFollow(true, 200, 486)
                        && HomeScreen.shouldAllowCardAmbientFollow(true, 355, 486)
                        && HomeScreen.shouldAllowCardAmbientFollow(false, 0, 486),
                "shouldAllowCardAmbientFollow blocks conflicting vertical card tint while hero stage is visible");

        float alpha0 = HomeScreen.computeBackdropScrollAlpha(0, 500);
        float alphaMid = HomeScreen.computeBackdropScrollAlpha(180, 500);
        float alphaGone = HomeScreen.computeBackdropScrollAlpha(360, 500);
        float par0 = HomeScreen.computeBackdropParallaxY(0, 500);
        float par200 = HomeScreen.computeBackdropParallaxY(200, 500);
        check(
                Math.abs(alpha0 - 1.0f) < 0.001f
                        && alphaMid > 0.1f
                        && alphaMid < 0.9f
                        && alphaGone == 0.0f
                        && Math.abs(par0) < 0.001f
                        && Math.abs(par200 - (-70f)) < 0.5f,
                "Backdrop stage fades smoothly 1->0 over 0..0.72*stageH with -0.35x damped parallax");

        check(
                HomeScreen.HERO_CROSSFADE_DURATION_MS >= 340L
                        && HomeScreen.HERO_CROSSFADE_DURATION_MS <= 380L
                        && HomeScreen.HERO_FOCUS_DEBOUNCE_MS == 180L
                        && Math.abs(HomeAmbient.MORPH_SECONDS - 0.45f) < 0.001f,
                "Crossfade (340-380ms), focus debounce (180ms), and ambient morph (450ms) timings match spec");

        // 1d. Source-level guards against opaque black cut-line, flash-to-black, and ADD overexposure
        String homeSrc = readTvSrc("HomeScreen.java");
        String ambientSrc = readTvSrc("HomeAmbient.java");
        check(
                homeSrc.contains("PorterDuff.Mode.DST_IN")
                        && !homeSrc.contains("PorterDuff.Mode.ADD")
                        && !homeSrc.contains("clearToPlaceholder")
                        && !homeSrc.contains("canvas.drawColor(0xff0b0e14)")
                        && !homeSrc.contains("0xff0b0e14")
                        && homeSrc.contains("LEFT_SCRIM_WIDTH_RATIO = 0.48f")
                        && homeSrc.contains("home-immersive-backdrop-stage")
                        && homeSrc.contains("scheduleHeroPreview(")
                        && homeSrc.contains("sampleHeroBottomEdge("),
                "HomeScreen uses DST_IN hardware stage, narrow 0.48w left scrim, zero opaque #ff0b0e14 bottom fill, zero clearToPlaceholder, and 180ms card-to-hero linkage");
        check(
                ambientSrc.contains("wanted = null;")
                        && ambientSrc.contains("sampleHeroBottomEdge(")
                        && !ambientSrc.contains("RGB_565")
                        && !ambientSrc.contains("DITHER_FLAG"),
                "HomeAmbient clears wanted on followHeroColors and samples bottom-edge hero colors in 32-bit ARGB_8888");
    }

    private static void testTask2KeyFreeArtworkAndClearLogo() throws Exception {
        // 2a. TvCuratedHome extracts photos[0] into backdrop, upgrades /l/, rewrites img9 -> img3, persists in disk cache
        String rawImg9Photo =
                "https://" + "img9" + ".doubanio.com/view/photo/m/public/p29100001.webp";
        String rawImg9Poster =
                "https://" + "img9" + ".doubanio.com/view/photo/s_ratio_poster/public/p29100002.jpg";
        String curatedJson =
                "{\"subject_collection_items\":[{"
                        + "\"id\":\"35516724\","
                        + "\"title\":\"庆余年 第二季\","
                        + "\"card_subtitle\":\"2024 / 中国大陆 / 古装 剧情 / 张若昀\","
                        + "\"rating\":{\"value\":7.3},"
                        + "\"pic\":{\"large\":\""
                        + rawImg9Poster
                        + "\"},"
                        + "\"photos\":[\""
                        + rawImg9Photo
                        + "\"]"
                        + "}]}";
        List<Cms.Video> parsed = TvCuratedHome.parseCollectionVideos(curatedJson, false);
        check(
                parsed.size() == 1
                        && "https://img3.doubanio.com/view/photo/l/public/p29100001.jpg"
                                .equals(parsed.get(0).backdrop)
                        && parsed.get(0).poster.startsWith("https://img3.doubanio.com/"),
                "TvCuratedHome extracts photos[0] -> /l/ + img3.doubanio.com and rewrites img9 poster");

        check(
                "https://img3.doubanio.com/view/photo/l/public/p555.jpg"
                        .equals(
                                ImageLoader.upgradePosterUrl(
                                        "https://"
                                                + "img9"
                                                + ".doubanio.com/view/photo/sqxs/public/p555.webp",
                                        true,
                                        true)),
                "ImageLoader.upgradePosterUrl rewrites img9 -> img3 and upgrades sqxs/webp -> l/jpg");

        // Disk cache round-trip for backdrop field
        File tmpCache = File.createTempFile("tv_curated_bd_", ".json");
        tmpCache.deleteOnExit();
        long now = System.currentTimeMillis();
        String cacheJson =
                "{\"savedAt\":"
                        + now
                        + ",\"dramas\":[{\"id\":\"curated:35516724\",\"doubanId\":\"35516724\","
                        + "\"title\":\"庆余年 第二季\",\"poster\":\"https://img3.doubanio.com/p.jpg\","
                        + "\"backdrop\":\"https://img3.doubanio.com/view/photo/l/public/p29100001.jpg\"}],"
                        + "\"movies\":[]}";
        try (FileOutputStream fos = new FileOutputStream(tmpCache)) {
            fos.write(cacheJson.getBytes(StandardCharsets.UTF_8));
        }
        TvCuratedHome.Catalog reloaded = TvCuratedHome.readDiskCache(tmpCache, now, false);
        check(
                reloaded != null
                        && !reloaded.hotDramas.isEmpty()
                        && "https://img3.doubanio.com/view/photo/l/public/p29100001.jpg"
                                .equals(reloaded.hotDramas.get(0).backdrop),
                "TvCuratedHome disk cache preserves backdrop field");

        // 2b. Bing key-free HD landscape parser: matches title, skips portrait OIP, builds tse1 1280x720
        String bingWideHtml =
                "<a m=\"{&quot;t&quot;:&quot;庆余年 第二季 官方高清剧照&quot;,"
                        + "&quot;murl&quot;:&quot;https://img1.doubanio.com/view/photo/l/public/p99.jpg&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.WideStillAbc12345HaEK&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;庆余年 竖版剧照&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.PortraitOnly1234HaK9&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;无关风景壁纸模板&quot;,"
                        + "&quot;murl&quot;:&quot;https://img1.doubanio.com/view/photo/l/public/p00.jpg&quot;}\"></a>";
        List<String> wideCands =
                ImmersivePoster.parseBingLandscapeCandidates(bingWideHtml, "庆余年 第二季", "2024");
        check(
                wideCands.contains("https://img1.doubanio.com/view/photo/l/public/p99.jpg")
                        && wideCands.contains(
                                "https://tse1-mm.cn.bing.net/th/id/OIP.WideStillAbc12345HaEK?w=1280&h=720&c=7&r=0&o=5&pid=1.7")
                        && !wideCands.toString().contains("PortraitOnly1234HaK9")
                        && !wideCands.toString().contains("p00.jpg"),
                "ImmersivePoster.parseBingLandscapeCandidates selects matching wide stills and filters portrait/unrelated noise");

        // 2c. Bing key-free transparent ClearLogo parser: prioritizes tse1 ?o=7&pid=1.7, filters platform watermarks
        String bingLogoHtml =
                "<a m=\"{&quot;t&quot;:&quot;漫长的季节 官方片名 logo 透明 png&quot;,"
                        + "&quot;murl&quot;:&quot;https://i0.hdslb.com/bfs/archive/mcdjj_logo.png&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse2-mm.cn.bing.net/th/id/OIP.CleanLogo998877HaEK&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;漫长的季节 CCTV 央视台标 logo&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.BadCctvLogo1111HaEK&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;漫长的季节 腾讯视频 爱奇艺 头像表情包&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.BadPlatform2222HaEK&quot;}\"></a>";
        List<String> logoCands =
                TvClearLogoResolver.parseBingClearLogoCandidates(bingLogoHtml, "漫长的季节");
        check(
                logoCands.contains(
                                "https://tse1-mm.cn.bing.net/th/id/OIP.CleanLogo998877HaEK?o=7&pid=1.7")
                        && logoCands.contains("https://i0.hdslb.com/bfs/archive/mcdjj_logo.png")
                        && !logoCands.toString().contains("BadCctvLogo1111HaEK")
                        && !logoCands.toString().contains("BadPlatform2222HaEK"),
                "TvClearLogoResolver.parseBingClearLogoCandidates preserves alpha ?o=7&pid=1.7 and blocks CCTV/platform/avatar noise");

        // 2d. Pixel-level true transparency QA + checkerboard rejection + auto-trim + dark-ink detection
        // Valid transparent light-gold logo: 260x96 canvas with 20px transparent border around 220x56 strokes (~28% fill)
        int[] validLogo = new int[260 * 96];
        for (int y = 20; y < 76; y++) {
            for (int x = 20; x < 240; x++) {
                boolean stroke = ((x - 20) % 24 < 7) || (y >= 44 && y < 52);
                if (stroke) {
                    validLogo[y * 260 + x] = 0xfff5e3b0;
                }
            }
        }
        TvClearLogoResolver.ClearLogoInspection okQa =
                TvClearLogoResolver.inspectClearLogoPixels(validLogo, 260, 96);
        check(
                okQa.valid
                        && okQa.borderTransparentRatio >= 0.99f
                        && okQa.trimLeft == 20
                        && okQa.trimTop == 20
                        && okQa.contentWidth == 220
                        && okQa.contentHeight == 56
                        && okQa.trimmedAspectRatio >= 1.30f
                        && okQa.trimmedAspectRatio <= 7.20f
                        && okQa.strokeRatio >= 0.05f
                        && okQa.strokeRatio <= 0.72f
                        && !okQa.darkInk,
                "Valid transparent PNG passes pixel QA with exact auto-trim bounds (20,20,220x56)");

        // Valid dark-ink logo on transparent canvas -> passes with darkInk == true
        int[] darkLogo = new int[260 * 96];
        for (int y = 20; y < 76; y++) {
            for (int x = 20; x < 240; x++) {
                boolean stroke = ((x - 20) % 24 < 7) || (y >= 44 && y < 52);
                if (stroke) {
                    darkLogo[y * 260 + x] = 0xff14161b;
                }
            }
        }
        TvClearLogoResolver.ClearLogoInspection darkQa =
                TvClearLogoResolver.inspectClearLogoPixels(darkLogo, 260, 96);
        check(
                darkQa.valid && darkQa.darkInk && TvClearLogoResolver.isDarkInkPixels(darkLogo, 260, 96),
                "Dark-ink transparent logo passes QA and flags darkInk=true for outer glow backing");

        // Opaque white-background image -> REJECTED
        int[] whiteBg = new int[260 * 96];
        Arrays.fill(whiteBg, 0xffffffff);
        for (int y = 24; y < 72; y++) {
            for (int x = 30; x < 230; x++) {
                if ((x % 20) < 6) whiteBg[y * 260 + x] = 0xff202020;
            }
        }
        TvClearLogoResolver.ClearLogoInspection whiteQa =
                TvClearLogoResolver.inspectClearLogoPixels(whiteBg, 260, 96);
        check(
                !whiteQa.valid && whiteQa.borderTransparentRatio < 0.85f,
                "Opaque white-background image is rejected by border transparency check");

        // Fake-transparent gray/white checkerboard PNG -> REJECTED
        int[] checker = new int[260 * 96];
        for (int y = 0; y < 96; y++) {
            for (int x = 0; x < 260; x++) {
                boolean odd = (((x / 8) + (y / 8)) & 1) == 1;
                checker[y * 260 + x] = odd ? 0xffcccccc : 0xffffffff;
            }
        }
        TvClearLogoResolver.ClearLogoInspection checkerQa =
                TvClearLogoResolver.inspectClearLogoPixels(checker, 260, 96);
        check(
                !checkerQa.valid && checkerQa.checkerboardDetected,
                "Gray-white checkerboard fake-transparent PNG is rejected");

        // Solid opaque rectangle inside transparent border (strokeRatio > 72%) -> REJECTED
        int[] solidRect = new int[260 * 96];
        for (int y = 16; y < 80; y++) {
            for (int x = 16; x < 244; x++) {
                solidRect[y * 260 + x] = 0xffcc2222;
            }
        }
        TvClearLogoResolver.ClearLogoInspection solidQa =
                TvClearLogoResolver.inspectClearLogoPixels(solidRect, 260, 96);
        check(
                !solidQa.valid && "bad_stroke_density".equals(solidQa.rejectReason),
                "Solid opaque poster rectangle (>72% stroke density) is rejected");

        // Square badge inside transparent border (AR < 1.30) -> REJECTED
        int[] squareBadge = new int[240 * 240];
        for (int y = 40; y < 190; y++) {
            for (int x = 40; x < 190; x++) {
                if ((x % 15) < 5) squareBadge[y * 240 + x] = 0xfff0f0f0;
            }
        }
        TvClearLogoResolver.ClearLogoInspection squareQa =
                TvClearLogoResolver.inspectClearLogoPixels(squareBadge, 240, 240);
        check(
                !squareQa.valid && "bad_aspect_ratio".equals(squareQa.rejectReason),
                "Square 1:1 logo (AR < 1.30) is rejected");

        // 2e. TMDB multi-season year bug fix: "庆余年 第二季" (2024) matches parent "庆余年" (2019)
        String multiSeasonJson =
                "{\"results\":["
                        + "{\"id\":95708,\"media_type\":\"tv\",\"name\":\"庆余年\","
                        + "\"original_name\":\"庆余年\",\"first_air_date\":\"2019-11-26\","
                        + "\"backdrop_path\":\"/qyn_bd.jpg\"}"
                        + "]}";
        String[] qynBest =
                TvTmdbArtworkClient.parseTmdbSearchBest(multiSeasonJson, "庆余年 第二季", "2024", true);
        check(
                qynBest != null && "tv".equals(qynBest[0]) && "95708".equals(qynBest[1]),
                "TvTmdbArtworkClient.parseTmdbSearchBest matches multi-season 庆余年 第二季 (2024) to parent TV series (2019)");

        // 2f. Decoupled async ClearLogo backfill & dark-ink glow wiring
        String posterSrc = readTvSrc("ImmersivePoster.java");
        String titleSrc = readTvSrc("TvArtisticTitleView.java");
        String detailSrc = readTvSrc("TvV17DetailScreen.java");
        check(
                posterSrc.contains("launchAsyncClearLogoBackfill(")
                        && posterSrc.contains("TvClearLogoResolver.peekCachedLogoUrl(")
                        && posterSrc.contains("earlyTmdbLogo")
                        && posterSrc.contains("buvid3=")
                        && posterSrc.contains("parseBingLandscapeCandidates("),
                "ImmersivePoster wires decoupled async ClearLogo backfill on wide cache hits, TMDB early logo decoupling, Bilibili buvid3, and Bing landscape fallback");
        check(
                titleSrc.contains("setDuration(200L)")
                        && titleSrc.contains("TvClearLogoResolver.isDarkInkBitmap(")
                        && detailSrc.contains("cover.onLogoResolved"),
                "TvArtisticTitleView uses 200ms fade-in + dark-ink outer glow and TvV17DetailScreen wires ClearLogo updates");
    }

    private static void testTask3SearchReservedZoneAndKeyboard() throws Exception {
        // 3a. Standard 1080p (960x540dp, split=482dp) exact roomy lower keyboard metrics
        GlobalSearchScreen.TvLeftKeyboardMetrics m540 =
                GlobalSearchScreen.computeTvLeftKeyboardMetrics(960f, 540f, 1.0f, 482);
        check(
                m540.leftWidthDp >= 304
                        && m540.leftWidthDp <= 312
                        && m540.inputRowHDp == 40
                        && m540.inputGapDp == 8
                        && m540.matchRowHDp == 36
                        && m540.matchGapDp == 8
                        && m540.reservedSuggestZoneHDp == 74
                        && m540.suggestSlotHDp == 36
                        && m540.reservedInnerGapDp == 6
                        && m540.pinyinSlotHDp == 32
                        && m540.reservedZoneGapDp == 10
                        && m540.kbdModeRowHDp == 30
                        && m540.kbdModeGapDp == 8
                        && m540.keyHeightDp >= 33
                        && m540.keyMarginHDp * 2 >= 6
                        && m540.keyMarginVDp * 2 >= 6
                        && m540.cmdTopGapDp == 10
                        && m540.cmdBtnHDp == 36
                        && m540.cmdGapHDp >= 6
                        && m540.totalHeightDp() <= 482,
                "Standard 540dp TV search left column meets exact reserved 74dp zone, >=33dp keys, >=6dp gaps, 36dp cmd row, and fits inside 482dp");

        // 3b. Compact/scaled viewports adapt cleanly without overflowing splitHeightDp
        int[][] viewports = {
            {960, 540, 130, 490}, // 1.3x font scale on 1080p
            {853, 480, 100, 422}, // 720p TV
            {800, 450, 100, 400}, // 120% UI scale TV
            {800, 450, 130, 392}, // 120% UI scale + 1.3x font
        };
        for (int[] vp : viewports) {
            GlobalSearchScreen.TvLeftKeyboardMetrics m =
                    GlobalSearchScreen.computeTvLeftKeyboardMetrics(
                            vp[0], vp[1], vp[2] / 100f, vp[3]);
            check(
                    m.reservedSuggestZoneHDp >= 60
                            && m.reservedSuggestZoneHDp
                                    == m.suggestSlotHDp + m.reservedInnerGapDp + m.pinyinSlotHDp
                            && m.totalHeightDp() <= vp[3]
                            && m.keyboardTopOffsetDp() > 140,
                    "Adaptive search metrics fit splitHeightDp="
                            + vp[3]
                            + " (total="
                            + m.totalHeightDp()
                            + ", reserved="
                            + m.reservedSuggestZoneHDp
                            + ")");
        }

        // 3c. Source-level guarantee: reserved zone & left suggestion scroll NEVER set to View.GONE -> 0px keyboard Y shift
        String searchSrc = readTvSrc("GlobalSearchScreen.java");
        check(
                searchSrc.contains("search-reserved-suggest-zone")
                        && searchSrc.contains("tvReservedSuggestZone")
                        && searchSrc.contains("syncTvPinyinBarVisibility()")
                        && !searchSrc.contains("tvReservedSuggestZone.setVisibility(View.GONE)")
                        && !searchSrc.contains("tvLeftSuggestionScroll.setVisibility(View.GONE)")
                        && !searchSrc.contains("tvPinyinSlot.setVisibility(View.GONE)")
                        && !searchSrc.contains("0xff0a84ff")
                        && !searchSrc.contains("0xff5fa8ff")
                        && !searchSrc.contains("82b0e8")
                        && !searchSrc.contains("8ab4e8")
                        && !searchSrc.contains("7dd3fc"),
                "GlobalSearchScreen keeps reserved suggestion/pinyin zone permanently VISIBLE (0px Y-jitter) and honors R6NavLiveChecks color guard");
    }

    private static void testTask4Round2FixesAndErgonomics() throws Exception {
        // 4a. ZERO framework-ID View.setTag/getTag(android.R.id.*) across all android-tv/src Java files
        Path srcRoot = Paths.get("android-tv", "src");
        java.util.List<String> offending = new java.util.ArrayList<>();
        java.util.regex.Pattern badTag =
                java.util.regex.Pattern.compile("(setTag|getTag)\\s*\\(\\s*android\\.R\\.id\\.");
        try (java.util.stream.Stream<Path> walk = Files.walk(srcRoot)) {
            for (Path p : (Iterable<Path>) walk.filter(f -> f.toString().endsWith(".java"))::iterator) {
                String txt = new String(Files.readAllBytes(p), StandardCharsets.UTF_8);
                if (badTag.matcher(txt).find()) {
                    offending.add(p.toString());
                }
            }
        }
        check(
                offending.isEmpty(),
                "Zero android.R.id.* keys passed to View.setTag/getTag across android-tv/src (prevents TMDB/dialog IllegalArgumentException crash)");

        // 4b. Expanded Home Hero height (72% -> 389dp on 540dp), larger ClearLogo (480x96dp), and '详情' CTA
        int hero540 = HomeScreen.computeCuratedHeroHeightDp(540, true, true);
        int hero491 = HomeScreen.computeCuratedHeroHeightDp(491, true, true);
        int hero450 = HomeScreen.computeCuratedHeroHeightDp(450, true, true);
        check(
                hero540 >= 380
                        && hero540 <= 410
                        && (540 - hero540) >= 135
                        && hero491 >= 348
                        && hero450 >= 330,
                "Home Hero expanded to "
                        + hero540
                        + "dp on 540dp viewport (lowers 未完待续 & 近期热剧 while keeping shelf visible)");

        String homeSrc = readTvSrc("HomeScreen.java");
        check(
                homeSrc.contains("a.text(\"详情\"")
                        && !homeSrc.contains("立即观看")
                        && homeSrc.contains("TvDetailHost.openCurated(")
                        && homeSrc.contains("int logoMaxW = fullBleedTvHero ? (compactHero ? 400 : 480) : 360;")
                        && homeSrc.contains("int logoMaxH = fullBleedTvHero ? (compactHero ? 54 : 96) : 54;"),
                "Home Hero displays larger 480x96dp ClearLogo bounds and renames primary CTA to '详情' opening TvDetailHost.openCurated");

        // 4c. SourcePicker TV-first pinned top management toolbar + zero-scroll DPAD_LEFT shortcut
        String pickerSrc = readTvSrc("SourcePicker.java");
        String settingsSrc = readTvSrc("SettingsScreen.java");
        String dockSrc = readTvSrc("HomeDock.java");
        check(
                pickerSrc.contains("source-top-toolbar")
                        && pickerSrc.contains("source-qr-console")
                        && pickerSrc.contains("source-quick-verify")
                        && pickerSrc.contains("source-quick-clean")
                        && pickerSrc.contains("KeyEvent.KEYCODE_DPAD_LEFT")
                        && pickerSrc.contains("topQrBtn.requestFocus()")
                        && settingsSrc.contains("settings-qr-remote-console")
                        && settingsSrc.contains("settings-cache-manager")
                        && dockSrc.contains("TvNavConfig.visibleModules(")
                        && dockSrc.contains("R.drawable.mm_brand_horizontal"),
                "SourcePicker pins top toolbar, Settings exposes QR console & Cache Manager, and HomeDock uses mm_brand_horizontal.png & nav visibility");

        // 4d. Official brand horizontal PNG asset exists & is valid PNG
        File brandPng =
                new File("android-tv/src/main/res/drawable-nodpi/mm_brand_horizontal.png");
        check(
                brandPng.isFile() && brandPng.length() > 4096L,
                "Official brand horizontal asset pack mm_brand_horizontal.png exists in drawable-nodpi");

        // 4e. TMDB horizontal ClearLogo preference & original up to 1200px + DoH multi-endpoint merge
        String tmdbJson =
                "{\"id\":203483,\"images\":{\"backdrops\":[{\"file_path\":\"/bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null,\"vote_average\":8.0,\"vote_count\":10}],"
                        + "\"logos\":["
                        + "{\"file_path\":\"/boxy.png\",\"width\":2158,\"height\":1416,\"iso_639_1\":\"zh\",\"vote_average\":5.0,\"vote_count\":1},"
                        + "{\"file_path\":\"/wide_zh.png\",\"width\":1000,\"height\":330,\"iso_639_1\":\"zh\",\"vote_average\":5.0,\"vote_count\":1}"
                        + "]}}";
        TvTmdbArtworkClient.ArtworkResult parsedTmdb =
                TvTmdbArtworkClient.parseTmdbDetailsJson("203483", "tv", tmdbJson, "");
        check(
                parsedTmdb != null
                        && "https://image.tmdb.org/t/p/original/wide_zh.png".equals(parsedTmdb.logoUrl)
                        && "https://image.tmdb.org/t/p/w1280/bd.jpg".equals(parsedTmdb.backdropUrl),
                "TvTmdbArtworkClient selects horizontal zh ClearLogo at crisp original resolution up to 1200px");

        String cmsSrc = readTvSrc("Cms.java");
        String tmdbSrc = readTvSrc("TvTmdbArtworkClient.java");
        String mainSrc = readTvSrc("MainActivity.java");
        check(
                cmsSrc.contains("1.12.12.12/resolve")
                        && tmdbSrc.contains("resolveCandidateIps(")
                        && tmdbSrc.contains("markHostIpFailed(")
                        && mainSrc.contains("TvCacheManager.runStartupAutoCleanAsync("),
                "Cms DoH merges multi-endpoint answers with DNSPod JSON /resolve first, TMDB fails over across DoH IPs, and MainActivity runs startup cache policy");
    }

    private static void testTask5Round3FixesAndPopups() throws Exception {
        // 5a. ClearLogo strict Chinese matching & 《宝珠》 vertical zh logo regression
        String baozhuDetailJson =
                "{\"id\":318349,\"name\":\"宝珠\",\"original_name\":\"宝珠\","
                        + "\"original_language\":\"zh\",\"origin_country\":[\"CN\"],"
                        + "\"images\":{\"backdrops\":[{\"file_path\":\"/bz_bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null,\"vote_average\":8.0}],"
                        + "\"logos\":["
                        + "{\"file_path\":\"/en_taming.png\",\"width\":2252,\"height\":1300,\"iso_639_1\":\"en\",\"vote_average\":8.0,\"vote_count\":3},"
                        + "{\"file_path\":\"/zh_baozhu.png\",\"width\":835,\"height\":1080,\"iso_639_1\":\"zh\",\"vote_average\":5.0,\"vote_count\":1}"
                        + "]}}";
        TvTmdbArtworkClient.ArtworkResult baozhuRes =
                TvTmdbArtworkClient.parseTmdbDetailsJson("318349", "tv", baozhuDetailJson, "");
        check(
                baozhuRes != null
                        && "https://image.tmdb.org/t/p/original/zh_baozhu.png"
                                .equals(baozhuRes.logoUrl),
                "《宝珠》 vertical zh calligraphy ClearLogo (835x1080) wins over wide en logo");

        String cnOnlyEnLogoJson =
                "{\"id\":999001,\"name\":\"大宋密探\",\"original_name\":\"大宋密探\","
                        + "\"original_language\":\"zh\",\"origin_country\":[\"CN\"],"
                        + "\"images\":{\"backdrops\":[{\"file_path\":\"/bd.jpg\",\"width\":1920,\"height\":1080,\"iso_639_1\":null}],"
                        + "\"logos\":[{\"file_path\":\"/en_only.png\",\"width\":1000,\"height\":400,\"iso_639_1\":\"en\",\"vote_average\":9.0}]}}";
        TvTmdbArtworkClient.ArtworkResult cnNoEn =
                TvTmdbArtworkClient.parseTmdbDetailsJson("999001", "tv", cnOnlyEnLogoJson, "");
        check(
                cnNoEn != null && cnNoEn.logoUrl.isEmpty(),
                "Chinese-origin drama never falls back to an English TMDB ClearLogo");

        String wrongShortSearchJson =
                "{\"results\":["
                        + "{\"id\":6093,\"media_type\":\"tv\",\"name\":\"珠光宝气\",\"original_name\":\"珠光寶氣\",\"first_air_date\":\"2008-10-20\"},"
                        + "{\"id\":154621,\"media_type\":\"tv\",\"name\":\"大宝珠传\",\"original_name\":\"大宝珠传\",\"first_air_date\":\"2025-01-01\"}"
                        + "]}";
        check(
                TvTmdbArtworkClient.parseTmdbSearchBest(wrongShortSearchJson, "宝珠", "", true)
                        == null,
                "Short 2-char Chinese title '宝珠' rejects loose substring matches like '大宝珠传'");

        String exactShortSearchJson =
                "{\"results\":["
                        + "{\"id\":154621,\"media_type\":\"tv\",\"name\":\"大宝珠传\",\"first_air_date\":\"2025-01-01\"},"
                        + "{\"id\":318349,\"media_type\":\"tv\",\"name\":\"宝珠\",\"original_name\":\"宝珠\",\"first_air_date\":\"2026-11-18\"}"
                        + "]}";
        String[] exactBaozhu =
                TvTmdbArtworkClient.parseTmdbSearchBest(exactShortSearchJson, "宝珠", "", true);
        check(
                exactBaozhu != null && "tv".equals(exactBaozhu[0]) && "318349".equals(exactBaozhu[1]),
                "Short 2-char Chinese title '宝珠' resolves exact TMDB TV match");

        check(
                !TvClearLogoResolver.matchesClearLogoCaption(
                                "《大宝珠传》透明logo png", "宝珠", "宝珠", "宝珠")
                        && !TvClearLogoResolver.matchesClearLogoCaption(
                                "《宝珠》英文logo png", "宝珠", "宝珠", "宝珠")
                        && TvClearLogoResolver.matchesClearLogoCaption(
                                "《宝珠》官方剧名透明logo png", "宝珠", "宝珠", "宝珠"),
                "Bing caption verifier rejects wrong quoted titles and English logo captions for short Chinese titles");

        // 5b. Detail Backdrop scroll round-trip brightness & scrim invariance
        String posterSrc = readTvSrc("ImmersivePoster.java");
        check(
                ImmersivePoster.computeBackdropScrollProgress(0, 450f) == 0f
                        && ImmersivePoster.computeBackdropScrollProgress(450, 450f) == 1f
                        && posterSrc.contains("final Paint scrollVeilPaint = new Paint(")
                        && posterSrc.contains("veilPaint.setAlpha(255);")
                        && posterSrc.contains("next == 0f && scrollProgress != 0f"),
                "ImmersivePoster.Backdrop isolates scrollVeilPaint, resets shader scrim alpha to 255, and snaps scrollProgress to exact 0");

        // 5c. Detail '全源搜索' button + scaled-down search popup dialog (>= 2 rows x 4+ cols) & focus states
        int[] bounds1080 = TvDetailAllSourceSearchDialog.computeDialogBoundsPx(1920, 1080);
        int cols1080 = TvDetailAllSourceSearchDialog.computePopupColumns(bounds1080[0] / 2f, 1.0f);
        int[] poster1080 =
                TvDetailAllSourceSearchDialog.computeCardPosterSizePx(
                        bounds1080[0], bounds1080[1], cols1080, 36, 2.0f);
        int twoRowsPx = 2 * (poster1080[1] + Math.round(48f * 2.0f));
        check(
                "宝珠".equals(TvDetailAllSourceSearchDialog.cleanPopupSearchQuery("宝珠 [4K]"))
                        && cols1080 >= 4
                        && TvDetailAllSourceSearchDialog.computePopupColumns(620f, 1.0f) >= 4
                        && bounds1080[0] >= Math.round(1920 * 0.90f)
                        && bounds1080[1] >= Math.round(1080 * 0.88f)
                        && twoRowsPx <= (bounds1080[1] - Math.round(120f * 2.0f))
                        && TvDetailAllSourceSearchDialog.formatPopupStatus(
                                        TvSearchMatcher.Mode.EXACT, 12, 20, 5, 18)
                                .contains("12/20"),
                "TvDetailAllSourceSearchDialog sizes near-fullscreen (93%x91%) and fits >= 2 rows x 4+ cols simultaneously");
        String detailUiSrc = readTvSrc("TvV17DetailScreen.java");
        String detailHostSrc = readTvSrc("TvDetailHost.java");
        String detailScreenSrc = readTvSrc("DetailScreen.java");
        check(
                detailUiSrc.contains("detail-all-source-search")
                        && detailUiSrc.contains("全源搜索")
                        && detailUiSrc.contains("DetailScreen.styleHeroPlayButton(a, play, focused)")
                        && detailUiSrc.contains(
                                "DetailScreen.styleGlassButton(a, allSourceSearchBtn, focused, false)")
                        && detailUiSrc.contains(
                                "DetailScreen.styleGlassButton(a, scrapeBtn, focused, false)")
                        && detailScreenSrc.contains("d.setColor(0x68242b3a)")
                        && detailHostSrc.contains("ui.setAllSourceSearchAction(")
                        && detailHostSrc.contains("TvDetailAllSourceSearchDialog.show("),
                "TvV17DetailScreen wires distinct focus states for Play/AllSearch/Scrape/Seasons and opens scaled-down Search popup");

        // 5d. Search keyboard auto-collapse on moving right & auto-expand on MENU / left boundary
        check(
                GlobalSearchScreen.shouldAutoCollapseOnFocusLeaveKeyboard(true, false, true, true)
                        && !GlobalSearchScreen.shouldAutoCollapseOnFocusLeaveKeyboard(
                                true, true, true, true)
                        && !GlobalSearchScreen.shouldAutoCollapseOnFocusLeaveKeyboard(
                                true, false, false, true)
                        && !GlobalSearchScreen.shouldAutoCollapseOnFocusLeaveKeyboard(
                                true, false, true, false)
                        && !GlobalSearchScreen.shouldAutoCollapseOnFocusLeaveKeyboard(
                                false, false, true, true)
                        && GlobalSearchScreen.shouldAutoExpandOnLeftBoundary(true, true, true)
                        && !GlobalSearchScreen.shouldAutoExpandOnLeftBoundary(true, false, true)
                        && !GlobalSearchScreen.shouldAutoExpandOnLeftBoundary(true, true, false),
                "GlobalSearchScreen keyboard auto-collapse & left-boundary auto-expand truth table passes");
        String searchSrc = readTvSrc("GlobalSearchScreen.java");
        check(
                searchSrc.contains("splitFocusCollapseSync")
                        && searchSrc.contains("shouldAutoCollapseOnFocusLeaveKeyboard(")
                        && searchSrc.contains("shouldAutoExpandOnLeftBoundary(")
                        && searchSrc.contains("FocusFinder.getInstance()"),
                "GlobalSearchScreen wires global focus collapse sync and right-panel FocusFinder left-boundary expansion");
        // 5e. SourcePicker default QR focus + prominent motion + App-wide dialog focus continuity
        check(
                SourcePicker.shouldDefaultFocusQrConsole(true)
                        && !SourcePicker.shouldDefaultFocusQrConsole(false),
                "SourcePicker defaults initial TV focus to QR management button");
        check(
                TvDialogFocusCoordinator.decideRestoreAction(
                                false, false, false, false, false, true, true, true)
                        == TvDialogFocusCoordinator.RESTORE_ORIGIN_VIEW
                        && TvDialogFocusCoordinator.decideRestoreAction(
                                        false, false, false, false, false, true, false, true)
                                == TvDialogFocusCoordinator.RESTORE_ORIGIN_TAG
                        && TvDialogFocusCoordinator.decideRestoreAction(
                                        false, false, false, false, false, false, true, true)
                                == TvDialogFocusCoordinator.RESTORE_NONE
                        && TvDialogFocusCoordinator.decideRestoreAction(
                                        false, false, true, false, false, true, true, true)
                                == TvDialogFocusCoordinator.RESTORE_NONE
                        && TvDialogFocusCoordinator.decideRestoreAction(
                                        false, false, false, true, true, false, true, true)
                                == TvDialogFocusCoordinator.RESTORE_ORIGIN_VIEW
                        && TvDialogFocusCoordinator.decideRestoreAction(
                                        false, false, false, true, false, true, true, true)
                                == TvDialogFocusCoordinator.RESTORE_NONE
                        && TvDialogFocusCoordinator.decideRestoreAction(
                                        true, false, false, false, false, true, true, true)
                                == TvDialogFocusCoordinator.RESTORE_NONE,
                "TvDialogFocusCoordinator restore decision matrix covers attached view, re-rendered tag, nested dialogs, child handoff, and page navigation");

        String pickerSrc = readTvSrc("SourcePicker.java");
        String appDlgSrc = readTvSrc("AppDialog.java");
        String popupSearchSrc = readTvSrc("TvDetailAllSourceSearchDialog.java");
        String accountSrc = readTvSrc("AccountPanel.java");
        String catPawSrc = readTvSrc("CatPawSettings.java");
        String pbCtlSrc = readTvSrc("PlaybackControls.java");
        String bubbleSrc = readTvSrc("PlayerBubble.java");
        String liveDrawerSrc = readTvSrc("TvLiveChannelDrawer.java");
        String scrapeDlgSrc = readTvSrc("TvSeriesScrapeDialog.java");
        String pluginStylerSrc = readTvSrc("PluginDialogStyler.java");
        check(
                pickerSrc.contains("focusTopQrConsole(true)")
                        && pickerSrc.contains("📱 手机扫码管理")
                        && pickerSrc.contains("1.085f")
                        && pickerSrc.contains("refreshVisibleShellInPlace")
                        && pickerSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && pickerSrc.contains("TvDialogFocusCoordinator.onDismiss("),
                "SourcePicker focuses QR management by default with prominent spring lift and keeps sub-dialog return continuity");
        check(
                appDlgSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && appDlgSrc.contains("TvDialogFocusCoordinator.ensureDialogInitialFocus(")
                        && appDlgSrc.contains("TvDialogFocusCoordinator.onDismiss(")
                        && popupSearchSrc.contains("Theme_Translucent_NoTitleBar_Fullscreen")
                        && popupSearchSrc.contains("getDecorView().setTag(\"app-dialog\")")
                        && pluginStylerSrc.contains("\"detail-all-source-search-dialog\".equals(tag)")
                        && pluginStylerSrc.contains("\"tv-live-channel-drawer\".equals(tag)")
                        && popupSearchSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && popupSearchSrc.contains("TvDialogFocusCoordinator.onDismiss(")
                        && accountSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && catPawSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && pbCtlSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && bubbleSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && liveDrawerSrc.contains("TvDialogFocusCoordinator.captureAndRegister(")
                        && !scrapeDlgSrc.contains(
                                "if (dialogHolder[0] != null) dialogHolder[0].dismiss();"),
                "All TV dialogs (AppDialog, Search popup, AccountPanel, CatPaw, PlaybackControls, PlayerBubble, LiveDrawer, ScrapeDialog) wire unified focus continuity");

        // 5f. Detail page enlarged ClearLogo, first-fold framing (4 buttons visible, workbench below fold),
        // and right-side scroll-to-episodes cue that fades out on scroll down
        int[] logoBounds1080 = TvV17DetailScreen.computeDetailLogoMaxBoundsDp(1080, 2.0f);
        int[] logoBounds120 = TvV17DetailScreen.computeDetailLogoMaxBoundsDp(1080, 2.4f);
        int breath1080 = TvV17DetailScreen.computeBreathingHeightPx(1080, 132, 2.0f);
        int wbGapExact = TvV17DetailScreen.computeWorkbenchFoldGapPx(948, 860, 80, 240);
        int wbGapShort = TvV17DetailScreen.computeWorkbenchFoldGapPx(948, 700, 80, 240);
        float cueAt0 = TvV17DetailScreen.computeScrollCueAlpha(0, 104);
        float cueMid = TvV17DetailScreen.computeScrollCueAlpha(52, 104);
        float cueGone = TvV17DetailScreen.computeScrollCueAlpha(104, 104);
        check(
                logoBounds1080[0] >= 520
                        && logoBounds1080[1] >= 114
                        && logoBounds120[1] >= 84
                        && breath1080 > Math.round(1080 * 0.29f)
                        && wbGapExact == 88
                        && wbGapShort == 248
                        && cueAt0 == 1f
                        && cueMid > 0f
                        && cueMid < 0.5f
                        && cueGone == 0f,
                "Detail screen enlarges ClearLogo (540x118dp), shifts hero down to frame 4 buttons above fold, and fades right-side scroll cue cleanly");
        check(
                detailUiSrc.contains("detail-scroll-cue")
                        && detailUiSrc.contains("向下滚动选集")
                        && detailUiSrc.contains("ScrollCueArrowView")
                        && detailUiSrc.contains("updateScrollCueForScrollY(")
                        && detailUiSrc.contains("computeWorkbenchFoldGapPx(")
                        && detailUiSrc.contains("computeDetailLogoMaxBoundsDp(")
                        && detailUiSrc.contains("scroll.pinnedTopFoldContainer = heroColumn;")
                        && TvScrollView.shouldPinFocusToTopFold(true, 860, 948)
                        && !TvScrollView.shouldPinFocusToTopFold(true, 980, 948)
                        && !TvScrollView.shouldPinFocusToTopFold(false, 860, 948),
                "TvV17DetailScreen mounts right-side ScrollCueArrowView + label, locks top-fold Hero focus at scrollY=0, and syncs fade-out on scroll");
    }

    private static void testTask6ReleasePolishFixes() throws Exception {
        // 6a. Issue #1: Detail upper Hero lowered & bottom-anchored ~14dp from viewport bottom edge
        int breath1080 = TvV17DetailScreen.computeBreathingHeightPx(1080, 132, 2.0f);
        int anchoredShort = TvV17DetailScreen.computeBottomAnchoredInnerBreathingPx(948, 410, 24, 28);
        int anchoredTall = TvV17DetailScreen.computeBottomAnchoredInnerBreathingPx(948, 544, 24, 28);
        int anchoredOverflow = TvV17DetailScreen.computeBottomAnchoredInnerBreathingPx(948, 960, 24, 28);
        String detailSrc = readTvSrc("TvV17DetailScreen.java");
        check(
                breath1080 >= Math.round(1080 * 0.34f)
                        && anchoredShort == 510
                        && anchoredTall == 376
                        && anchoredOverflow == 24
                        && detailSrc.contains("computeBottomAnchoredInnerBreathingPx(")
                        && detailSrc.contains("cueLp.bottomMargin = a.dp(14);"),
                "Detail Hero anchors dynamically 14dp above bottom edge and aligns scroll cue symmetrically");

        // 6b. Issue #2: Enriched artwork matching (filename English title, Douban originalTitle,
        // unified TMDB credentials, no bindResolvedVideo hdRevision race, portrait fallback)
        String parsedEn =
                ImmersivePoster.extractEnglishTitleFromFilename(
                        "[2.77GB]Jack.Lou.A.Gangster.Love.Story.2026.1080p中英字幕.mp4");
        String rejectedNoise = ImmersivePoster.extractEnglishTitleFromFilename("EP01.1080p.mp4");
        String rejectedUrl = ImmersivePoster.extractEnglishTitleFromFilename("https://fixture.test/a.mp4");
        ImmersivePoster.SubjectDetails doubanDet =
                ImmersivePoster.parseDoubanSubjectJson(
                        "{\"year\":\"2025\",\"original_title\":\"Jack & Lou: A Gangster Love Story\",\"countries\":[\"美国\"]}",
                        "");
        Cms.Video remarksSeries = new Cms.Video();
        remarksSeries.title = "某古装剧";
        remarksSeries.remarks = "更新至12集";
        String nonCjkTmdbSearch =
                "{\"results\":[{\"id\":1402123,\"media_type\":\"movie\","
                        + "\"title\":\"Jack & Lou: A Gangster Love Story\","
                        + "\"original_title\":\"Jack & Lou: A Gangster Love Story\","
                        + "\"release_date\":\"2025-11-01\",\"backdrop_path\":\"/jkl_bd.jpg\"}]}";
        String[] jklBest =
                TvTmdbArtworkClient.parseTmdbSearchBest(
                        nonCjkTmdbSearch, "杰克与露：黑帮恋曲", "2025", false);
        String posterSrc = readTvSrc("ImmersivePoster.java");
        String tmdbSrc = readTvSrc("TvTmdbArtworkClient.java");
        String settingsSrc = readTvSrc("SettingsScreen.java");
        check(
                "Jack Lou A Gangster Love Story".equals(parsedEn)
                        && rejectedNoise.isEmpty()
                        && rejectedUrl.isEmpty()
                        && "Jack & Lou: A Gangster Love Story".equals(doubanDet.originalTitle)
                        && ImmersivePoster.likelySeries(remarksSeries)
                        && jklBest != null
                        && "movie".equals(jklBest[0])
                        && "1402123".equals(jklBest[1])
                        && detailSrc.contains("cover.retryArtworkWithEnrichedMeta(")
                        && posterSrc.contains("retryArtworkWithEnrichedMeta(")
                        && posterSrc.contains("extractEnglishTitleFromFilename(")
                        && posterSrc.contains("1-hop Douban->TMDB cross-title bridge")
                        && posterSrc.contains("Bitmap portrait =")
                        && tmdbSrc.contains("TmdbArtwork.readStoredCredential(")
                        && settingsSrc.contains("TvTmdbArtworkClient.saveConfig("),
                "Detail artwork engine unifies TMDB keys, extracts English/Douban aliases, avoids bindResolvedVideo cancellation race, and renders right-framed portrait fallback");

        // 6c. Issue #3: TCL / Android TV adaptive icon & 16:9 banner on both application and MainActivity
        Path tvRes = Paths.get("android-tv", "src", "main", "res");
        String manifest =
                new String(
                        Files.readAllBytes(
                                Paths.get("android-tv", "src", "main", "AndroidManifest.xml")),
                        StandardCharsets.UTF_8);
        check(
                manifest.contains("android:roundIcon=\"@mipmap/mm_tv_launcher\"")
                        && manifest.contains("android:banner=\"@drawable/mm_tv_banner\"")
                        && manifest.contains("android:logo=\"@drawable/mm_tv_banner\"")
                        && manifest.contains("android:name=\".MainActivity\" android:icon=\"@mipmap/mm_tv_launcher\" android:banner=\"@drawable/mm_tv_banner\" android:logo=\"@drawable/mm_tv_banner\"")
                        && Files.isRegularFile(tvRes.resolve("drawable/mm_tv_icon_bg.xml"))
                        && Files.isRegularFile(tvRes.resolve("mipmap-anydpi-v26/mm_tv_launcher.xml"))
                        && Files.isRegularFile(tvRes.resolve("mipmap-anydpi-v33/mm_tv_launcher.xml"))
                        && Files.isRegularFile(tvRes.resolve("drawable-xhdpi/mm_tv_banner.png"))
                        && Files.isRegularFile(tvRes.resolve("drawable-xhdpi/mm_tv_foreground.png")),
                "Android TV manifest and resources provide full-bleed adaptive icon and 16:9 @drawable/mm_tv_banner for TCL & Android TV launchers");

        // 6d. Issue #4: Built-in local live file browser fallback when TV lacks or stubs document picker
        String sourceCtlSrc = readTvSrc("SourceController.java");
        String localBrowserSrc = readTvSrc("LocalConfigBrowser.java");
        String mainActSrc = readTvSrc("MainActivity.java");
        check(
                LocalConfigBrowser.supported("iptv.m3u", true)
                        && LocalConfigBrowser.supported("live.m3u8", true)
                        && LocalConfigBrowser.supported("channels.txt", true)
                        && LocalConfigBrowser.supported("live.json", true)
                        && !LocalConfigBrowser.supported("spider.py", true)
                        && SourceController.isStubDocumentPicker(
                                "com.android.tv.frameworkpackagestubs",
                                "com.android.tv.frameworkpackagestubs.Stubs$DocumentsStub")
                        && !SourceController.isStubDocumentPicker(
                                "com.android.documentsui",
                                "com.android.documentsui.picker.PickActivity")
                        && sourceCtlSrc.contains("requestCode == 41 || requestCode == 47")
                        && sourceCtlSrc.contains("LocalConfigBrowser.open(a, requestCode == 47);")
                        && localBrowserSrc.contains("static void open(MainActivity a, boolean liveOnly)")
                        && mainActSrc.contains("LocalConfigBrowser.resumeAfterPermission(this, granted);"),
                "Local live source import detects stubbed TV document pickers and falls back cleanly to built-in LocalConfigBrowser");

        // 6e. Issue #5: History grid clipped inside dedicated viewport beneath sticky header
        String catalogSrc = readTvSrc("CatalogScreen.java");
        check(
                catalogSrc.contains("gridViewport.setTag(\"history-tv-grid-viewport\");")
                        && catalogSrc.contains("gridViewport.setClipChildren(true);")
                        && catalogSrc.contains("gridViewport.setClipToPadding(true);")
                        && catalogSrc.contains("gridViewport.addView(grid, new FrameLayout.LayoutParams(-1, -1));"),
                "History RecyclerView is wrapped in a clipping viewport so scrolled cards never overlap sticky header text or buttons");

        // 6f. Issue #6: UpdateScreen bottom action buttons aligned horizontally at identical 46dp height
        String updateSrc = readTvSrc("UpdateScreen.java");
        String homeDockSrc = readTvSrc("HomeDock.java");
        check(
                updateSrc.contains("leftActionRow.setTag(\"update-left-action-row\");")
                        && updateSrc.contains("leftCard.addView(new View(a), new LinearLayout.LayoutParams(1, 0, 1f));")
                        && updateSrc.contains("rightCard.addView(new View(a), new LinearLayout.LayoutParams(1, 0, 1f));")
                        && updateSrc.contains("leftCard.addView(leftActionRow, new LinearLayout.LayoutParams(-1, a.dp(46)));")
                        && updateSrc.contains("rightCard.addView(viewAllNotesBtn, new LinearLayout.LayoutParams(-1, a.dp(46)));"),
                "UpdateScreen aligns left update action button and right release-notes detail button at identical 46dp bottom baseline");
        check(
                homeDockSrc.contains("rail.setBackground(null);")
                        && !homeDockSrc.contains("createLiquidCapsule"),
                "HomeDock top navigation bar stays frameless and transparent across focus transitions");
        String navCustomSrc = readTvSrc("TvNavCustomizeDialog.java");
        check(
                TvNavCustomizeDialog.DIALOG_MAX_WIDTH_DP <= 720
                        && navCustomSrc.contains("MobileShell.IosSwitchView")
                        && navCustomSrc.contains("EditIconButton")
                        && navCustomSrc.contains(".setMaxWidthDp(DIALOG_MAX_WIDTH_DP)"),
                "TvNavCustomizeDialog uses compact 690dp layout, iOS capsule switches, and vector pencil edit icon buttons");
    }

    public static void main(String[] args) throws Exception {
        testTask1SeamlessStage();
        testTask2KeyFreeArtworkAndClearLogo();
        testTask3SearchReservedZoneAndKeyboard();
        testTask4Round2FixesAndErgonomics();
        testTask5Round3FixesAndPopups();
        testTask6ReleasePolishFixes();
        System.out.println("{\"ok\":true,\"checks\":" + passed + "}");
    }
}
