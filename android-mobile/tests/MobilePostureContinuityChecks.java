package com.pilipala.marcomovie;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Pure-JVM verification suite for Android Mobile posture continuity, inline-player rebinding,
 * Hero/Detail state preservation, touch targets, hinge exclusion, and QA harness wiring.
 */
public final class MobilePostureContinuityChecks {
    private static int passed = 0;

    private static void check(boolean cond, String msg) {
        if (!cond) {
            throw new AssertionError("FAIL: " + msg);
        }
        passed++;
        System.out.println("PASS " + msg);
    }

    private static String readUtf8(File root, String rel) throws Exception {
        File f = new File(root, rel);
        return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
    }

    private static String extractMethodBody(String src, String signature) {
        int start = src.indexOf(signature);
        if (start < 0) return "";
        int brace = src.indexOf('{', start);
        if (brace < 0) return "";
        int depth = 0;
        for (int i = brace; i < src.length(); i++) {
            char c = src.charAt(i);
            if (c == '{') depth++;
            else if (c == '}') {
                depth--;
                if (depth == 0) {
                    return src.substring(brace, i + 1);
                }
            }
        }
        return "";
    }

    private static MobileWindowState.WindowSnapshot makeSnap(
            int wDp,
            int hDp,
            float density,
            float fontScale,
            int foldOrient,
            int foldThickDp,
            boolean separating,
            boolean multiWindow) {
        int wPx = Math.round(wDp * density);
        int hPx = Math.round(hDp * density);
        int topPx = Math.round(28f * density);
        int botPx = Math.round(24f * density);
        MobileWindowState.FoldFeatureInfo fold = MobileWindowState.FoldFeatureInfo.NONE;
        if (foldOrient == MobileWindowState.FoldFeatureInfo.ORIENTATION_VERTICAL) {
            int thickPx = Math.round(foldThickDp * density);
            int left = (wPx - thickPx) / 2;
            fold =
                    new MobileWindowState.FoldFeatureInfo(
                            true,
                            new MobileWindowState.RectPx(left, 0, left + thickPx, hPx),
                            MobileWindowState.FoldFeatureInfo.ORIENTATION_VERTICAL,
                            MobileWindowState.FoldFeatureInfo.STATE_HALF_OPENED,
                            MobileWindowState.FoldFeatureInfo.TYPE_HINGE,
                            separating,
                            MobileWindowState.FoldFeatureInfo.OCCLUSION_FULL);
        } else if (foldOrient == MobileWindowState.FoldFeatureInfo.ORIENTATION_HORIZONTAL) {
            int thickPx = Math.round(foldThickDp * density);
            int top = (hPx - thickPx) / 2;
            fold =
                    new MobileWindowState.FoldFeatureInfo(
                            true,
                            new MobileWindowState.RectPx(0, top, wPx, top + thickPx),
                            MobileWindowState.FoldFeatureInfo.ORIENTATION_HORIZONTAL,
                            MobileWindowState.FoldFeatureInfo.STATE_HALF_OPENED,
                            MobileWindowState.FoldFeatureInfo.TYPE_HINGE,
                            separating,
                            MobileWindowState.FoldFeatureInfo.OCCLUSION_FULL);
        }
        return new MobileWindowState.WindowSnapshot(
                wPx,
                hPx,
                density,
                fontScale,
                new MobileWindowState.InsetsPx(0, topPx, 0, botPx),
                new MobileWindowState.InsetsPx(0, topPx, 0, 0),
                null,
                fold,
                multiWindow,
                false);
    }

    private static void verifyPlaybackLeavePolicy() {
        check(
                PlaybackController.shouldSwapToPortraitOnLeave(true, 2400, 1080, 390f),
                "PlaybackController: portrait-origin phone swaps back to portrait on leave");
        check(
                !PlaybackController.shouldSwapToPortraitOnLeave(false, 2400, 1080, 390f),
                "PlaybackController: landscape-origin phone does NOT force portrait swap on leave");
        check(
                !PlaybackController.shouldSwapToPortraitOnLeave(true, 1280, 800, 800f),
                "PlaybackController: tablet (sw>=600dp) NEVER swaps to portrait on leave");
        check(
                !PlaybackController.shouldSwapToPortraitOnLeave(true, 2208, 1768, 680f),
                "PlaybackController: unfolded foldable (sw>=600dp) NEVER swaps to portrait on leave");
        check(
                !PlaybackController.shouldSwapToPortraitOnLeave(true, 1080, 2400, 390f),
                "PlaybackController: already-portrait window does not swap dimensions");
    }

    private static void verifyHomeHeroContinuityHelpers() {
        List<Cms.Video> list = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            Cms.Video v = new Cms.Video();
            v.id = "vid_" + i;
            v.title = "Film " + i;
            v.poster = "fixture://film_" + i;
            list.add(v);
        }
        check(
                MobileHomePage.resolveRestoredHeroIndex(list, "vid_2", 0) == 2,
                "MobileHomePage: restores exact Hero slide by videoId even when index differs");
        check(
                MobileHomePage.resolveRestoredHeroIndex(list, "missing_id", 3) == 3,
                "MobileHomePage: falls back to saved Hero index when videoId is absent");
        check(
                MobileHomePage.resolveRestoredHeroIndex(list, "", 99) == 0,
                "MobileHomePage: clamps out-of-range Hero index safely to 0");
        check(
                MobileHomePage.resolveRestoredHeroIndex(new ArrayList<>(), "vid_1", 1) == 0,
                "MobileHomePage: empty featured list restores index 0 safely");
    }

    private static void verifyViewportMatrixAndInvariants() {
        MobileWindowState.WindowSnapshot[] snaps = {
            makeSnap(320, 740, 2.5f, 1.0f, 0, 0, false, false),
            makeSnap(411, 915, 2.625f, 1.0f, 0, 0, false, false),
            makeSnap(430, 932, 3.0f, 1.5f, 0, 0, false, false),
            makeSnap(844, 390, 2.5f, 1.0f, 0, 0, false, false),
            makeSnap(560, 360, 2.0f, 1.0f, 0, 0, false, false),
            makeSnap(720, 680, 2.5f, 1.0f, 0, 0, false, false),
            makeSnap(840, 720, 2.5f, 1.0f, 1, 24, true, false),
            makeSnap(760, 720, 2.5f, 1.0f, 2, 16, true, false),
            makeSnap(800, 1280, 2.0f, 2.0f, 0, 0, false, false),
            makeSnap(1280, 800, 2.0f, 1.0f, 0, 0, false, false),
            makeSnap(360, 700, 2.5f, 1.0f, 0, 0, false, true)
        };
        for (int i = 0; i < snaps.length; i++) {
            MobileWindowState.WindowSnapshot s = snaps[i];
            int railL =
                    s.widthPx >= Math.round(840 * s.density) && s.widthPx > s.heightPx
                            ? Math.round(88 * s.density)
                            : 0;
            MobilePostureLayout.Spec spec = MobilePostureLayout.compute(s, railL, 0, 0, 0);
            int expectedMinTouch = Math.round(48f * s.density);
            check(
                    spec.minTouchTargetPx >= expectedMinTouch,
                    "Matrix[" + i + "] " + spec.posture + ": minTouchTargetPx >= 48dp");
            check(
                    spec.homeHeroTitleMaxWidthPx > 0
                            && spec.homeHeroTitleMaxWidthPx <= spec.safeRectPx.width(),
                    "Matrix[" + i + "] " + spec.posture + ": home title fits inside safeRect");
            check(
                    spec.detailHeroTitleMaxWidthPx > 0
                            && spec.detailHeroTitleMaxWidthPx <= spec.safeRectPx.width(),
                    "Matrix[" + i + "] " + spec.posture + ": detail title fits inside safeRect");
            if (!spec.hingeRectPx.isEmpty()) {
                check(
                        !spec.primaryPanePx.intersects(spec.hingeRectPx)
                                && !spec.secondaryPanePx.intersects(spec.hingeRectPx),
                        "Matrix[" + i + "] " + spec.posture + ": panes never intersect hingeRect");
            }
        }

        // Verify Book vertical hinge and Tabletop horizontal hinge explicitly
        MobilePostureLayout.Spec book = MobilePostureLayout.compute(snaps[6], 0, 0, 0, 0);
        check(
                book.posture == MobilePostureLayout.Posture.BOOK_VERTICAL_HINGE
                        && book.detailIsTwoPane
                        && !book.hingeRectPx.isEmpty(),
                "Book posture activates two-pane detail with non-empty vertical hinge");
        MobilePostureLayout.Spec tabletop = MobilePostureLayout.compute(snaps[7], 0, 0, 0, 0);
        check(
                tabletop.posture == MobilePostureLayout.Posture.TABLETOP_HORIZONTAL_HINGE
                        && tabletop.detailIsTabletop
                        && !tabletop.hingeRectPx.isEmpty(),
                "Tabletop posture activates top-media/bottom-deck detail with horizontal hinge");
    }

    private static void verifyInlineCountersApi() {
        MobileInlinePlayer.resetDiagnosticsForQa();
        check(
                MobileInlinePlayer.getInstanceCreationCount() == 0
                        && MobileInlinePlayer.getEngineCreationCount() == 0,
                "MobileInlinePlayer: diagnostic counters reset cleanly to 0");
    }

    private static void verifyStructuralContinuityContracts(File root) throws Exception {
        String javaBase = "android-mobile/src/main/java/com/pilipala/marcomovie/";
        String mainSrc = readUtf8(root, javaBase + "MainActivity.java");
        String shellSrc = readUtf8(root, javaBase + "MobileRootShell.java");
        String homeSrc = readUtf8(root, javaBase + "MobileHomePage.java");
        String detailSrc = readUtf8(root, javaBase + "MobileDetailScreen.java");
        String sheetSrc = readUtf8(root, javaBase + "InlineDetailSheet.java");
        String inlineSrc = readUtf8(root, javaBase + "MobileInlinePlayer.java");
        String playbackSrc = readUtf8(root, javaBase + "PlaybackController.java");
        String titleSrc = readUtf8(root, javaBase + "MobileArtisticTitleView.java");

        // 1. MainActivity windowTracker lifecycle, detail continuity & offline QA harness
        check(
                mainSrc.contains("MobileWindowTracker windowTracker;")
                        && mainSrc.contains("MobileHeroArtworkResolver.applyMemoryBudget(")
                        && mainSrc.contains("windowTracker.start()")
                        && mainSrc.contains("windowTracker.stop()")
                        && mainSrc.contains("windowTracker.destroy()")
                        && mainSrc.contains("MobileClearLogoResolver.trimMemory(")
                        && mainSrc.contains("MobileHeroArtworkResolver.trimMemory("),
                "MainActivity: wires MobileWindowTracker lifecycle and artwork/logo memory trims");
        check(
                mainSrc.contains("MobileDetailScreen.relayoutForCurrentPosture(this)")
                        && mainSrc.contains("mobileShell.onPostureSnapshotChanged("),
                "MainActivity: routes posture/dimension changes to container-only relayout");
        check(
                mainSrc.contains("handleQaHookIntent(")
                        && mainSrc.contains("\"posture_override\"")
                        && mainSrc.contains("\"fixture_scene\"")
                        && mainSrc.contains("\"dump_metrics\"")
                        && mainSrc.contains("qa_metrics.json")
                        && mainSrc.contains("MARCO_QA_METRICS:"),
                "MainActivity: implements complete offline QA Intent harness");
        check(
                mainSrc.contains("view instanceof MobileImmersiveBackdropView"),
                "MainActivity: excludes MobileImmersiveBackdropView from independent poster card candidate");

        // 2. MobileDetailScreen container-only relayout, zero engine recreation, privacy & touch
        String relayoutBody =
                extractMethodBody(
                        detailSrc, "static void relayoutForCurrentPosture(MainActivity a)");
        check(
                !relayoutBody.isEmpty()
                        && !relayoutBody.contains("resetDetailSelectionState(")
                        && !relayoutBody.contains("new MobileInlinePlayer(")
                        && relayoutBody.contains("applyPostureLayout("),
                "MobileDetailScreen.relayoutForCurrentPosture: container-only relayout without resetting state or recreating inline player");
        String tapBody =
                extractMethodBody(detailSrc, "private static void handleDetailEpisodeTap(");
        check(
                tapBody.contains("tapMode == 0") && !tapBody.contains("a.isPortrait()"),
                "MobileDetailScreen.handleDetailEpisodeTap: allows inline playback across all postures");
        String obtainBody =
                extractMethodBody(detailSrc, "static MobileInlinePlayer obtainInlinePlayer(");
        check(
                obtainBody.contains("rebindLiveInlinePlayer(")
                        && obtainBody.contains("isInlinePlayerClosed("),
                "MobileDetailScreen.obtainInlinePlayer: reuses live inlinePlayer and rebinds posture bounds");
        check(
                detailSrc.contains("!a.privateMode")
                        && detailSrc.contains("activeTmdbOriginalTitle")
                        && detailSrc.contains("activeTmdbOriginalLang")
                        && detailSrc.contains("activeTmdbOriginCountries")
                        && detailSrc.contains("activeTmdbBackdropUrl")
                        && detailSrc.contains("detail-hinge-spacer"),
                "MobileDetailScreen: preserves privacy gate, TMDB ClearLogo/backdrop metadata, and hinge exclusion spacer");

        // 3. MobileInlinePlayer.rebindHostSlot zero recreation contract
        String rebindBody =
                extractMethodBody(
                        inlineSrc,
                        "void rebindHostSlot(\n            FrameLayout newSlot, int targetWidthPx, int targetHeightPx, int topInsetPx)");
        check(
                !rebindBody.isEmpty()
                        && !rebindBody.contains("releaseInternalPlayer(")
                        && !rebindBody.contains("createPlayerWithPlan(")
                        && !rebindBody.contains("INSTANCE_CREATION_COUNT")
                        && !rebindBody.contains("ENGINE_CREATION_COUNT"),
                "MobileInlinePlayer.rebindHostSlot: reparents live container with ZERO engine recreation or counter bump");

        // 4. MobileHomePage art/logo/posture wiring & guardrails
        check(
                !homeSrc.contains("TmdbService.isConfigured(")
                        && !homeSrc.contains("heroAndShelvesStage")
                        && homeSrc.contains("MobileImmersiveBackdropView")
                        && homeSrc.contains("MobileArtisticTitleView")
                        && homeSrc.contains("MobileHeroArtworkResolver")
                        && homeSrc.contains("MobileClearLogoResolver")
                        && homeSrc.contains("prewarmNeighborLogo(")
                        && homeSrc.contains("getRecommendedTextRightClearancePx()")
                        && homeSrc.contains("home-hero-play")
                        && homeSrc.contains("home-hero-hinge-spacer")
                        && homeSrc.contains("void snapToPage(int targetIdx)"),
                "MobileHomePage: integrates layered backdrop/artistic title/prewarm/posture modes while preserving all guardrails");

        // 5. MobileRootShell dock clearances & Hero continuity
        check(
                shellSrc.contains("int getSideRailLeftPx()")
                        && shellSrc.contains("int getSideRailRightPx()")
                        && shellSrc.contains("int getTopDockClearancePx()")
                        && shellSrc.contains("int getBottomDockClearancePx()")
                        && shellSrc.contains("onPostureSnapshotChanged(")
                        && shellSrc.contains("MobileHomePage.captureHeroStateForRelayout()"),
                "MobileRootShell: exposes dock clearances and preserves Hero state on posture rebuild");

        // 6. InlineDetailSheet & MobileArtisticTitleView accessibility contracts
        check(
                sheetSrc.contains("void applyPostureSpec(MobilePostureLayout.Spec spec)")
                        && sheetSrc.contains("void syncTitleText(String workTitle)")
                        && sheetSrc.contains("IMPORTANT_FOR_ACCESSIBILITY_YES")
                        && sheetSrc.contains("setContentDescription("),
                "InlineDetailSheet: supports posture spec updates and accessible full title description");
        check(
                titleSrc.contains("IMPORTANT_FOR_ACCESSIBILITY_YES")
                        && titleSrc.contains("setContentDescription("),
                "MobileArtisticTitleView: keeps full work title accessible via contentDescription");

        // 7. PlaybackController portrait-leave guard
        check(
                playbackSrc.contains("shouldSwapToPortraitOnLeave(")
                        && playbackSrc.contains("a.preFullscreenPortrait"),
                "PlaybackController: guards fullscreen leave against blindly forcing portrait on tablets/foldables");

        // 8. Post-QA regression invariants: Book full-stage split width, single-line CTA, live 48dp
        // detail-play target, and Two-Pane back-button top clearance
        check(
                homeSrc.contains("static int resolveHomeStageWidthPx(")
                        && homeSrc.contains("ctaLbl.setSingleLine(true);")
                        && homeSrc.contains("favLbl.setSingleLine(true);"),
                "MobileHomePage: computes full split stage width and keeps Hero CTA labels single-line");
        check(
                detailSrc.contains("static int resolveLiveMinTouchPx(")
                        && detailSrc.contains("playBtnWrap.findViewWithTag(\"detail-play\")")
                        && detailSrc.contains("int topSafeForBack = safeT + minTouch + a.dp(14);")
                        && detailSrc.contains("int twoPaneTitleMaxH ="),
                "MobileDetailScreen: updates live 48dp detail-play target and clears top back button in Two-Pane");
        float[] testDensities = {1.5f, 2.0f, 2.625f, 2.775f, 3.075f, 3.275f};
        for (float d : testDensities) {
            MobileWindowState.WindowSnapshot snap =
                    new MobileWindowState.WindowSnapshot(
                            Math.round(390f * d),
                            Math.round(844f * d),
                            d,
                            1.0f,
                            MobileWindowState.InsetsPx.EMPTY,
                            MobileWindowState.InsetsPx.EMPTY,
                            null,
                            MobileWindowState.FoldFeatureInfo.NONE,
                            false,
                            false);
            MobilePostureLayout.Spec spec = MobilePostureLayout.compute(snap, 0, 0, 0, 0);
            check(
                    spec.minTouchTargetPx / d >= 48.0f,
                    "MobilePostureLayout: minTouchTargetPx >= 48.0dp at density=" + d);
        }
    }

    public static void main(String[] args) throws Exception {
        File root = args.length > 0 ? new File(args[0]) : new File(".");
        verifyPlaybackLeavePolicy();
        verifyHomeHeroContinuityHelpers();
        verifyViewportMatrixAndInvariants();
        verifyInlineCountersApi();
        verifyStructuralContinuityContracts(root);
        System.out.println("MobilePostureContinuityChecks OK (" + passed + " checks passed)");
    }
}
