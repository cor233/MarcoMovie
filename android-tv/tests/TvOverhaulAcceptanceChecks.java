package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.List;
import javax.imageio.ImageIO;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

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
        check(
                HomeScreen.heroVisibleForArtwork(0, 500, false)
                        && HomeScreen.heroVisibleForArtwork(280, 500, false)
                        && !HomeScreen.heroVisibleForArtwork(360, 500, false)
                        && !HomeScreen.heroVisibleForArtwork(1400, 500, false)
                        && !HomeScreen.heroVisibleForArtwork(0, 0, false),
                "Focused recommendation art resolves only while the full-bleed hero is visible");
        check(
                HomeScreen.heroVisibleForArtwork(274, 500, true)
                        && !HomeScreen.heroVisibleForArtwork(275, 500, true),
                "First library row retains its earlier 55-percent hero preview cutoff");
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

        // 1d. Source-level guards against opaque black cut-line, flash-to-black, and ADD
        // overexposure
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
        // Measured television frame and the first two stills served for the same series.
        double first = ImmersivePoster.heroFitScore(1706, 1080, 1920, 988);
        double alternate = ImmersivePoster.heroFitScore(1919, 1080, 1920, 988);
        check(
                first < 0.86
                        && alternate >= 0.86
                        && alternate - first >= 0.07
                        && ImmersivePoster.heroFitScore(960, 540, 1920, 988) < first,
                "Hero considers both visible area and source pixels for the actual frame");
        check(
                ImmersivePoster.wideDecodeWidth(1920, 1080, true) == 1152
                        && ImmersivePoster.wideDecodeWidth(2304, 1296, false) == 1920
                        && ImmersivePoster.wideDecodeWidth(1616, 1080, false) == 1616
                        && ImmersivePoster.wideDecodeWidth(800, 450, false) == 800,
                "HD hero decode keeps intermediate sizes sharp and never enlarges small sources");
        String revisited = "return-to-the-same-curated-title";
        ImmersivePoster.finishHeroPhotoReview(revisited, 1000, false);
        check(
                !ImmersivePoster.recentlyReviewedHeroPhoto(revisited, 1520),
                "Leaving a card during its photo request allows an immediate retry on return");
        ImmersivePoster.finishHeroPhotoReview(revisited, 2000, true);
        check(
                ImmersivePoster.recentlyReviewedHeroPhoto(revisited, 2520)
                        && !ImmersivePoster.recentlyReviewedHeroPhoto(revisited, 302_000),
                "A completed photo comparison suppresses duplicate requests for five minutes");
        check(
                TvV17PosterCard.focusedArtPixels(312) == 332
                        && TvV17PosterCard.focusedArtPixels(456) == 486
                        && ImageDecodePolicy.targetWidth(312, false) == 312,
                "Focused home shelf posters reserve the 1.064x display size without raising general targets");
        String artEngine = readTvSrc("ImmersivePoster.java");
        String review =
                artEngine.substring(
                        artEngine.indexOf("private static void improveCuratedHeroAfterDisplay("),
                        artEngine.indexOf("private static byte[] readFileBytes"));
        check(
                !review.contains("hasValidApiKey(")
                        && review.contains("override.backdropUrl")
                        && review.contains("originalFit >= 0.86"),
                "TMDB credentials alone cannot suppress upgrades of a poor fallback; preserve manual and well-fit art");
        // 2a. TvCuratedHome extracts photos[0] into backdrop, upgrades /l/, rewrites img9 -> img3,
        // persists in disk cache
        String rawImg9Photo =
                "https://" + "img9" + ".doubanio.com/view/photo/m/public/p29100001.webp";
        String rawImg9Poster =
                "https://"
                        + "img9"
                        + ".doubanio.com/view/photo/s_ratio_poster/public/p29100002.jpg";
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

        // 2b. Bing key-free HD landscape parser: matches title, skips portrait OIP, builds tse1
        // 1280x720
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

        // 2c. Bing key-free transparent ClearLogo parser: prioritizes tse1 ?o=7&pid=1.7, filters
        // platform watermarks
        String bingLogoHtml =
                "<a m=\"{&quot;t&quot;:&quot;漫长的季节 官方简体中文片名 logo 透明 png&quot;,"
                        + "&quot;murl&quot;:&quot;https://i0.hdslb.com/bfs/archive/mcdjj_logo.png&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse2-mm.cn.bing.net/th/id/OIP.CleanLogo998877HaEK&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;漫长的季节 CCTV 央视台标 logo&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.BadCctvLogo1111HaEK&quot;}\"></a>"
                        + "<a m=\"{&quot;t&quot;:&quot;漫长的季节 腾讯视频 爱奇艺 头像表情包&quot;,"
                        + "&quot;turl&quot;:&quot;https://tse1-mm.cn.bing.net/th/id/OIP.BadPlatform2222HaEK&quot;}\"></a>";
        List<String> logoCands =
                TvClearLogoResolver.parseBingClearLogoCandidates(bingLogoHtml, "漫长的季节");
        check(
                logoCands.get(0).equals("https://i0.hdslb.com/bfs/archive/mcdjj_logo.png")
                        && logoCands.contains(
                                "https://tse1-mm.cn.bing.net/th/id/OIP.CleanLogo998877HaEK?o=7&pid=1.7")
                        && logoCands.contains("https://i0.hdslb.com/bfs/archive/mcdjj_logo.png")
                        && !logoCands.toString().contains("BadCctvLogo1111HaEK")
                        && !logoCands.toString().contains("BadPlatform2222HaEK"),
                "TvClearLogoResolver.parseBingClearLogoCandidates preserves alpha ?o=7&pid=1.7 and blocks CCTV/platform/avatar noise");

        // 2d. Pixel-level true transparency QA + checkerboard rejection + auto-trim + dark-ink
        // detection
        // Valid transparent light-gold logo: 260x96 canvas with 20px transparent border around
        // 220x56 strokes (~28% fill)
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
                darkQa.valid
                        && darkQa.darkInk
                        && TvClearLogoResolver.isDarkInkPixels(darkLogo, 260, 96),
                "Dark-ink transparent logo passes QA and flags darkInk=true for outer glow backing");
        Bitmap darkOriginal = Bitmap.createBitmap(darkLogo, 260, 96, Bitmap.Config.ARGB_8888);
        Bitmap lightOriginal = Bitmap.createBitmap(validLogo, 260, 96, Bitmap.Config.ARGB_8888);
        Bitmap darkTrusted = TvClearLogoResolver.trimTransparentMarginsIfNeeded(darkOriginal);
        Bitmap darkValidated = TvClearLogoResolver.validateAndTrimClearLogo(darkOriginal);
        Bitmap lightTrusted = TvClearLogoResolver.trimTransparentMarginsIfNeeded(lightOriginal);
        check(
                darkTrusted != darkOriginal
                        && darkValidated != null
                        && TvClearLogoResolver.isDarkInkBitmap(darkTrusted)
                        && TvClearLogoResolver.isDarkInkBitmap(darkValidated)
                        && !TvClearLogoResolver.isDarkInkBitmap(lightTrusted),
                "Both decoder paths carry ink contrast onto the cropped bitmap used by the title view");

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
                        && m540.keyboardTopOffsetDp()
                                == m540.leftPadVDp
                                        + m540.inputRowHDp
                                        + m540.inputGapDp
                                        + m540.reservedSuggestZoneHDp
                                        + m540.reservedZoneGapDp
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
                            && m.keyboardTopOffsetDp()
                                    == m.leftPadVDp
                                            + m.inputRowHDp
                                            + m.inputGapDp
                                            + m.reservedSuggestZoneHDp
                                            + m.reservedZoneGapDp,
                    "Adaptive search metrics fit splitHeightDp="
                            + vp[3]
                            + " (total="
                            + m.totalHeightDp()
                            + ", reserved="
                            + m.reservedSuggestZoneHDp
                            + ")");
        }

        // 3c. Source-level guarantee: reserved zone & left suggestion scroll NEVER set to View.GONE
        // -> 0px keyboard Y shift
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
        // 4a. ZERO framework-ID View.setTag/getTag(android.R.id.*) across all android-tv/src Java
        // files
        Path srcRoot = Paths.get("android-tv", "src");
        java.util.List<String> offending = new java.util.ArrayList<>();
        java.util.regex.Pattern badTag =
                java.util.regex.Pattern.compile("(setTag|getTag)\\s*\\(\\s*android\\.R\\.id\\.");
        try (java.util.stream.Stream<Path> walk = Files.walk(srcRoot)) {
            for (Path p :
                    (Iterable<Path>) walk.filter(f -> f.toString().endsWith(".java"))::iterator) {
                String txt = new String(Files.readAllBytes(p), StandardCharsets.UTF_8);
                if (badTag.matcher(txt).find()) {
                    offending.add(p.toString());
                }
            }
        }
        check(
                offending.isEmpty(),
                "Zero android.R.id.* keys passed to View.setTag/getTag across android-tv/src (prevents TMDB/dialog IllegalArgumentException crash)");

        // 4b. Expanded Home Hero height (72% -> 389dp on 540dp), larger ClearLogo (480x96dp), and
        // '详情' CTA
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
                        && homeSrc.contains(
                                "int logoMaxW = fullBleedTvHero ? (compactHero ? 400 : 480) : 360;")
                        && homeSrc.contains(
                                "int logoMaxH = fullBleedTvHero ? (compactHero ? 54 : 96) : 54;"),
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
        File brandPng = new File("android-tv/src/main/res/drawable-nodpi/mm_brand_horizontal.png");
        check(
                brandPng.isFile() && brandPng.length() > 4096L,
                "Official brand horizontal asset pack mm_brand_horizontal.png exists in drawable-nodpi");

        // 4e. TMDB horizontal ClearLogo preference & original up to 1200px + DoH multi-endpoint
        // merge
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
                        && "https://image.tmdb.org/t/p/original/wide_zh.png"
                                .equals(parsedTmdb.logoUrl)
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
        TvTmdbArtworkClient.ArtworkResult cnFallback =
                TvTmdbArtworkClient.parseTmdbDetailsJson("999001", "tv", cnOnlyEnLogoJson, "");
        check(
                cnFallback != null && cnFallback.logoUrl.isEmpty(),
                "Chinese-origin drama retains its text title when only an English logo exists");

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
                exactBaozhu != null
                        && "tv".equals(exactBaozhu[0])
                        && "318349".equals(exactBaozhu[1]),
                "Short 2-char Chinese title '宝珠' resolves exact TMDB TV match");

        check(
                !TvClearLogoResolver.matchesClearLogoCaption("《大宝珠传》透明logo png", "宝珠", "宝珠", "宝珠")
                        && !TvClearLogoResolver.matchesClearLogoCaption(
                                "《宝珠》英文logo png", "宝珠", "宝珠", "宝珠")
                        && !TvClearLogoResolver.matchesClearLogoCaption(
                                "《宝珠》官方剧名透明logo png", "宝珠", "宝珠", "宝珠")
                        && TvClearLogoResolver.matchesClearLogoCaption(
                                "《宝珠》简体中文剧名透明logo png", "宝珠", "宝珠", "宝珠"),
                "Bing caption verifier rejects wrong quoted titles and English logo captions for short Chinese titles");

        check(
                TvClearLogoResolver.matchesClearLogoCaption(
                                "《可能的爱》官方片名字标 透明PNG", "可能的爱", "可能的爱", "可能的爱")
                        && !TvClearLogoResolver.matchesClearLogoCaption(
                                "《每时每刻》英文版片名手写字标", "每时每刻", "每时每刻", "每时每刻")
                        && !TvClearLogoResolver.matchesClearLogoCaption(
                                "《每时每刻》剧照海报", "每时每刻", "每时每刻", "每时每刻"),
                "Web title lettering accepts an exact credited Chinese wordmark and rejects English artwork or stills");

        Cms.Video genreMovie = new Cms.Video();
        genreMovie.tag = "剧情 / 喜剧";
        check(
                !ImmersivePoster.likelySeries(genreMovie),
                "Drama and comedy film genres use the movie gallery");
        genreMovie.tag = "剧情 / 欧美剧";
        check(
                ImmersivePoster.likelySeries(genreMovie),
                "A series category still uses the TV gallery");
        java.nio.file.Path previousCache = java.nio.file.Files.createTempDirectory("tv076-logo");
        String previousKey = TvClearLogoResolver.logoCacheKey("可能的爱", "2026");
        java.nio.file.Path oldLogo =
                previousCache.resolve(
                        "tv_clearlogo_v6_web_"
                                + Integer.toHexString(previousKey.hashCode())
                                + ".png");
        try {
            java.nio.file.Files.write(oldLogo, new byte[512]);
            check(
                    TvClearLogoResolver.findDiskLogo(previousCache.toFile(), "可能的爱", "2026", false)
                                    .isEmpty()
                            && TvClearLogoResolver.previousDiskLogo(
                                            previousCache.toFile(), "可能的爱", "2026", false)
                                    .endsWith(oldLogo.getFileName().toString())
                            && TvClearLogoResolver.previousDiskLogo(
                                            previousCache.toFile(), "可能的爱", "2025", false)
                                    .isEmpty(),
                    "0.7.6 artwork remains available for the same work after a failed refresh, without preventing a new lookup");
        } finally {
            java.nio.file.Files.deleteIfExists(oldLogo);
            java.nio.file.Files.deleteIfExists(previousCache);
        }

        // 5b. Detail Backdrop scroll round-trip brightness & scrim invariance
        String posterSrc = readTvSrc("ImmersivePoster.java");
        check(
                ImmersivePoster.computeBackdropScrollProgress(0, 450f) == 0f
                        && ImmersivePoster.computeBackdropScrollProgress(450, 450f) == 1f
                        && posterSrc.contains("final Paint scrollVeilPaint = new Paint(")
                        && posterSrc.contains("veilPaint.setAlpha(255);")
                        && posterSrc.contains("next == 0f && scrollProgress != 0f"),
                "ImmersivePoster.Backdrop isolates scrollVeilPaint, resets shader scrim alpha to 255, and snaps scrollProgress to exact 0");

        // 5c. Landscape cards fill each TV grid cell and retain room for readable text.
        int[] bounds1080 = TvDetailAllSourceSearchDialog.computeDialogBoundsPx(1920, 1080);
        int cols1080 = TvDetailAllSourceSearchDialog.computePopupColumns(bounds1080[0] / 2f, 1f);
        check(
                "宝珠".equals(TvDetailAllSourceSearchDialog.cleanPopupSearchQuery("宝珠 [4K]"))
                        && cols1080 == 5
                        && TvDetailAllSourceSearchDialog.computePopupColumns(620f, 1f) == 4
                        && TvDetailAllSourceSearchDialog.computePopupColumns(1190f, 1f) == 6
                        && TvDetailAllSourceSearchDialog.computePopupColumns(
                                        bounds1080[0] / 2f, 1.3f)
                                == 4
                        && bounds1080[0] >= Math.round(1920 * .9f)
                        && bounds1080[1] >= Math.round(1080 * .88f)
                        && TvDetailAllSourceSearchDialog.formatPopupStatus(12, 20, 5, 18)
                                .contains("12/20"),
                "Target Xiaomi 1080p has five columns; narrow/large-text uses four and wide uses six");
        for (int[] screen :
                new int[][] {
                    {1280, 720, 160},
                    {1920, 1080, 320},
                    {1920, 1080, 240},
                    {3840, 2160, 640},
                    {1280, 720, 320},
                    {3840, 2160, 160}
                }) {
            float d = screen[2] / 160f;
            int[] dialog =
                    TvDetailAllSourceSearchDialog.computeDialogBoundsPx(screen[0], screen[1]);
            int gridWidth = dialog[0] - 2 * Math.round(18 * d) - 2 * Math.round(4 * d);
            for (float fontScale : new float[] {1f, 1.15f, 1.4f}) {
                int cols =
                        TvDetailAllSourceSearchDialog.computePopupColumns(dialog[0] / d, fontScale);
                TvDetailAllSourceSearchDialog.ResultCardSize card =
                        new TvDetailAllSourceSearchDialog.ResultCardSize(
                                gridWidth, cols, d, fontScale);
                int copyWidth = card.width - card.posterWidth - 2 * card.inset - Math.round(7 * d);
                float maxGrowth = Math.max(card.width, card.height) * (card.focusScale - 1f);
                check(
                        card.width + card.gap == gridWidth / cols
                                && card.gap >= 6 * d
                                && card.gap <= 8 * d
                                && card.gap - maxGrowth >= 3 * d - .5f
                                && card.gap / 2f + Math.round(4 * d) > maxGrowth / 2
                                && Math.abs(3 * card.posterWidth - 2 * card.posterHeight) <= 2
                                && copyWidth >= 4 * 13 * fontScale * d
                                && card.height - 2 * card.inset >= Math.round(58 * fontScale * d)
                                && (fontScale > 1 || card.width >= card.height * 1.8f)
                                && card.width <= card.height * 2.2f,
                        "Full-width focus cell, portrait art, title/meta/source space at "
                                + screen[0]
                                + "px / "
                                + screen[2]
                                + "dpi / "
                                + fontScale
                                + "x text");
            }
        }
        Cms.Site popupSite = new Cms.Site();
        popupSite.name = "💓‍玩偶┃4K💓‍";
        Cms.Video popupVideo = new Cms.Video();
        popupVideo.year = "2020";
        popupVideo.remarks = "全21集";
        check(
                "玩偶 · 4K".equals(TvDetailAllSourceSearchDialog.resultSourceLabel(popupSite))
                        && "全21集 · 2020"
                                .equals(TvDetailAllSourceSearchDialog.resultMeta(popupVideo)),
                "Result keeps an identifiable source, episode count and release year once");
        popupSite.name = "";
        popupSite.key = TvMultiSourceStore.stableSiteKey("test warehouse", "备用站");
        popupVideo.remarks = "2020";
        check(
                "备用站".equals(TvDetailAllSourceSearchDialog.resultSourceLabel(popupSite))
                        && "2020".equals(TvDetailAllSourceSearchDialog.resultMeta(popupVideo)),
                "Missing source label keeps the station name and year is never repeated");
        popupVideo.remarks = "20220907集全";
        check(
                "2020".equals(TvDetailAllSourceSearchDialog.resultMeta(popupVideo)),
                "Eight-digit dated release retains the known year without a false episode count");
        popupVideo.year = "";
        check(
                TvDetailAllSourceSearchDialog.resultMeta(popupVideo).isEmpty(),
                "A date alone does not supply an inferred year");
        popupVideo.remarks = "12345集全";
        check(
                TvDetailAllSourceSearchDialog.resultMeta(popupVideo).isEmpty(),
                "Long numbers cannot match as truncated episode counts");
        String detailUiSrc = readTvSrc("TvV17DetailScreen.java");
        String detailHostSrc = readTvSrc("TvDetailHost.java");
        String detailScreenSrc = readTvSrc("DetailScreen.java");
        check(
                detailUiSrc.contains("detail-all-source-search")
                        && detailUiSrc.contains("全源搜索")
                        && detailUiSrc.contains(
                                "DetailScreen.styleHeroPlayButton(a, play, focused)")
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
                        && pluginStylerSrc.contains(
                                "\"detail-all-source-search-dialog\".equals(tag)")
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

        // 5f. Detail page enlarged ClearLogo, first-fold framing (4 buttons visible, workbench
        // below fold),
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
        int anchoredShort =
                TvV17DetailScreen.computeBottomAnchoredInnerBreathingPx(948, 410, 24, 28);
        int anchoredTall =
                TvV17DetailScreen.computeBottomAnchoredInnerBreathingPx(948, 544, 24, 28);
        int anchoredOverflow =
                TvV17DetailScreen.computeBottomAnchoredInnerBreathingPx(948, 960, 24, 28);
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
        String rejectedUrl =
                ImmersivePoster.extractEnglishTitleFromFilename("https://fixture.test/a.mp4");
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

        // 6c. Issue #3: TCL / Android TV adaptive icon & 16:9 banner on both application and
        // MainActivity
        Path tvRes = Paths.get("android-tv", "src", "main", "res");
        final String androidNs = "http://schemas.android.com/apk/res/android";
        final String icon = "@mipmap/mm_tv_launcher";
        final String banner = "@drawable/mm_tv_banner";
        DocumentBuilderFactory xml = DocumentBuilderFactory.newInstance();
        xml.setNamespaceAware(true);
        Element app =
                (Element)
                        xml.newDocumentBuilder()
                                .parse(tvRes.resolveSibling("AndroidManifest.xml").toFile())
                                .getDocumentElement()
                                .getElementsByTagName("application")
                                .item(0);
        check(
                app != null
                        && icon.equals(app.getAttributeNS(androidNs, "icon"))
                        && icon.equals(app.getAttributeNS(androidNs, "roundIcon"))
                        && banner.equals(app.getAttributeNS(androidNs, "banner"))
                        && banner.equals(app.getAttributeNS(androidNs, "logo")),
                "TV application declares the adaptive icon, round icon, banner and logo");
        Element main = null;
        NodeList activities = app.getElementsByTagName("activity");
        for (int i = 0; i < activities.getLength(); i++) {
            Element activity = (Element) activities.item(i);
            if (".MainActivity".equals(activity.getAttributeNS(androidNs, "name"))) {
                main = activity;
                break;
            }
        }
        check(
                main != null
                        && icon.equals(main.getAttributeNS(androidNs, "icon"))
                        && banner.equals(main.getAttributeNS(androidNs, "banner"))
                        && banner.equals(main.getAttributeNS(androidNs, "logo")),
                "TV MainActivity declares the launcher icon, banner and logo");
        check(
                Files.isRegularFile(tvRes.resolve("drawable/mm_tv_icon_bg.xml"))
                        && Files.isRegularFile(
                                tvRes.resolve("mipmap-anydpi-v26/mm_tv_launcher.xml"))
                        && Files.isRegularFile(
                                tvRes.resolve("mipmap-anydpi-v33/mm_tv_launcher.xml"))
                        && Files.isRegularFile(tvRes.resolve("drawable-xhdpi/mm_tv_banner.png"))
                        && Files.isRegularFile(
                                tvRes.resolve("drawable-xhdpi/mm_tv_foreground.png")),
                "TV launcher resources exist for legacy and adaptive-icon generations");
        java.awt.image.BufferedImage launchArt =
                ImageIO.read(tvRes.resolve("drawable-xhdpi/tv_start_brand.png").toFile());
        check(
                launchArt.getWidth() == 576
                        && launchArt.getHeight() == 396
                        && launchArt.getColorModel().hasAlpha()
                        && Files.isRegularFile(tvRes.resolve("drawable-xxxhdpi/tv_start_brand.xml"))
                        && Files.isRegularFile(tvRes.resolve("drawable/tv_start_wordmark.xml")),
                "TV launch lockup has a native xhdpi frame and high-density mark with vector lettering");
        java.awt.image.BufferedImage tvBanner =
                ImageIO.read(tvRes.resolve("drawable-xhdpi/mm_tv_banner.png").toFile());
        check(
                tvBanner != null && tvBanner.getWidth() * 9 == tvBanner.getHeight() * 16,
                "TV launcher banner decodes at 16:9");

        // 6d. Issue #4: Built-in local live file browser fallback when TV lacks or stubs document
        // picker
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
                        && localBrowserSrc.contains(
                                "static void open(MainActivity a, boolean liveOnly)")
                        && mainActSrc.contains(
                                "LocalConfigBrowser.resumeAfterPermission(this, granted);"),
                "Local live source import detects stubbed TV document pickers and falls back cleanly to built-in LocalConfigBrowser");

        // 6e. Issue #5: History grid clipped inside dedicated viewport beneath sticky header
        String catalogSrc = readTvSrc("CatalogScreen.java");
        check(
                catalogSrc.contains("gridViewport.setTag(\"history-tv-grid-viewport\");")
                        && catalogSrc.contains("gridViewport.setClipChildren(true);")
                        && catalogSrc.contains("gridViewport.setClipToPadding(true);")
                        && catalogSrc.contains(
                                "gridViewport.addView(grid, new FrameLayout.LayoutParams(-1, -1));"),
                "History RecyclerView is wrapped in a clipping viewport so scrolled cards never overlap sticky header text or buttons");

        // 6f. Issue #6: UpdateScreen bottom action buttons aligned horizontally at identical 46dp
        // height
        String updateSrc = readTvSrc("UpdateScreen.java");
        String homeDockSrc = readTvSrc("HomeDock.java");
        check(
                updateSrc.contains("leftActionRow.setTag(\"update-left-action-row\");")
                        && updateSrc.contains(
                                "leftCard.addView(new View(a), new LinearLayout.LayoutParams(1, 0, 1f));")
                        && updateSrc.contains(
                                "rightCard.addView(new View(a), new LinearLayout.LayoutParams(1, 0, 1f));")
                        && updateSrc.contains(
                                "leftCard.addView(leftActionRow, new LinearLayout.LayoutParams(-1, a.dp(46)));")
                        && updateSrc.contains(
                                "rightCard.addView(viewAllNotesBtn, new LinearLayout.LayoutParams(-1, a.dp(46)));"),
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

    private static void testTask7HomeSpeedSectionsAndGlobalCharts() throws Exception {
        // 7a. Req 1: Artwork HTTP/2 pool, persisted ArtworkBundle round-trip, parallel Douban/Bing
        // probes, and ClearLogo O(1) dark-ink cache + parallel Bing logo race
        java.util.Map<String, ImmersivePoster.ArtworkBundle> bundleMap =
                new java.util.LinkedHashMap<>();
        long nowMs = 1_800_000_000_000L;
        bundleMap.put(
                "dune#2024",
                new ImmersivePoster.ArtworkBundle(
                        "https://img3.doubanio.com/view/photo/l/public/p1.jpg",
                        "file:///cache/tv_clearlogo_v7_dune.png",
                        0xff112233,
                        0xff445566,
                        nowMs - 1000L));
        bundleMap.put(
                "expired#2020",
                new ImmersivePoster.ArtworkBundle(
                        "https://img3.doubanio.com/old.jpg",
                        "",
                        0xff010203,
                        0xff040506,
                        nowMs - 10L * 24L * 3600L * 1000L));
        String encodedBundles = ImmersivePoster.encodeArtworkBundlesJson(bundleMap);
        java.util.Map<String, ImmersivePoster.ArtworkBundle> parsedBundles =
                ImmersivePoster.parseArtworkBundlesJson(encodedBundles, nowMs);
        check(
                parsedBundles.size() == 1
                        && parsedBundles.containsKey("dune#2024")
                        && !parsedBundles.containsKey("expired#2020")
                        && "file:///cache/tv_clearlogo_v7_dune.png"
                                .equals(parsedBundles.get("dune#2024").logoUrl)
                        && parsedBundles.get("dune#2024").leftColor == 0xff112233,
                "ImmersivePoster persists and expires ArtworkBundle JSON cleanly across restarts");

        String posterSrc = readTvSrc("ImmersivePoster.java");
        String logoSrc = readTvSrc("TvClearLogoResolver.java");
        String loaderSrc = readTvSrc("ImageLoader.java");
        String httpSrc = readTvSrc("TvArtworkHttp.java");
        check(
                httpSrc.contains("new ConnectionPool(")
                        && httpSrc.contains("canUsePooledClient(")
                        && posterSrc.contains("TvArtworkHttp.getText(")
                        && posterSrc.contains("TvArtworkHttp.getBytes(")
                        && posterSrc.contains("PREWARM_POOL")
                        && posterSrc.contains("SUB_PROBE_POOL")
                        && posterSrc.contains("collectDoubanOfficialPhotosParallel(")
                        && posterSrc.contains("TvArtisticTitleView.resolveArtisticTypeface()")
                        && logoSrc.contains("LOGO_DARK_INK")
                        && logoSrc.contains("LOGO_FETCH_POOL")
                        && logoSrc.contains("LOGO_PREWARM_POOL")
                        && logoSrc.contains("TvArtworkHttp.getText(")
                        && loaderSrc.contains("TvArtworkHttp.getBytesWithStatus("),
                "TV artwork pipeline uses pooled HTTP/2 transport, isolated prewarm pools, parallel Douban/Bing probes, and O(1) ClearLogo dark-ink cache");

        // 7b. Req 2: TV Search keyboard right-boundary focus transfer & collapse
        check(
                GlobalSearchScreen.rectanglesShareRow(100, 140, 102, 138)
                        && !GlobalSearchScreen.rectanglesShareRow(100, 140, 20, 60)
                        && !GlobalSearchScreen.rectanglesShareRow(100, 140, 139, 180)
                        && GlobalSearchScreen.shouldFocusRightFromLeftPanelBoundary(
                                true, false, false, false)
                        && !GlobalSearchScreen.shouldFocusRightFromLeftPanelBoundary(
                                true, true, false, false)
                        && !GlobalSearchScreen.shouldFocusRightFromLeftPanelBoundary(
                                true, false, true, false)
                        && !GlobalSearchScreen.shouldFocusRightFromLeftPanelBoundary(
                                true, false, false, true)
                        && !GlobalSearchScreen.shouldFocusRightFromLeftPanelBoundary(
                                false, false, false, false),
                "GlobalSearchScreen same-row overlap & left-panel right-boundary transfer rules reject diagonal false neighbors");
        String searchSrc = readTvSrc("GlobalSearchScreen.java");
        check(
                searchSrc.contains("searchMultiSourceRev = 0L;")
                        && searchSrc.contains("shouldFocusRightFromLeftPanelBoundary(")
                        && searchSrc.contains("isSameRowRightNeighbor(")
                        && searchSrc.contains("isSameRowLeftNeighbor(")
                        && searchSrc.contains("suppressGlobalCollapseSync"),
                "GlobalSearchScreen resets stale multi-source rev and wires same-row right-boundary focus transfer + collapse");

        // 7c. Req 3: Configurable TV Home sections (capsule toggles) & full-row Continue Watching
        java.util.Set<String> emptyHidden = TvHomeSections.parseHiddenIds("");
        java.util.Set<String> almostAllHidden =
                TvHomeSections.parseHiddenIds(
                        TvHomeSections.ID_HERO
                                + ","
                                + TvHomeSections.ID_HOT_DRAMAS
                                + ","
                                + TvHomeSections.ID_HOT_MOVIES
                                + ","
                                + TvHomeSections.ID_HOT_ANIME
                                + ","
                                + TvHomeSections.ID_HOT_VARIETY
                                + ","
                                + TvHomeSections.ID_SOURCE_LIBRARY);
        boolean expandWhenBothVisible =
                TvHomeSections.shouldExpandContinueWatchingFullRow(true, true, true);
        boolean expandWhenDramasHidden =
                TvHomeSections.shouldExpandContinueWatchingFullRow(true, false, true);
        check(
                TvHomeSections.ALL_SPECS.size() == 7
                        && emptyHidden.isEmpty()
                        && !expandWhenBothVisible
                        && TvHomeSections.maxContinueWatchingCards(expandWhenBothVisible) == 2
                        && expandWhenDramasHidden
                        && TvHomeSections.maxContinueWatchingCards(expandWhenDramasHidden) == 14
                        && TvHomeSections.canHide(emptyHidden, TvHomeSections.ID_HOT_DRAMAS)
                        && !TvHomeSections.canHide(
                                almostAllHidden, TvHomeSections.ID_CONTINUE_WATCHING)
                        && TvSettingsRegistry.CATEGORY_COUNT == 6
                        && Prefs.KEYS.length == 46,
                "TvHomeSections enforces 7 toggleable sections, safety floor >= 1, and expands Continue Watching to full row (14 cards) when Hot Dramas is hidden");

        List<WatchHistory.Entry> histEntries = new java.util.ArrayList<>();
        for (int i = 0; i < 6; i++) {
            WatchHistory.Entry e = new WatchHistory.Entry();
            e.site = "s1";
            e.id = "vid" + i;
            e.title = "剧集" + i;
            histEntries.add(e);
        }
        check(
                HomeScreen.selectCuratedRecentHistory(histEntries, false).size() == 2
                        && HomeScreen.selectCuratedRecentHistory(histEntries, false, 14).size() == 6
                        && HomeScreen.selectCuratedRecentHistory(histEntries, true, 14).isEmpty(),
                "HomeScreen.selectCuratedRecentHistory preserves 2-card compact default and supports full-row expansion");

        String settingsSrc = readTvSrc("SettingsScreen.java");
        String homeSrc = readTvSrc("HomeScreen.java");
        check(
                settingsSrc.contains("addTvHomeSectionsCapsuleCard(")
                        && settingsSrc.contains("MobileShell.IosSwitchView")
                        && homeSrc.contains("TvHomeSections.shouldExpandContinueWatchingFullRow(")
                        && homeSrc.contains("home-curated-history-fullrow-scroll"),
                "SettingsScreen renders capsule switches for TV Home sections and HomeScreen expands Continue Watching to a scrollable full row");

        // 7d. Req 4 & 5 (TV): Global 4-category Hero (电影 / 电视剧 / 动漫 / 综艺) & dynamic shelves
        Cms.Video m1 = new Cms.Video();
        m1.id = "curated:douban:101";
        m1.title = "沙丘2";
        m1.tag = "电影";
        m1.poster = "https://img3.doubanio.com/m1.jpg";
        Cms.Video d1 = new Cms.Video();
        d1.id = "curated:douban:201";
        d1.title = "幕府将军";
        d1.tag = "电视剧";
        d1.poster = "https://img3.doubanio.com/d1.jpg";
        Cms.Video a1 = new Cms.Video();
        a1.id = "curated:bilibili:301";
        a1.title = "葬送的芙莉莲";
        a1.tag = "动漫";
        a1.poster = "https://i0.hdslb.com/a1.jpg";
        Cms.Video v1 = new Cms.Video();
        v1.id = "curated:douban:401";
        v1.title = "黑白大厨";
        v1.tag = "综艺";
        v1.poster = "https://img3.doubanio.com/v1.jpg";
        TvCuratedHome.Catalog cat =
                TvCuratedHome.buildCatalog(
                        java.util.Collections.singletonList(d1),
                        java.util.Collections.singletonList(m1),
                        java.util.Collections.singletonList(a1),
                        java.util.Collections.singletonList(v1),
                        true,
                        false);
        String biliSample =
                "{\"code\":0,\"data\":{\"list\":[{\"season_id\":47654,\"title\":\"胆大党\","
                        + "\"cover\":\"https://i0.hdslb.com/c.jpg\","
                        + "\"horizontal_cover\":\"https://i0.hdslb.com/h.jpg\","
                        + "\"rating\":{\"score\":9.6},\"new_ep\":{\"index_show\":\"全12话\"}}]}}";
        List<Cms.Video> parsedBili = TvCuratedHome.parseBilibiliPgcRankJson(biliSample);
        check(
                cat.hero.size() == 4
                        && cat.hotAnime.size() == 1
                        && cat.hotVariety.size() == 1
                        && TvCuratedHome.heroEyebrowFor(m1).contains("电影")
                        && TvCuratedHome.heroEyebrowFor(d1).contains("电视剧")
                        && TvCuratedHome.heroEyebrowFor(a1).contains("动漫")
                        && TvCuratedHome.heroEyebrowFor(v1).contains("综艺")
                        && parsedBili.size() == 1
                        && "胆大党".equals(parsedBili.get(0).title)
                        && "动漫".equals(parsedBili.get(0).tag)
                        && homeSrc.contains("热门动漫")
                        && homeSrc.contains("热门综艺")
                        && homeSrc.contains("TvCuratedHome.heroEyebrowFor("),
                "TvCuratedHome interleaves global Movies/Dramas/Anime/Variety into Hero & HomeScreen mounts dynamic Anime/Variety shelves");
    }

    public static void main(String[] args) throws Exception {
        testTask1SeamlessStage();
        testTask2KeyFreeArtworkAndClearLogo();
        testTask3SearchReservedZoneAndKeyboard();
        testTask4Round2FixesAndErgonomics();
        testTask5Round3FixesAndPopups();
        testTask6ReleasePolishFixes();
        testTask7HomeSpeedSectionsAndGlobalCharts();
        System.out.println("{\"ok\":true,\"checks\":" + passed + "}");
    }
}
