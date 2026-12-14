package com.pilipala.marcomovie;

import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;

/** Home navigation bar. TV defaults to a scroll-shrinking immersive top bar with permanent logo. */
final class HomeDock {
    static final int ICON_HOME = 0;
    static final int ICON_SEARCH = 1;
    static final int ICON_LIVE = 2;
    static final int ICON_FAVORITE = 3;
    static final int ICON_ACCOUNT = 4;
    static final int ICON_CAST = 5;
    static final int ICON_SETTINGS = 6;
    static final int ICON_HISTORY = 8;
    static final int ICON_SOURCES = 9;

    static final int TOP_COLLAPSE_THRESHOLD_DP = 72;
    static final int TOP_EXPAND_THRESHOLD_DP = 36;
    static final long TOP_TRANSITION_DURATION_MS = 180L;
    static final float TOP_COMPACT_SCALE_RATIO = 0.88f;
    static final float TOP_COMPACT_SCALE_DELTA = 1f - TOP_COMPACT_SCALE_RATIO;

    private static android.view.animation.LinearInterpolator topLinearCache;

    private static android.view.animation.LinearInterpolator topLinear() {
        if (topLinearCache == null) {
            topLinearCache = new android.view.animation.LinearInterpolator();
        }
        return topLinearCache;
    }

    final MainActivity a;
    final FrameLayout ownerRoot;
    final LinearLayout rail;
    View brandText;
    ImageView brandMark;
    TextView warehouseStatusView;
    View edgeShade;
    android.graphics.drawable.Drawable edgeShadeCollapsed, edgeShadeExpanded;
    View topScrim;
    LinearLayout topBrandPill;
    final View[] items;
    final GlassSelection selection;
    final DockLens tvLens;
    final String[] labels;
    final String[] keys;
    final int[] iconKinds;
    final int homeIndex;

    final boolean bottomMode, topMode, horizontal, tvLeft, tvTopLabeled;
    final TvV17Navigation navigation = new TvV17Navigation();
    final HorizontalPress horizontalPress = new HorizontalPress();
    boolean expanded;
    private int lastScrollY;
    private boolean topFocused;
    private boolean topCompactTarget;
    private float displayedTopProgress;
    private float animatingTopTarget = -1f;
    private android.animation.ValueAnimator topTransitionAnimator;
    private android.animation.ValueAnimator leftExpandAnimator;
    private java.lang.ref.WeakReference<View> menuReturnRef;
    final float navScale, fitScale;
    final int crossDp, mainDp, cellDp;
    final int sideMarginDp, topMarginDp, topSafeInsetDp;
    private float runtimeOverflowScale = 1f;

    static final class AdaptiveTopMetrics {
        final float fitScale;
        final int sideMarginDp;
        final int topMarginDp;
        final int crossDp;
        final int cellDp;
        final int topSafeInsetDp;

        AdaptiveTopMetrics(
                float fitScale,
                int sideMarginDp,
                int topMarginDp,
                int crossDp,
                int cellDp,
                int topSafeInsetDp) {
            this.fitScale = fitScale;
            this.sideMarginDp = sideMarginDp;
            this.topMarginDp = topMarginDp;
            this.crossDp = crossDp;
            this.cellDp = cellDp;
            this.topSafeInsetDp = topSafeInsetDp;
        }
    }

    /**
     * Pure-JVM adaptive top navigation bar sizing across real TV resolutions (720p / 1080p / 4K /
     * ultrawide), OEM DPI scales, system font scales, and user navigation scale preferences.
     * Guarantees the left brand mark and right 8-item capsule never collide or clip.
     */
    static AdaptiveTopMetrics computeAdaptiveTopMetrics(
            int windowWidthPx,
            int windowHeightPx,
            float density,
            float fontScale,
            float requestedNavScale,
            int itemCount) {
        float safeDensity = Math.max(0.5f, density);
        float widthDp = Math.max(360f, windowWidthPx / safeDensity);
        float heightDp = Math.max(240f, windowHeightPx / safeDensity);
        int count = Math.max(1, itemCount);
        float safeReq = Math.max(0.75f, Math.min(1.25f, requestedNavScale));
        float safeFont = Math.max(0.85f, Math.min(1.35f, fontScale));

        // Proportional viewport factor against standard 960x540 TV logical canvas.
        float screenFactor = Math.min(widthDp / 960f, heightDp / 540f);
        float clampedScreen = Math.max(0.74f, Math.min(1.18f, screenFactor));
        int sideMargin = Math.max(20, Math.min(52, Math.round(widthDp * 0.045f)));
        int topMargin = Math.max(10, Math.min(22, Math.round(heightDp * 0.029f)));

        // Conservative width budget at scale=1.0: official horizontal brand asset + labeled items +
        // gap.
        float brandAtOneDp = 158f;
        float itemAtOneDp = 22f + 15f + 4f + 27f * Math.max(1f, safeFont * 0.96f) + 4f;
        float railAtOneDp = 16f + count * itemAtOneDp;
        float minGapDp = Math.max(18f, Math.min(32f, widthDp * 0.025f));
        float availableWidthDp = Math.max(220f, widthDp - sideMargin * 2f - minGapDp);
        float maxScaleByWidth = availableWidthDp / (brandAtOneDp + railAtOneDp);

        // Keep top bar height sleek (<= 10.5% of viewport height).
        float maxScaleByHeight = (heightDp * 0.105f) / 46f;

        float desired = safeReq * clampedScreen;
        float fit = Math.min(desired, Math.min(maxScaleByWidth, maxScaleByHeight));
        fit = Math.max(0.60f, Math.min(1.22f, fit));

        int cross = Math.max(32, Math.round(46f * fit));
        int cell = Math.max(26, Math.round(38f * fit));
        int safeTopInset = topMargin + cross + Math.max(20, Math.round(22f * fit));
        return new AdaptiveTopMetrics(fit, sideMargin, topMargin, cross, cell, safeTopInset);
    }

    int topSafeInsetPx() {
        if (tvTopLabeled) return a.dp(topSafeInsetDp);
        if (topMode) return a.dp(crossDp + 34);
        return a.dp(24);
    }

    int topOverlayInsetDp() {
        return topSafeInsetDp;
    }

    int leftSafeInsetPx() {
        if (tvLeft) return a.dp(Math.max(64, crossDp + 18));
        return a.dp(sideMarginDp);
    }

    int contentLeftInsetPx() {
        return leftSafeInsetPx();
    }

    int rightSafeInsetPx() {
        return a.dp(sideMarginDp);
    }

    void handleSourceNav() {
        a.chooseOrImport();
    }

    void revealTopBarFromUp() {
        if (!tvTopLabeled || items.length == 0) return;
        int targetIdx = Math.max(0, Math.min(homeIndex, items.length - 1));
        View target = items[targetIdx];
        if (target != null) {
            target.requestFocus();
        }
        updateTopFocusBoost(true);
    }

    static String[] tvNavLabels() {
        return new String[] {"首页", "片源", "搜索", "历史", "直播", "我的", "网盘", "投屏", "设置"};
    }

    static String[] tvNavKeys() {
        return new String[] {
            "nav-home",
            "nav-sources",
            "nav-search",
            "nav-history",
            "nav-live",
            "nav-favorites",
            "nav-accounts",
            "nav-cast",
            "nav-settings"
        };
    }

    static float computeTopShrinkProgress(int scrollY, int rangePx) {
        if (scrollY <= 0 || rangePx <= 0) return 0f;
        float raw = scrollY / (float) rangePx;
        return Math.max(0f, Math.min(1f, raw));
    }

    static float computeTopScrimAlpha(float progress) {
        float p = Math.max(0f, Math.min(1f, progress));
        return 0.18f + 0.76f * p;
    }

    /**
     * Hysteresis state machine for the two-target top navigation bar (expanded vs compact). Never
     * rests at intermediate scales and avoids jitter near the transition band.
     */
    static boolean resolveTopCompactTarget(
            boolean currentlyCompact,
            int scrollY,
            int collapseThresholdPx,
            int expandThresholdPx,
            boolean topFocused) {
        if (topFocused) return false;
        int collapsePx = Math.max(1, collapseThresholdPx);
        int expandPx = Math.max(0, Math.min(collapsePx - 1, expandThresholdPx));
        if (currentlyCompact) {
            return scrollY > expandPx;
        }
        return scrollY >= collapsePx;
    }

    static float computeTopScale(float progress, float overflowScale) {
        float p = Math.max(0f, Math.min(1f, progress));
        return Math.max(0.5f, overflowScale) * (1f - TOP_COMPACT_SCALE_DELTA * p);
    }

    static long computeLinearTransitionDurationMs(
            float fromProgress, float toProgress, long fullDurationMs, boolean reduced) {
        if (reduced || fullDurationMs <= 0L) return 0L;
        float dist = Math.abs(toProgress - fromProgress);
        if (dist < 0.001f) return 0L;
        return Math.max(16L, Math.round(fullDurationMs * dist));
    }

    /** Wraps horizontal navigation index continuously with no left/right dead-ends. */
    static int wrapHorizontalIndex(int current, int count, boolean left) {
        if (count <= 0) return 0;
        int cur = ((current % count) + count) % count;
        return left ? ((cur - 1 + count) % count) : ((cur + 1) % count);
    }

    /** A distinct press may wrap. A held key traverses the remaining items at a readable pace. */
    static final class HorizontalPress {
        private static final long REPEAT_INTERVAL_MS = 200;
        private long started = -1;
        private long lastMove;
        private int direction;

        int target(int index, int count, boolean left, int repeat, long downTime, long now) {
            int step = left ? -1 : 1;
            if (repeat == 0) {
                started = downTime;
                lastMove = now;
                direction = step;
                return wrapHorizontalIndex(index, count, left);
            }
            if (downTime != started || step != direction || now - lastMove < REPEAT_INTERVAL_MS)
                return index;
            lastMove = now;
            int next = index + step;
            return next >= 0 && next < count ? next : index;
        }
    }

    HomeDock(MainActivity host) {
        a = host;
        ownerRoot = host.root;
        tvLeft = a.useLeftDock();
        bottomMode = !tvLeft && a.useBottomDock();
        topMode = !tvLeft && a.useTopDock();
        horizontal = bottomMode || topMode;
        tvTopLabeled = topMode && a.isTvDevice();
        boolean tvNav = tvLeft || tvTopLabeled;
        if (tvNav) {
            java.util.List<TvNavConfig.Module> custom =
                    TvNavConfig.visibleModules(TvNavConfig.load(a));
            labels = new String[custom.size()];
            keys = new String[custom.size()];
            iconKinds = new int[custom.size()];
            int resolvedHome = 0;
            for (int i = 0; i < custom.size(); i++) {
                TvNavConfig.Module m = custom.get(i);
                labels[i] = m.label;
                keys[i] = m.key;
                iconKinds[i] = m.iconKind;
                if ("nav-home".equals(m.key)) resolvedHome = i;
            }
            homeIndex = resolvedHome;
        } else {
            labels = new String[] {"首页", "搜索", "直播", "收藏", "网盘", "投屏", "设置"};
            keys =
                    new String[] {
                        "nav-home",
                        "nav-search",
                        "nav-live",
                        "nav-favorites",
                        "nav-accounts",
                        "nav-cast",
                        "nav-settings"
                    };
            iconKinds =
                    new int[] {
                        ICON_HOME,
                        ICON_SEARCH,
                        ICON_LIVE,
                        ICON_FAVORITE,
                        ICON_ACCOUNT,
                        ICON_CAST,
                        ICON_SETTINGS
                    };
            homeIndex = 0;
        }
        items = new View[labels.length];
        navScale = Prefs.clampNavScale(a.prefs.getInt(Prefs.NAV_SCALE_PERCENT, 100)) / 100f;
        int rawMainBase =
                tvTopLabeled
                        ? 630
                        : (a.isTvDevice() ? (horizontal ? 374 : 368) : (horizontal ? 342 : 338));
        android.util.DisplayMetrics dm = a.getResources().getDisplayMetrics();
        float density = Math.max(0.5f, dm.density);
        float fontScale =
                a.getResources().getConfiguration() != null
                        ? a.getResources().getConfiguration().fontScale
                        : 1f;
        if (tvTopLabeled) {
            AdaptiveTopMetrics m =
                    computeAdaptiveTopMetrics(
                            a.windowWidth(),
                            a.windowHeight(),
                            density,
                            fontScale,
                            navScale,
                            items.length);
            fitScale = m.fitScale;
            sideMarginDp = m.sideMarginDp;
            topMarginDp = m.topMarginDp;
            crossDp = m.crossDp;
            cellDp = m.cellDp;
            topSafeInsetDp = m.topSafeInsetDp;
            mainDp = Math.round(rawMainBase * fitScale);
        } else {
            int windowMainDp =
                    Math.max(
                            260,
                            Math.round((horizontal ? a.windowWidth() : a.windowHeight()) / density)
                                    - 32);
            fitScale =
                    tvLeft
                            ? TvRailMetrics.fit(
                                    navScale,
                                    Math.max(1, a.windowHeight() - a.dp(32)),
                                    density,
                                    items.length)
                            : Math.round(rawMainBase * navScale) > windowMainDp
                                    ? Math.min(navScale, windowMainDp / (float) rawMainBase)
                                    : navScale;
            sideMarginDp = a.isTvDevice() ? 44 : 18;
            topMarginDp = 16;
            cellDp = Math.round((tvLeft ? 36 : (a.isTvDevice() ? 42 : 38)) * fitScale);
            crossDp = Math.round((tvLeft ? 46 : (a.isTvDevice() ? 56 : 50)) * fitScale);
            topSafeInsetDp = topMode ? crossDp + 34 : 24;
            mainDp = Math.round(rawMainBase * fitScale);
        }
        rail =
                new LinearLayout(a) {
                    @Override
                    protected void dispatchDraw(Canvas canvas) {
                        if (tvLens != null) tvLens.draw(canvas);
                        else if (selection != null) selection.draw(canvas);
                        super.dispatchDraw(canvas);
                    }

                    @Override
                    protected void onLayout(boolean changed, int l, int t, int r, int b) {
                        super.onLayout(changed, l, t, r, b);
                        if (tvTopLabeled) {
                            setPivotX(getWidth());
                            setPivotY(0f);
                            reconcileTopOverflow();
                        }
                        if (tvLens != null) tvLens.refresh();
                        else if (selection != null) selection.refresh();
                    }
                };
        rail.setOrientation(horizontal ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        if (tvLeft || tvTopLabeled) {
            selection = null;
            tvLens = new DockLens(a, rail, (tvTopLabeled ? 999f : 11f) * fitScale);
        } else {
            selection = new GlassSelection(a, rail, 10.5f * fitScale, true, false);
            tvLens = null;
        }
        rail.setTag("home-dock");
        rail.setGravity(Gravity.CENTER);
        rail.setClipChildren(false);
        rail.setClipToPadding(false);
        rail.setPadding(
                a.dp(Math.round((tvTopLabeled ? 4 : (horizontal ? 10 : 5)) * fitScale)),
                a.dp(Math.round((tvTopLabeled ? 4 : (horizontal ? 6 : 8)) * fitScale)),
                a.dp(Math.round((tvTopLabeled ? 4 : (horizontal ? 10 : 5)) * fitScale)),
                a.dp(Math.round((tvTopLabeled ? 4 : (horizontal ? 6 : 8)) * fitScale)));
        if (tvTopLabeled) {
            topScrim =
                    new View(a) {
                        @Override
                        public boolean hasOverlappingRendering() {
                            return false;
                        }
                    };
            topScrim.setTag("home-top-scrim");
            topScrim.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            GradientDrawable scrimBg =
                    new GradientDrawable(
                            GradientDrawable.Orientation.TOP_BOTTOM,
                            new int[] {0xe80d0f14, 0xb80d0f14, 0x740d0f14, 0x2c0d0f14, 0x000d0f14});
            topScrim.setBackground(scrimBg);
            topScrim.setAlpha(computeTopScrimAlpha(0f));
            a.root.addView(
                    topScrim,
                    new FrameLayout.LayoutParams(
                            -1, a.dp(Math.max(108, topSafeInsetDp + 52)), Gravity.TOP));

            topBrandPill = buildTopBrandPill();
            FrameLayout.LayoutParams brandLp =
                    new FrameLayout.LayoutParams(-2, a.dp(crossDp), Gravity.TOP | Gravity.LEFT);
            brandLp.leftMargin = a.dp(sideMarginDp);
            brandLp.topMargin = a.dp(topMarginDp);
            a.root.addView(topBrandPill, brandLp);

            // Frameless top bar: no outer capsule box around the nav items.
            rail.setBackground(null);
        } else if (tvLeft) {
            TvV17Theme theme =
                    new TvV17Theme(
                            navScale,
                            1f,
                            a.reduced,
                            a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false));
            edgeShadeCollapsed = TvV17Surface.navigationEdge(theme, false);
            edgeShadeExpanded = TvV17Surface.navigationEdge(theme, true);
            edgeShade = new View(a);
            edgeShade.setTag("home-navigation-edge");
            edgeShade.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            edgeShade.setBackground(edgeShadeCollapsed);
            a.root.addView(
                    edgeShade,
                    new FrameLayout.LayoutParams(
                            a.dp(crossDp + 24), -1, Gravity.LEFT | Gravity.TOP));
            rail.setBackground(null);
        } else {
            a.glass(rail, Math.round(25 * fitScale));
        }
        rail.setElevation(a.isTvDevice() ? 0 : a.dp(6));
        FrameLayout.LayoutParams size =
                tvTopLabeled
                        ? new FrameLayout.LayoutParams(
                                ViewGroup.LayoutParams.WRAP_CONTENT,
                                a.dp(crossDp),
                                Gravity.TOP | Gravity.RIGHT)
                        : horizontal
                                ? new FrameLayout.LayoutParams(
                                        a.dp(mainDp),
                                        a.dp(crossDp),
                                        (topMode ? Gravity.TOP : Gravity.BOTTOM)
                                                | Gravity.CENTER_HORIZONTAL)
                                : new FrameLayout.LayoutParams(
                                        a.dp(crossDp),
                                        a.windowHeight() - a.dp(32),
                                        Gravity.LEFT | Gravity.TOP);
        if (bottomMode) size.bottomMargin = a.dp(14);
        else if (tvTopLabeled) {
            size.topMargin = a.dp(topMarginDp);
            size.rightMargin = a.dp(sideMarginDp);
        } else if (topMode) size.topMargin = a.dp(topMarginDp);
        else {
            size.leftMargin = a.dp(tvLeft ? 8 : 12);
            size.topMargin = a.dp(topMarginDp);
        }
        a.root.addView(rail, size);
        if (topMode && !tvTopLabeled) {
            FrameLayout.LayoutParams viewport =
                    (FrameLayout.LayoutParams) a.scroll.getLayoutParams();
            viewport.topMargin = a.dp(crossDp + 34);
            a.scroll.setLayoutParams(viewport);
        }
        if (tvLeft) {
            addBrand();
            rail.addView(new View(a), new LinearLayout.LayoutParams(1, 0, 1));
        }
        Runnable homeAction =
                () -> {
                    if (a.scroll != null) a.smoothHomeScroll(0);
                    View target = a.root.findViewWithTag("home-curated-hero-play");
                    if (target == null || !target.isShown())
                        target = a.root.findViewWithTag("home-history:0");
                    if (target == null || !target.isShown())
                        target = a.root.findViewWithTag("home-tab:0");
                    if (target == null || !target.isShown())
                        target = a.root.findViewWithTag("source-switcher");
                    if (target == null || !target.isShown())
                        target = a.root.findViewWithTag("primary");
                    if (target != null) target.requestFocus();
                };
        Runnable searchAction = a::globalSearchDialog;
        Runnable sourcesAction = this::handleSourceNav;
        Runnable historyAction = () -> a.open(new MainActivity.Screen(a::historyPage), true);
        Runnable liveAction = () -> a.open(new MainActivity.Screen(a::liveSources), true);
        Runnable favoriteAction =
                () ->
                        a.open(
                                new MainActivity.Screen(
                                        tvNav ? a::minePage : () -> new FavoritesScreen(a).show()),
                                true);
        int resolvedAccountIdx = -1;
        for (int i = 0; i < keys.length; i++) {
            if ("nav-accounts".equals(keys[i])) {
                resolvedAccountIdx = i;
                break;
            }
        }
        final int accountIndex = resolvedAccountIdx;
        Runnable accountAction =
                () ->
                        AccountPanel.show(
                                a,
                                accountIndex >= 0 && accountIndex < items.length
                                        ? items[accountIndex]
                                        : null);
        Runnable castAction = () -> a.open(new MainActivity.Screen(a::castScreen), true);
        Runnable settingsAction = () -> a.open(new MainActivity.Screen(a::settings), true);
        Runnable[] actions = new Runnable[keys.length];
        for (int i = 0; i < keys.length; i++) {
            switch (keys[i]) {
                case "nav-home":
                    actions[i] = homeAction;
                    break;
                case "nav-sources":
                    actions[i] = sourcesAction;
                    break;
                case "nav-search":
                    actions[i] = searchAction;
                    break;
                case "nav-history":
                    actions[i] = historyAction;
                    break;
                case "nav-live":
                    actions[i] = liveAction;
                    break;
                case "nav-favorites":
                    actions[i] = favoriteAction;
                    break;
                case "nav-accounts":
                    actions[i] = accountAction;
                    break;
                case "nav-cast":
                    actions[i] = castAction;
                    break;
                case "nav-settings":
                    actions[i] = settingsAction;
                    break;
                default:
                    actions[i] = homeAction;
                    break;
            }
        }
        for (int i = 0; i < items.length; i++) {
            final int index = i;
            final boolean isHomeSlot = (i == homeIndex);
            if (tvTopLabeled) {
                LinearLayout pillItem = a.row();
                pillItem.setTag(keys[i]);
                pillItem.setId(View.generateViewId());
                pillItem.setContentDescription(labels[i]);
                pillItem.setGravity(Gravity.CENTER);
                UiCompat.setDefaultFocusHighlightEnabled(pillItem, false);
                pillItem.setFocusable(true);
                pillItem.setFocusableInTouchMode(true);
                pillItem.setClickable(true);
                pillItem.setSelected(isHomeSlot);
                pillItem.setPadding(
                        a.dp(Math.round(11f * fitScale)), 0, a.dp(Math.round(11.5f * fitScale)), 0);
                a.pressFeedback(pillItem);

                Icon glyph = new Icon(i, iconKinds[i]);
                glyph.setFocusable(false);
                glyph.setClickable(false);
                int glyphSide = a.dp(Math.round(15 * fitScale));
                LinearLayout.LayoutParams gLp = new LinearLayout.LayoutParams(glyphSide, glyphSide);
                gLp.rightMargin = a.dp(Math.round(4f * fitScale));
                glyph.setAlpha(isHomeSlot ? 1f : 0.72f);
                pillItem.addView(glyph, gLp);

                // Keep Typeface constant across focus changes so switching top tabs never
                // triggers requestLayout() on the rail.
                final TextView lbl =
                        a.text(
                                labels[i],
                                12.8f * fitScale,
                                isHomeSlot ? MainActivity.WHITE : 0xbce2ebf7);
                lbl.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, a.dp(12.8f * fitScale));
                lbl.setTypeface(null, Typeface.BOLD);
                lbl.setSingleLine(true);
                lbl.setIncludeFontPadding(false);
                pillItem.addView(lbl);

                items[i] = pillItem;
                LinearLayout.LayoutParams cell =
                        new LinearLayout.LayoutParams(
                                ViewGroup.LayoutParams.WRAP_CONTENT, a.dp(cellDp));
                int cellGap = a.dp(Math.max(1, Math.round(2 * fitScale)));
                cell.leftMargin = cellGap;
                cell.rightMargin = cellGap;
                rail.addView(pillItem, cell);
                pillItem.setOnClickListener(v -> actions[index].run());
                final FocusMotion.SpringHandle pillSpring =
                        FocusMotion.bindCustomSpring(
                                a,
                                pillItem,
                                1.05f,
                                p -> {
                                    int base =
                                            pillItem.isSelected() ? MainActivity.WHITE : 0xbce2ebf7;
                                    int next = FocusMotion.lerpColor(base, MainActivity.WHITE, p);
                                    if (lbl.getCurrentTextColor() != next) lbl.setTextColor(next);
                                    glyph.setAlpha(
                                            pillItem.isSelected() ? 1f : (0.72f + 0.28f * p));
                                    glyph.invalidate();
                                });
                pillItem.setOnFocusChangeListener(
                        (v, focused) -> {
                            pillSpring.setFocused(focused);
                            if (focused) selectLens(pillItem);
                            updateTopFocusBoost(contains(a.getCurrentFocus()));
                        });
                continue;
            }
            Icon icon = new Icon(i, iconKinds[i]);
            items[i] = icon;
            icon.setTag(keys[i]);
            icon.setId(View.generateViewId());
            icon.setContentDescription(labels[i]);
            UiCompat.setDefaultFocusHighlightEnabled(icon, false);
            icon.setFocusable(true);
            icon.setFocusableInTouchMode(true);
            icon.setClickable(true);
            icon.setSelected(isHomeSlot);
            a.pressFeedback(icon);
            int cellGap = a.dp(Math.max(3, Math.round(4 * fitScale)));
            LinearLayout.LayoutParams cell =
                    new LinearLayout.LayoutParams(a.dp(cellDp), a.dp(cellDp));
            if (horizontal) {
                cell.leftMargin = cellGap;
                cell.rightMargin = cellGap;
            } else {
                cell.topMargin = cellGap;
                cell.bottomMargin = cellGap;
            }
            rail.addView(icon, cell);
            icon.setOnClickListener(v -> actions[index].run());
            final FocusMotion.SpringHandle iconSpring =
                    a.isTvDevice()
                            ? null
                            : FocusMotion.bindCustomSpring(a, icon, 1.05f, p -> icon.invalidate());
            icon.setOnFocusChangeListener(
                    (v, focused) -> {
                        if (iconSpring != null) iconSpring.setFocused(focused);
                        if (focused) selectLens(icon);
                    });
        }
        if (tvLeft) {
            rail.addView(new View(a), new LinearLayout.LayoutParams(1, 0, 1));
            addLeftWarehouseStatus();
        }
        for (int i = 0; i < items.length; i++) {
            if (horizontal) {
                items[i].setNextFocusLeftId(
                        items[wrapHorizontalIndex(i, items.length, true)].getId());
                items[i].setNextFocusRightId(
                        items[wrapHorizontalIndex(i, items.length, false)].getId());
            } else {
                items[i].setNextFocusUpId(items[Math.max(0, i - 1)].getId());
                items[i].setNextFocusDownId(items[Math.min(items.length - 1, i + 1)].getId());
                if (tvLeft) items[i].setNextFocusLeftId(items[i].getId());
                else items[i].setNextFocusRightId(items[i].getId());
            }
        }
        final ViewTreeObserver.OnGlobalFocusChangeListener dockFocusListener =
                (oldFocus, newFocus) -> {
                    // Ignore focus moves while Home is occluded behind a retained TV stage
                    // page (e.g. History / Search / Settings) so the dock lens stays parked
                    // on its active nav item and never glides 16 frames on BACK.
                    if (a.homeDock != HomeDock.this) return;
                    if (newFocus != null && !isDescendantOfOwnerRoot(newFocus)) return;
                    boolean inDock = contains(newFocus);
                    if (inDock
                            && oldFocus != null
                            && !contains(oldFocus)
                            && oldFocus.getTag() instanceof String
                            && a.current != null) {
                        a.current.homeReturnFocus = (String) oldFocus.getTag();
                        navigation.remember(oldFocus);
                    }
                    if (tvLeft) setExpanded(inDock);
                    if (tvTopLabeled && contains(oldFocus) != inDock) {
                        updateTopFocusBoost(inDock);
                    }
                    if (newFocus != null
                            && !inDock
                            && contains(oldFocus)
                            && isDescendantOfOwnerRoot(newFocus)) selectLens(items[homeIndex]);
                };
        rail.addOnAttachStateChangeListener(
                new View.OnAttachStateChangeListener() {
                    @Override
                    public void onViewAttachedToWindow(View v) {
                        View host = a.root != null ? a.root : v;
                        ViewTreeObserver vto = host.getViewTreeObserver();
                        if (vto != null && vto.isAlive()) {
                            vto.removeOnGlobalFocusChangeListener(dockFocusListener);
                            vto.addOnGlobalFocusChangeListener(dockFocusListener);
                        }
                    }

                    @Override
                    public void onViewDetachedFromWindow(View v) {
                        View host = a.root != null ? a.root : v;
                        ViewTreeObserver vto = host.getViewTreeObserver();
                        if (vto != null && vto.isAlive()) {
                            vto.removeOnGlobalFocusChangeListener(dockFocusListener);
                        }
                    }
                });
        if (a.root != null) {
            try {
                ViewTreeObserver initVto = a.root.getViewTreeObserver();
                if (initVto != null && initVto.isAlive()) {
                    initVto.addOnGlobalFocusChangeListener(dockFocusListener);
                }
            } catch (Throwable ignored) {
            }
        }
        selectLens(items[homeIndex]);
    }

    private void selectLens(View v) {
        if (tvLens != null) tvLens.select(v);
        else if (selection != null) selection.select(v);
    }

    private void snapLens() {
        if (tvLens != null) tvLens.snapToTarget();
        else if (selection != null) selection.snapToTarget();
    }

    private boolean isDescendantOfOwnerRoot(View view) {
        if (view == null || ownerRoot == null) return false;
        ViewParent p = view == ownerRoot ? ownerRoot : view.getParent();
        if (view == ownerRoot) return true;
        while (p != null) {
            if (p == ownerRoot) return true;
            p = p.getParent();
        }
        return false;
    }

    private LinearLayout buildTopBrandPill() {
        LinearLayout pill = a.row();
        pill.setTag("home-brand");
        pill.setFocusable(false);
        pill.setClickable(false);
        pill.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        pill.setGravity(Gravity.CENTER_VERTICAL);
        pill.setBackground(null);
        pill.setElevation(0);
        pill.setPivotX(0f);
        pill.setPivotY(0f);

        ImageView mark = new ImageView(a);
        mark.setTag("home-brand-mark");
        mark.setContentDescription("Marco Movie");
        mark.setImageResource(R.drawable.mm_brand_horizontal);
        mark.setScaleType(ImageView.ScaleType.FIT_CENTER);
        mark.setAdjustViewBounds(true);
        // Official 720x125 (5.76:1) horizontal brand lockup PNG (ribbon M + geometric MarcoMovie)
        pill.addView(
                mark,
                new LinearLayout.LayoutParams(
                        a.dp(Math.round(154 * fitScale)), a.dp(Math.round(27 * fitScale))));
        return pill;
    }

    /** Runtime safety guard: if OEM font metrics still push rail near brand, scale both cleanly. */
    private void reconcileTopOverflow() {
        if (!tvTopLabeled || topBrandPill == null || a.root == null) return;
        int rootW = a.root.getWidth();
        int brandW = topBrandPill.getWidth();
        int railW = rail.getWidth();
        if (rootW <= 0 || brandW <= 0 || railW <= 0) return;
        int marginPx = a.dp(sideMarginDp);
        int minGapPx = a.dp(16);
        int available = rootW - marginPx * 2 - minGapPx;
        int needed = Math.round(brandW * 1.07f) + railW;
        float nextOverflow = needed > available && available > 0 ? available / (float) needed : 1f;
        nextOverflow = Math.max(0.65f, Math.min(1f, nextOverflow));
        if (Math.abs(nextOverflow - runtimeOverflowScale) > 0.01f) {
            runtimeOverflowScale = nextOverflow;
            applyTopGeometry(displayedTopProgress);
        }
    }

    private void updateTopFocusBoost(boolean focused) {
        if (!tvTopLabeled || topFocused == focused) return;
        topFocused = focused;
        rail.setBackground(null);
        applyTopGeometry(displayedTopProgress);
        rail.invalidate();
        updateTopTargetState(lastScrollY, true);
    }

    void onScrollY(int scrollY) {
        if (!tvTopLabeled) return;
        lastScrollY = Math.max(0, scrollY);
        updateTopTargetState(lastScrollY, true);
    }

    void syncScrollYImmediate(int scrollY) {
        syncScrollYImmediate(scrollY, true);
    }

    void resetScrollYImmediate(int scrollY) {
        syncScrollYImmediate(scrollY, false);
    }

    void syncScrollYImmediate(int scrollY, boolean preservePreviousTarget) {
        if (!tvTopLabeled) return;
        lastScrollY = Math.max(0, scrollY);
        topCompactTarget =
                resolveTopCompactTarget(
                        preservePreviousTarget && topCompactTarget,
                        lastScrollY,
                        a.dp(TOP_COLLAPSE_THRESHOLD_DP),
                        a.dp(TOP_EXPAND_THRESHOLD_DP),
                        topFocused);
        cancelTopTransition();
        displayedTopProgress = topCompactTarget ? 1f : 0f;
        applyTopGeometry(displayedTopProgress);
    }

    float currentTopProgress() {
        return displayedTopProgress;
    }

    boolean isTopCompactTarget() {
        return topCompactTarget;
    }

    int topAnimatorStartCount() {
        return topTransitionStartCount;
    }

    private int topTransitionStartCount;

    private void cancelTopTransition() {
        android.animation.ValueAnimator old = topTransitionAnimator;
        // Detach write permission BEFORE cancel() so synchronous onAnimationEnd() from the old
        // animator can never snap displayedTopProgress to the superseded endpoint.
        topTransitionAnimator = null;
        animatingTopTarget = -1f;
        if (old != null) {
            old.cancel();
        }
    }

    private boolean isSystemAnimationDisabled() {
        if (a.reduced) return true;
        try {
            float scale =
                    android.provider.Settings.Global.getFloat(
                            a.getContentResolver(),
                            android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
                            1f);
            return scale <= 0f;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private void updateTopTargetState(int scrollY, boolean allowAnimate) {
        boolean nextCompact =
                resolveTopCompactTarget(
                        topCompactTarget,
                        scrollY,
                        a.dp(TOP_COLLAPSE_THRESHOLD_DP),
                        a.dp(TOP_EXPAND_THRESHOLD_DP),
                        topFocused);
        topCompactTarget = nextCompact;
        final float target = nextCompact ? 1f : 0f;
        if (Math.abs(displayedTopProgress - target) < 0.001f) {
            cancelTopTransition();
            displayedTopProgress = target;
            applyTopGeometry(displayedTopProgress);
            return;
        }
        if (topTransitionAnimator != null
                && topTransitionAnimator.isRunning()
                && Math.abs(animatingTopTarget - target) < 0.001f) {
            return;
        }
        cancelTopTransition();
        boolean instant = !allowAnimate || isSystemAnimationDisabled();
        long durationMs =
                computeLinearTransitionDurationMs(
                        displayedTopProgress, target, TOP_TRANSITION_DURATION_MS, instant);
        if (durationMs <= 0L) {
            displayedTopProgress = target;
            applyTopGeometry(displayedTopProgress);
            return;
        }
        animatingTopTarget = target;
        final android.animation.ValueAnimator anim =
                android.animation.ValueAnimator.ofFloat(displayedTopProgress, target);
        anim.setDuration(durationMs);
        anim.setInterpolator(topLinear());
        anim.addUpdateListener(
                animation -> {
                    if (topTransitionAnimator != anim) return;
                    displayedTopProgress = (Float) animation.getAnimatedValue();
                    applyTopGeometry(displayedTopProgress);
                });
        anim.addListener(
                new android.animation.AnimatorListenerAdapter() {
                    @Override
                    public void onAnimationEnd(android.animation.Animator animation) {
                        if (topTransitionAnimator == anim) {
                            topTransitionAnimator = null;
                            animatingTopTarget = -1f;
                            displayedTopProgress = target;
                            applyTopGeometry(displayedTopProgress);
                        }
                    }
                });
        topTransitionAnimator = anim;
        topTransitionStartCount++;
        anim.start();
    }

    private void applyTopGeometry(float progress) {
        float p = Math.max(0f, Math.min(1f, progress));
        float targetScale = computeTopScale(p, runtimeOverflowScale);
        float targetTy = -a.dp(16) * p;
        float fade = topFocused ? 1f : Math.max(0f, 1f - p);
        float brandAlpha = fade;
        float railAlpha = fade;
        float scrimAlpha =
                topFocused
                        ? Math.max(0.46f, computeTopScrimAlpha(0f))
                        : computeTopScrimAlpha(p) * fade;

        if (topScrim != null && Math.abs(topScrim.getAlpha() - scrimAlpha) > 0.001f) {
            topScrim.setAlpha(scrimAlpha);
        }
        if (topBrandPill != null) {
            float brandScale =
                    topFocused
                            ? Math.min(targetScale * 1.07f, runtimeOverflowScale * 1.07f)
                            : targetScale;
            if (Math.abs(topBrandPill.getScaleX() - brandScale) > 0.001f) {
                topBrandPill.setScaleX(brandScale);
            }
            if (Math.abs(topBrandPill.getScaleY() - brandScale) > 0.001f) {
                topBrandPill.setScaleY(brandScale);
            }
            if (Math.abs(topBrandPill.getTranslationY() - targetTy) > 0.01f) {
                topBrandPill.setTranslationY(targetTy);
            }
            if (Math.abs(topBrandPill.getAlpha() - brandAlpha) > 0.001f) {
                topBrandPill.setAlpha(brandAlpha);
            }
        }
        if (Math.abs(rail.getScaleX() - targetScale) > 0.001f) {
            rail.setScaleX(targetScale);
        }
        if (Math.abs(rail.getScaleY() - targetScale) > 0.001f) {
            rail.setScaleY(targetScale);
        }
        if (Math.abs(rail.getTranslationY() - targetTy) > 0.01f) {
            rail.setTranslationY(targetTy);
        }
        if (Math.abs(rail.getAlpha() - railAlpha) > 0.001f) {
            rail.setAlpha(railAlpha);
        }
    }

    void focusFromMenuKey() {
        if (!topMode || items.length == 0) return;
        View current = a.getCurrentFocus();
        if (contains(current)) {
            returnToContent();
            return;
        }
        if (current != null && !contains(current)) {
            menuReturnRef = new java.lang.ref.WeakReference<>(current);
            navigation.remember(current);
            if (current.getTag() instanceof String && a.current != null) {
                a.current.homeReturnFocus = (String) current.getTag();
            }
        }
        items[homeIndex].requestFocus();
    }

    void selectSection(boolean library) {
        if (!tvLeft && !tvTopLabeled) return;
        items[homeIndex].setSelected(true);
        items[homeIndex].invalidate();
        if (!contains(a.getCurrentFocus())) selectLens(items[homeIndex]);
    }

    void setExpanded(boolean value) {
        if (!tvLeft || expanded == value) return;
        expanded = value;
        if (leftExpandAnimator != null) {
            leftExpandAnimator.cancel();
            leftExpandAnimator = null;
        }
        final FrameLayout.LayoutParams railLp = (FrameLayout.LayoutParams) rail.getLayoutParams();
        final int startRailW = railLp.width;
        final int targetRailW = a.dp(value ? Math.round(176 * fitScale) : crossDp);
        final FrameLayout.LayoutParams shadeLp =
                edgeShade != null ? (FrameLayout.LayoutParams) edgeShade.getLayoutParams() : null;
        final int startShadeW = shadeLp != null ? shadeLp.width : 0;
        final int targetShadeW = a.dp(value ? Math.round(252 * fitScale) : crossDp + 24);
        if (edgeShade != null) {
            edgeShade.setBackground(value ? edgeShadeExpanded : edgeShadeCollapsed);
        }
        if (brandText != null) {
            brandText.setVisibility(value ? View.VISIBLE : View.INVISIBLE);
            brandText.setAlpha(value ? 0f : 1f);
        }
        if (brandMark != null) {
            brandMark.setVisibility(value ? View.INVISIBLE : View.VISIBLE);
            brandMark.setAlpha(value ? 0f : 1f);
        }
        if (warehouseStatusView != null) {
            if (value) {
                warehouseStatusView.setText(buildLeftWarehouseStatus());
                warehouseStatusView.setVisibility(View.VISIBLE);
                warehouseStatusView.setAlpha(0f);
            } else {
                warehouseStatusView.setVisibility(View.GONE);
            }
        }
        int itemW = value ? ViewGroup.LayoutParams.MATCH_PARENT : a.dp(cellDp);
        for (View item : items) {
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) item.getLayoutParams();
            if (lp.width != itemW) {
                lp.width = itemW;
                item.setLayoutParams(lp);
            }
            item.invalidate();
        }
        if (isSystemAnimationDisabled()) {
            railLp.width = targetRailW;
            rail.setLayoutParams(railLp);
            if (edgeShade != null && shadeLp != null) {
                shadeLp.width = targetShadeW;
                edgeShade.setLayoutParams(shadeLp);
                edgeShade.setAlpha(1f);
            }
            if (brandText != null) brandText.setAlpha(value ? 1f : 0f);
            if (warehouseStatusView != null && value) warehouseStatusView.setAlpha(1f);
            snapLens();
            return;
        }
        android.animation.ValueAnimator anim = android.animation.ValueAnimator.ofFloat(0f, 1f);
        anim.setDuration(180L);
        anim.setInterpolator(new android.view.animation.DecelerateInterpolator());
        anim.addUpdateListener(
                animation -> {
                    float f = (Float) animation.getAnimatedValue();
                    railLp.width = Math.round(startRailW + (targetRailW - startRailW) * f);
                    rail.setLayoutParams(railLp);
                    if (edgeShade != null && shadeLp != null) {
                        shadeLp.width = Math.round(startShadeW + (targetShadeW - startShadeW) * f);
                        edgeShade.setLayoutParams(shadeLp);
                        edgeShade.setAlpha(value ? (0.72f + 0.28f * f) : (1f - 0.28f * f));
                    }
                    if (brandText != null && value) brandText.setAlpha(f);
                    if (warehouseStatusView != null && value) warehouseStatusView.setAlpha(f);
                    snapLens();
                });
        anim.addListener(
                new android.animation.AnimatorListenerAdapter() {
                    @Override
                    public void onAnimationEnd(android.animation.Animator animation) {
                        if (leftExpandAnimator == anim) leftExpandAnimator = null;
                        if (edgeShade != null) edgeShade.setAlpha(1f);
                    }
                });
        leftExpandAnimator = anim;
        anim.start();
    }

    private String buildLeftWarehouseStatus() {
        if (a.privateMode) return "当前 · 隐私空间";
        if (a.config != null
                && a.config.warehouse != null
                && !a.config.warehouse.trim().isEmpty()) {
            return "当前仓 · " + a.config.warehouse.trim();
        }
        if (a.config != null && a.config.sites != null && !a.config.sites.isEmpty()) {
            return "当前源 · " + a.config.sites.get(0).name;
        }
        return "待配置片源";
    }

    private void addLeftWarehouseStatus() {
        warehouseStatusView = a.text(buildLeftWarehouseStatus(), 11.5f * fitScale, 0xa8d6e2f2);
        warehouseStatusView.setTag("home-dock-warehouse");
        warehouseStatusView.setFocusable(false);
        warehouseStatusView.setClickable(false);
        warehouseStatusView.setSingleLine(true);
        warehouseStatusView.setEllipsize(android.text.TextUtils.TruncateAt.END);
        warehouseStatusView.setPadding(
                a.dp(Math.round(8 * fitScale)),
                a.dp(Math.round(6 * fitScale)),
                a.dp(Math.round(8 * fitScale)),
                a.dp(Math.round(4 * fitScale)));
        warehouseStatusView.setVisibility(View.GONE);
        rail.addView(warehouseStatusView, new LinearLayout.LayoutParams(-1, -2));
    }

    private void addBrand() {
        FrameLayout brand = new FrameLayout(a);
        brand.setTag("home-brand");
        brand.setFocusable(false);
        brand.setClickable(false);
        brand.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        brand.setContentDescription("Marco Movie");
        LinearLayout.LayoutParams header =
                new LinearLayout.LayoutParams(-1, a.dp(Math.round(44 * fitScale)));
        header.bottomMargin = a.dp(Math.round(8 * fitScale));
        rail.addView(brand, header);
        ImageView mark = new ImageView(a);
        brandMark = mark;
        mark.setTag("home-brand-mark");
        mark.setImageResource(R.drawable.logo_mark);
        mark.setScaleType(ImageView.ScaleType.FIT_CENTER);
        int side = a.dp(26 * fitScale);
        FrameLayout.LayoutParams icon =
                new FrameLayout.LayoutParams(side, side, Gravity.LEFT | Gravity.CENTER_VERTICAL);
        // The header fills the rail. Its left edge/padding never changes when expanded.
        icon.leftMargin = (a.dp(crossDp) - side) / 2 - rail.getPaddingLeft();
        brand.addView(mark, icon);
        ImageView wordmark = new ImageView(a);
        wordmark.setTag("home-brand-word");
        wordmark.setContentDescription("Marco Movie");
        wordmark.setImageResource(R.drawable.mm_brand_horizontal);
        wordmark.setScaleType(ImageView.ScaleType.FIT_START);
        wordmark.setVisibility(View.INVISIBLE);
        brandText = wordmark;
        FrameLayout.LayoutParams label =
                new FrameLayout.LayoutParams(
                        a.dp(Math.round(146 * fitScale)),
                        a.dp(Math.round(26 * fitScale)),
                        Gravity.LEFT | Gravity.CENTER_VERTICAL);
        label.leftMargin = (a.dp(crossDp) - side) / 2 - rail.getPaddingLeft();
        brand.addView(wordmark, label);
    }

    boolean contains(View view) {
        for (View item : items) if (item == view) return true;
        return false;
    }

    void leftEdge(View view, boolean library) {
        if (view != null && tvLeft) view.setNextFocusLeftId(items[0].getId());
    }

    boolean key(KeyEvent event) {
        View focused = a.getCurrentFocus();
        if (!contains(focused)) return false;
        int key = event.getKeyCode();
        if ((tvLeft || topMode) && key == KeyEvent.KEYCODE_BACK) {
            if (event.getAction() == KeyEvent.ACTION_UP && !event.isCanceled()) returnToContent();
            return true;
        }
        if (horizontal
                && (key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT)) {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                int index = 0;
                while (index < items.length - 1 && items[index] != focused) index++;
                int next =
                        horizontalPress.target(
                                index,
                                items.length,
                                key == KeyEvent.KEYCODE_DPAD_LEFT,
                                event.getRepeatCount(),
                                event.getDownTime(),
                                android.os.SystemClock.uptimeMillis());
                if (next != index) items[next].requestFocus();
            }
            return true;
        }
        int exit =
                topMode
                        ? KeyEvent.KEYCODE_DPAD_DOWN
                        : bottomMode
                                ? KeyEvent.KEYCODE_DPAD_UP
                                : tvLeft ? KeyEvent.KEYCODE_DPAD_RIGHT : KeyEvent.KEYCODE_DPAD_LEFT;
        if (key != exit)
            return horizontal
                    && (key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN);
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
            returnToContent();
        }
        return true;
    }

    void returnToContent() {
        View target = menuReturnRef != null ? menuReturnRef.get() : null;
        menuReturnRef = null;
        if (target == null
                || !target.isAttachedToWindow()
                || !target.isShown()
                || !target.isFocusable()
                || !target.isEnabled()) {
            target =
                    a.current == null || a.current.homeReturnFocus == null
                            ? null
                            : a.root.findViewWithTag(a.current.homeReturnFocus);
        }
        if (target == null
                || !target.isAttachedToWindow()
                || !target.isShown()
                || !target.isFocusable()
                || !target.isEnabled()) {
            View fallback = a.root.findViewWithTag("home-curated-hero-play");
            if (fallback == null || !fallback.isShown())
                fallback = a.root.findViewWithTag("home-history:0");
            if (fallback == null || !fallback.isShown())
                fallback = a.root.findViewWithTag("home-tab:0");
            if (fallback == null || !fallback.isShown())
                fallback = a.root.findViewWithTag("source-switcher");
            target = navigation.restore(a.root, fallback);
        }
        if (target == null) target = a.root.findViewWithTag("primary");
        if (target != null && target.isShown() && target.isFocusable()) {
            if (topMode && a.scroll instanceof TvScrollView && isInViewport(a.scroll, target)) {
                ((TvScrollView) a.scroll).suppressNextReveal = true;
            }
            target.requestFocus();
        }
    }

    private static boolean isInViewport(android.widget.ScrollView scroller, View target) {
        if (scroller == null || target == null || scroller.getHeight() <= 0) return false;
        ViewParent p = target.getParent();
        while (p != null && p != scroller) p = p.getParent();
        if (p != scroller) return false;
        Rect rect = new Rect(0, 0, target.getWidth(), target.getHeight());
        scroller.offsetDescendantRectToMyCoords(target, rect);
        int sy = scroller.getScrollY();
        return rect.bottom > sy && rect.top < sy + scroller.getHeight();
    }

    final class Icon extends View {
        final int itemIndex;
        final int kind;
        final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Path path = new Path();
        final RectF box = new RectF();
        final Typeface labelTypeface = Typeface.DEFAULT;

        Icon(int itemIndex, int kind) {
            super(a);
            this.itemIndex = itemIndex;
            this.kind = kind;
        }

        float snap(float value, int strokePx) {
            return (strokePx & 1) == 0 ? Math.round(value) : (float) Math.floor(value) + 0.5f;
        }

        @Override
        protected void onDraw(Canvas c) {
            super.onDraw(c);
            int w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            float size =
                    tvTopLabeled
                            ? Math.min(w, h) * 0.86f
                            : a.dp((a.isTvDevice() ? 25f : 22f) * fitScale);
            float r = size * 0.5f;
            float cx =
                    tvLeft && expanded
                            ? a.dp(cellDp / 2f)
                            : w * 0.5f + (!horizontal && isSelected() ? a.dp(1f) : 0f);
            float cy = h * 0.5f - (!tvTopLabeled && horizontal && isSelected() ? a.dp(1.2f) : 0f);
            int strokePx =
                    Math.max(
                            2,
                            Math.round(
                                    a.dp(
                                            (tvTopLabeled ? 1.65f : (a.isTvDevice() ? 2.0f : 1.75f))
                                                    * fitScale)));
            int fg = hasFocus() ? MainActivity.WHITE : 0xffedf2f8;
            p.reset();
            p.setAntiAlias(true);
            p.setColor(fg);
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(strokePx);
            p.setStrokeCap(Paint.Cap.ROUND);
            p.setStrokeJoin(Paint.Join.ROUND);

            int drawingKind = kind;
            switch (drawingKind) {
                case 0:
                    {
                        path.reset();
                        float roofY = snap(cy - r * 0.06f, strokePx);
                        float peakY = snap(cy - r * 0.84f, strokePx);
                        path.moveTo(cx - r * 0.88f, roofY);
                        path.lineTo(cx, peakY);
                        path.lineTo(cx + r * 0.88f, roofY);
                        c.drawPath(path, p);

                        path.reset();
                        float leftX = snap(cx - r * 0.58f, strokePx);
                        float rightX = snap(cx + r * 0.58f, strokePx);
                        float wallTop = snap(cy - r * 0.12f, strokePx);
                        float bottomY = snap(cy + r * 0.80f, strokePx);
                        float doorLeft = snap(cx - r * 0.18f, strokePx);
                        float doorRight = snap(cx + r * 0.18f, strokePx);
                        float doorTop = snap(cy + r * 0.26f, strokePx);
                        path.moveTo(leftX, wallTop);
                        path.lineTo(leftX, bottomY);
                        path.lineTo(doorLeft, bottomY);
                        path.lineTo(doorLeft, doorTop);
                        path.lineTo(doorRight, doorTop);
                        path.lineTo(doorRight, bottomY);
                        path.lineTo(rightX, bottomY);
                        path.lineTo(rightX, wallTop);
                        c.drawPath(path, p);
                        break;
                    }
                case 1:
                    {
                        float lx = cx - r * 0.14f;
                        float ly = cy - r * 0.14f;
                        float lensR = r * 0.55f;
                        c.drawCircle(lx, ly, lensR, p);
                        float start = lensR * 0.72f;
                        c.drawLine(lx + start, ly + start, cx + r * 0.80f, cy + r * 0.80f, p);
                        break;
                    }
                case 2:
                    {
                        float left = snap(cx - r * 0.84f, strokePx);
                        float top = snap(cy - r * 0.72f, strokePx);
                        float right = snap(cx + r * 0.84f, strokePx);
                        float bottom = snap(cy + r * 0.42f, strokePx);
                        box.set(left, top, right, bottom);
                        float corner = r * 0.22f;
                        c.drawRoundRect(box, corner, corner, p);
                        float stemX = snap(cx, strokePx);
                        float standY = snap(cy + r * 0.80f, strokePx);
                        c.drawLine(stemX, bottom, stemX, standY, p);
                        c.drawLine(
                                snap(cx - r * 0.42f, strokePx),
                                standY,
                                snap(cx + r * 0.42f, strokePx),
                                standY,
                                p);
                        p.setStyle(Paint.Style.FILL);
                        path.reset();
                        float midY = (top + bottom) * 0.5f;
                        path.moveTo(cx - r * 0.15f, midY - r * 0.25f);
                        path.lineTo(cx + r * 0.25f, midY);
                        path.lineTo(cx - r * 0.15f, midY + r * 0.25f);
                        path.close();
                        c.drawPath(path, p);
                        break;
                    }
                case 3:
                    {
                        path.reset();
                        float topDipY = cy - r * 0.36f;
                        float bottomTipY = cy + r * 0.78f;
                        float lobePeakY = cy - r * 0.84f;
                        float sideX = r * 0.86f;
                        float sideY = cy - r * 0.16f;
                        path.moveTo(cx, bottomTipY);
                        path.cubicTo(
                                cx - r * 0.38f,
                                cy + r * 0.48f,
                                cx - sideX,
                                cy + r * 0.18f,
                                cx - sideX,
                                sideY);
                        path.cubicTo(cx - sideX, lobePeakY, cx - r * 0.24f, lobePeakY, cx, topDipY);
                        path.cubicTo(
                                cx + r * 0.24f,
                                lobePeakY,
                                cx + sideX,
                                lobePeakY,
                                cx + sideX,
                                sideY);
                        path.cubicTo(
                                cx + sideX,
                                cy + r * 0.18f,
                                cx + r * 0.38f,
                                cy + r * 0.48f,
                                cx,
                                bottomTipY);
                        path.close();
                        c.drawPath(path, p);
                        break;
                    }
                case 4:
                    {
                        path.reset();
                        float baseY = snap(cy + r * 0.54f, strokePx);
                        float leftTop = snap(cy - r * 0.08f, strokePx);
                        float rightTop = snap(cy - r * 0.02f, strokePx);
                        path.moveTo(cx - r * 0.52f, baseY);
                        path.cubicTo(
                                cx - r * 0.94f,
                                baseY,
                                cx - r * 0.94f,
                                leftTop,
                                cx - r * 0.50f,
                                leftTop);
                        path.cubicTo(
                                cx - r * 0.44f,
                                cy - r * 0.78f,
                                cx + r * 0.36f,
                                cy - r * 0.82f,
                                cx + r * 0.52f,
                                rightTop);
                        path.cubicTo(
                                cx + r * 0.92f,
                                rightTop,
                                cx + r * 0.92f,
                                baseY,
                                cx + r * 0.52f,
                                baseY);
                        path.close();
                        c.drawPath(path, p);
                        break;
                    }
                case 5:
                    {
                        float left = snap(cx - r * 0.84f, strokePx);
                        float top = snap(cy - r * 0.68f, strokePx);
                        float right = snap(cx + r * 0.84f, strokePx);
                        float bottom = snap(cy + r * 0.68f, strokePx);
                        float cr = r * 0.22f;
                        path.reset();
                        path.moveTo(left, cy - r * 0.14f);
                        path.lineTo(left, top + cr);
                        box.set(left, top, left + cr * 2f, top + cr * 2f);
                        path.arcTo(box, 180f, 90f, false);
                        path.lineTo(right - cr, top);
                        box.set(right - cr * 2f, top, right, top + cr * 2f);
                        path.arcTo(box, 270f, 90f, false);
                        path.lineTo(right, bottom - cr);
                        box.set(right - cr * 2f, bottom - cr * 2f, right, bottom);
                        path.arcTo(box, 0f, 90f, false);
                        path.lineTo(cx + r * 0.08f, bottom);
                        c.drawPath(path, p);

                        float r1 = r * 0.42f;
                        box.set(left - r1, bottom - r1, left + r1, bottom + r1);
                        c.drawArc(box, 270f, 90f, false, p);
                        float r2 = r * 0.78f;
                        box.set(left - r2, bottom - r2, left + r2, bottom + r2);
                        c.drawArc(box, 270f, 90f, false, p);

                        p.setStyle(Paint.Style.FILL);
                        c.drawCircle(
                                left + r * 0.05f,
                                bottom - r * 0.05f,
                                Math.max(1.5f, strokePx * 0.75f),
                                p);
                        break;
                    }
                case 7:
                    {
                        box.set(cx - r * .78f, cy - r * .72f, cx + r * .68f, cy + r * .8f);
                        c.drawRoundRect(box, r * .16f, r * .16f, p);
                        path.reset();
                        path.moveTo(cx - r * .18f, cy - r * .35f);
                        path.lineTo(cx + r * .38f, cy);
                        path.lineTo(cx - r * .18f, cy + r * .35f);
                        path.close();
                        c.drawPath(path, p);
                        break;
                    }
                case 6:
                    {
                        float xLeft = snap(cx - r * 0.82f, strokePx);
                        float xRight = snap(cx + r * 0.82f, strokePx);
                        float knobR = r * 0.20f;
                        float clearance = knobR + strokePx * 0.65f;
                        float[] rowsY = {
                            snap(cy - r * 0.58f, strokePx),
                            snap(cy, strokePx),
                            snap(cy + r * 0.58f, strokePx)
                        };
                        float[] knobsX = {cx - r * 0.24f, cx + r * 0.26f, cx - r * 0.24f};
                        for (int i = 0; i < 3; i++) {
                            float y = rowsY[i], kx = knobsX[i];
                            if (kx - clearance > xLeft) {
                                c.drawLine(xLeft, y, kx - clearance, y, p);
                            }
                            if (xRight > kx + clearance) {
                                c.drawLine(kx + clearance, y, xRight, y, p);
                            }
                            c.drawCircle(kx, y, knobR, p);
                        }
                        break;
                    }
                case ICON_HISTORY:
                    {
                        float clockR = r * 0.74f;
                        box.set(cx - clockR, cy - clockR, cx + clockR, cy + clockR);
                        // Open counter-clockwise history arc from ~135° sweeping 290°
                        c.drawArc(box, -155f, 295f, false, p);
                        // Counter-clockwise arrowhead on top-left of arc
                        float ax = cx - clockR * 0.86f;
                        float ay = cy - clockR * 0.42f;
                        path.reset();
                        path.moveTo(ax - r * 0.08f, ay - r * 0.34f);
                        path.lineTo(ax, ay + r * 0.04f);
                        path.lineTo(ax + r * 0.36f, ay - r * 0.08f);
                        c.drawPath(path, p);
                        // Clock hands
                        c.drawLine(
                                snap(cx, strokePx),
                                snap(cy - clockR * 0.48f, strokePx),
                                snap(cx, strokePx),
                                snap(cy, strokePx),
                                p);
                        c.drawLine(
                                snap(cx, strokePx),
                                snap(cy, strokePx),
                                cx + clockR * 0.38f,
                                cy + clockR * 0.24f,
                                p);
                        break;
                    }
                case ICON_SOURCES:
                    {
                        float dx = r * 0.78f;
                        float dy = r * 0.32f;
                        path.reset();
                        path.moveTo(cx, cy - r * 0.78f);
                        path.lineTo(cx + dx, cy - r * 0.36f);
                        path.lineTo(cx, cy + r * 0.06f);
                        path.lineTo(cx - dx, cy - r * 0.36f);
                        path.close();
                        c.drawPath(path, p);

                        path.reset();
                        path.moveTo(cx - dx, cy + r * 0.04f);
                        path.lineTo(cx, cy + r * 0.44f);
                        path.lineTo(cx + dx, cy + r * 0.04f);
                        c.drawPath(path, p);

                        path.reset();
                        path.moveTo(cx - dx, cy + r * 0.42f);
                        path.lineTo(cx, cy + r * 0.80f);
                        path.lineTo(cx + dx, cy + r * 0.42f);
                        c.drawPath(path, p);
                        break;
                    }
            }
            if (tvLeft && expanded) {
                p.setStyle(Paint.Style.FILL);
                p.setColor(hasFocus() ? MainActivity.WHITE : 0xffc5ced8);
                p.setTextSize(a.dp(15f * fitScale));
                p.setTypeface(labelTypeface);
                c.drawText(
                        labels[itemIndex],
                        a.dp(42 * fitScale),
                        cy - (p.ascent() + p.descent()) / 2,
                        p);
            }
            if (isSelected() && !tvTopLabeled) {
                p.setStyle(Paint.Style.FILL);
                p.setColor(MainActivity.WHITE);
                float dotRadius = Math.max(1.5f, a.dp(1.6f * fitScale));
                if (horizontal) {
                    c.drawCircle(w * 0.5f, h - a.dp(3.5f * fitScale), dotRadius, p);
                } else {
                    c.drawCircle(a.dp(3.5f * fitScale), h * 0.5f, dotRadius, p);
                }
            }
        }

        @Override
        public CharSequence getAccessibilityClassName() {
            return Button.class.getName();
        }
    }

    /**
     * Frameless sliding selection capsule for TV Top and Left navigation modes. Renders a
     * borderless translucent highlight on the active slot when unfocused and a soft-glow
     * white-jade capsule when focused—without touching {@link GlassSelection}.
     */
    private static final class DockLens {
        final MainActivity a;
        final ViewGroup owner;
        final float cornerDp;
        final MotionSpring left, top, right, bottom;
        final RectF drawing = new RectF();
        final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        View target;
        MotionLoop.Step animator;
        boolean positioned;

        DockLens(MainActivity activity, ViewGroup parent, float cornerDp) {
            this.a = activity;
            this.owner = parent;
            this.cornerDp = cornerDp;
            this.left = new MotionSpring(0, 19.5f, 0.25f);
            this.top = new MotionSpring(0, 19.5f, 0.25f);
            this.right = new MotionSpring(0, 19.5f, 0.25f);
            this.bottom = new MotionSpring(0, 19.5f, 0.25f);
            owner.addOnAttachStateChangeListener(
                    new View.OnAttachStateChangeListener() {
                        @Override
                        public void onViewAttachedToWindow(View view) {
                            refresh();
                        }

                        @Override
                        public void onViewDetachedFromWindow(View view) {
                            stop();
                        }
                    });
        }

        void select(View view) {
            target = view;
            refresh();
        }

        void snapToTarget() {
            positioned = false;
            refresh();
        }

        void stop() {
            if (animator != null) MotionLoop.remove(animator);
            animator = null;
        }

        void refresh() {
            if (target == null || target.getParent() != owner || target.getWidth() == 0) return;
            float inset = a.dp(1);
            float l = target.getLeft() + inset;
            float t = target.getTop() + inset;
            float r = target.getRight() - inset;
            float b = target.getBottom() - inset;
            if (!positioned || a.reduced || !owner.isAttachedToWindow()) {
                stop();
                left.snap(l);
                top.snap(t);
                right.snap(r);
                bottom.snap(b);
                positioned = true;
            } else {
                left.target(l);
                top.target(t);
                right.target(r);
                bottom.target(b);
                if (animator == null
                        && (left.step(0) || top.step(0) || right.step(0) || bottom.step(0))) {
                    animator =
                            seconds -> {
                                if (!owner.isAttachedToWindow()) {
                                    animator = null;
                                    return false;
                                }
                                boolean moving = left.step(seconds);
                                moving |= top.step(seconds);
                                moving |= right.step(seconds);
                                moving |= bottom.step(seconds);
                                owner.invalidate();
                                if (!moving) animator = null;
                                return moving;
                            };
                    MotionLoop.add(animator);
                }
            }
            owner.invalidate();
        }

        void draw(Canvas canvas) {
            if (!positioned || target == null || target.getParent() != owner) return;
            drawing.set(left.value, top.value, right.value, bottom.value);
            float stretchX =
                    Math.min(a.dp(2.5f), Math.abs(left.velocity + right.velocity) * .00028f);
            float stretchY =
                    Math.min(a.dp(2.0f), Math.abs(top.velocity + bottom.velocity) * .00028f);
            drawing.inset(-stretchX, -stretchY);
            float maxRadius = Math.min(drawing.width(), drawing.height()) * 0.5f;
            float radius = cornerDp > 0 ? Math.min(a.dp(cornerDp), maxRadius) : maxRadius;
            boolean activeFocus = owner.hasFocus();
            boolean reducedTrans =
                    a.reduced || a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
            paint.setShader(null);
            paint.setStyle(Paint.Style.FILL);
            if (reducedTrans) {
                paint.setColor(activeFocus ? 0xff3b4656 : 0xff222a36);
                canvas.drawRoundRect(drawing, radius, radius, paint);
                if (activeFocus) {
                    paint.setStyle(Paint.Style.STROKE);
                    paint.setStrokeWidth(Math.max(1f, a.dp(1.4f)));
                    paint.setColor(TvV17Theme.FOCUS);
                    canvas.drawRoundRect(drawing, radius, radius, paint);
                }
                return;
            }
            paint.setColor(activeFocus ? 0x42f5f5f7 : 0x1effffff);
            canvas.drawRoundRect(drawing, radius, radius, paint);
            if (activeFocus) {
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(Math.max(1f, a.dp(1.3f)));
                paint.setColor(0xb8f5f5f7);
                canvas.drawRoundRect(drawing, radius, radius, paint);
            }
        }
    }
}
