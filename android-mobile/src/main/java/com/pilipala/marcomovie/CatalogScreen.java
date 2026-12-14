package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/**
 * Category listing, paginated video grid browsing, and watch history management extracted from
 * {@link MainActivity}.
 */
final class CatalogScreen {
    private CatalogScreen() {}

    /** Visible back entry so remote and touch users can always leave a library page. */
    static void addBack(MainActivity a, String tag) {
        if (!a.isTvDevice()) {
            addMobileHeader(a, "返回", null, tag, null);
            return;
        }
        a.body.addView(
                a.navButton("‹ 返回", tag, a::onBackPressed),
                new LinearLayout.LayoutParams(a.dp(82), a.dp(32)));
        a.gap(a.body, 8);
    }

    private static void addMobileHeader(
            MainActivity a, String title, String subtitle, String backTag, Runnable onSearch) {
        MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout bar = a.row();
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setPadding(0, 0, 0, a.dp(14));

        FrameLayout backBtn = new FrameLayout(a);
        backBtn.setTag(backTag);
        backBtn.setBackground(MobileTheme.subtleBg(a, 999));
        MobileIcons.IconView backIc =
                MobileIcons.create(a, MobileIcons.IC_BACK, 18f, p.textPrimary);
        backIc.setStrokeWidthUnits(2.2f);
        backBtn.addView(backIc, new FrameLayout.LayoutParams(a.dp(18), a.dp(18), Gravity.CENTER));
        MobileMotion.bindPress(backBtn, 0.90f);
        backBtn.setOnClickListener(v -> a.onBackPressed());
        LinearLayout.LayoutParams bLp = new LinearLayout.LayoutParams(a.dp(36), a.dp(36));
        bLp.rightMargin = a.dp(12);
        bar.addView(backBtn, bLp);

        LinearLayout titleCol = a.vertical();
        TextView titleTv = a.text(title == null ? "" : title, 19f, p.textPrimary);
        titleTv.setTypeface(null, Typeface.BOLD);
        titleTv.setSingleLine(true);
        titleTv.setEllipsize(TextUtils.TruncateAt.END);
        titleCol.addView(titleTv);
        if (subtitle != null && !subtitle.isEmpty()) {
            TextView subTv = a.text(subtitle, 12.5f, p.textSecondary);
            subTv.setSingleLine(true);
            subTv.setEllipsize(TextUtils.TruncateAt.END);
            subTv.setPadding(0, a.dp(2), 0, 0);
            titleCol.addView(subTv);
        }
        bar.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

        if (onSearch != null) {
            FrameLayout searchBtn = new FrameLayout(a);
            searchBtn.setTag("search");
            searchBtn.setBackground(MobileTheme.subtleBg(a, 999));
            MobileIcons.IconView searchIc =
                    MobileIcons.create(a, MobileIcons.IC_SEARCH, 17f, p.textPrimary);
            searchBtn.addView(
                    searchIc, new FrameLayout.LayoutParams(a.dp(17), a.dp(17), Gravity.CENTER));
            MobileMotion.bindPress(searchBtn, 0.90f);
            searchBtn.setOnClickListener(v -> onSearch.run());
            LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(a.dp(36), a.dp(36));
            sLp.leftMargin = a.dp(8);
            bar.addView(searchBtn, sLp);
        }

        a.body.addView(bar, new LinearLayout.LayoutParams(-1, -2));
    }

    private static TextView makeMobileActionPill(
            MainActivity a, String label, String tag, boolean primary, Runnable onClick) {
        MobileTheme.Palette p = MobileTheme.of(a);
        TextView pill = a.text(label, 14f, primary ? p.accentOnFill : p.textPrimary);
        pill.setTag(tag);
        pill.setTypeface(null, Typeface.BOLD);
        pill.setGravity(Gravity.CENTER);
        pill.setSingleLine(true);
        pill.setEllipsize(TextUtils.TruncateAt.END);
        pill.setMinimumHeight(a.dp(42));
        pill.setPadding(a.dp(16), a.dp(10), a.dp(16), a.dp(10));
        pill.setBackground(primary ? a.bg(p.accent, 14) : MobileTheme.cardBg(a, 14));
        MobileMotion.bindPress(pill, 0.96f);
        pill.setOnClickListener(v -> onClick.run());
        return pill;
    }

    static void categories(MainActivity a, Cms.Site s) {
        a.prefs.edit().putString(Prefs.SELECTED_SITE, s.key).apply();
        final boolean tv = a.isTvDevice();
        a.renderPage(s.name, tv ? "CHOOSE A CATEGORY" : "");
        if (!tv) {
            addMobileHeader(a, s.name, "选择分类目录", "catalog-back", a::globalSearchDialog);
            TextView latestPill =
                    makeMobileActionPill(
                            a,
                            "全部 / 最新内容",
                            "latest",
                            true,
                            () ->
                                    a.open(
                                            new MainActivity.Screen(
                                                    () -> videos(a, s, "", "最新内容", 1, null)),
                                            true));
            a.body.addView(latestPill, new LinearLayout.LayoutParams(-1, -2));
            a.gap(a.body, 14);
        } else {
            addBack(a, "catalog-back");
            LinearLayout actions = a.row();
            a.addButton(actions, a.button("全局搜索", "search", a::globalSearchDialog));
            a.addButton(
                    actions,
                    a.button(
                            "最新内容",
                            "latest",
                            () ->
                                    a.open(
                                            new MainActivity.Screen(
                                                    () -> videos(a, s, "", "最新内容", 1, null)),
                                            true)));
            a.body.addView(actions);
        }
        a.load(
                "正在读取分类…",
                () -> Cms.categories(a.engine(s).home()),
                cats -> {
                    if (cats.isEmpty()) {
                        a.paragraph("来源没有返回分类，可尝试“最新内容”或搜索。");
                        return;
                    }
                    if (!tv) {
                        java.util.List<View> catRows = new ArrayList<>();
                        MobileTheme.Palette mp = MobileTheme.of(a);
                        for (Cms.Category c : cats) {
                            View row =
                                    MobileSectionGroup.navRow(
                                            a,
                                            MobileIcons.IC_FOLDER,
                                            mp.accent,
                                            c.name,
                                            null,
                                            () ->
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            videos(
                                                                                    a, s, c.id,
                                                                                    c.name, 1,
                                                                                    null)),
                                                            true));
                            row.setTag("category:" + c.id);
                            catRows.add(row);
                        }
                        a.body.addView(
                                MobileSectionGroup.create(a, "分类列表", null, catRows),
                                new LinearLayout.LayoutParams(-1, -2));
                        return;
                    }
                    for (Cms.Category c : cats)
                        a.addButton(
                                a.body,
                                a.button(
                                        c.name,
                                        "category:" + c.id,
                                        () ->
                                                a.open(
                                                        new MainActivity.Screen(
                                                                () ->
                                                                        videos(
                                                                                a, s, c.id, c.name,
                                                                                1, null)),
                                                        true)));
                });
    }

    static void videos(
            MainActivity a, Cms.Site s, String cat, String title, int page, String search) {
        final boolean tv = a.isTvDevice();
        a.renderPage(title, tv ? "EXPLORE THE LIBRARY" : "");
        if (!tv) {
            addMobileHeader(a, title, s.name + " · 第 " + page + " 页", "catalog-back", null);
        } else {
            addBack(a, "catalog-back");
            a.paragraph(s.name + " · 第 " + page + " 页");
        }
        a.load(
                "正在读取影片…",
                () -> {
                    SourceEngine selected = a.engine(s);
                    return Cms.listing(
                            search != null
                                    ? selected.search(search, page)
                                    : selected.category(cat, page));
                },
                list -> {
                    if (list.videos.isEmpty()) a.paragraph("这一页没有影片。");
                    int cols =
                            tv
                                    ? TvLayoutPolicy.catalogColumns(
                                            a.windowWidth()
                                                    / a.getResources().getDisplayMetrics().density,
                                            a.formFactor,
                                            a.isPortrait())
                                    : MobileHomePage.resolvePosterColumns(
                                            Math.max(
                                                    240f,
                                                    a.windowWidth()
                                                                    / a.getResources()
                                                                            .getDisplayMetrics()
                                                                            .density
                                                            - 36f),
                                            a.isPortrait(),
                                            a.prefs.getInt(Prefs.MOBILE_POSTER_DENSITY, 1));
                    MobileTheme.Palette mp = tv ? null : MobileTheme.of(a);
                    LinearLayout cards = null;
                    for (int i = 0; i < list.videos.size(); i++) {
                        if (i % cols == 0) {
                            cards = a.row();
                            cards.setGravity(Gravity.TOP);
                            cards.setClipChildren(false);
                            cards.setClipToPadding(false);
                            a.body.addView(cards);
                        }
                        Cms.Video v = list.videos.get(i);
                        LinearLayout card = a.vertical();
                        card.setPadding(
                                a.dp(tv ? 5 : 2),
                                a.dp(tv ? 5 : 2),
                                a.dp(tv ? 5 : 2),
                                a.dp(tv ? 10 : 6));
                        card.setClipChildren(false);
                        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1);
                        lp.setMargins(
                                a.dp(tv ? 5 : 4),
                                a.dp(tv ? 5 : 4),
                                a.dp(tv ? 14 : 4),
                                a.dp(tv ? 19 : 14));
                        cards.addView(card, lp);
                        FrameLayout art = new FrameLayout(a);
                        if (tv) {
                            art.setBackground(
                                    new GradientDrawable(
                                            GradientDrawable.Orientation.TL_BR,
                                            new int[] {0xff304c70, 0xff141c2c}));
                        } else {
                            art.setBackground(MobileTheme.subtleBg(a, 12));
                            if (android.os.Build.VERSION.SDK_INT >= 21) {
                                art.setOutlineProvider(android.view.ViewOutlineProvider.BACKGROUND);
                                UiCompat.setClipToOutline(art, true);
                            }
                        }
                        ImageView img = new ImageView(a);
                        img.setScaleType(ImageView.ScaleType.CENTER_CROP);
                        art.addView(img, new FrameLayout.LayoutParams(-1, -1));
                        card.addView(art, new LinearLayout.LayoutParams(-1, a.dp(tv ? 185 : 162)));
                        a.poster(v.poster, img);
                        TextView label =
                                a.text(
                                        v.title,
                                        tv ? 16 : 13.5f,
                                        tv ? MainActivity.WHITE : mp.textPrimary);
                        label.setPadding(a.dp(tv ? 5 : 2), a.dp(tv ? 10 : 7), a.dp(tv ? 5 : 2), 0);
                        label.setLines(2);
                        label.setEllipsize(TextUtils.TruncateAt.END);
                        if (!tv) label.setTypeface(null, Typeface.BOLD);
                        card.addView(label);
                        TextView remark =
                                a.text(
                                        v.remarks,
                                        11.5f,
                                        tv ? MainActivity.MUTED : mp.textSecondary);
                        remark.setPadding(a.dp(tv ? 0 : 2), a.dp(2), a.dp(tv ? 0 : 2), 0);
                        remark.setMaxLines(1);
                        remark.setEllipsize(TextUtils.TruncateAt.END);
                        card.addView(remark);
                        card.setFocusable(tv);
                        card.setFocusableInTouchMode(tv);
                        card.setClickable(true);
                        card.setTag(i == 0 ? "primary" : "video:" + v.id);
                        card.setOnClickListener(view -> a.openListing(s, v));
                        if (tv) {
                            card.setOnFocusChangeListener(
                                    (view, focus) ->
                                            FocusMotion.style(
                                                    a,
                                                    card,
                                                    focus,
                                                    0x00101c30,
                                                    0xff435c7c,
                                                    10,
                                                    MainActivity.WHITE,
                                                    MainActivity.WHITE,
                                                    true,
                                                    1.035f));
                        } else {
                            MobileMotion.bindPress(card, 0.97f);
                        }
                    }
                    if (cards != null) {
                        int remainder = list.videos.size() % cols;
                        if (remainder > 0)
                            for (int i = remainder; i < cols; i++) {
                                LinearLayout.LayoutParams blank =
                                        new LinearLayout.LayoutParams(0, 1, 1);
                                blank.setMargins(
                                        a.dp(tv ? 5 : 4),
                                        a.dp(tv ? 5 : 4),
                                        a.dp(tv ? 14 : 4),
                                        a.dp(tv ? 19 : 14));
                                cards.addView(new View(a), blank);
                            }
                    }
                    LinearLayout paging = a.row();
                    if (!tv) paging.setPadding(0, a.dp(8), 0, a.dp(12));
                    if (page > 1) {
                        if (!tv) {
                            TextView prevBtn =
                                    makeMobileActionPill(
                                            a,
                                            "上一页",
                                            "previous",
                                            false,
                                            () ->
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            videos(
                                                                                    a, s, cat,
                                                                                    title, page - 1,
                                                                                    search)),
                                                            false));
                            LinearLayout.LayoutParams plp =
                                    new LinearLayout.LayoutParams(0, -2, 1f);
                            if (page < list.pageCount) plp.rightMargin = a.dp(10);
                            paging.addView(prevBtn, plp);
                        } else {
                            a.addButton(
                                    paging,
                                    a.button(
                                            "上一页",
                                            "previous",
                                            () ->
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            videos(
                                                                                    a, s, cat,
                                                                                    title, page - 1,
                                                                                    search)),
                                                            false)));
                        }
                    }
                    if (page < list.pageCount) {
                        if (!tv) {
                            TextView nextBtn =
                                    makeMobileActionPill(
                                            a,
                                            "下一页",
                                            "next",
                                            true,
                                            () ->
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            videos(
                                                                                    a, s, cat,
                                                                                    title, page + 1,
                                                                                    search)),
                                                            false));
                            paging.addView(nextBtn, new LinearLayout.LayoutParams(0, -2, 1f));
                        } else {
                            a.addButton(
                                    paging,
                                    a.button(
                                            "下一页",
                                            "next",
                                            () ->
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            videos(
                                                                                    a, s, cat,
                                                                                    title, page + 1,
                                                                                    search)),
                                                            false)));
                        }
                    }
                    a.body.addView(paging);
                    a.restore(a.current);
                });
    }

    static String historyLabel(WatchHistory.Entry e) {
        if (e == null) return "";
        String ep = e.episode == null ? "" : e.episode.trim();
        String prog =
                e.complete()
                        ? "已看完"
                        : PlaybackController.formatTime(e.position)
                                + (e.duration > 0
                                        ? " / " + PlaybackController.formatTime(e.duration)
                                        : "");
        return ep.isEmpty() ? prog : ep + " · " + prog;
    }

    static List<Cms.Site> collectAlternativeHistorySites(MainActivity a, String failedSiteKey) {
        if (a == null || a.config == null || a.config.sites == null) {
            return java.util.Collections.emptyList();
        }
        List<Cms.Site> pool = new ArrayList<>();
        for (Cms.Site s : SourcePreferences.prioritized(a, a.config.sites)) {
            if (s == null || !s.searchable || !a.available(s)) continue;
            if (SourceController.isConfigOrNetdiskSite(s)) continue;
            pool.add(s);
        }
        String selectedKey = a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "";
        return HistoryResumeMatcher.rankAlternativeSites(
                pool, failedSiteKey, selectedKey, a.isTvDevice() ? 8 : 12);
    }

    static boolean hasAlternativeHistorySources(MainActivity a, String failedSiteKey) {
        return !collectAlternativeHistorySites(a, failedSiteKey).isEmpty();
    }

    static String stripSiteNamespace(String raw) {
        if (raw == null) return "";
        String s = raw.trim();
        int sep = s.lastIndexOf("::");
        if (sep >= 0 && sep + 2 < s.length()) {
            s = s.substring(sep + 2).trim();
        }
        int hash = s.lastIndexOf('#');
        if (hash > 0 && hash + 1 < s.length()) {
            String tail = s.substring(hash + 1);
            if (tail.matches("\\d+")) {
                s = s.substring(0, hash).trim();
            }
        }
        return s;
    }

    static String normalizeSiteDisplayName(String raw) {
        if (raw == null) return "";
        String s = stripSiteNamespace(raw);
        s = s.replaceAll("[\\p{So}\\p{Cs}\\p{Cf}]", " ");
        s = s.replaceAll("[┃|丨｜·•\\[\\]()（）【】<>《》\\-_/\\\\]+", " ");
        s =
                s.replaceAll(
                        "(?i)\\b(?:csp|drpy|js|py|t4|4k|hdr|uhd|fhd|hd|sd|vip|app|tv|pan|netdisk)\\b",
                        " ");
        s = s.replaceAll("(?:弹幕|资源|影视|网盘|线路|专区|高清|超清|原画|秒播|备用|推送|片单)+", " ");
        return s.replaceAll("\\s+", "").trim().toLowerCase(java.util.Locale.ROOT);
    }

    /**
     * Resolves a synced watch-history {@code siteKey} against the currently available subscription
     * sites across exact key, {@link Cms.Site#siteId()}, stripped merged-depot namespace, and
     * normalized display-name matches so TV/iOS/desktop records seamlessly match equivalent phone
     * sites without showing "原片源不在当前订阅中".
     */
    static Cms.Site findSiteForHistory(List<Cms.Site> availableSites, String rawSiteKey) {
        if (availableSites == null || availableSites.isEmpty() || rawSiteKey == null) return null;
        String target = rawSiteKey.trim();
        if (target.isEmpty()) return null;
        for (Cms.Site s : availableSites) {
            if (s != null && s.key != null && s.key.equals(target)) {
                return s;
            }
        }
        String strippedTarget = stripSiteNamespace(target);
        Cms.Site idMatch = null;
        for (Cms.Site s : availableSites) {
            if (s == null) continue;
            String sid = s.siteId();
            if (target.equals(sid)
                    || target.equalsIgnoreCase(s.key)
                    || (!strippedTarget.isEmpty()
                            && (strippedTarget.equalsIgnoreCase(stripSiteNamespace(s.key))
                                    || strippedTarget.equalsIgnoreCase(
                                            stripSiteNamespace(sid))))) {
                if (idMatch == null) idMatch = s;
                else {
                    // Prefer exact siteId match if multiple sites share stripped suffix.
                    if (target.equals(sid) && !target.equals(idMatch.siteId())) {
                        idMatch = s;
                    }
                }
            }
        }
        if (idMatch != null) return idMatch;

        // Pass 3: match unique spider api (e.g. TV saved key "csp_Wogg" while phone uses a
        // localized key with api "csp_Wogg").
        if (!strippedTarget.isEmpty()) {
            Cms.Site apiMatch = null;
            for (Cms.Site s : availableSites) {
                if (s == null || s.api == null || s.api.trim().isEmpty()) continue;
                if (strippedTarget.equalsIgnoreCase(s.api.trim())) {
                    if (apiMatch != null) {
                        apiMatch = null;
                        break;
                    }
                    apiMatch = s;
                }
            }
            if (apiMatch != null) return apiMatch;
        }

        String normTarget = normalizeSiteDisplayName(target);
        Cms.Site nameMatch = null;
        for (Cms.Site s : availableSites) {
            if (s == null) continue;
            if (target.equals(s.name)) return s;
            if (normTarget.length() >= 2) {
                String normName = normalizeSiteDisplayName(s.name);
                if (normTarget.equals(normName)) {
                    if (nameMatch != null) {
                        nameMatch = null;
                        break;
                    }
                    nameMatch = s;
                }
            }
        }
        return nameMatch;
    }

    static void resumeHistory(MainActivity a, WatchHistory.Entry e) {
        if (a == null || e == null) return;
        if (MobileDownloads.DOWNLOAD_SITE_KEY.equals(e.site)) {
            DownloadManager.Task localTask =
                    MobileDownloads.findTaskForHistoryEntry(DownloadManager.get(a).snapshot(), e);
            if (localTask != null) {
                MobileDownloads.play(a, localTask, e.resume());
                return;
            }
            if (e.title != null && !e.title.trim().isEmpty() && a.config != null) {
                a.toast("本机未找到该离线缓存文件，已自动为您搜索《" + e.title.trim() + "》");
                a.openSearch(e.title.trim());
            } else {
                a.toast("该离线缓存文件不存在或已被删除");
            }
            return;
        }
        if (PersonalNetdiskBrowser.tryOpenPersonalCloudEntry(a, e.site, e.id)) {
            return;
        }
        if (a.config == null) {
            String origin = a.prefs != null ? a.prefs.getString(Prefs.ORIGIN, "") : "";
            if (origin != null && !origin.trim().isEmpty()) {
                a.toast("正在加载片源配置，请稍后再点击继续观看");
            } else {
                a.notice("当前尚未导入片源配置，导入片源后即可继续观看该历史记录。");
            }
            return;
        }
        List<Cms.Site> availableSites = new ArrayList<>();
        if (a.config.sites != null) {
            for (Cms.Site s : a.config.sites) {
                if (s != null && a.available(s)) availableSites.add(s);
            }
        }
        Cms.Site site = findSiteForHistory(availableSites, e.site);
        if (site == null || !a.available(site)) {
            String cleanTitle = e.title == null ? "" : e.title.trim();
            if (!cleanTitle.isEmpty() && !a.isTvDevice()) {
                // Mobile cross-device / cross-subscription seamless resume: open the detail page
                // immediately with the synced bookmark and let MobileDetailScreen's parallel
                // CuratedSourceRace resolve the best healthy site in the active subscription
                // without popping up a blocking "原片源不在当前订阅中" dialog.
                a.historyFallbackBookmark = WatchHistory.cloneEntry(e);
                a.historyFallbackInFlight = false;
                Cms.Video listing = new Cms.Video();
                listing.id = e.id == null ? "" : e.id.trim();
                listing.title = cleanTitle;
                listing.poster = e.poster == null ? "" : e.poster;
                Cms.Site curatedSentinel = MobileCuratedDiscovery.curatedSiteSentinel();
                a.open(new MainActivity.Screen(() -> a.detail(curatedSentinel, listing)), true);
                return;
            }
            if (!cleanTitle.isEmpty() && hasAlternativeHistorySources(a, e.site)) {
                resumeHistoryFromAlternativeSources(a, e, e.site, "原片源不在当前订阅中", false);
                return;
            }
            if (!cleanTitle.isEmpty()) {
                new AppDialog.Builder(a)
                        .setTitle("原片源不在当前订阅中")
                        .setMessage("这条观看记录来自其他设备或旧订阅源，是否在当前片库中全网搜索「" + cleanTitle + "」？")
                        .setPositiveButton("全网搜索", (d, w) -> a.openSearch(cleanTitle))
                        .setNegativeButton("保留记录", null)
                        .show();
                return;
            }
            a.notice("这条记录的来源已不可用，记录仍保留在本机。");
            return;
        }
        final Cms.Site selected = site;
        a.historyFallbackBookmark = WatchHistory.cloneEntry(e);
        a.historyFallbackInFlight = false;
        Cms.Video listing = new Cms.Video();
        String targetId = e.id == null ? "" : e.id.trim();
        if (Cms.Site.isGenericPlaceholderVodId(targetId)
                && e.shareUrl != null
                && !e.shareUrl.trim().isEmpty()) {
            targetId = e.shareUrl.trim();
        }
        listing.id = targetId;
        listing.title = e.title;
        listing.poster = e.poster;
        a.open(new MainActivity.Screen(() -> a.detail(selected, listing)), true);
    }

    private static final class AltHistoryHit {
        final Cms.Site site;
        final Cms.Video video;
        final int score;

        AltHistoryHit(Cms.Site site, Cms.Video video, int score) {
            this.site = site;
            this.video = video;
            this.score = score;
        }
    }

    static void resumeHistoryFromAlternativeSources(
            final MainActivity a,
            final WatchHistory.Entry rawBookmark,
            final String failedSiteKey,
            final String reason,
            final boolean replaceCurrentScreen) {
        if (a == null || rawBookmark == null || a.isFinishing()) return;
        final WatchHistory.Entry bookmark = WatchHistory.cloneEntry(rawBookmark);
        final String title = bookmark.title == null ? "" : bookmark.title.trim();
        if (title.isEmpty()) {
            a.historyFallbackInFlight = false;
            a.notice("该观看记录缺少片名，无法自动匹配其他片源。");
            return;
        }
        final List<Cms.Site> candidates = collectAlternativeHistorySites(a, failedSiteKey);
        if (candidates.isEmpty()) {
            a.historyFallbackInFlight = false;
            new AppDialog.Builder(a)
                    .setTitle("原片源暂不可用")
                    .setMessage(reason + "，当前没有其他可用片源可自动切换，是否前往全网搜索「" + title + "」？")
                    .setPositiveButton("全网搜索", (d, w) -> a.openSearch(title))
                    .setNegativeButton("保留记录", null)
                    .show();
            return;
        }

        a.historyFallbackInFlight = true;
        final TvSearchContext ctx = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        final java.util.concurrent.atomic.AtomicBoolean cancelled =
                new java.util.concurrent.atomic.AtomicBoolean(false);
        final java.util.concurrent.atomic.AtomicBoolean resolvedOk =
                new java.util.concurrent.atomic.AtomicBoolean(false);
        final SearchCoordinator[] coordRef = new SearchCoordinator[1];

        final TextView statusText =
                a.text(
                        reason + "，正在从其他 " + candidates.size() + " 个片源自动匹配《" + title + "》…",
                        14.5f,
                        MainActivity.WHITE);
        statusText.setLineSpacing(a.dp(4), 1f);
        final AppDialog progressDialog =
                new AppDialog.Builder(a)
                        .setTitle("自动切换可用片源")
                        .setView(statusText)
                        .setNegativeButton(
                                "取消",
                                (d, w) -> {
                                    cancelled.set(true);
                                    a.historyFallbackInFlight = false;
                                    if (coordRef[0] != null) coordRef[0].close();
                                })
                        .create();
        progressDialog.setOnCancelListener(
                d -> {
                    cancelled.set(true);
                    a.historyFallbackInFlight = false;
                    if (coordRef[0] != null) coordRef[0].close();
                });
        progressDialog.show();

        final List<AltHistoryHit> hits = new ArrayList<>();
        final int[] finishedCount = {0};
        final boolean[] detailChecking = {false};
        final boolean[] allDone = {false};
        final Runnable[] tryNextHitRef = new Runnable[1];

        final Runnable handleAllExhausted =
                () -> {
                    if (cancelled.get() || resolvedOk.get() || a.isFinishing()) return;
                    a.historyFallbackInFlight = false;
                    if (coordRef[0] != null) coordRef[0].close();
                    if (progressDialog.isShowing()) progressDialog.dismiss();
                    new AppDialog.Builder(a)
                            .setTitle("未找到可直接续播的备用源")
                            .setMessage("已尝试当前订阅中的其他片源，暂未匹配到《" + title + "》的可播剧集。是否打开全网搜索手动挑选？")
                            .setPositiveButton("全网搜索", (d, w) -> a.openSearch(title))
                            .setNegativeButton("保留记录", null)
                            .show();
                };

        tryNextHitRef[0] =
                () -> {
                    if (cancelled.get()
                            || resolvedOk.get()
                            || detailChecking[0]
                            || a.isFinishing()
                            || !ctx.matches(a.config, a.privateMode, a.engineEpoch)) {
                        return;
                    }
                    if (hits.isEmpty()) {
                        if (allDone[0]) handleAllExhausted.run();
                        return;
                    }
                    detailChecking[0] = true;
                    final AltHistoryHit hit = hits.remove(0);
                    statusText.setText("已匹配到「" + hit.site.name + "」，正在拉取剧集并恢复上次进度…");
                    a.details.execute(
                            () -> {
                                Cms.Video detailVideo = null;
                                try {
                                    boolean hasLines =
                                            hit.video.lines != null && !hit.video.lines.isEmpty();
                                    if (hasLines) {
                                        detailVideo = hit.video;
                                    } else {
                                        SourceEngine eng =
                                                SourceController.engine(a, hit.site, ctx);
                                        Cms.Listing list = Cms.listing(eng.detail(hit.video.id));
                                        if (!list.videos.isEmpty()) {
                                            detailVideo = list.videos.get(0);
                                        }
                                    }
                                    if (detailVideo != null) {
                                        if (detailVideo.id == null
                                                || detailVideo.id.trim().isEmpty()) {
                                            detailVideo.id = hit.video.id;
                                        }
                                        if (detailVideo.title == null
                                                || detailVideo.title.isEmpty()) {
                                            detailVideo.title =
                                                    hit.video.title != null
                                                                    && !hit.video.title.isEmpty()
                                                            ? hit.video.title
                                                            : title;
                                        }
                                        if (detailVideo.poster == null
                                                || detailVideo.poster.isEmpty()) {
                                            detailVideo.poster =
                                                    hit.video.poster != null
                                                                    && !hit.video.poster.isEmpty()
                                                            ? hit.video.poster
                                                            : bookmark.poster;
                                        }
                                    }
                                } catch (Throwable ignored) {
                                    detailVideo = null;
                                }
                                final Cms.Video readyVideo = detailVideo;
                                final HistoryResumeMatcher.EpisodeMatch matched =
                                        readyVideo != null
                                                ? HistoryResumeMatcher.matchEpisodeForFailover(
                                                        readyVideo, bookmark)
                                                : null;
                                a.ui.post(
                                        () -> {
                                            detailChecking[0] = false;
                                            if (cancelled.get()
                                                    || resolvedOk.get()
                                                    || a.isFinishing()
                                                    || !ctx.matches(
                                                            a.config, a.privateMode, a.engineEpoch))
                                                return;
                                            if (readyVideo != null && matched != null) {
                                                resolvedOk.set(true);
                                                if (coordRef[0] != null) coordRef[0].close();
                                                if (progressDialog.isShowing()) {
                                                    progressDialog.dismiss();
                                                }
                                                int resumePos =
                                                        HistoryResumeMatcher
                                                                .resolveFailoverResumePositionMs(
                                                                        matched, bookmark);
                                                String oldKey = bookmark.key();
                                                String newKey = hit.site.key + "\n" + readyVideo.id;
                                                a.migratingHistoryOldKey =
                                                        oldKey.equals(newKey) ? null : oldKey;
                                                a.historyFallbackBookmark = null;
                                                a.resumeAt = resumePos;
                                                if (replaceCurrentScreen
                                                        && a.current != null
                                                        && !a.current.player) {
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            a.detail(
                                                                                    hit.site,
                                                                                    readyVideo,
                                                                                    readyVideo)),
                                                            false);
                                                } else if (a.current == null || !a.current.player) {
                                                    a.open(
                                                            new MainActivity.Screen(
                                                                    () ->
                                                                            a.detail(
                                                                                    hit.site,
                                                                                    readyVideo,
                                                                                    readyVideo)),
                                                            true);
                                                }
                                                String epHint =
                                                        matched.episode.name != null
                                                                        && !matched.episode
                                                                                .name
                                                                                .trim()
                                                                                .isEmpty()
                                                                ? " · "
                                                                        + matched.episode.name
                                                                                .trim()
                                                                : "";
                                                String posHint =
                                                        resumePos > 0
                                                                ? "（续播 "
                                                                        + PlaybackController
                                                                                .formatTime(
                                                                                        resumePos)
                                                                        + "）"
                                                                : "";
                                                a.toast(
                                                        "原源已失效，已自动切换至「"
                                                                + hit.site.name
                                                                + "」"
                                                                + epHint
                                                                + posHint);
                                                a.resolvePlayer(
                                                        hit.site,
                                                        readyVideo,
                                                        matched.line,
                                                        matched.episode);
                                            } else {
                                                tryNextHitRef[0].run();
                                            }
                                        });
                            });
                };

        int maxConc = a.isTvDevice() ? 1 : 2;
        SearchCoordinator.configureThreads(a.prefs.getInt(Prefs.SEARCH_THREADS, 6));
        SearchCoordinator coordinator =
                new SearchCoordinator(
                        (site, q) -> {
                            String prevSite = MainActivity.ACTIVE_EXTENSION_SITE_KEY.get();
                            MainActivity.ACTIVE_EXTENSION_SITE_KEY.set(site.key);
                            a.beginBackgroundRace();
                            try {
                                SourceEngine eng = SourceController.engine(a, site, ctx);
                                return Cms.listing(eng.search(q, 1, site.quickSearch)).videos;
                            } finally {
                                a.endBackgroundRace();
                                if (prevSite == null) {
                                    MainActivity.ACTIVE_EXTENSION_SITE_KEY.remove();
                                } else {
                                    MainActivity.ACTIVE_EXTENSION_SITE_KEY.set(prevSite);
                                }
                            }
                        },
                        (site, videos, outcome) ->
                                a.ui.post(
                                        () -> {
                                            if (cancelled.get()
                                                    || resolvedOk.get()
                                                    || a.isFinishing()) return;
                                            finishedCount[0]++;
                                            if (videos != null && !videos.isEmpty()) {
                                                Cms.Video bestCand = null;
                                                int bestScore = 54;
                                                for (Cms.Video cand : videos) {
                                                    int sc =
                                                            HistoryResumeMatcher.scoreTitleMatch(
                                                                    bookmark, cand);
                                                    if (sc > bestScore) {
                                                        bestScore = sc;
                                                        bestCand = cand;
                                                    }
                                                }
                                                if (bestCand != null) {
                                                    hits.add(
                                                            new AltHistoryHit(
                                                                    site, bestCand, bestScore));
                                                    java.util.Collections.sort(
                                                            hits,
                                                            (x, y) ->
                                                                    Integer.compare(
                                                                            y.score, x.score));
                                                    if (!detailChecking[0]) {
                                                        tryNextHitRef[0].run();
                                                        return;
                                                    }
                                                }
                                            }
                                            if (!detailChecking[0]) {
                                                statusText.setText(
                                                        reason
                                                                + "，正在匹配《"
                                                                + title
                                                                + "》其他片源（"
                                                                + finishedCount[0]
                                                                + "/"
                                                                + candidates.size()
                                                                + "）…");
                                            }
                                            if (finishedCount[0] >= candidates.size()) {
                                                allDone[0] = true;
                                                if (!detailChecking[0]) {
                                                    tryNextHitRef[0].run();
                                                }
                                            }
                                        }),
                        6000,
                        15000,
                        8,
                        maxConc);
        coordRef[0] = coordinator;
        coordinator.start(candidates, title);
    }

    static void playBookmark(
            MainActivity a, Cms.Site site, Cms.Video video, WatchHistory.Entry bookmark) {
        HistoryResumeMatcher.EpisodeMatch matched =
                HistoryResumeMatcher.matchEpisode(video, bookmark);
        if (matched == null) {
            a.notice("上次的线路或集数已变更，请在下方重新选集。");
            return;
        }
        a.historyFallbackBookmark = WatchHistory.cloneEntry(bookmark);
        a.historyFallbackInFlight = false;
        int matchedEpIdx =
                matched.line.episodes != null ? matched.line.episodes.indexOf(matched.episode) : -1;
        a.resumeAt =
                HistoryResumeMatcher.resolveResumePositionMs(
                        matched.line, matched.episode, matchedEpIdx, bookmark);
        a.resolvePlayer(site, video, matched.line, matched.episode);
    }

    private static String historyProgressBadge(WatchHistory.Entry e) {
        if (e.complete()) return "已看完";
        if (e.duration > 0) {
            int pct = Math.max(1, Math.min(99, Math.round(e.position * 100f / e.duration)));
            return "已看 " + pct + "%";
        }
        if (e.position > 0) return "已看 " + PlaybackController.formatTime(e.position);
        return "刚刚观看";
    }

    private static String historyTimeSummary(WatchHistory.Entry e) {
        String ep = e.episode == null ? "" : e.episode.trim();
        if (e.complete()) return ep.isEmpty() ? "已看完" : ep + " · 已看完";
        if (e.duration > 0)
            return PlaybackController.formatTime(e.position)
                    + " / "
                    + PlaybackController.formatTime(e.duration);
        if (e.position > 0) return "观看至 " + PlaybackController.formatTime(e.position);
        return ep.isEmpty() ? "继续观看" : ep;
    }

    private static void confirmClearHistory(MainActivity a) {
        new AppDialog.Builder(a)
                .setTitle("清空观看历史？")
                .setMessage("只清除本机观看记录，保留配置和账号。")
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "清空",
                        (d, n) -> {
                            final boolean wasCorrupted =
                                    WatchHistory.isCorrupted()
                                            || a.prefs.getBoolean(
                                                    WatchHistory.CORRUPTED_PREF, false);
                            final List<WatchHistory.Entry> prev =
                                    wasCorrupted
                                            ? java.util.Collections.emptyList()
                                            : a.watchHistory();
                            a.clearWatchHistory(
                                    () -> {
                                        if (!wasCorrupted) {
                                            CloudSyncDialog.onHistoryCleared(a, prev);
                                        }
                                        a.refresh();
                                    });
                        })
                .show();
    }

    private static void manageHistoryEntry(MainActivity a, WatchHistory.Entry e) {
        new AppDialog.Builder(a)
                .setTitle(e.title == null || e.title.isEmpty() ? "观看记录" : e.title)
                .setItems(
                        new String[] {"继续观看", "移除此记录"},
                        (d, n) -> {
                            if (n == 0) resumeHistory(a, e);
                            else {
                                final String entryKey = e.key();
                                a.removeWatchHistory(
                                        entryKey,
                                        () -> {
                                            CloudSyncDialog.onHistoryDeleted(a, entryKey);
                                            a.refresh();
                                        });
                            }
                        })
                .setNegativeButton("返回", null)
                .show();
    }

    static void historyPage(MainActivity a) {
        a.renderPage("观看历史", "CONTINUE WATCHING");
        List<WatchHistory.Entry> entries = a.watchHistory();
        if (entries.isEmpty()) {
            boolean corrupted =
                    WatchHistory.isCorrupted()
                            || a.prefs.getBoolean(WatchHistory.CORRUPTED_PREF, false);
            a.paragraph(corrupted ? "观看历史数据异常，已暂停更新并保留本地损坏备份。可重置历史后恢复记录。" : "播放后会在这里记录集数和进度。");
            if (corrupted) {
                a.addButton(
                        a.body,
                        a.navButton(
                                "重置观看历史（保留损坏备份）",
                                "history-reset-corrupted",
                                () -> confirmClearHistory(a)));
            }
            if (!a.privateMode) {
                a.addButton(
                        a.body,
                        a.navButton(
                                "多端云同步",
                                "history-cloud-sync",
                                () -> CloudSyncDialog.show(a, a::refresh)));
            }
            return;
        }
        if (a.isTvDevice()) {
            LinearLayout topBar = a.row();
            topBar.setClipChildren(false);
            topBar.setClipToPadding(false);
            topBar.setGravity(Gravity.CENTER_VERTICAL);
            TextView summary =
                    a.text(entries.size() + " 部观看记录 · 确认继续观看，长按确认或按菜单键管理", 13, MainActivity.MUTED);
            topBar.addView(summary, new LinearLayout.LayoutParams(0, -2, 1));
            if (!a.privateMode) {
                Button syncBtn =
                        a.navButton(
                                "多端云同步",
                                "history-cloud-sync",
                                () -> CloudSyncDialog.show(a, a::refresh));
                LinearLayout.LayoutParams syncLp = new LinearLayout.LayoutParams(-2, a.dp(36));
                syncLp.rightMargin = a.dp(8);
                topBar.addView(syncBtn, syncLp);
            }
            Button clearBtn = a.navButton("清空观看历史", "history-clear", () -> confirmClearHistory(a));
            topBar.addView(clearBtn, new LinearLayout.LayoutParams(-2, a.dp(36)));
            a.body.addView(topBar, new LinearLayout.LayoutParams(-1, -2));
            a.gap(a.body, 10);

            float screen = a.windowWidth() / a.getResources().getDisplayMetrics().density;
            int columns = Math.max(4, Math.min(6, a.prefs.getInt(Prefs.HOME_COLUMNS, 6)));
            int width = Math.max(108, (int) ((screen - 92) / columns) - 20);
            int height = Math.round(width * 1.5f);
            LinearLayout row = null;
            for (int i = 0; i < entries.size(); i++) {
                final WatchHistory.Entry e = entries.get(i);
                if (i % columns == 0) {
                    row = a.row();
                    row.setGravity(Gravity.TOP);
                    row.setClipChildren(false);
                    row.setClipToPadding(false);
                    a.body.addView(row);
                }
                LinearLayout card = a.vertical();
                card.setPadding(a.dp(5), a.dp(5), a.dp(5), a.dp(8));
                card.setGravity(Gravity.CENTER_HORIZONTAL);
                card.setClipChildren(false);
                card.setClipToPadding(false);
                card.setId(View.generateViewId());
                card.setTag("history:" + e.key());
                card.setFocusable(true);
                card.setFocusableInTouchMode(true);
                card.setClickable(true);
                TvFocusFrame.attachCard(card, "history-grid");

                FrameLayout art = new FrameLayout(a);
                GradientDrawable artBg =
                        new GradientDrawable(
                                GradientDrawable.Orientation.TL_BR,
                                new int[] {0xff282d38, 0xff171a22});
                artBg.setCornerRadius(a.dp(10));
                art.setBackground(artBg);
                art.setClipToOutline(true);

                TextView fallback =
                        a.text(
                                e.title == null || e.title.isEmpty() ? "影片" : e.title,
                                13,
                                0x55ffffff);
                fallback.setGravity(Gravity.CENTER);
                fallback.setMaxLines(2);
                fallback.setEllipsize(TextUtils.TruncateAt.END);
                fallback.setPadding(a.dp(12), a.dp(12), a.dp(12), a.dp(28));
                art.addView(fallback, new FrameLayout.LayoutParams(-1, -1));

                ImageView poster = new ImageView(a);
                poster.setScaleType(ImageView.ScaleType.CENTER_CROP);
                art.addView(poster, new FrameLayout.LayoutParams(-1, -1));
                a.poster(e.poster, poster);

                String ep = e.episode == null ? "" : e.episode.trim();
                if (!ep.isEmpty()) {
                    TextView epBadge = a.text(ep, 10.5f, 0xffedf1f7);
                    epBadge.setSingleLine(true);
                    epBadge.setEllipsize(TextUtils.TruncateAt.END);
                    epBadge.setMaxWidth(a.dp(Math.max(48, width - 16)));
                    epBadge.setPadding(a.dp(7), a.dp(2.5f), a.dp(7), a.dp(2.5f));
                    GradientDrawable badgeBg = new GradientDrawable();
                    badgeBg.setColor(0xd214171f);
                    badgeBg.setCornerRadius(a.dp(6));
                    badgeBg.setStroke(Math.max(1, a.dp(.8f)), 0x24ffffff);
                    epBadge.setBackground(badgeBg);
                    FrameLayout.LayoutParams bp =
                            new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.RIGHT);
                    bp.setMargins(a.dp(6), a.dp(6), a.dp(6), 0);
                    art.addView(epBadge, bp);
                }

                LinearLayout overlay = a.vertical();
                overlay.setGravity(Gravity.BOTTOM);
                overlay.setPadding(a.dp(8), a.dp(14), a.dp(8), a.dp(7));
                GradientDrawable scrim =
                        new GradientDrawable(
                                GradientDrawable.Orientation.TOP_BOTTOM,
                                new int[] {0x00000000, 0xaa0e1016, 0xeb0b0d12});
                overlay.setBackground(scrim);

                TextView progLabel = a.text(historyProgressBadge(e), 10.5f, 0xfff3f5f9);
                progLabel.setTypeface(null, Typeface.BOLD);
                progLabel.setSingleLine(true);
                progLabel.setEllipsize(TextUtils.TruncateAt.END);
                overlay.addView(progLabel, new LinearLayout.LayoutParams(-1, -2));

                FrameLayout track = new FrameLayout(a);
                track.setBackground(a.bg(0x3affffff, 2));
                LinearLayout.LayoutParams tp = new LinearLayout.LayoutParams(-1, a.dp(3.5f));
                tp.topMargin = a.dp(4);
                float ratio =
                        e.complete()
                                ? 1f
                                : e.duration > 0
                                        ? Math.max(
                                                .04f, Math.min(1f, (float) e.position / e.duration))
                                        : (e.position > 0 ? .18f : 0f);
                if (ratio > 0f) {
                    View fill = new View(a);
                    fill.setBackground(a.bg(0xfff5f7fb, 2));
                    int barInnerPx = Math.max(a.dp(6), a.dp(width - 16));
                    int fillPx = Math.max(a.dp(4), Math.round(barInnerPx * ratio));
                    track.addView(fill, new FrameLayout.LayoutParams(fillPx, -1, Gravity.LEFT));
                }
                overlay.addView(track, tp);
                art.addView(overlay, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));

                card.addView(art, new LinearLayout.LayoutParams(a.dp(width), a.dp(height)));

                TextView title =
                        a.text(
                                e.title == null || e.title.isEmpty() ? "未命名影片" : e.title,
                                13,
                                MainActivity.WHITE);
                title.setSingleLine(true);
                title.setEllipsize(TextUtils.TruncateAt.END);
                title.setPadding(a.dp(2), a.dp(8), a.dp(2), 0);
                card.addView(title, new LinearLayout.LayoutParams(-1, -2));

                TextView sub = a.text(historyTimeSummary(e), 11, MainActivity.MUTED);
                sub.setSingleLine(true);
                sub.setEllipsize(TextUtils.TruncateAt.END);
                sub.setPadding(a.dp(2), a.dp(2), a.dp(2), 0);
                card.addView(sub, new LinearLayout.LayoutParams(-1, -2));

                card.setOnClickListener(v -> resumeHistory(a, e));
                card.setOnLongClickListener(
                        v -> {
                            manageHistoryEntry(a, e);
                            return true;
                        });
                a.pressFeedback(card);
                card.setOnKeyListener(
                        (v, key, event) -> {
                            if (key == KeyEvent.KEYCODE_MENU) {
                                if (event.getAction() == KeyEvent.ACTION_UP)
                                    manageHistoryEntry(a, e);
                                return true;
                            }
                            return false;
                        });
                card.setOnFocusChangeListener(
                        (v, f) ->
                                FocusMotion.style(
                                        a,
                                        card,
                                        f,
                                        0,
                                        0xff29292f,
                                        14,
                                        MainActivity.WHITE,
                                        MainActivity.WHITE,
                                        true,
                                        1.035f));
                LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(0, -2, 1);
                size.setMargins(a.dp(4), a.dp(5), a.dp(4), a.dp(16));
                row.addView(card, size);
                if (i == 0 && a.current != null && a.current.focus == null)
                    a.ui.post(card::requestFocus);
            }
            if (row != null)
                for (int i = entries.size() % columns; i > 0 && i < columns; i++) {
                    LinearLayout.LayoutParams blank = new LinearLayout.LayoutParams(0, 1, 1);
                    blank.setMargins(a.dp(4), a.dp(5), a.dp(4), a.dp(16));
                    row.addView(new View(a), blank);
                }
            return;
        }
        LinearLayout topActions = a.row();
        if (!a.privateMode) {
            a.addButton(
                    topActions,
                    a.navButton(
                            "多端云同步",
                            "history-cloud-sync",
                            () -> CloudSyncDialog.show(a, a::refresh)));
        }
        a.addButton(
                topActions, a.navButton("清空观看历史", "history-clear", () -> confirmClearHistory(a)));
        a.body.addView(topActions);
        for (WatchHistory.Entry e : entries) {
            LinearLayout line = a.row();
            line.setClipChildren(false);
            line.setClipToPadding(false);
            line.setPadding(0, a.dp(6), 0, a.dp(6));
            Button item =
                    a.button(
                            e.title + " · " + historyLabel(e),
                            "history:" + e.key(),
                            () -> resumeHistory(a, e));
            item.setSingleLine(true);
            item.setEllipsize(TextUtils.TruncateAt.END);
            line.addView(item, new LinearLayout.LayoutParams(0, a.dp(52), 1));
            a.addButton(
                    line,
                    a.navButton(
                            "移除",
                            "history-remove:" + e.key(),
                            () -> {
                                final String entryKey = e.key();
                                a.removeWatchHistory(
                                        entryKey,
                                        () -> {
                                            CloudSyncDialog.onHistoryDeleted(a, entryKey);
                                            a.refresh();
                                        });
                            }));
            a.body.addView(line);
            a.gap(a.body, 8);
        }
    }
}
