package com.pilipala.marcomovie;

import android.app.Activity;
import android.content.Context;
import com.pilipala.marcomovie.MobilePostureLayout.HeroLayoutMode;
import com.pilipala.marcomovie.MobilePostureLayout.Posture;
import com.pilipala.marcomovie.MobilePostureLayout.Spec;
import com.pilipala.marcomovie.MobileWindowState.FoldFeatureInfo;
import com.pilipala.marcomovie.MobileWindowState.InsetsPx;
import com.pilipala.marcomovie.MobileWindowState.RectPx;
import com.pilipala.marcomovie.MobileWindowState.WindowSnapshot;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Collections;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/**
 * Pure-JVM verification suite for {@link MobileWindowState}, {@link MobilePostureLayout},
 * {@link MobileWindowTracker}, {@link FoldableTabletopController}, and {@link TvLayoutPolicy}.
 */
public final class MobilePostureLayoutChecks {
    private static int passed;

    private static void check(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("FAILED: " + label);
        }
        passed++;
        System.out.println("PASS " + label);
    }

    private static int dp(float dp, float density) {
        return Math.round(dp * density);
    }

    private static WindowSnapshot snapDp(
            int wDp,
            int hDp,
            float density,
            float fontScale,
            InsetsPx bars,
            InsetsPx cutout,
            FoldFeatureInfo fold,
            boolean multiWindow) {
        return new WindowSnapshot(
                dp(wDp, density),
                dp(hDp, density),
                density,
                fontScale,
                bars,
                cutout,
                Collections.emptyList(),
                fold,
                multiWindow,
                false);
    }

    // Synthetic reflection targets verifying WindowExtensions v1 (Activity) and v2 (Context).
    private interface FakeExtensionsCoreConsumer<T> {
        void accept(T value);
    }

    @SuppressWarnings("unused")
    private static final class FakeWindowLayoutComponent {
        public void addWindowLayoutInfoListener(Activity activity, Consumer<Object> consumer) {}

        public void addWindowLayoutInfoListener(
                Context context, FakeExtensionsCoreConsumer<Object> consumer) {}

        public void addWindowLayoutInfoListener(String bad, Consumer<Object> consumer) {}
    }

    private static void test1_TargetViewportMatrix() {
        final float d = 2f;
        final InsetsPx stdBars = new InsetsPx(0, dp(24, d), 0, dp(24, d));

        // 1. 344x882 narrow phone / cover screen -> COMPACT_PORTRAIT
        WindowSnapshot s344 =
                snapDp(344, 882, d, 1f, stdBars, InsetsPx.EMPTY, FoldFeatureInfo.NONE, false);
        Spec p344 = MobilePostureLayout.compute(s344, 0, 0, 0, dp(84, d));
        check(
                p344.posture == Posture.COMPACT_PORTRAIT
                        && p344.homeMode == HeroLayoutMode.PORTRAIT_CENTERED
                        && p344.detailMode == HeroLayoutMode.PORTRAIT_CENTERED
                        && p344.homeHeroTitleCentered
                        && p344.detailHeroTitleCentered
                        && !p344.homeHeroPreferLandscapeArt
                        && !p344.detailIsTwoPane
                        && !p344.detailIsTabletop
                        && p344.homeHeroWidthPx == p344.safeRectPx.width()
                        && p344.homeHeroHeightPx >= dp(400, d)
                        && p344.homeHeroHeightPx <= dp(540, d)
                        && p344.homeHeroTitleMaxWidthPx <= p344.safeRectPx.width()
                        && p344.minTouchTargetPx >= dp(48, d),
                "Viewport 1 (344x882dp): COMPACT_PORTRAIT centered title/Play with zero overflow");

        // 2. 466x880 wide cover screen -> WIDE_COVER_SINGLE
        WindowSnapshot s466 =
                snapDp(466, 880, d, 1f, stdBars, InsetsPx.EMPTY, FoldFeatureInfo.NONE, false);
        Spec p466 = MobilePostureLayout.compute(s466, 0, 0, 0, dp(84, d));
        check(
                p466.posture == Posture.WIDE_COVER_SINGLE
                        && p466.homeMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED
                        && p466.detailMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED
                        && p466.homeHeroTitleCentered
                        && p466.detailHeroTitleCentered
                        && !p466.homeHeroPreferLandscapeArt
                        && !p466.detailIsTwoPane,
                "Viewport 2 (466x880dp): WIDE_COVER_SINGLE compact single-column centered");

        // Real device HONOR MAA-AN00 (1200x2664 @ 444dpi = 432x960dp, aspect 0.45) stays
        // COMPACT_PORTRAIT
        float honorDensity = 444f / 160f;
        WindowSnapshot honorSnap =
                new WindowSnapshot(
                        1200,
                        2664,
                        honorDensity,
                        1f,
                        new InsetsPx(0, 121, 0, 72),
                        new InsetsPx(0, 121, 0, 0),
                        Collections.singletonList(new RectPx(560, 0, 640, 121)),
                        FoldFeatureInfo.NONE,
                        false,
                        false);
        Spec honorSpec = MobilePostureLayout.compute(honorSnap, 0, 0, 0, 72 + dp(74, honorDensity));
        check(
                honorSpec.posture == Posture.COMPACT_PORTRAIT
                        && honorSpec.safeRectPx.top == 121
                        && honorSpec.combinedSafeInsetsPx.top == 121,
                "Real device HONOR MAA-AN00 (432x960dp, 121px cutout): COMPACT_PORTRAIT without double top inset");

        // 3. 740x360 low-height landscape -> LOW_HEIGHT_LANDSCAPE (fits two columns!)
        WindowSnapshot s740 =
                snapDp(
                        740,
                        360,
                        d,
                        1f,
                        stdBars,
                        new InsetsPx(dp(44, d), 0, 0, 0),
                        FoldFeatureInfo.NONE,
                        false);
        Spec p740 = MobilePostureLayout.compute(s740, 0, 0, 0, 0);
        Spec p740Rail = MobilePostureLayout.compute(s740, dp(88, d), 0, 0, 0);
        check(
                p740.posture == Posture.LOW_HEIGHT_LANDSCAPE
                        && p740.lowLandscapeFitsTwoColumns
                        && p740.homeMode == HeroLayoutMode.LOW_LANDSCAPE_SPLIT
                        && p740.detailMode == HeroLayoutMode.LOW_LANDSCAPE_SPLIT
                        && p740.detailIsTwoPane
                        && !p740.primaryPanePx.intersects(p740.secondaryPanePx)
                        && p740.primaryPanePx.width() >= dp(210, d)
                        && p740.secondaryPanePx.width() >= dp(260, d)
                        && p740.homeHeroTitleMaxWidthPx <= p740.secondaryPanePx.width()
                        && p740.minTouchTargetPx >= dp(48, d)
                        && p740Rail.lowLandscapeFitsTwoColumns
                        && p740Rail.safeRectPx.left == dp(88, d),
                "Viewport 3 (740x360dp): LOW_HEIGHT_LANDSCAPE fits two columns with non-overlapping art/info panes");

        // 4. 720x760 near-square inner screen with bottom dock -> NEAR_SQUARE_INNER dual-cabin
        WindowSnapshot s720 =
                snapDp(720, 760, d, 1f, stdBars, InsetsPx.EMPTY, FoldFeatureInfo.NONE, false);
        Spec p720 = MobilePostureLayout.compute(s720, 0, 0, 0, dp(84, d));
        check(
                p720.posture == Posture.NEAR_SQUARE_INNER
                        && p720.nearSquareFitsTwoColumns
                        && p720.homeMode == HeroLayoutMode.DUAL_CABIN_LEFT_ART_RIGHT_INFO
                        && p720.detailMode == HeroLayoutMode.DUAL_CABIN_LEFT_ART_RIGHT_INFO
                        && p720.detailIsTwoPane
                        && !p720.primaryPanePx.intersects(p720.secondaryPanePx)
                        && p720.primaryPanePx.width() >= dp(316, d)
                        && p720.secondaryPanePx.width() >= dp(316, d),
                "Viewport 4 (720x760dp bottom dock): NEAR_SQUARE_INNER activates DUAL_CABIN_LEFT_ART_RIGHT_INFO");

        // 5. 900x700 vertical center hinge -> BOOK_VERTICAL_HINGE (zero-thickness HALF_OPENED fold)
        FoldFeatureInfo vertFold =
                new FoldFeatureInfo(
                        true,
                        new RectPx(dp(450, d), 0, dp(450, d), dp(700, d)),
                        FoldFeatureInfo.ORIENTATION_VERTICAL,
                        FoldFeatureInfo.STATE_HALF_OPENED,
                        FoldFeatureInfo.TYPE_FOLD,
                        true,
                        FoldFeatureInfo.OCCLUSION_NONE);
        WindowSnapshot s900 = snapDp(900, 700, d, 1f, stdBars, InsetsPx.EMPTY, vertFold, false);
        Spec p900 = MobilePostureLayout.compute(s900, 0, 0, 0, 0);
        check(
                p900.posture == Posture.BOOK_VERTICAL_HINGE
                        && p900.homeMode == HeroLayoutMode.BOOK_LEFT_ART_RIGHT_DECK
                        && p900.detailMode == HeroLayoutMode.BOOK_LEFT_ART_RIGHT_DECK
                        && p900.detailIsTwoPane
                        && !p900.detailIsTabletop
                        && p900.hingeRectPx.width() >= dp(24, d)
                        && p900.primaryPanePx.right <= p900.hingeRectPx.left
                        && p900.secondaryPanePx.left >= p900.hingeRectPx.right
                        && !p900.primaryPanePx.intersects(p900.hingeRectPx)
                        && !p900.secondaryPanePx.intersects(p900.hingeRectPx)
                        && !p900.detailMediaSlotPx.intersects(p900.hingeRectPx),
                "Viewport 5 (900x700dp vertical hinge): BOOK_VERTICAL_HINGE excludes >=24dp center hinge cleanly");

        // 5b. 900x700 FLAT physical vertical hinge (width 36dp) -> still BOOK_VERTICAL_HINGE with
        // >=36dp gap!
        FoldFeatureInfo flatPhysicalHinge =
                new FoldFeatureInfo(
                        true,
                        new RectPx(dp(432, d), 0, dp(468, d), dp(700, d)),
                        FoldFeatureInfo.ORIENTATION_VERTICAL,
                        FoldFeatureInfo.STATE_FLAT,
                        FoldFeatureInfo.TYPE_HINGE,
                        true,
                        FoldFeatureInfo.OCCLUSION_FULL);
        Spec p900Physical =
                MobilePostureLayout.compute(
                        snapDp(900, 700, d, 1f, stdBars, InsetsPx.EMPTY, flatPhysicalHinge, false),
                        0,
                        0,
                        0,
                        0);
        check(
                p900Physical.posture == Posture.BOOK_VERTICAL_HINGE
                        && p900Physical.detailIsTwoPane
                        && p900Physical.hingeRectPx.width() == dp(36, d)
                        && p900Physical.primaryPanePx.right == dp(432, d)
                        && p900Physical.secondaryPanePx.left == dp(468, d),
                "Viewport 5b (900x700dp FLAT physical 36dp hinge): honors full physical hinge exclusion");

        // 6. 800x720 horizontal hinge -> TABLETOP_HORIZONTAL_HINGE
        FoldFeatureInfo horizFold =
                new FoldFeatureInfo(
                        true,
                        new RectPx(0, dp(360, d), dp(800, d), dp(360, d)),
                        FoldFeatureInfo.ORIENTATION_HORIZONTAL,
                        FoldFeatureInfo.STATE_HALF_OPENED,
                        FoldFeatureInfo.TYPE_FOLD,
                        true,
                        FoldFeatureInfo.OCCLUSION_NONE);
        WindowSnapshot s800t = snapDp(800, 720, d, 1f, stdBars, InsetsPx.EMPTY, horizFold, false);
        Spec p800t = MobilePostureLayout.compute(s800t, 0, 0, 0, 0);
        check(
                p800t.posture == Posture.TABLETOP_HORIZONTAL_HINGE
                        && p800t.homeMode == HeroLayoutMode.TABLETOP_TOP_MEDIA_BOTTOM_DECK
                        && p800t.detailMode == HeroLayoutMode.TABLETOP_TOP_MEDIA_BOTTOM_DECK
                        && p800t.detailIsTabletop
                        && !p800t.detailIsTwoPane
                        && p800t.hingeRectPx.height() >= dp(16, d)
                        && p800t.primaryPanePx.bottom <= p800t.hingeRectPx.top
                        && p800t.secondaryPanePx.top >= p800t.hingeRectPx.bottom
                        && p800t.detailTopMediaPaneHeightPx == p800t.primaryPanePx.height()
                        && p800t.detailMediaSlotPx.equals(p800t.primaryPanePx)
                        && !p800t.primaryPanePx.intersects(p800t.hingeRectPx)
                        && !p800t.secondaryPanePx.intersects(p800t.hingeRectPx),
                "Viewport 6 (800x720dp horizontal hinge): TABLETOP_HORIZONTAL_HINGE splits top media and bottom deck cleanly");

        // 7. 800x1280 tablet portrait -> TABLET_PORTRAIT (left-aligned hero revealing next row
        // below)
        WindowSnapshot s800p =
                snapDp(800, 1280, d, 1f, stdBars, InsetsPx.EMPTY, FoldFeatureInfo.NONE, false);
        Spec p800p = MobilePostureLayout.compute(s800p, 0, 0, 0, dp(84, d));
        int revealedBelowDp = Math.round((dp(1280, d) - p800p.homeHeroHeightPx) / d);
        check(
                p800p.posture == Posture.TABLET_PORTRAIT
                        && p800p.homeMode == HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL
                        && p800p.detailMode == HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL
                        && !p800p.homeHeroTitleCentered
                        && !p800p.detailHeroTitleCentered
                        && p800p.homeHeroShowInlineActions
                        && p800p.homeHeroPreferLandscapeArt
                        && p800p.homeHeroHeightPx == dp(560, d)
                        && revealedBelowDp >= 700,
                "Viewport 7 (800x1280dp): TABLET_PORTRAIT left-aligned hero (560dp) reveals next row below ("
                        + revealedBelowDp
                        + "dp)");

        // 8. 1280x800 tablet landscape -> TABLET_LANDSCAPE true 16:9 stage
        WindowSnapshot s1280 =
                snapDp(1280, 800, d, 1f, stdBars, InsetsPx.EMPTY, FoldFeatureInfo.NONE, false);
        Spec p1280 = MobilePostureLayout.compute(s1280, dp(94, d), 0, 0, 0);
        check(
                p1280.posture == Posture.TABLET_LANDSCAPE
                        && p1280.homeMode == HeroLayoutMode.TABLET_LANDSCAPE_STAGE_16_9
                        && p1280.detailMode == HeroLayoutMode.TABLET_LANDSCAPE_STAGE_16_9
                        && p1280.homeHeroPreferLandscapeArt
                        && p1280.detailHeroPreferLandscapeArt
                        && !p1280.homeHeroTitleCentered
                        && !p1280.detailHeroTitleCentered
                        && p1280.homeHeroShowInlineActions
                        && p1280.homeHeroWidthPx == dp(1280 - 94, d)
                        && p1280.homeHeroHeightPx <= Math.round(dp(800, d) * 0.72f)
                        && p1280.detailHeroHeightPx <= Math.round(dp(800, d) * 0.74f),
                "Viewport 8 (1280x800dp): TABLET_LANDSCAPE 16:9 stage leaves next-shelf peek room");

        // 8b. 1024x768 with 94dp rail -> stageW=930dp, true 16:9 = 523dp (< 72% of 768 = 553dp)
        Spec p1024 =
                MobilePostureLayout.compute(
                        snapDp(
                                1024,
                                768,
                                d,
                                1f,
                                stdBars,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        dp(94, d),
                        0,
                        0,
                        0);
        int expected16x9 = Math.round(p1024.homeHeroWidthPx * 9f / 16f);
        check(
                p1024.posture == Posture.TABLET_LANDSCAPE
                        && p1024.homeHeroHeightPx == expected16x9
                        && p1024.detailHeroHeightPx == expected16x9,
                "Viewport 8b (1024x768dp + 94dp rail): exact 16:9 stage height ("
                        + expected16x9
                        + "px)");

        // 9. 390x800 split-screen -> SPLIT_COMPACT
        WindowSnapshot s390 =
                snapDp(390, 800, d, 1f, stdBars, InsetsPx.EMPTY, FoldFeatureInfo.NONE, true);
        Spec p390 = MobilePostureLayout.compute(s390, 0, 0, 0, dp(84, d));
        check(
                p390.posture == Posture.SPLIT_COMPACT
                        && p390.homeMode == HeroLayoutMode.PORTRAIT_CENTERED
                        && p390.detailMode == HeroLayoutMode.PORTRAIT_CENTERED
                        && p390.homeHeroTitleCentered
                        && !p390.detailIsTwoPane
                        && p390.minTouchTargetPx >= dp(48, d)
                        && p390.homeHeroWidthPx == dp(390, d),
                "Viewport 9 (390x800dp multi-window): SPLIT_COMPACT single column with >=48dp touch targets");
    }

    private static void test2_CapacityDegradationAndSafeArea() {
        final float d = 2f;
        final InsetsPx stdBars = new InsetsPx(0, dp(24, d), 0, dp(24, d));

        // Low-height landscape capacity failure on tiny 480x260 window
        Spec tinyLand =
                MobilePostureLayout.compute(
                        snapDp(
                                480,
                                260,
                                d,
                                1f,
                                InsetsPx.EMPTY,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        0,
                        0,
                        0,
                        0);
        check(
                tinyLand.posture == Posture.LOW_HEIGHT_LANDSCAPE
                        && !tinyLand.lowLandscapeFitsTwoColumns
                        && tinyLand.homeMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED
                        && tinyLand.detailMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED
                        && !tinyLand.detailIsTwoPane,
                "Low-height landscape tiny window (480x260dp) degrades gracefully to COMPACT_SINGLE_CENTERED");

        // Low-height landscape capacity failure at 200% font scale (740x360)
        Spec bigFontLand =
                MobilePostureLayout.compute(
                        snapDp(
                                740,
                                360,
                                d,
                                2.0f,
                                stdBars,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        0,
                        0,
                        0,
                        0);
        check(
                bigFontLand.posture == Posture.LOW_HEIGHT_LANDSCAPE
                        && !bigFontLand.lowLandscapeFitsTwoColumns
                        && bigFontLand.homeMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED
                        && !bigFontLand.detailIsTwoPane
                        && bigFontLand.minTouchTargetPx >= dp(48, d),
                "Low-height landscape at 200% fontScale degrades cleanly instead of clipping");

        // Near-square sidebar capacity degradation: 720x760 with 94dp left rail -> colCapacity =
        // 305dp < 316dp
        Spec nearSquareRail =
                MobilePostureLayout.compute(
                        snapDp(
                                720,
                                760,
                                d,
                                1f,
                                stdBars,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        dp(94, d),
                        0,
                        0,
                        0);
        check(
                nearSquareRail.posture == Posture.NEAR_SQUARE_INNER
                        && !nearSquareRail.nearSquareFitsTwoColumns
                        && nearSquareRail.homeMode == HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL
                        && !nearSquareRail.detailIsTwoPane,
                "Near-square inner screen (720x760dp) with 94dp sidebar degrades cleanly to single column");

        // Near-square landscape orientation (760x720) with wide 120dp rail -> degrades to
        // COMPACT_SINGLE_CENTERED
        Spec nearSquareLandRail =
                MobilePostureLayout.compute(
                        snapDp(
                                760,
                                720,
                                d,
                                1f,
                                stdBars,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        dp(120, d),
                        0,
                        0,
                        0);
        check(
                nearSquareLandRail.posture == Posture.NEAR_SQUARE_INNER
                        && !nearSquareLandRail.nearSquareFitsTwoColumns
                        && nearSquareLandRail.homeMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED
                        && !nearSquareLandRail.detailIsTwoPane,
                "Near-square landscape (760x720dp) with 120dp sidebar degrades to COMPACT_SINGLE_CENTERED");

        // Flat seamless fold (TYPE_FOLD, STATE_FLAT, isSeparating=false) stays NEAR_SQUARE_INNER,
        // NOT Book!
        FoldFeatureInfo flatSeamlessFold =
                new FoldFeatureInfo(
                        true,
                        new RectPx(dp(360, d), 0, dp(360, d), dp(760, d)),
                        FoldFeatureInfo.ORIENTATION_VERTICAL,
                        FoldFeatureInfo.STATE_FLAT,
                        FoldFeatureInfo.TYPE_FOLD,
                        false,
                        FoldFeatureInfo.OCCLUSION_NONE);
        Spec flatInner =
                MobilePostureLayout.compute(
                        snapDp(720, 760, d, 1f, stdBars, InsetsPx.EMPTY, flatSeamlessFold, false),
                        0,
                        0,
                        0,
                        dp(84, d));
        check(
                flatInner.posture == Posture.NEAR_SQUARE_INNER
                        && flatInner.nearSquareFitsTwoColumns,
                "Flat seamless vertical fold (TYPE_FOLD, STATE_FLAT, non-separating) stays NEAR_SQUARE_INNER");

        // Book narrow pane degradation: 460x700 vertical center hinge -> panes ~218dp < 240dp ->
        // single-column
        FoldFeatureInfo narrowVertHinge =
                new FoldFeatureInfo(
                        true,
                        new RectPx(dp(230, d), 0, dp(230, d), dp(700, d)),
                        FoldFeatureInfo.ORIENTATION_VERTICAL,
                        FoldFeatureInfo.STATE_HALF_OPENED,
                        FoldFeatureInfo.TYPE_FOLD,
                        true,
                        FoldFeatureInfo.OCCLUSION_NONE);
        Spec narrowBook =
                MobilePostureLayout.compute(
                        snapDp(460, 700, d, 1f, stdBars, InsetsPx.EMPTY, narrowVertHinge, false),
                        0,
                        0,
                        0,
                        0);
        check(
                narrowBook.posture == Posture.BOOK_VERTICAL_HINGE
                        && !narrowBook.detailIsTwoPane
                        && narrowBook.homeMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                "Book posture with pane <240dp degrades safely to single-column");

        // Tabletop shallow pane degradation: 800x360 horizontal center hinge -> panes <180dp ->
        // single-column
        FoldFeatureInfo shallowHorizHinge =
                new FoldFeatureInfo(
                        true,
                        new RectPx(0, dp(180, d), dp(800, d), dp(180, d)),
                        FoldFeatureInfo.ORIENTATION_HORIZONTAL,
                        FoldFeatureInfo.STATE_HALF_OPENED,
                        FoldFeatureInfo.TYPE_FOLD,
                        true,
                        FoldFeatureInfo.OCCLUSION_NONE);
        Spec shallowTabletop =
                MobilePostureLayout.compute(
                        snapDp(800, 360, d, 1f, stdBars, InsetsPx.EMPTY, shallowHorizHinge, false),
                        0,
                        0,
                        0,
                        0);
        check(
                shallowTabletop.posture == Posture.TABLETOP_HORIZONTAL_HINGE
                        && !shallowTabletop.detailIsTabletop
                        && shallowTabletop.homeMode == HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                "Tabletop posture with pane <180dp degrades safely to single-column");

        // Safe-area deduction with ZERO double subtraction across systemBars, cutout, and chrome!
        WindowSnapshot overlapSnap =
                snapDp(
                        1280,
                        800,
                        d,
                        1f,
                        new InsetsPx(dp(12, d), dp(32, d), dp(12, d), dp(24, d)),
                        new InsetsPx(dp(44, d), dp(40, d), 0, 0),
                        FoldFeatureInfo.NONE,
                        false);
        Spec overlapSpec =
                MobilePostureLayout.compute(
                        overlapSnap,
                        dp(138, d), // measured left rail width already including 44dp cutout
                        0,
                        0,
                        dp(98, d)); // total bottom clearance already including 24dp nav bar
        check(
                overlapSpec.combinedSafeInsetsPx.equals(
                                new InsetsPx(dp(44, d), dp(40, d), dp(12, d), dp(24, d)))
                        && overlapSpec.safeRectPx.left == dp(138, d)
                        && overlapSpec.safeRectPx.top == dp(40, d)
                        && overlapSpec.safeRectPx.right == dp(1280 - 12, d)
                        && overlapSpec.safeRectPx.bottom == dp(800 - 98, d),
                "Safe area merges systemBars, DisplayCutout, rail, and dock with zero double-subtraction");

        // Hinge outside horizontal safe bounds (split-screen app on one side of fold) ->
        // SPLIT_COMPACT
        FoldFeatureInfo edgeFold =
                new FoldFeatureInfo(
                        true,
                        new RectPx(dp(390, d), 0, dp(390, d), dp(800, d)),
                        FoldFeatureInfo.ORIENTATION_VERTICAL,
                        FoldFeatureInfo.STATE_HALF_OPENED,
                        FoldFeatureInfo.TYPE_FOLD,
                        true,
                        FoldFeatureInfo.OCCLUSION_NONE);
        Spec splitEdgeFold =
                MobilePostureLayout.compute(
                        snapDp(390, 800, d, 1f, stdBars, InsetsPx.EMPTY, edgeFold, true),
                        0,
                        0,
                        0,
                        dp(84, d));
        check(
                splitEdgeFold.posture == Posture.SPLIT_COMPACT
                        && splitEdgeFold.hingeRectPx.isEmpty()
                        && !splitEdgeFold.detailIsTwoPane,
                "Vertical hinge on window boundary (split-screen half) does not trigger Book posture");

        // Value-type invariants for MobileWindowState
        RectPx rectA = new RectPx(10, 20, 110, 220);
        RectPx rectB = new RectPx(10, 20, 110, 220);
        InsetsPx insA = new InsetsPx(-5, 30, 10, 40);
        InsetsPx insB = new InsetsPx(20, 10, 0, 50);
        check(
                rectA.equals(rectB)
                        && rectA.hashCode() == rectB.hashCode()
                        && rectA.width() == 100
                        && rectA.height() == 200
                        && rectA.centerX() == 60
                        && rectA.centerY() == 120
                        && !rectA.isEmpty()
                        && RectPx.EMPTY.isEmpty()
                        && insA.left == 0
                        && insA.max(insB).equals(new InsetsPx(20, 30, 10, 50)),
                "MobileWindowState value types preserve immutability, geometry, and equals/hashCode");

        // 200% fontScale expands title height moderately while staying strictly inside hero bounds
        Spec phone100 =
                MobilePostureLayout.compute(
                        snapDp(
                                344,
                                882,
                                d,
                                1.0f,
                                stdBars,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        0,
                        0,
                        0,
                        dp(84, d));
        Spec phone200 =
                MobilePostureLayout.compute(
                        snapDp(
                                344,
                                882,
                                d,
                                2.0f,
                                stdBars,
                                InsetsPx.EMPTY,
                                FoldFeatureInfo.NONE,
                                false),
                        0,
                        0,
                        0,
                        dp(84, d));
        check(
                phone200.homeHeroTitleMaxHeightPx > phone100.homeHeroTitleMaxHeightPx
                        && phone200.homeHeroTitleMaxHeightPx
                                <= Math.round(phone200.homeHeroHeightPx * 0.34f)
                        && phone200.homeHeroTitleMaxWidthPx <= phone200.safeRectPx.width()
                        && phone200.minTouchTargetPx >= dp(48, d),
                "200% fontScale expands title height moderately within bounds and preserves >=48dp touch targets");
    }

    private static void test3_CoordinateTranslationAndTrackerHelpers(Path root) throws Exception {
        // 1. Hinge-to-container translation (physical hinge, zero-thickness crease, out-of-bounds)
        RectPx physicalHinge = new RectPx(876, 48, 924, 1352);
        RectPx localHinge =
                MobilePostureLayout.translateRectToContainer(physicalHinge, 188, 48, 1612, 1304);
        check(
                localHinge.equals(new RectPx(688, 0, 736, 1304)),
                "translateRectToContainer offsets and clips physical hinge accurately into content container");

        RectPx zeroCrease = new RectPx(900, 0, 900, 1400);
        RectPx localCrease =
                MobilePostureLayout.translateRectToContainer(zeroCrease, 200, 100, 1400, 1200);
        RectPx zeroHorizCrease = new RectPx(0, 720, 1600, 720);
        RectPx localHorizCrease =
                MobilePostureLayout.translateRectToContainer(zeroHorizCrease, 100, 48, 1400, 1300);
        check(
                localCrease.equals(new RectPx(700, 0, 700, 1200))
                        && localHorizCrease.equals(new RectPx(0, 672, 1400, 672)),
                "translateRectToContainer preserves zero-thickness vertical and horizontal fold creases");

        RectPx offscreen =
                MobilePostureLayout.translateRectToContainer(physicalHinge, 1000, 0, 800, 1400);
        check(
                offscreen.isEmpty(),
                "translateRectToContainer returns EMPTY when hinge lies outside child container");

        // 2. WindowExtensions v1 (Activity) + v2 (Context) reflective method matcher
        Method v1 =
                FakeWindowLayoutComponent.class.getMethod(
                        "addWindowLayoutInfoListener", Activity.class, Consumer.class);
        Method v2 =
                FakeWindowLayoutComponent.class.getMethod(
                        "addWindowLayoutInfoListener",
                        Context.class,
                        FakeExtensionsCoreConsumer.class);
        Method bad =
                FakeWindowLayoutComponent.class.getMethod(
                        "addWindowLayoutInfoListener", String.class, Consumer.class);
        check(
                MobileWindowTracker.isCompatibleExtensionsAddMethod(v1)
                        && MobileWindowTracker.isCompatibleExtensionsAddMethod(v2)
                        && !MobileWindowTracker.isCompatibleExtensionsAddMethod(bad),
                "MobileWindowTracker matches both WindowExtensions v1 (Activity) and v2 (Context) listeners");

        // 3. OEM FoldingFeature normalization (including FLAT physical hinge + FLAT seamless fold)
        FoldFeatureInfo normFlatHinge =
                MobileWindowTracker.normalizeFoldFeature(
                        new RectPx(880, 0, 920, 1400),
                        FoldFeatureInfo.STATE_FLAT,
                        FoldFeatureInfo.TYPE_HINGE,
                        null,
                        null,
                        null);
        FoldFeatureInfo normFlatFold =
                MobileWindowTracker.normalizeFoldFeature(
                        new RectPx(720, 0, 720, 1520),
                        FoldFeatureInfo.STATE_FLAT,
                        FoldFeatureInfo.TYPE_FOLD,
                        null,
                        null,
                        null);
        FoldFeatureInfo normHalfHoriz =
                MobileWindowTracker.normalizeFoldFeature(
                        new RectPx(0, 720, 1600, 720),
                        FoldFeatureInfo.STATE_HALF_OPENED,
                        FoldFeatureInfo.TYPE_FOLD,
                        null,
                        null,
                        null);
        check(
                normFlatHinge.present
                        && normFlatHinge.orientation == FoldFeatureInfo.ORIENTATION_VERTICAL
                        && normFlatHinge.isSeparating
                        && normFlatHinge.occlusionType == FoldFeatureInfo.OCCLUSION_FULL
                        && normFlatHinge.isVerticalSeparating(),
                "normalizeFoldFeature preserves FLAT physical hinge as vertical separating + full occlusion");
        check(
                normFlatFold.present
                        && normFlatFold.orientation == FoldFeatureInfo.ORIENTATION_VERTICAL
                        && !normFlatFold.isSeparating
                        && normFlatFold.occlusionType == FoldFeatureInfo.OCCLUSION_NONE
                        && !normFlatFold.isActiveFoldOrHinge(),
                "normalizeFoldFeature keeps FLAT seamless fold present but non-separating");
        check(
                normHalfHoriz.present
                        && normHalfHoriz.orientation == FoldFeatureInfo.ORIENTATION_HORIZONTAL
                        && normHalfHoriz.isSeparating
                        && normHalfHoriz.occlusionType == FoldFeatureInfo.OCCLUSION_NONE
                        && normHalfHoriz.isHorizontalSeparating(),
                "normalizeFoldFeature derives HORIZONTAL separating tabletop from zero-height half-opened bounds");

        // 4. API 23 no-folding-feature fallback & MobileWindowTracker deduplication / test override
        MobileWindowTracker tracker = new MobileWindowTracker(null);
        AtomicInteger notifyCount = new AtomicInteger();
        tracker.addListener(snap -> notifyCount.incrementAndGet());

        WindowSnapshot api23Fallback = tracker.currentSnapshot();
        Spec fallbackSpec = tracker.computeSpec(0, 0, 0, 0);
        check(
                api23Fallback != null
                        && !api23Fallback.foldFeature.present
                        && fallbackSpec.posture == Posture.COMPACT_PORTRAIT
                        && fallbackSpec.hingeRectPx.isEmpty(),
                "API 23 / null-folding-feature fallback produces valid COMPACT_PORTRAIT spec");

        WindowSnapshot ov1 =
                snapDp(
                        1280,
                        800,
                        2f,
                        1f,
                        InsetsPx.EMPTY,
                        InsetsPx.EMPTY,
                        FoldFeatureInfo.NONE,
                        false);
        WindowSnapshot ov1Equal =
                snapDp(
                        1280,
                        800,
                        2f,
                        1f,
                        InsetsPx.EMPTY,
                        InsetsPx.EMPTY,
                        FoldFeatureInfo.NONE,
                        false);
        tracker.setTestOverride(ov1);
        tracker.setTestOverride(ov1Equal);
        check(
                notifyCount.get() == 1
                        && tracker.computeSpec(0, 0, 0, 0).posture == Posture.TABLET_LANDSCAPE,
                "MobileWindowTracker deduplicates identical WindowSnapshots via equals()");
        tracker.clearTestOverride();
        check(
                notifyCount.get() == 2
                        && tracker.computeSpec(0, 0, 0, 0).posture == Posture.COMPACT_PORTRAIT,
                "MobileWindowTracker.clearTestOverride() restores live snapshot and notifies once");

        // 5. TvLayoutPolicy.percent(90) fix & FoldableTabletopController static bugfix guards
        check(
                TvLayoutPolicy.percent(90) == 90
                        && TvLayoutPolicy.percent(100) == 100
                        && TvLayoutPolicy.percent(110) == 110
                        && TvLayoutPolicy.percent(120) == 120
                        && TvLayoutPolicy.percent(999) == 100
                        && TvLayoutPolicy.percent(50) == 100
                        && TvLayoutPolicy.deviceDensityDpi(
                                        1080, 2400, 90, TvLayoutPolicy.FORM_PHONE)
                                < TvLayoutPolicy.deviceDensityDpi(
                                        1080, 2400, 100, TvLayoutPolicy.FORM_PHONE),
                "TvLayoutPolicy.percent accepts 90..120 while normalizing outliers to 100");

        String tabletopSrc =
                new String(
                        Files.readAllBytes(
                                root.resolve(
                                        "android-mobile/src/main/java/com/pilipala/marcomovie/FoldableTabletopController.java")),
                        StandardCharsets.UTF_8);
        check(
                tabletopSrc.contains("pts[0].isAssignableFrom(Activity.class)")
                        && !tabletopSrc.contains("Activity.class.isAssignableFrom(pts[0])")
                        && tabletopSrc.contains("unregisterHingeSensor()"),
                "FoldableTabletopController fixes WindowExtensions v2 reflection and hinge sensor double-registration");
    }

    public static void main(String[] args) throws Exception {
        Path root = args.length > 0 ? Paths.get(args[0]) : Paths.get(".").toAbsolutePath();
        test1_TargetViewportMatrix();
        test2_CapacityDegradationAndSafeArea();
        test3_CoordinateTranslationAndTrackerHelpers(root);
        System.out.println("OK " + passed + " mobile posture layout checks passed.");
    }
}
