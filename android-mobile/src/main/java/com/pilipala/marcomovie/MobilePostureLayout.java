package com.pilipala.marcomovie;

import com.pilipala.marcomovie.MobileWindowState.FoldFeatureInfo;
import com.pilipala.marcomovie.MobileWindowState.InsetsPx;
import com.pilipala.marcomovie.MobileWindowState.RectPx;
import com.pilipala.marcomovie.MobileWindowState.WindowSnapshot;

/**
 * Pure-JVM responsive posture classifier and layout geometry calculator for Marco Movie Android
 * Mobile across phones, wide/narrow foldable cover screens, unfolded inner screens, Book/Tabletop
 * hinged postures, tablets, and multi-window split-screen.
 *
 * <p>All calculations operate solely on {@link WindowSnapshot} and chrome clearances, deducting
 * system bars, {@code DisplayCutout}, side rails, top/bottom docks, and separating/occluding
 * hinges without double-subtraction.
 */
public final class MobilePostureLayout {
    public enum Posture {
        COMPACT_PORTRAIT,
        WIDE_COVER_SINGLE,
        LOW_HEIGHT_LANDSCAPE,
        NEAR_SQUARE_INNER,
        BOOK_VERTICAL_HINGE,
        TABLETOP_HORIZONTAL_HINGE,
        TABLET_PORTRAIT,
        TABLET_LANDSCAPE,
        SPLIT_COMPACT
    }

    public enum HeroLayoutMode {
        PORTRAIT_CENTERED,
        COMPACT_SINGLE_CENTERED,
        LOW_LANDSCAPE_SPLIT,
        DUAL_CABIN_LEFT_ART_RIGHT_INFO,
        BOOK_LEFT_ART_RIGHT_DECK,
        TABLETOP_TOP_MEDIA_BOTTOM_DECK,
        TABLET_PORTRAIT_LEFT_REVEAL,
        TABLET_LANDSCAPE_STAGE_16_9
    }

    /** Complete immutable layout specification computed for the current window and chrome state. */
    public static final class Spec {
        public final Posture posture;
        public final HeroLayoutMode homeMode;
        public final HeroLayoutMode detailMode;
        public final float windowWidthDp;
        public final float windowHeightDp;
        public final float density;
        public final float fontScale;
        public final int windowWidthPx;
        public final int windowHeightPx;
        public final InsetsPx combinedSafeInsetsPx;
        public final int sideRailLeftPx;
        public final int sideRailRightPx;
        public final int topDockPx;
        public final int bottomDockPx;
        public final RectPx safeRectPx;
        public final RectPx hingeRectPx;
        public final RectPx primaryPanePx;
        public final RectPx secondaryPanePx;
        public final RectPx detailMediaSlotPx;
        public final int homeHeroWidthPx;
        public final int homeHeroHeightPx;
        public final boolean homeHeroTitleCentered;
        public final int homeHeroTitleMaxWidthPx;
        public final int homeHeroTitleMaxHeightPx;
        public final boolean homeHeroPreferLandscapeArt;
        public final boolean homeHeroShowInlineActions;
        public final int detailHeroHeightPx;
        public final boolean detailHeroTitleCentered;
        public final int detailHeroTitleMaxWidthPx;
        public final int detailHeroTitleMaxHeightPx;
        public final boolean detailHeroPreferLandscapeArt;
        public final boolean detailIsTwoPane;
        public final boolean detailIsTabletop;
        public final int detailTopMediaPaneHeightPx;
        public final int minTouchTargetPx;
        public final int horizontalMarginPx;
        public final boolean lowLandscapeFitsTwoColumns;
        public final boolean nearSquareFitsTwoColumns;

        public Spec(
                Posture posture,
                HeroLayoutMode homeMode,
                HeroLayoutMode detailMode,
                float windowWidthDp,
                float windowHeightDp,
                float density,
                float fontScale,
                int windowWidthPx,
                int windowHeightPx,
                InsetsPx combinedSafeInsetsPx,
                int sideRailLeftPx,
                int sideRailRightPx,
                int topDockPx,
                int bottomDockPx,
                RectPx safeRectPx,
                RectPx hingeRectPx,
                RectPx primaryPanePx,
                RectPx secondaryPanePx,
                RectPx detailMediaSlotPx,
                int homeHeroWidthPx,
                int homeHeroHeightPx,
                boolean homeHeroTitleCentered,
                int homeHeroTitleMaxWidthPx,
                int homeHeroTitleMaxHeightPx,
                boolean homeHeroPreferLandscapeArt,
                boolean homeHeroShowInlineActions,
                int detailHeroHeightPx,
                boolean detailHeroTitleCentered,
                int detailHeroTitleMaxWidthPx,
                int detailHeroTitleMaxHeightPx,
                boolean detailHeroPreferLandscapeArt,
                boolean detailIsTwoPane,
                boolean detailIsTabletop,
                int detailTopMediaPaneHeightPx,
                int minTouchTargetPx,
                int horizontalMarginPx,
                boolean lowLandscapeFitsTwoColumns,
                boolean nearSquareFitsTwoColumns) {
            this.posture = posture;
            this.homeMode = homeMode;
            this.detailMode = detailMode;
            this.windowWidthDp = windowWidthDp;
            this.windowHeightDp = windowHeightDp;
            this.density = density;
            this.fontScale = fontScale;
            this.windowWidthPx = windowWidthPx;
            this.windowHeightPx = windowHeightPx;
            this.combinedSafeInsetsPx =
                    combinedSafeInsetsPx != null ? combinedSafeInsetsPx : InsetsPx.EMPTY;
            this.sideRailLeftPx = sideRailLeftPx;
            this.sideRailRightPx = sideRailRightPx;
            this.topDockPx = topDockPx;
            this.bottomDockPx = bottomDockPx;
            this.safeRectPx = safeRectPx != null ? safeRectPx : RectPx.EMPTY;
            this.hingeRectPx = hingeRectPx != null ? hingeRectPx : RectPx.EMPTY;
            this.primaryPanePx = primaryPanePx != null ? primaryPanePx : RectPx.EMPTY;
            this.secondaryPanePx = secondaryPanePx != null ? secondaryPanePx : RectPx.EMPTY;
            this.detailMediaSlotPx = detailMediaSlotPx != null ? detailMediaSlotPx : RectPx.EMPTY;
            this.homeHeroWidthPx = homeHeroWidthPx;
            this.homeHeroHeightPx = homeHeroHeightPx;
            this.homeHeroTitleCentered = homeHeroTitleCentered;
            this.homeHeroTitleMaxWidthPx = homeHeroTitleMaxWidthPx;
            this.homeHeroTitleMaxHeightPx = homeHeroTitleMaxHeightPx;
            this.homeHeroPreferLandscapeArt = homeHeroPreferLandscapeArt;
            this.homeHeroShowInlineActions = homeHeroShowInlineActions;
            this.detailHeroHeightPx = detailHeroHeightPx;
            this.detailHeroTitleCentered = detailHeroTitleCentered;
            this.detailHeroTitleMaxWidthPx = detailHeroTitleMaxWidthPx;
            this.detailHeroTitleMaxHeightPx = detailHeroTitleMaxHeightPx;
            this.detailHeroPreferLandscapeArt = detailHeroPreferLandscapeArt;
            this.detailIsTwoPane = detailIsTwoPane;
            this.detailIsTabletop = detailIsTabletop;
            this.detailTopMediaPaneHeightPx = detailTopMediaPaneHeightPx;
            this.minTouchTargetPx = minTouchTargetPx;
            this.horizontalMarginPx = horizontalMarginPx;
            this.lowLandscapeFitsTwoColumns = lowLandscapeFitsTwoColumns;
            this.nearSquareFitsTwoColumns = nearSquareFitsTwoColumns;
        }
    }

    private MobilePostureLayout() {}

    /**
     * Computes the responsive posture and complete layout specification for the given window
     * snapshot and chrome edge clearances.
     *
     * <p>{@code sideRailLeftPx}, {@code sideRailRightPx}, {@code topDockPx}, and {@code
     * bottomDockPx} are edge clearances measured from the corresponding window edge (e.g., {@code
     * sideRailWrap.getWidth()} or total bottom-dock clearance including navigation bar). Each edge
     * takes {@code max(combinedSafeInsets, chromeClearance)} so overlapping system bars, display
     * cutouts, and navigation chrome are never double-subtracted.
     */
    public static Spec compute(
            WindowSnapshot snap,
            int sideRailLeftPx,
            int sideRailRightPx,
            int topDockPx,
            int bottomDockPx) {
        WindowSnapshot safeSnap =
                snap != null
                        ? snap
                        : new WindowSnapshot(
                                390,
                                844,
                                1f,
                                1f,
                                InsetsPx.EMPTY,
                                InsetsPx.EMPTY,
                                null,
                                FoldFeatureInfo.NONE,
                                false,
                                false);

        final int w = Math.max(1, safeSnap.widthPx);
        final int h = Math.max(1, safeSnap.heightPx);
        final float density = safeSnap.density;
        final float fontScale = safeSnap.fontScale;
        final float wDp = w / density;
        final float hDp = h / density;
        final float aspect = wDp / Math.max(1f, hDp);

        final int railL = Math.max(0, sideRailLeftPx);
        final int railR = Math.max(0, sideRailRightPx);
        final int dockT = Math.max(0, topDockPx);
        final int dockB = Math.max(0, bottomDockPx);

        // Rule 1: Combine system bars and DisplayCutout via element-wise max, then merge with
        // chrome clearances per edge via max so overlapping insets are never double-subtracted.
        final InsetsPx combinedSafe = safeSnap.safeInsets();
        final int safeL = clampSafe(Math.max(combinedSafe.left, railL), 0, w);
        final int safeR = clampSafe(w - Math.max(combinedSafe.right, railR), safeL, w);
        final int safeT = clampSafe(Math.max(combinedSafe.top, dockT), 0, h);
        final int safeB = clampSafe(h - Math.max(combinedSafe.bottom, dockB), safeT, h);
        final RectPx safeRect = new RectPx(safeL, safeT, safeR, safeB);

        final int usableWPx = safeRect.width();
        final int usableHPx = safeRect.height();
        final float usableWDp = usableWPx / density;
        final float usableHDp = usableHPx / density;

        final int minTouchTargetPx = Math.max((int) Math.ceil(48f * density), 48);
        int rawMarginPx =
                wDp < 360f
                        ? dpToPx(16f, density)
                        : (wDp < 600f ? dpToPx(20f, density) : dpToPx(24f, density));
        final int horizontalMarginPx =
                usableWPx > 0 ? Math.min(rawMarginPx, Math.max(0, usableWPx / 6)) : rawMarginPx;

        // Moderate title height allowance boost for large accessibility font scales (e.g. 200%),
        // always clamped strictly inside the containing hero/pane bounds below.
        final float titleHeightScale =
                fontScale > 1.3f ? Math.min(1.38f, 1f + (fontScale - 1f) * 0.38f) : 1f;

        final FoldFeatureInfo ff = safeSnap.foldFeature;

        // Priority 1: Book posture — separating/occluding vertical fold/hinge strictly inside
        // horizontal safe bounds.
        if (ff != null
                && ff.isVerticalSeparating()
                && isVerticalHingeInside(ff.boundsInWindow, safeRect)) {
            RectPx raw = ff.boundsInWindow;
            int gapPx = Math.max(raw.width(), dpToPx(24f, density));
            int centerX = clampSafe(raw.centerX(), safeRect.left, safeRect.right);
            int hingeL = Math.max(safeRect.left, centerX - gapPx / 2);
            int hingeR = Math.min(safeRect.right, hingeL + gapPx);
            if (hingeR - hingeL < gapPx) {
                hingeL = Math.max(safeRect.left, hingeR - gapPx);
            }
            RectPx hingeRect = new RectPx(hingeL, safeRect.top, hingeR, safeRect.bottom);
            RectPx leftPane = new RectPx(safeRect.left, safeRect.top, hingeL, safeRect.bottom);
            RectPx rightPane = new RectPx(hingeR, safeRect.top, safeRect.right, safeRect.bottom);

            float leftPaneDp = leftPane.width() / density;
            float rightPaneDp = rightPane.width() / density;
            boolean bookFits = leftPaneDp >= 240f && rightPaneDp >= 240f && usableHDp >= 240f;

            if (bookFits) {
                int homeHeroW = leftPane.width();
                int homeHeroH =
                        Math.min(
                                leftPane.height(),
                                clampSafe(
                                        Math.round(leftPane.height() * 0.88f),
                                        dpToPx(260f, density),
                                        dpToPx(560f, density)));
                int detailHeroH =
                        Math.min(
                                leftPane.height(),
                                clampSafe(
                                        Math.round(leftPane.height() * 0.85f),
                                        dpToPx(240f, density),
                                        dpToPx(540f, density)));
                boolean preferLand = leftPane.width() > leftPane.height();
                int titleMaxW =
                        boundTitleWidth(
                                dpToPx(360f, density),
                                leftPane.width() - horizontalMarginPx * 2,
                                leftPane.width(),
                                density);
                int homeTitleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(84f, density) * titleHeightScale),
                                Math.round(homeHeroH * 0.32f),
                                homeHeroH);
                int detailTitleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(78f, density) * titleHeightScale),
                                Math.round(detailHeroH * 0.30f),
                                detailHeroH);
                int mediaH = Math.min(leftPane.height(), Math.round(leftPane.width() * 9f / 16f));
                RectPx mediaSlot =
                        new RectPx(
                                leftPane.left,
                                leftPane.top,
                                leftPane.right,
                                leftPane.top + Math.max(0, mediaH));

                return new Spec(
                        Posture.BOOK_VERTICAL_HINGE,
                        HeroLayoutMode.BOOK_LEFT_ART_RIGHT_DECK,
                        HeroLayoutMode.BOOK_LEFT_ART_RIGHT_DECK,
                        wDp,
                        hDp,
                        density,
                        fontScale,
                        w,
                        h,
                        combinedSafe,
                        railL,
                        railR,
                        dockT,
                        dockB,
                        safeRect,
                        hingeRect,
                        leftPane,
                        rightPane,
                        mediaSlot,
                        homeHeroW,
                        homeHeroH,
                        false,
                        titleMaxW,
                        homeTitleMaxH,
                        preferLand,
                        true,
                        detailHeroH,
                        false,
                        titleMaxW,
                        detailTitleMaxH,
                        preferLand,
                        true,
                        false,
                        0,
                        minTouchTargetPx,
                        horizontalMarginPx,
                        false,
                        false);
            }

            // Either pane < 240dp: degrade safely to single-column while reporting hinge bounds.
            return buildDegradedSingleSpec(
                    Posture.BOOK_VERTICAL_HINGE,
                    HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    hingeRect,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    titleHeightScale,
                    w >= h);
        }

        // Priority 2: Tabletop posture — separating/occluding horizontal fold/hinge strictly inside
        // vertical safe bounds.
        if (ff != null
                && ff.isHorizontalSeparating()
                && isHorizontalHingeInside(ff.boundsInWindow, safeRect)) {
            RectPx raw = ff.boundsInWindow;
            int gapPx = Math.max(raw.height(), dpToPx(16f, density));
            int centerY = clampSafe(raw.centerY(), safeRect.top, safeRect.bottom);
            int hingeT = Math.max(safeRect.top, centerY - gapPx / 2);
            int hingeB = Math.min(safeRect.bottom, hingeT + gapPx);
            if (hingeB - hingeT < gapPx) {
                hingeT = Math.max(safeRect.top, hingeB - gapPx);
            }
            RectPx hingeRect = new RectPx(safeRect.left, hingeT, safeRect.right, hingeB);
            RectPx topPane = new RectPx(safeRect.left, safeRect.top, safeRect.right, hingeT);
            RectPx bottomPane = new RectPx(safeRect.left, hingeB, safeRect.right, safeRect.bottom);

            float topPaneDp = topPane.height() / density;
            float bottomPaneDp = bottomPane.height() / density;
            boolean tabletopFits = topPaneDp >= 180f && bottomPaneDp >= 180f && usableWDp >= 240f;

            if (tabletopFits) {
                int topH = topPane.height();
                boolean preferLand = topPane.width() >= topPane.height();
                int titleMaxW =
                        boundTitleWidth(
                                dpToPx(420f, density),
                                Math.round(bottomPane.width() * 0.62f),
                                bottomPane.width() - horizontalMarginPx * 2,
                                density);
                int homeTitleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(64f, density) * titleHeightScale),
                                Math.round(bottomPane.height() * 0.32f),
                                bottomPane.height());
                int detailTitleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(60f, density) * titleHeightScale),
                                Math.round(bottomPane.height() * 0.30f),
                                bottomPane.height());

                return new Spec(
                        Posture.TABLETOP_HORIZONTAL_HINGE,
                        HeroLayoutMode.TABLETOP_TOP_MEDIA_BOTTOM_DECK,
                        HeroLayoutMode.TABLETOP_TOP_MEDIA_BOTTOM_DECK,
                        wDp,
                        hDp,
                        density,
                        fontScale,
                        w,
                        h,
                        combinedSafe,
                        railL,
                        railR,
                        dockT,
                        dockB,
                        safeRect,
                        hingeRect,
                        topPane,
                        bottomPane,
                        topPane,
                        topPane.width(),
                        topH,
                        false,
                        titleMaxW,
                        homeTitleMaxH,
                        preferLand,
                        true,
                        topH,
                        false,
                        titleMaxW,
                        detailTitleMaxH,
                        preferLand,
                        false,
                        true,
                        topH,
                        minTouchTargetPx,
                        horizontalMarginPx,
                        false,
                        false);
            }

            // Top or bottom pane < 180dp: degrade safely to single-column while preserving hinge.
            return buildDegradedSingleSpec(
                    Posture.TABLETOP_HORIZONTAL_HINGE,
                    HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    hingeRect,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    titleHeightScale,
                    w >= h);
        }

        // Priority 3: Low-height landscape (safeH < 480dp && w > h) with explicit capacity check.
        if (usableHDp < 480f && w > h) {
            final float gapDp = 16f;
            final float availWDp = Math.max(0f, usableWDp - gapDp);
            final float leftColDp = availWDp * 0.44f;
            final float rightColDp = availWDp - leftColDp;
            final float requiredHeightDp = Math.max(240f, 185f * Math.max(1f, fontScale));
            final float requiredRightColDp =
                    260f * (fontScale > 1.3f ? (1f + (fontScale - 1.3f) * 0.65f) : 1f);
            final boolean fitsTwoCols =
                    usableWDp >= 520f
                            && usableHDp >= requiredHeightDp
                            && leftColDp >= 210f
                            && rightColDp >= requiredRightColDp;

            if (fitsTwoCols) {
                int gapPx = dpToPx(gapDp, density);
                int availWPx = Math.max(0, safeRect.width() - gapPx);
                int leftWPx = Math.round(availWPx * 0.44f);
                RectPx leftPane =
                        new RectPx(
                                safeRect.left,
                                safeRect.top,
                                safeRect.left + leftWPx,
                                safeRect.bottom);
                RectPx rightPane =
                        new RectPx(
                                Math.min(safeRect.right, safeRect.left + leftWPx + gapPx),
                                safeRect.top,
                                safeRect.right,
                                safeRect.bottom);

                int homeHeroH = Math.min(safeRect.height(), dpToPx(320f, density));
                int detailHeroH = safeRect.height();
                boolean preferLand = leftPane.width() >= leftPane.height();
                int titleMaxW =
                        boundTitleWidth(
                                dpToPx(340f, density),
                                rightPane.width() - horizontalMarginPx,
                                rightPane.width(),
                                density);
                int titleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(64f, density) * titleHeightScale),
                                Math.round(rightPane.height() * 0.34f),
                                rightPane.height());

                return new Spec(
                        Posture.LOW_HEIGHT_LANDSCAPE,
                        HeroLayoutMode.LOW_LANDSCAPE_SPLIT,
                        HeroLayoutMode.LOW_LANDSCAPE_SPLIT,
                        wDp,
                        hDp,
                        density,
                        fontScale,
                        w,
                        h,
                        combinedSafe,
                        railL,
                        railR,
                        dockT,
                        dockB,
                        safeRect,
                        RectPx.EMPTY,
                        leftPane,
                        rightPane,
                        leftPane,
                        safeRect.width(),
                        homeHeroH,
                        false,
                        titleMaxW,
                        titleMaxH,
                        preferLand,
                        true,
                        detailHeroH,
                        false,
                        titleMaxW,
                        titleMaxH,
                        preferLand,
                        true,
                        false,
                        0,
                        minTouchTargetPx,
                        horizontalMarginPx,
                        true,
                        false);
            }

            return buildDegradedSingleSpec(
                    Posture.LOW_HEIGHT_LANDSCAPE,
                    HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    RectPx.EMPTY,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    titleHeightScale,
                    true);
        }

        // Priority 4: Multi-window split-screen compact portrait/narrow window.
        if (safeSnap.inMultiWindow && wDp < 600f) {
            int homeHeroH =
                    capToSafeHeight(
                            clampSafe(
                                    Math.round(h * 0.56f),
                                    dpToPx(340f, density),
                                    dpToPx(500f, density)),
                            safeRect.height(),
                            density);
            int detailHeroH =
                    capToSafeHeight(
                            clampSafe(
                                    Math.round(h * 0.50f),
                                    dpToPx(300f, density),
                                    dpToPx(460f, density)),
                            safeRect.height(),
                            density);
            int titleMaxW =
                    boundTitleWidth(
                            dpToPx(340f, density),
                            safeRect.width() - horizontalMarginPx * 2,
                            safeRect.width(),
                            density);
            int homeTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(80f, density) * titleHeightScale),
                            Math.round(homeHeroH * 0.34f),
                            homeHeroH);
            int detailTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(74f, density) * titleHeightScale),
                            Math.round(detailHeroH * 0.34f),
                            detailHeroH);
            RectPx mediaSlot = topAspectMediaSlot(safeRect, 9f / 16f);

            return new Spec(
                    Posture.SPLIT_COMPACT,
                    HeroLayoutMode.PORTRAIT_CENTERED,
                    HeroLayoutMode.PORTRAIT_CENTERED,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    RectPx.EMPTY,
                    safeRect,
                    RectPx.EMPTY,
                    mediaSlot,
                    safeRect.width(),
                    homeHeroH,
                    true,
                    titleMaxW,
                    homeTitleMaxH,
                    false,
                    false,
                    detailHeroH,
                    true,
                    titleMaxW,
                    detailTitleMaxH,
                    false,
                    false,
                    false,
                    0,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    false,
                    false);
        }

        // Priority 5: Near-square inner screen (600dp <= w < 840dp, aspect in [0.80, 1.25]) with
        // real per-column capacity check.
        if (wDp >= 600f && wDp < 840f && aspect >= 0.80f && aspect <= 1.25f) {
            final float colCapacityDp = (usableWDp - 16f) / 2f;
            final boolean fitsDualCabin = colCapacityDp >= 316f && usableHDp >= 500f;

            if (fitsDualCabin) {
                int gapPx = dpToPx(16f, density);
                int leftWPx = Math.max(0, (safeRect.width() - gapPx) / 2);
                RectPx leftPane =
                        new RectPx(
                                safeRect.left,
                                safeRect.top,
                                safeRect.left + leftWPx,
                                safeRect.bottom);
                RectPx rightPane =
                        new RectPx(
                                Math.min(safeRect.right, safeRect.left + leftWPx + gapPx),
                                safeRect.top,
                                safeRect.right,
                                safeRect.bottom);

                int homeHeroH =
                        capToSafeHeight(
                                clampSafe(
                                        Math.round(h * 0.56f),
                                        dpToPx(360f, density),
                                        dpToPx(480f, density)),
                                safeRect.height(),
                                density);
                int detailHeroH =
                        capToSafeHeight(
                                clampSafe(
                                        Math.round(h * 0.62f),
                                        dpToPx(360f, density),
                                        dpToPx(520f, density)),
                                safeRect.height(),
                                density);
                int titleMaxW =
                        boundTitleWidth(
                                dpToPx(320f, density),
                                rightPane.width() - horizontalMarginPx,
                                rightPane.width(),
                                density);
                int homeTitleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(82f, density) * titleHeightScale),
                                Math.round(homeHeroH * 0.32f),
                                homeHeroH);
                int detailTitleMaxH =
                        boundTitleHeight(
                                Math.round(dpToPx(78f, density) * titleHeightScale),
                                Math.round(detailHeroH * 0.32f),
                                detailHeroH);
                RectPx mediaSlot = topAspectMediaSlot(leftPane, 9f / 16f);

                return new Spec(
                        Posture.NEAR_SQUARE_INNER,
                        HeroLayoutMode.DUAL_CABIN_LEFT_ART_RIGHT_INFO,
                        HeroLayoutMode.DUAL_CABIN_LEFT_ART_RIGHT_INFO,
                        wDp,
                        hDp,
                        density,
                        fontScale,
                        w,
                        h,
                        combinedSafe,
                        railL,
                        railR,
                        dockT,
                        dockB,
                        safeRect,
                        RectPx.EMPTY,
                        leftPane,
                        rightPane,
                        mediaSlot,
                        safeRect.width(),
                        homeHeroH,
                        false,
                        titleMaxW,
                        homeTitleMaxH,
                        false,
                        true,
                        detailHeroH,
                        false,
                        titleMaxW,
                        detailTitleMaxH,
                        false,
                        true,
                        false,
                        0,
                        minTouchTargetPx,
                        horizontalMarginPx,
                        false,
                        true);
            }

            // Insufficient per-column capacity (e.g., wide side rail): degrade cleanly to single
            // column.
            HeroLayoutMode degraded =
                    h >= w
                            ? HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL
                            : HeroLayoutMode.COMPACT_SINGLE_CENTERED;
            boolean centered = degraded == HeroLayoutMode.COMPACT_SINGLE_CENTERED;
            boolean preferLand = degraded == HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL;
            boolean inlineActions = !centered;
            int homeHeroH =
                    capToSafeHeight(
                            clampSafe(
                                    Math.round(h * 0.48f),
                                    dpToPx(340f, density),
                                    dpToPx(500f, density)),
                            safeRect.height(),
                            density);
            int detailHeroH =
                    capToSafeHeight(
                            clampSafe(
                                    Math.round(h * 0.46f),
                                    dpToPx(320f, density),
                                    dpToPx(480f, density)),
                            safeRect.height(),
                            density);
            int rawTitleW =
                    centered
                            ? safeRect.width() - horizontalMarginPx * 2
                            : Math.round((safeRect.width() - horizontalMarginPx * 2) * 0.62f);
            int titleMaxW =
                    boundTitleWidth(dpToPx(380f, density), rawTitleW, safeRect.width(), density);
            int homeTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(84f, density) * titleHeightScale),
                            Math.round(homeHeroH * 0.32f),
                            homeHeroH);
            int detailTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(78f, density) * titleHeightScale),
                            Math.round(detailHeroH * 0.32f),
                            detailHeroH);
            RectPx mediaSlot = topAspectMediaSlot(safeRect, 9f / 16f);

            return new Spec(
                    Posture.NEAR_SQUARE_INNER,
                    degraded,
                    degraded,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    RectPx.EMPTY,
                    safeRect,
                    RectPx.EMPTY,
                    mediaSlot,
                    safeRect.width(),
                    homeHeroH,
                    centered,
                    titleMaxW,
                    homeTitleMaxH,
                    preferLand,
                    inlineActions,
                    detailHeroH,
                    centered,
                    titleMaxW,
                    detailTitleMaxH,
                    preferLand,
                    false,
                    false,
                    0,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    false,
                    false);
        }

        // Priority 6: Tablet Landscape — true 16:9 stage with next-shelf peek on Home.
        if ((wDp >= 840f || (wDp >= 600f && aspect > 1.25f)) && w >= h && hDp >= 480f) {
            int stageW = safeRect.width();
            int true16x9H = Math.round(stageW * 9f / 16f);
            int homeHeroH = clampSafe(true16x9H, dpToPx(400f, density), Math.round(h * 0.72f));
            int detailHeroH = clampSafe(true16x9H, dpToPx(380f, density), Math.round(h * 0.74f));
            int titleMaxW =
                    boundTitleWidth(
                            dpToPx(480f, density),
                            Math.round((stageW - horizontalMarginPx * 2) * 0.46f),
                            stageW - horizontalMarginPx * 2,
                            density);
            int homeTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(104f, density) * titleHeightScale),
                            Math.round(homeHeroH * 0.30f),
                            homeHeroH);
            int detailTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(96f, density) * titleHeightScale),
                            Math.round(detailHeroH * 0.30f),
                            detailHeroH);
            RectPx mediaSlot =
                    new RectPx(
                            safeRect.left,
                            safeRect.top,
                            safeRect.right,
                            safeRect.top + Math.min(safeRect.height(), detailHeroH));

            return new Spec(
                    Posture.TABLET_LANDSCAPE,
                    HeroLayoutMode.TABLET_LANDSCAPE_STAGE_16_9,
                    HeroLayoutMode.TABLET_LANDSCAPE_STAGE_16_9,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    RectPx.EMPTY,
                    safeRect,
                    RectPx.EMPTY,
                    mediaSlot,
                    stageW,
                    homeHeroH,
                    false,
                    titleMaxW,
                    homeTitleMaxH,
                    true,
                    true,
                    detailHeroH,
                    false,
                    titleMaxW,
                    detailTitleMaxH,
                    true,
                    false,
                    false,
                    0,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    false,
                    false);
        }

        // Priority 7: Tablet Portrait — left-aligned hero revealing the next row below.
        if (wDp >= 600f && h > w) {
            int homeHeroH =
                    clampSafe(Math.round(h * 0.46f), dpToPx(400f, density), dpToPx(560f, density));
            int detailHeroH =
                    clampSafe(Math.round(h * 0.45f), dpToPx(380f, density), dpToPx(540f, density));
            int titleMaxW =
                    boundTitleWidth(
                            dpToPx(420f, density),
                            Math.round((safeRect.width() - horizontalMarginPx * 2) * 0.58f),
                            safeRect.width() - horizontalMarginPx * 2,
                            density);
            int homeTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(92f, density) * titleHeightScale),
                            Math.round(homeHeroH * 0.30f),
                            homeHeroH);
            int detailTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(86f, density) * titleHeightScale),
                            Math.round(detailHeroH * 0.30f),
                            detailHeroH);
            RectPx mediaSlot = topAspectMediaSlot(safeRect, 9f / 16f);

            return new Spec(
                    Posture.TABLET_PORTRAIT,
                    HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL,
                    HeroLayoutMode.TABLET_PORTRAIT_LEFT_REVEAL,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    RectPx.EMPTY,
                    safeRect,
                    RectPx.EMPTY,
                    mediaSlot,
                    safeRect.width(),
                    homeHeroH,
                    false,
                    titleMaxW,
                    homeTitleMaxH,
                    true,
                    true,
                    detailHeroH,
                    false,
                    titleMaxW,
                    detailTitleMaxH,
                    true,
                    false,
                    false,
                    0,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    false,
                    false);
        }

        // Priority 8: Wide foldable cover screen (e.g. 466x880dp) — compact single-column.
        if (wDp >= 430f && wDp < 600f && aspect >= 0.50f && aspect < 0.96f) {
            int homeHeroH =
                    capToSafeHeight(
                            clampSafe(
                                    Math.round(h * 0.56f),
                                    dpToPx(380f, density),
                                    dpToPx(520f, density)),
                            safeRect.height(),
                            density);
            int detailHeroH =
                    capToSafeHeight(
                            clampSafe(
                                    Math.round(h * 0.50f),
                                    dpToPx(340f, density),
                                    dpToPx(460f, density)),
                            safeRect.height(),
                            density);
            int titleMaxW =
                    boundTitleWidth(
                            dpToPx(360f, density),
                            safeRect.width() - horizontalMarginPx * 2,
                            safeRect.width(),
                            density);
            int homeTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(84f, density) * titleHeightScale),
                            Math.round(homeHeroH * 0.34f),
                            homeHeroH);
            int detailTitleMaxH =
                    boundTitleHeight(
                            Math.round(dpToPx(76f, density) * titleHeightScale),
                            Math.round(detailHeroH * 0.34f),
                            detailHeroH);
            RectPx mediaSlot = topAspectMediaSlot(safeRect, 9f / 16f);

            return new Spec(
                    Posture.WIDE_COVER_SINGLE,
                    HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                    HeroLayoutMode.COMPACT_SINGLE_CENTERED,
                    wDp,
                    hDp,
                    density,
                    fontScale,
                    w,
                    h,
                    combinedSafe,
                    railL,
                    railR,
                    dockT,
                    dockB,
                    safeRect,
                    RectPx.EMPTY,
                    safeRect,
                    RectPx.EMPTY,
                    mediaSlot,
                    safeRect.width(),
                    homeHeroH,
                    true,
                    titleMaxW,
                    homeTitleMaxH,
                    false,
                    false,
                    detailHeroH,
                    true,
                    titleMaxW,
                    detailTitleMaxH,
                    false,
                    false,
                    false,
                    0,
                    minTouchTargetPx,
                    horizontalMarginPx,
                    false,
                    false);
        }

        // Priority 9: Standard phone & narrow cover screen (e.g. 344x882dp) — portrait centered.
        int homeHeroH =
                capToSafeHeight(
                        clampSafe(
                                Math.round(h * 0.60f),
                                dpToPx(400f, density),
                                dpToPx(540f, density)),
                        safeRect.height(),
                        density);
        int detailHeroH =
                capToSafeHeight(
                        clampSafe(
                                Math.round(h * 0.54f),
                                dpToPx(340f, density),
                                dpToPx(480f, density)),
                        safeRect.height(),
                        density);
        int titleMaxW =
                boundTitleWidth(
                        dpToPx(340f, density),
                        safeRect.width() - horizontalMarginPx * 2,
                        safeRect.width(),
                        density);
        int homeTitleMaxH =
                boundTitleHeight(
                        Math.round(dpToPx(84f, density) * titleHeightScale),
                        Math.round(homeHeroH * 0.34f),
                        homeHeroH);
        int detailTitleMaxH =
                boundTitleHeight(
                        Math.round(dpToPx(76f, density) * titleHeightScale),
                        Math.round(detailHeroH * 0.34f),
                        detailHeroH);
        RectPx mediaSlot = topAspectMediaSlot(safeRect, 9f / 16f);

        return new Spec(
                Posture.COMPACT_PORTRAIT,
                HeroLayoutMode.PORTRAIT_CENTERED,
                HeroLayoutMode.PORTRAIT_CENTERED,
                wDp,
                hDp,
                density,
                fontScale,
                w,
                h,
                combinedSafe,
                railL,
                railR,
                dockT,
                dockB,
                safeRect,
                RectPx.EMPTY,
                safeRect,
                RectPx.EMPTY,
                mediaSlot,
                safeRect.width(),
                homeHeroH,
                true,
                titleMaxW,
                homeTitleMaxH,
                false,
                false,
                detailHeroH,
                true,
                titleMaxW,
                detailTitleMaxH,
                false,
                false,
                false,
                0,
                minTouchTargetPx,
                horizontalMarginPx,
                false,
                false);
    }

    /**
     * Translates a rectangle in window coordinates (such as {@link Spec#hingeRectPx} or raw
     * {@link FoldFeatureInfo#boundsInWindow}) into a child container's local coordinate space and
     * clips it to {@code [0, 0, containerW, containerH]}. Supports both non-empty hinges and
     * zero-thickness fold creases.
     */
    public static RectPx translateRectToContainer(
            RectPx windowRect,
            int containerOffsetX,
            int containerOffsetY,
            int containerW,
            int containerH) {
        if (windowRect == null || containerW <= 0 || containerH <= 0) {
            return RectPx.EMPTY;
        }
        int rw = windowRect.width();
        int rh = windowRect.height();
        if (rw == 0 && rh == 0) {
            return RectPx.EMPTY;
        }
        int l = windowRect.left - containerOffsetX;
        int t = windowRect.top - containerOffsetY;
        int r = windowRect.right - containerOffsetX;
        int b = windowRect.bottom - containerOffsetY;

        // Zero-thickness vertical crease
        if (l == r && rh > 0) {
            if (l < 0 || l > containerW) return RectPx.EMPTY;
            int ct = clampSafe(t, 0, containerH);
            int cb = clampSafe(b, 0, containerH);
            if (ct >= cb) return RectPx.EMPTY;
            return new RectPx(l, ct, l, cb);
        }

        // Zero-thickness horizontal crease
        if (t == b && rw > 0) {
            if (t < 0 || t > containerH) return RectPx.EMPTY;
            int cl = clampSafe(l, 0, containerW);
            int cr = clampSafe(r, 0, containerW);
            if (cl >= cr) return RectPx.EMPTY;
            return new RectPx(cl, t, cr, t);
        }

        int cl = clampSafe(l, 0, containerW);
        int ct = clampSafe(t, 0, containerH);
        int cr = clampSafe(r, 0, containerW);
        int cb = clampSafe(b, 0, containerH);
        if (cl >= cr || ct >= cb) {
            return RectPx.EMPTY;
        }
        return new RectPx(cl, ct, cr, cb);
    }

    private static Spec buildDegradedSingleSpec(
            Posture posture,
            HeroLayoutMode mode,
            float wDp,
            float hDp,
            float density,
            float fontScale,
            int w,
            int h,
            InsetsPx combinedSafe,
            int railL,
            int railR,
            int dockT,
            int dockB,
            RectPx safeRect,
            RectPx hingeRect,
            int minTouchTargetPx,
            int horizontalMarginPx,
            float titleHeightScale,
            boolean preferLandscapeArt) {
        int safeH = safeRect.height();
        int homeHeroH =
                safeH > 0
                        ? Math.min(
                                safeH, Math.max(dpToPx(180f, density), Math.round(safeH * 0.82f)))
                        : dpToPx(200f, density);
        int detailHeroH = homeHeroH;
        int titleMaxW =
                boundTitleWidth(
                        dpToPx(340f, density),
                        safeRect.width() - horizontalMarginPx * 2,
                        safeRect.width(),
                        density);
        int titleMaxH =
                boundTitleHeight(
                        Math.round(dpToPx(72f, density) * titleHeightScale),
                        Math.round(homeHeroH * 0.36f),
                        homeHeroH);
        RectPx mediaSlot = topAspectMediaSlot(safeRect, 9f / 16f);

        return new Spec(
                posture,
                mode,
                mode,
                wDp,
                hDp,
                density,
                fontScale,
                w,
                h,
                combinedSafe,
                railL,
                railR,
                dockT,
                dockB,
                safeRect,
                hingeRect,
                safeRect,
                RectPx.EMPTY,
                mediaSlot,
                safeRect.width(),
                homeHeroH,
                true,
                titleMaxW,
                titleMaxH,
                preferLandscapeArt,
                false,
                detailHeroH,
                true,
                titleMaxW,
                titleMaxH,
                preferLandscapeArt,
                false,
                false,
                0,
                minTouchTargetPx,
                horizontalMarginPx,
                false,
                false);
    }

    private static boolean isVerticalHingeInside(RectPx bounds, RectPx safeRect) {
        if (bounds == null || safeRect == null || safeRect.width() <= 0 || safeRect.height() <= 0) {
            return false;
        }
        int cx = bounds.centerX();
        boolean spansVertical = bounds.bottom > safeRect.top && bounds.top < safeRect.bottom;
        return spansVertical && cx > safeRect.left && cx < safeRect.right;
    }

    private static boolean isHorizontalHingeInside(RectPx bounds, RectPx safeRect) {
        if (bounds == null || safeRect == null || safeRect.width() <= 0 || safeRect.height() <= 0) {
            return false;
        }
        int cy = bounds.centerY();
        boolean spansHorizontal = bounds.right > safeRect.left && bounds.left < safeRect.right;
        return spansHorizontal && cy > safeRect.top && cy < safeRect.bottom;
    }

    private static RectPx topAspectMediaSlot(RectPx pane, float heightPerWidth) {
        if (pane == null || pane.isEmpty()) return RectPx.EMPTY;
        int mediaH = Math.min(pane.height(), Math.round(pane.width() * heightPerWidth));
        return new RectPx(pane.left, pane.top, pane.right, pane.top + Math.max(0, mediaH));
    }

    private static int dpToPx(float dp, float density) {
        return Math.round(dp * density);
    }

    private static int clampSafe(int value, int min, int max) {
        if (max < min) return max;
        return Math.max(min, Math.min(max, value));
    }

    private static int capToSafeHeight(int desiredPx, int safeHeightPx, float density) {
        if (safeHeightPx <= 0) return desiredPx;
        int floor = Math.min(safeHeightPx, dpToPx(180f, density));
        return Math.max(floor, Math.min(desiredPx, safeHeightPx));
    }

    private static int boundTitleWidth(
            int ceilingPx, int preferredPx, int containerWidthPx, float density) {
        int hardMax = Math.max(0, containerWidthPx);
        if (hardMax == 0) return 0;
        int minUseful = Math.min(hardMax, dpToPx(140f, density));
        int candidate = Math.min(ceilingPx, Math.max(minUseful, preferredPx));
        return Math.min(hardMax, Math.max(1, candidate));
    }

    private static int boundTitleHeight(int desiredPx, int ratioCapPx, int containerHeightPx) {
        int hardMax = Math.max(0, containerHeightPx);
        if (hardMax == 0) return 0;
        int cap = ratioCapPx > 0 ? Math.min(hardMax, ratioCapPx) : hardMax;
        return Math.max(1, Math.min(desiredPx, cap));
    }
}
