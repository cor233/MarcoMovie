package com.pilipala.marcomovie;

import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.Collections;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Pure-JVM regression & quality verification suite for Android Mobile ClearLogo QA, optical
 * adaptation, TMDB language/identity scoring, warm-cache zero-network behavior, stale-token
 * protection, backdrop ambient-extension geometry, and static guardrails.
 */
public final class MobileArtworkClearLogoChecks {
    private static int passed;

    private static void check(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("FAILED: " + label);
        }
        passed++;
        System.out.println("PASS " + label);
    }

    /** Synthesizes a clean transparent PNG buffer with realistic letter-like vertical/horizontal strokes. */
    private static int[] makeClearLogoBuffer(
            int canvasW, int canvasH, int left, int top, int boxW, int boxH, int inkArgb) {
        int[] px = new int[canvasW * canvasH];
        int right = left + boxW;
        int bottom = top + boxH;
        // Draw stylized letter glyphs inside [left..right) x [top..bottom) (~32% stroke fill)
        int glyphCount = Math.max(2, boxW / Math.max(12, boxH));
        int cellW = Math.max(6, boxW / glyphCount);
        int stroke = Math.max(3, Math.min(cellW / 4, boxH / 5));
        for (int g = 0; g < glyphCount; g++) {
            int gx0 = left + g * cellW + 2;
            int gx1 = Math.min(right, left + (g + 1) * cellW - 2);
            if (gx1 <= gx0 + stroke) continue;
            // Top bar, middle bar, left stem, right stem -> crisp glyph silhouette
            fillRect(px, canvasW, canvasH, gx0, top, gx1, top + stroke, inkArgb);
            fillRect(
                    px,
                    canvasW,
                    canvasH,
                    gx0,
                    top + (boxH - stroke) / 2,
                    gx1,
                    top + (boxH + stroke) / 2,
                    inkArgb);
            fillRect(px, canvasW, canvasH, gx0, top, gx0 + stroke, bottom, inkArgb);
            if (g % 2 == 0) {
                fillRect(px, canvasW, canvasH, gx1 - stroke, top, gx1, bottom, inkArgb);
            } else {
                fillRect(px, canvasW, canvasH, gx0, bottom - stroke, gx1, bottom, inkArgb);
            }
        }
        // Ensure exact bounding corners of glyph box are touched on left/right/top/bottom
        fillRect(px, canvasW, canvasH, left, top, left + stroke, top + stroke, inkArgb);
        fillRect(px, canvasW, canvasH, right - stroke, bottom - stroke, right, bottom, inkArgb);
        return px;
    }

    private static void fillRect(int[] px, int w, int h, int x0, int y0, int x1, int y1, int argb) {
        int sx0 = Math.max(0, x0);
        int sy0 = Math.max(0, y0);
        int sx1 = Math.min(w, x1);
        int sy1 = Math.min(h, y1);
        for (int y = sy0; y < sy1; y++) {
            int row = y * w;
            for (int x = sx0; x < sx1; x++) {
                px[row + x] = argb;
            }
        }
    }

    private static void testPixelQaAndTrimming() {
        // 1. Valid transparent PNG with margins -> accepted + tight trim + 2px safety pad
        int[] valid = makeClearLogoBuffer(360, 140, 60, 40, 220, 60, 0xFFF4EFE2);
        MobileClearLogoAudit.AuditResult res =
                MobileClearLogoAudit.inspectPixels(valid, 360, 140, true);
        check(
                res.accepted
                        && res.reason.isEmpty()
                        && res.trimLeft == 58
                        && res.trimTop == 38
                        && res.trimRight == 282
                        && res.trimBottom == 102
                        && res.trimmedWidth == 224
                        && res.trimmedHeight == 64
                        && res.trimmedAspect > 3.4f
                        && res.trimmedAspect < 3.6f
                        && res.borderTransparentRatio >= 0.99f
                        && res.visibleStrokeRatio >= 0.04f
                        && res.visibleStrokeRatio <= 0.85f
                        && res.opticalTreatment == MobileClearLogoAudit.TREATMENT_STANDARD,
                "QA 1: valid transparent PNG passes strict audit with exact +2px trimmed bounds");

        // 2. Too small rejected
        MobileClearLogoAudit.AuditResult small =
                MobileClearLogoAudit.inspectPixels(new int[30 * 12], 30, 12, false);
        check(
                !small.accepted && "too_small".equals(small.reason),
                "QA 2: tiny image rejected as too_small");

        // 3. Solid opaque rectangle rejected (all_corners_opaque)
        int[] opaqueBox = new int[300 * 100];
        Arrays.fill(opaqueBox, 0xFF1F2B3C);
        MobileClearLogoAudit.AuditResult opaqueRes =
                MobileClearLogoAudit.inspectPixels(opaqueBox, 300, 100, false);
        check(
                !opaqueRes.accepted && "all_corners_opaque".equals(opaqueRes.reason),
                "QA 3: solid opaque rectangle rejected as all_corners_opaque");

        // 4. Opaque border frame with 4 transparent corners rejected as opaque_border
        int[] opaqueBorder = makeClearLogoBuffer(300, 100, 40, 20, 220, 60, 0xFFFFFFFF);
        fillRect(opaqueBorder, 300, 100, 20, 0, 280, 4, 0xFF222222);
        fillRect(opaqueBorder, 300, 100, 20, 96, 280, 100, 0xFF222222);
        MobileClearLogoAudit.AuditResult borderRes =
                MobileClearLogoAudit.inspectPixels(opaqueBorder, 300, 100, true);
        check(
                !borderRes.accepted && "opaque_border".equals(borderRes.reason),
                "QA 4: opaque border frame rejected as opaque_border in strict mode");

        // 5. Fake-PNG checkerboard rejected as checkerboard
        int[] checker = new int[320 * 120];
        for (int y = 0; y < 120; y++) {
            for (int x = 0; x < 320; x++) {
                boolean alt = ((x / 8) + (y / 8)) % 2 == 0;
                checker[y * 320 + x] = alt ? 0xFFCCCCCC : 0xFFFFFFFF;
            }
        }
        fillRect(checker, 320, 120, 60, 36, 260, 84, 0xFF1A1A1A);
        MobileClearLogoAudit.AuditResult checkerRes =
                MobileClearLogoAudit.inspectPixels(checker, 320, 120, false);
        check(
                !checkerRes.accepted && "checkerboard".equals(checkerRes.reason),
                "QA 5: fake-PNG gray/white checkerboard rejected as checkerboard");

        // 6. Blank transparent PNG rejected as empty
        MobileClearLogoAudit.AuditResult emptyRes =
                MobileClearLogoAudit.inspectPixels(new int[300 * 100], 300, 100, false);
        check(
                !emptyRes.accepted && "empty".equals(emptyRes.reason),
                "QA 6: blank transparent PNG rejected as empty");

        // 7. Solid filled block inside transparent margin rejected by stroke ratio (> 0.85)
        int[] solidBlock = new int[320 * 120];
        fillRect(solidBlock, 320, 120, 60, 30, 260, 90, 0xFFE63946);
        MobileClearLogoAudit.AuditResult solidRes =
                MobileClearLogoAudit.inspectPixels(solidBlock, 320, 120, false);
        check(
                !solidRes.accepted
                        && "bad_stroke_density".equals(solidRes.reason)
                        && solidRes.visibleStrokeRatio > 0.85f,
                "QA 7: solid filled box inside transparent margin rejected as bad_stroke_density");

        // 8. Overly sparse dots inside wide bounding box rejected by stroke ratio (< 0.04)
        int[] sparseDots = new int[320 * 120];
        fillRect(sparseDots, 320, 120, 40, 20, 44, 24, 0xFFFFFFFF);
        fillRect(sparseDots, 320, 120, 276, 96, 280, 100, 0xFFFFFFFF);
        MobileClearLogoAudit.AuditResult sparseRes =
                MobileClearLogoAudit.inspectPixels(sparseDots, 320, 120, false);
        check(
                !sparseRes.accepted
                        && "bad_stroke_density".equals(sparseRes.reason)
                        && sparseRes.visibleStrokeRatio < 0.04f,
                "QA 8: sparse dust transparent PNG rejected as bad_stroke_density");

        // 9. Distorted aspect ratio & authoritative vertical calligraphy allowance
        int[] verticalCalligraphy = makeClearLogoBuffer(240, 240, 60, 40, 110, 140, 0xFFF2E6C8);
        MobileClearLogoAudit.AuditResult strictVert =
                MobileClearLogoAudit.inspectPixels(verticalCalligraphy, 240, 240, true);
        MobileClearLogoAudit.AuditResult authVert =
                MobileClearLogoAudit.inspectPixels(verticalCalligraphy, 240, 240, false);
        check(
                !strictVert.accepted
                        && "bad_aspect_ratio".equals(strictVert.reason)
                        && authVert.accepted
                        && authVert.trimmedAspect > 0.65f
                        && authVert.trimmedAspect < 1.0f,
                "QA 9: vertical Chinese calligraphy (ar~0.79) rejected in strict, accepted in authoritative mode");

        int[] ultraThin = makeClearLogoBuffer(500, 60, 10, 20, 460, 20, 0xFFFFFFFF);
        MobileClearLogoAudit.AuditResult thinRes =
                MobileClearLogoAudit.inspectPixels(ultraThin, 500, 60, false);
        check(
                !thinRes.accepted && "bad_aspect_ratio".equals(thinRes.reason),
                "QA 10: distorted ultra-thin strip (ar > 10) rejected as bad_aspect_ratio");
    }

    private static void testOpticalClassificationAndTransforms() {
        // 1. Dark monochrome ink -> TREATMENT_MONOCHROME_DARK_INVERT
        int[] darkMono = makeClearLogoBuffer(320, 120, 40, 30, 220, 60, 0xFF141618);
        MobileClearLogoAudit.AuditResult monoRes =
                MobileClearLogoAudit.inspectPixels(darkMono, 320, 120, true);
        check(
                monoRes.accepted
                        && monoRes.p90Luma < 0.30f
                        && monoRes.avgChroma < 0.16f
                        && monoRes.opticalTreatment
                                == MobileClearLogoAudit.TREATMENT_MONOCHROME_DARK_INVERT,
                "Optical 1: dark monochrome logo classified as TREATMENT_MONOCHROME_DARK_INVERT");

        // 2. Dark saturated color -> TREATMENT_DARK_COLOR_BOOST_GLOW
        int[] darkCrimson = makeClearLogoBuffer(320, 120, 40, 30, 220, 60, 0xFF680C14);
        MobileClearLogoAudit.AuditResult colorRes =
                MobileClearLogoAudit.inspectPixels(darkCrimson, 320, 120, true);
        check(
                colorRes.accepted
                        && colorRes.avgLuma < 0.28f
                        && colorRes.avgChroma >= 0.16f
                        && colorRes.opticalTreatment
                                == MobileClearLogoAudit.TREATMENT_DARK_COLOR_BOOST_GLOW,
                "Optical 2: dark saturated logo classified as TREATMENT_DARK_COLOR_BOOST_GLOW");

        // 3. Warm ivory invert preserves exact alpha & maps pure black to #FAFBFD
        int[] samplePx = {0x00000000, 0x80000000, 0xFF000000, 0xCC181818};
        int[] inverted = MobileClearLogoAudit.createWarmIvoryInvertedPixels(samplePx);
        check(
                inverted != null
                        && inverted[0] == 0x00000000
                        && inverted[1] == 0x80FAFBFD
                        && inverted[2] == 0xFFFAFBFD
                        && ((inverted[3] >>> 24) & 0xff) == 0xCC
                        && ((inverted[3] >>> 16) & 0xff) >= 0xEA,
                "Optical 3: createWarmIvoryInvertedPixels preserves alpha & maps pure black to #FAFBFD");

        // 4. Gamma boost preserves exact alpha & lifts dark colored brightness while preserving hue
        int[] darkColorPx = {0x00000000, 0x90680C14, 0xFF680C14};
        int[] boosted = MobileClearLogoAudit.createGammaBoostedPixels(darkColorPx);
        int br = (boosted[2] >>> 16) & 0xff;
        int bg = (boosted[2] >>> 8) & 0xff;
        int bb = boosted[2] & 0xff;
        check(
                boosted[0] == 0x00000000
                        && ((boosted[1] >>> 24) & 0xff) == 0x90
                        && ((boosted[2] >>> 24) & 0xff) == 0xFF
                        && br > 0x68
                        && br > bg
                        && br > bb,
                "Optical 4: createGammaBoostedPixels preserves alpha & lifts dark crimson brightness");
    }

    private static void testLanguageOriginAndCandidateScoring() {
        check(
                MobileClearLogoAudit.isChineseOriginWork(
                                "庆余年", "庆余年", "zh", Collections.singletonList("CN"), "中国大陆")
                        && MobileClearLogoAudit.isChineseOriginWork(
                                "无间道", "無間道", "cn", Collections.singletonList("HK"), "")
                        && MobileClearLogoAudit.isChineseOriginWork(
                                "繁花", "", "", Collections.<String>emptyList(), "中国大陆"),
                "Lang 1: detects mainland / HK / area-tagged domestic Chinese works");

        check(
                !MobileClearLogoAudit.isChineseOriginWork(
                                "沙丘", "Dune", "en", Collections.singletonList("US"), "美国")
                        && !MobileClearLogoAudit.isChineseOriginWork(
                                "千与千寻", "千と千尋の神隠し", "ja", Collections.singletonList("JP"), "日本")
                        && !MobileClearLogoAudit.isChineseOriginWork(
                                "鱿鱼游戏", "오징어 게임", "ko", Collections.singletonList("KR"), "韩国"),
                "Lang 2: distinguishes foreign works localized with Chinese display titles");

        // Domestic Chinese work MUST reject English/Japanese/Korean logos
        int cnRejectEn =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "en", "US", "/logo_en.png", 600, 200, 5.5, true, "zh-CN");
        int cnRejectJa =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "ja", "JP", "/logo_ja.png", 600, 200, 5.5, true, "zh-CN");
        int cnRejectJpg =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "CN", "/logo_cn.jpg", 600, 200, 5.5, true, "zh-CN");
        int cnAcceptZhCn =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "CN", "/logo_cn.png", 600, 200, 5.0, true, "zh-CN");
        int cnAcceptZhTw =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "TW", "/logo_tw.png", 600, 200, 5.0, true, "zh-CN");
        int cnAcceptZhPlain =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "", "/logo_zh.png", 600, 200, 5.0, true, "zh-CN");
        int cnAcceptSvg =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "CN", "/logo_cn.svg", 600, 200, 5.0, true, "zh-CN");
        check(
                cnRejectEn == -1
                        && cnRejectJa == -1
                        && cnRejectJpg == -1
                        && cnAcceptZhCn > cnAcceptZhTw
                        && cnAcceptZhTw > cnAcceptZhPlain
                        && cnAcceptZhPlain > 0
                        && cnAcceptSvg > 0
                        && cnAcceptZhCn > cnAcceptSvg,
                "Lang 3: Chinese-origin work rejects en/ja/jpg and ranks zh-CN > zh-TW > zh (png > svg)");

        // Foreign work accepts zh-CN > en > ja > null
        int foreignZhCn =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "CN", "/f_cn.png", 600, 200, 4.0, false, "zh-CN");
        int foreignEn =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "en", "US", "/f_en.png", 600, 200, 8.0, false, "zh-CN");
        int foreignJa =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "ja", "JP", "/f_ja.png", 600, 200, 8.0, false, "zh-CN");
        int foreignNull =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        null, null, "/f_null.png", 600, 200, 8.0, false, "zh-CN");
        check(
                foreignZhCn > foreignEn
                        && foreignEn > foreignJa
                        && foreignJa > foreignNull
                        && foreignNull > 0,
                "Lang 4: foreign work ranks zh-CN > en > ja > null even when en has higher voteAvg");

        // Preferred zh-TW preference overrides default zh-CN ranking
        int prefTw =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "TW", "/p_tw.png", 600, 200, 5.0, true, "zh-TW");
        int prefCn =
                MobileClearLogoAudit.scoreTmdbLogoCandidate(
                        "zh", "CN", "/p_cn.png", 600, 200, 5.0, true, "zh-TW");
        check(prefTw > prefCn, "Lang 5: preferredLang=zh-TW ranks zh-TW above zh-CN");
    }

    private static void testIdentityWorkMatching() {
        int exact =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "【4K HDR】流浪地球2 [国语中字]", "2023", "movie", "流浪地球2", "流浪地球2", "2023", "movie");
        check(exact >= 140, "Identity 1: quality-tagged title + exact year + movie scores >= 140");

        int nearYear =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "繁花", "2024", "tv", "繁花", "繁花", "2023", "tv");
        check(
                nearYear >= MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 2: exact title within ±1 year passes");

        int sequelTv =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "庆余年 第二季", "2024", "tv", "庆余年", "庆余年", "2019", "tv");
        check(
                sequelTv >= MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 3: TV sequel matches parent TV series premiere year");

        int futureRemake =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "沙丘", "1984", "movie", "沙丘", "Dune", "2021", "movie");
        check(
                futureRemake < MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 4: future remake (> wantYear+2) rejected");

        int wrongOldYear =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "沙丘", "2021", "movie", "沙丘", "Dune", "1984", "movie");
        check(
                wrongOldYear < MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 5: wrong year (>= 3yr diff on movie) rejected");

        int wrongMediaType =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "三体", "2023", "movie", "三体", "三体", "2023", "tv");
        check(
                wrongMediaType < MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 6: explicit movie vs tv mediaType mismatch rejected");

        int shortSub =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "宝珠", "2024", "tv", "大宝珠传", "大宝珠传", "2024", "tv");
        check(
                shortSub < MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 7: short partial substring false match (minLen < 4) rejected");

        int lowOverlapSub =
                MobileClearLogoAudit.scoreTmdbWorkMatch(
                        "星际穿越", "2014", "movie", "星际穿越之太空大冒险", "星际穿越之太空大冒险", "2014", "movie");
        check(
                lowOverlapSub < MobileClearLogoAudit.MIN_WORK_MATCH_SCORE,
                "Identity 8: low-overlap substring (< 65%) rejected");
    }

    private static void testWarmCacheZeroNetworkAndStaleTokens() {
        MobileClearLogoResolver.clearAllCaches();
        MobileClearLogoResolver.resetDiagnostics();

        MobileClearLogoResolver.LogoRequest pubReq =
                new MobileClearLogoResolver.LogoRequest(
                        12345, "tv", "繁花", "繁花", "2023", "zh-CN", "中国大陆", "", false, 600, 180);
        MobileClearLogoResolver.LogoRequest privReq =
                new MobileClearLogoResolver.LogoRequest(
                        12345, "tv", "繁花", "繁花", "2023", "zh-CN", "中国大陆", "", true, 600, 180);

        check(
                !pubReq.cacheKey().equals(privReq.cacheKey()),
                "Cache 1: privacy mode isolates RAM cache keys cleanly");

        MobileClearLogoResolver.ResolvedLogo synthetic =
                new MobileClearLogoResolver.ResolvedLogo(
                        null,
                        null,
                        pubReq.cacheKey(),
                        240,
                        72,
                        240f / 72f,
                        0.85f,
                        MobileClearLogoAudit.TREATMENT_STANDARD,
                        "tmdb",
                        false);
        MobileClearLogoResolver.seedMemoryCacheForTest(pubReq, synthetic);

        MobileClearLogoResolver.ResolvedLogo hit = MobileClearLogoResolver.peekMemory(pubReq);
        MobileClearLogoResolver.ResolvedLogo privMiss = MobileClearLogoResolver.peekMemory(privReq);
        check(
                hit != null
                        && hit.fromCache
                        && hit.trimmedWidth == 240
                        && privMiss == null
                        && MobileClearLogoResolver.getCacheHitCount() == 1
                        && MobileClearLogoResolver.getNetworkFetchCount() == 0,
                "Cache 2: warm RAM hit returns fromCache=true, isolates private mode, 0 network fetches");

        AtomicReference<MobileClearLogoResolver.ResolvedLogo> asyncDelivered =
                new AtomicReference<>();
        MobileClearLogoResolver.resolveAsync(null, pubReq, asyncDelivered::set);
        check(
                asyncDelivered.get() != null
                        && asyncDelivered.get().fromCache
                        && MobileClearLogoResolver.getCacheHitCount() == 2
                        && MobileClearLogoResolver.getNetworkFetchCount() == 0,
                "Cache 3: resolveAsync on warm cache invokes callback with 0 network fetches");

        // Stale generation & workKey rejection
        check(
                MobileArtisticTitleView.shouldAcceptCallback(
                                5L, 5L, "pub|tmdb:tv:123|zh-cn", "pub|tmdb:tv:123|zh-cn")
                        && !MobileArtisticTitleView.shouldAcceptCallback(
                                5L, 4L, "pub|tmdb:tv:123|zh-cn", "pub|tmdb:tv:123|zh-cn")
                        && !MobileArtisticTitleView.shouldAcceptCallback(
                                5L, 5L, "pub|tmdb:tv:123|zh-cn", "pub|tmdb:tv:999|zh-cn")
                        && !MobileArtisticTitleView.shouldAcceptCallback(
                                5L, 5L, "pub|tmdb:tv:123|zh-cn", null),
                "Stale 1: stale generation or mismatched workKey callbacks are strictly dropped");

        check(
                MobileArtisticTitleView.prefersGeometricSansForGenre("科幻 · 动作")
                        && !MobileArtisticTitleView.prefersGeometricSansForGenre("古装 · 剧情")
                        && !MobileArtisticTitleView.prefersGeometricSansForGenre(""),
                "Title 1: genre-aware typeface policy separates sci-fi/action sans vs drama serif");

        int[] fit = MobileArtisticTitleView.computeFittedLogoSize(800, 200, 400, 160);
        int[] tallFit = MobileArtisticTitleView.computeFittedLogoSize(300, 400, 400, 120);
        check(
                fit[0] == 400 && fit[1] == 100 && tallFit[0] == 90 && tallFit[1] == 120,
                "Title 2: ClearLogo sizing preserves exact trimmed aspect ratio within max bounds");
    }

    private static void testBackdropClearanceAndHeroPalette() {
        check(
                MobileImmersiveBackdropView.shouldActivatePortraitAmbientExtension(
                                MobileImmersiveBackdropView.MODE_WIDE_LANDSCAPE_16_9, true, false)
                        && !MobileImmersiveBackdropView.shouldActivatePortraitAmbientExtension(
                                MobileImmersiveBackdropView.MODE_WIDE_LANDSCAPE_16_9, true, true)
                        && MobileImmersiveBackdropView.shouldActivatePortraitAmbientExtension(
                                MobileImmersiveBackdropView.MODE_WIDE_PORTRAIT_AMBIENT_EXTENSION,
                                false,
                                false),
                "Backdrop 1: portrait ambient extension engages on wide stage when landscape art is absent");

        int widePortraitClearance =
                MobileImmersiveBackdropView.computeRecommendedRightClearancePx(
                        1280,
                        560,
                        600,
                        900,
                        MobileImmersiveBackdropView.MODE_WIDE_LANDSCAPE_16_9,
                        false);
        int wideLandClearance =
                MobileImmersiveBackdropView.computeRecommendedRightClearancePx(
                        1280,
                        560,
                        1280,
                        720,
                        MobileImmersiveBackdropView.MODE_WIDE_LANDSCAPE_16_9,
                        true);
        int tabletopClearance =
                MobileImmersiveBackdropView.computeRecommendedRightClearancePx(
                        800,
                        340,
                        600,
                        900,
                        MobileImmersiveBackdropView.MODE_TABLETOP_TOP_MEDIA,
                        false);
        check(
                widePortraitClearance >= 350
                        && widePortraitClearance <= 692
                        && wideLandClearance == 0
                        && tabletopClearance == 0,
                "Backdrop 2: right clearance protects trailing portrait subject without starving left text");

        int[] darkScene = new int[24 * 24];
        Arrays.fill(darkScene, 0xFF101828);
        int[] brightSnow = new int[24 * 24];
        Arrays.fill(brightSnow, 0xFFF0F4FA);
        MobileHeroArtworkResolver.PaletteMetrics darkPm =
                MobileHeroArtworkResolver.analyzePixels(darkScene, 24, 24);
        MobileHeroArtworkResolver.PaletteMetrics brightPm =
                MobileHeroArtworkResolver.analyzePixels(brightSnow, 24, 24);
        check(
                darkPm.highKeyFactor < 0.15f
                        && brightPm.highKeyFactor > 0.75f
                        && (darkPm.dominantColor & 0xFF000000) == 0xFF000000,
                "HeroArt 1: pure-JVM palette analyzer differentiates dark vs high-key bright scenes");
    }

    private static void testTmdbCompatAndStaticGuardrails(Path root) throws Exception {
        TmdbService.EnrichedMeta legacy =
                new TmdbService.EnrichedMeta(
                        101, true, "测试剧", "简介", "", "", 8.5, "2024", "剧情", "主演");
        TmdbService.EnrichedMeta extended =
                new TmdbService.EnrichedMeta(
                        102,
                        false,
                        "沙丘",
                        "Dune",
                        "en",
                        Collections.singletonList("US"),
                        "简介",
                        "",
                        "",
                        8.2,
                        "2021",
                        "科幻",
                        "主演");
        check(
                legacy.tmdbId == 101
                        && legacy.originCountries.isEmpty()
                        && extended.tmdbId == 102
                        && "Dune".equals(extended.originalTitle)
                        && "en".equals(extended.originalLanguage)
                        && extended.originCountries.contains("US"),
                "TmdbService 1: EnrichedMeta retains 10-arg legacy ctor & populates new origin metadata");

        check(
                !TmdbService.isAllowedForArtwork(null)
                        && TmdbService.fetchImagesJsonSync(null, 100, true) == null
                        && TmdbService.searchMultiSync(null, "test") == null,
                "TmdbService 2: new artwork helpers handle null activity safely");

        // Live loopback HTTP verification for TmdbService.httpGet & fetchImageBytesSync
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        int port = server.getAddress().getPort();
        final byte[] fakePng =
                new byte[] {(byte) 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4};
        server.createContext(
                "/json",
                ex -> {
                    byte[] body = "{\"ok\":true}".getBytes(StandardCharsets.UTF_8);
                    ex.getResponseHeaders().set("Content-Type", "application/json");
                    ex.sendResponseHeaders(200, body.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(body);
                    }
                });
        server.createContext(
                "/logo.png",
                ex -> {
                    ex.getResponseHeaders().set("Content-Type", "image/png");
                    ex.sendResponseHeaders(200, fakePng.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(fakePng);
                    }
                });
        server.createContext(
                "/redir",
                ex -> {
                    ex.getResponseHeaders().set("Location", "/logo.png");
                    ex.sendResponseHeaders(302, -1);
                    ex.close();
                });
        server.createContext(
                "/missing",
                ex -> {
                    ex.sendResponseHeaders(404, -1);
                    ex.close();
                });
        server.createContext(
                "/err500",
                ex -> {
                    ex.sendResponseHeaders(500, -1);
                    ex.close();
                });
        server.start();
        try {
            String base = "http://127.0.0.1:" + port;
            String json =
                    TmdbService.httpGet(base + "/json", Collections.<String, String>emptyMap());
            byte[] directBytes =
                    TmdbService.fetchImageBytesSync(
                            null, base + "/logo.png", 3000, 3000, 1024 * 1024);
            byte[] redirBytes =
                    TmdbService.fetchImageBytesSync(null, base + "/redir", 3000, 3000, 1024 * 1024);
            byte[] notFoundBytes =
                    TmdbService.fetchImageBytesSync(
                            null, base + "/missing", 3000, 3000, 1024 * 1024);
            boolean err500Threw = false;
            try {
                TmdbService.fetchImageBytesSync(null, base + "/err500", 3000, 3000, 1024 * 1024);
            } catch (IOException expected) {
                err500Threw = true;
            }
            check(
                    "{\"ok\":true}".equals(json)
                            && Arrays.equals(fakePng, directBytes)
                            && Arrays.equals(fakePng, redirBytes)
                            && notFoundBytes == null
                            && err500Threw,
                    "TmdbService 3: live loopback httpGet & fetchImageBytesSync handle 200/302/404/500 cleanly");
        } finally {
            server.stop(0);
        }

        String[] newFiles = {
            "android-mobile/src/main/java/com/pilipala/marcomovie/MobileClearLogoAudit.java",
            "android-mobile/src/main/java/com/pilipala/marcomovie/MobileClearLogoResolver.java",
            "android-mobile/src/main/java/com/pilipala/marcomovie/MobileHeroArtworkResolver.java",
            "android-mobile/src/main/java/com/pilipala/marcomovie/MobileImmersiveBackdropView.java",
            "android-mobile/src/main/java/com/pilipala/marcomovie/MobileArtisticTitleView.java"
        };
        for (String rel : newFiles) {
            String src = Files.readString(root.resolve(rel), StandardCharsets.UTF_8);
            check(
                    !src.contains("https://")
                            && !src.contains("http://")
                            && !src.contains("new DecelerateInterpolator")
                            && !src.contains("new LinearInterpolator"),
                    "Hygiene: zero hardcoded third-party URLs or ad-hoc interpolators in " + rel);
        }

        String backdropCode =
                Files.readString(
                                root.resolve(
                                        "android-mobile/src/main/java/com/pilipala/marcomovie/MobileImmersiveBackdropView.java"),
                                StandardCharsets.UTF_8)
                        .replaceAll("(?s)/\\*.*?\\*/", "")
                        .replaceAll("//.*", "");
        check(
                !backdropCode.contains("saveLayer(")
                        && !backdropCode.contains("RenderScript")
                        && !backdropCode.contains("RenderEffect"),
                "Hygiene: MobileImmersiveBackdropView is 100% API 23 safe (zero saveLayer/RenderScript/RenderEffect)");

        String titleSrc =
                Files.readString(
                        root.resolve(
                                "android-mobile/src/main/java/com/pilipala/marcomovie/MobileArtisticTitleView.java"),
                        StandardCharsets.UTF_8);
        check(
                titleSrc.contains("IMPORTANT_FOR_ACCESSIBILITY_YES")
                        && titleSrc.contains("setContentDescription("),
                "Hygiene: MobileArtisticTitleView always maintains screen-reader accessibility");
    }

    public static void main(String[] args) throws Exception {
        Path root = args.length > 0 ? Paths.get(args[0]) : Paths.get(".");
        testPixelQaAndTrimming();
        testOpticalClassificationAndTransforms();
        testLanguageOriginAndCandidateScoring();
        testIdentityWorkMatching();
        testWarmCacheZeroNetworkAndStaleTokens();
        testBackdropClearanceAndHeroPalette();
        testTmdbCompatAndStaticGuardrails(root);
        System.out.println("ALL PASSED (" + passed + " checks)");
    }
}
