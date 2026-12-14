package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.os.Build;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewOutlineProvider;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.List;
import java.util.Locale;

/**
 * Redesigned Mobile Library Page ({@code 片库}, Day/Night {@link MobileTheme} + {@link MobileIcons} +
 * {@link MobileMotion}): - Spring-sliding 4-way {@link MobileSectionGroup#segmentedControl}: {@code
 * 历史 · 收藏 · 追剧 · 离线} - Top-right 1-tap vector Cloud Sync status capsule (WebDAV & LAN sync) - Clean
 * borderless Inset Grouped {@code bgCard} lists with {@code 0.5dp} inset hairline dividers, {@link
 * MobileBottomSheet#showConfirm} destructive guards, and 1-tap empty-state CTAs.
 */
final class MobileLibraryPage {
    private static int selectedWeekday = 0;

    private MobileLibraryPage() {}

    static void render(final MobileRootShell shell, final FrameLayout container) {
        final MainActivity a = shell.a;
        final MobileTheme.Palette p = MobileTheme.of(a);
        if (selectedWeekday <= 0) selectedWeekday = TrackingRatingService.todayWeekday();

        LinearLayout page = a.vertical();
        page.setPadding(a.dp(16), a.statusBarHeight() + a.dp(10), a.dp(16), 0);
        container.addView(page, new FrameLayout.LayoutParams(-1, -1));

        // 1. Header Row: Title + Vector Cloud Sync Pill
        LinearLayout topRow = a.row();
        topRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView title = a.text("我的", 22, p.textPrimary);
        title.setTypeface(null, Typeface.BOLD);
        topRow.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));

        if (a.mobilePrefs().getInt(Prefs.NAV_HIDDEN_TAB, -1) == MobileRootShell.TAB_SETTINGS) {
            MobileIcons.IconView settings =
                    MobileIcons.create(a, MobileIcons.IC_SETTINGS, 20f, p.textPrimary);
            settings.setContentDescription("设置");
            settings.setOnClickListener(
                    v -> MobileRootShell.openTab(a, MobileRootShell.TAB_SETTINGS));
            topRow.addView(settings, new LinearLayout.LayoutParams(a.dp(44), a.dp(44)));
        }

        LinearLayout cloudPill = a.row();
        cloudPill.setTag("library-cloud-drives");
        cloudPill.setGravity(Gravity.CENTER_VERTICAL);
        cloudPill.setPadding(a.dp(11), a.dp(7), a.dp(12), a.dp(7));
        cloudPill.setBackground(MobileTheme.cardBg(a, 999));
        if (!p.isDark) UiCompat.setElevation(cloudPill, a.dp(2f));
        MobileIcons.IconView driveIcon =
                MobileIcons.create(a, MobileIcons.IC_FOLDER, 14f, p.textPrimary);
        LinearLayout.LayoutParams diLp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
        diLp.rightMargin = a.dp(5);
        cloudPill.addView(driveIcon, diLp);
        TextView cloudLbl = a.text("云盘中心", 12.5f, p.textPrimary);
        cloudLbl.setTypeface(null, Typeface.BOLD);
        cloudPill.addView(cloudLbl);
        MobileMotion.bindPress(cloudPill, 0.94f);
        cloudPill.setOnClickListener(v -> AccountPanel.show(a));
        LinearLayout.LayoutParams cpLp = new LinearLayout.LayoutParams(-2, -2);
        cpLp.rightMargin = a.dp(8);
        topRow.addView(cloudPill, cpLp);

        LinearLayout syncPill = a.row();
        syncPill.setGravity(Gravity.CENTER_VERTICAL);
        syncPill.setPadding(a.dp(12), a.dp(7), a.dp(13), a.dp(7));
        syncPill.setBackground(MobileTheme.cardBg(a, 999));
        if (!p.isDark) UiCompat.setElevation(syncPill, a.dp(2f));

        MobileIcons.IconView cloudIcon =
                MobileIcons.create(a, MobileIcons.IC_CLOUD_SYNC, 15f, p.accent);
        LinearLayout.LayoutParams ciLp = new LinearLayout.LayoutParams(a.dp(15), a.dp(15));
        ciLp.rightMargin = a.dp(6);
        syncPill.addView(cloudIcon, ciLp);

        TextView syncLbl = a.text("云同步", 12.5f, p.accent);
        syncLbl.setTypeface(null, Typeface.BOLD);
        syncPill.addView(syncLbl);

        MobileMotion.bindPress(syncPill, 0.94f);
        topRow.addView(syncPill);
        page.addView(topRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(page, 12);

        // 2. Spring-Sliding 4-Way Segmented Sub-Tab Bar (preserves "my-downloads" tag on tab 3)
        MobileProfile.addHeader(a, page);
        final String[] subNames = {"观影历史", "我的收藏", "追剧日历", "下载管理"};
        final String[] subTags = {null, null, null, "my-downloads"};
        final ScrollView sv = new ScrollView(a);
        sv.setVerticalScrollBarEnabled(false);
        sv.setFillViewport(true);
        final LinearLayout listBody = a.vertical();
        listBody.setPadding(0, a.dp(2), 0, a.navigationBarHeight() + a.dp(106));
        sv.addView(listBody, new ScrollView.LayoutParams(-1, -2));

        final int[] lastRenderedSub = {-1};
        final Runnable refreshSubTab =
                new Runnable() {
                    @Override
                    public void run() {
                        int cur = MobileRootShell.librarySubTab;
                        int prev = lastRenderedSub[0];
                        lastRenderedSub[0] = cur;
                        listBody.removeAllViews();
                        if (cur == 0) {
                            renderHistoryList(a, listBody, this);
                        } else if (cur == 1) {
                            renderFavoritesList(a, listBody, this);
                        } else if (cur == 2) {
                            renderFollowCalendar(a, listBody);
                        } else {
                            MobileDownloads.render(a, listBody);
                        }
                        if (prev >= 0 && prev != cur) {
                            sv.scrollTo(0, 0);
                            MobileMotion.animatePageSwap(listBody, cur > prev ? 1 : -1, 10f);
                        }
                    }
                };

        LinearLayout segBar =
                MobileSectionGroup.segmentedControl(
                        a,
                        subNames,
                        subTags,
                        MobileRootShell.librarySubTab,
                        idx -> {
                            MobileRootShell.librarySubTab = idx;
                            refreshSubTab.run();
                        });
        page.addView(segBar, new LinearLayout.LayoutParams(-1, -2));
        a.gap(page, 12);
        FrameLayout scrollArea = new FrameLayout(a);
        scrollArea.addView(sv, new FrameLayout.LayoutParams(-1, -1));
        shell.bindReturnToTop(scrollArea, sv, null);
        page.addView(scrollArea, new LinearLayout.LayoutParams(-1, 0, 1f));

        syncPill.setOnClickListener(v -> CloudSyncDialog.show(a, refreshSubTab));

        refreshSubTab.run();
    }

    private static LinearLayout createGroupedListCard(MainActivity a, MobileTheme.Palette p) {
        LinearLayout card = a.vertical();
        card.setBackground(MobileTheme.cardBg(a, 16));
        if (Build.VERSION.SDK_INT >= 21) {
            card.setOutlineProvider(ViewOutlineProvider.BACKGROUND);
            UiCompat.setClipToOutline(card, true);
        }
        if (!p.isDark) UiCompat.setElevation(card, a.dp(1.5f));
        return card;
    }

    private static void addInsetDivider(
            MainActivity a, LinearLayout card, MobileTheme.Palette p, int leftInsetDp) {
        View divider = new View(a);
        divider.setBackgroundColor(p.hairline);
        LinearLayout.LayoutParams dlp =
                new LinearLayout.LayoutParams(-1, MobileTheme.hairlinePx(a));
        dlp.leftMargin = a.dp(leftInsetDp);
        card.addView(divider, dlp);
    }

    private static void renderEmptyState(
            MainActivity a,
            LinearLayout parent,
            int iconId,
            int badgeTint,
            String headline,
            String subtitle,
            String ctaLabel,
            Runnable onCta) {
        MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout box = a.vertical();
        box.setGravity(Gravity.CENTER_HORIZONTAL);
        box.setPadding(a.dp(24), a.dp(52), a.dp(24), a.dp(48));

        FrameLayout badge = MobileIcons.badge(a, iconId, badgeTint, 50, 24);
        box.addView(badge, new LinearLayout.LayoutParams(a.dp(50), a.dp(50)));
        a.gap(box, 14);

        TextView head = a.text(headline, 15.5f, p.textPrimary);
        head.setTypeface(null, Typeface.BOLD);
        head.setGravity(Gravity.CENTER);
        box.addView(head);

        if (subtitle != null && !subtitle.isEmpty()) {
            a.gap(box, 6);
            TextView sub = a.text(subtitle, 13f, p.textSecondary);
            sub.setGravity(Gravity.CENTER);
            sub.setLineSpacing(0, 1.35f);
            box.addView(sub);
        }
        if (ctaLabel != null && !ctaLabel.isEmpty() && onCta != null) {
            a.gap(box, 18);
            TextView cta = a.text(ctaLabel, 13.5f, p.accentOnFill);
            cta.setTypeface(null, Typeface.BOLD);
            cta.setGravity(Gravity.CENTER);
            cta.setPadding(a.dp(22), a.dp(10), a.dp(22), a.dp(10));
            cta.setBackground(MobileTheme.accentPillBg(a, 999));
            MobileMotion.bindPress(cta, 0.94f);
            cta.setOnClickListener(v -> onCta.run());
            box.addView(cta, new LinearLayout.LayoutParams(-2, -2));
        }
        parent.addView(box, new LinearLayout.LayoutParams(-1, -2));
    }

    private static void renderHistoryList(
            final MainActivity a, LinearLayout parent, final Runnable reload) {
        MobileTheme.Palette p = MobileTheme.of(a);
        List<WatchHistory.Entry> items = a.watchHistory();
        if (items.isEmpty()) {
            renderEmptyState(
                    a,
                    parent,
                    MobileIcons.IC_HISTORY,
                    p.accent,
                    "暂无观看历史",
                    "播放影片后将自动记录进度，随时接着看",
                    "去发现影片",
                    () -> MobileRootShell.openTab(a, MobileRootShell.TAB_HOME));
            return;
        }
        LinearLayout bar = a.row();
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setPadding(a.dp(4), 0, a.dp(4), a.dp(10));
        bar.addView(
                a.text("共 " + items.size() + " 条记录 · 点击续播", 12.5f, p.textSecondary),
                new LinearLayout.LayoutParams(0, -2, 1f));

        LinearLayout clearAll = a.row();
        clearAll.setGravity(Gravity.CENTER_VERTICAL);
        clearAll.setPadding(a.dp(8), a.dp(4), a.dp(4), a.dp(4));
        MobileIcons.IconView trashIc = MobileIcons.create(a, MobileIcons.IC_TRASH, 13f, p.danger);
        LinearLayout.LayoutParams tiLp = new LinearLayout.LayoutParams(a.dp(13), a.dp(13));
        tiLp.rightMargin = a.dp(4);
        clearAll.addView(trashIc, tiLp);
        TextView clearLbl = a.text("清空全部", 12.5f, p.danger);
        clearLbl.setTypeface(null, Typeface.BOLD);
        clearAll.addView(clearLbl);
        MobileMotion.bindPress(clearAll, 0.94f);
        clearAll.setOnClickListener(
                v ->
                        MobileBottomSheet.showConfirm(
                                a,
                                "清空观看历史？",
                                "此操作将移除本机全部观看进度记录（不会影响已收藏影片）。",
                                "清空全部",
                                true,
                                () -> CloudSyncDialog.clearHistoryWithTombstone(a, reload)));
        bar.addView(clearAll);
        parent.addView(bar);

        LinearLayout groupCard = createGroupedListCard(a, p);
        for (int i = 0; i < items.size(); i++) {
            final WatchHistory.Entry e = items.get(i);
            final String displayTitle =
                    (e.title != null && !e.title.trim().isEmpty())
                            ? e.title.trim()
                            : ((e.episode != null && !e.episode.trim().isEmpty())
                                    ? e.episode.trim()
                                    : (e.id != null && !e.id.trim().isEmpty()
                                            ? e.id.trim()
                                            : "未命名影片"));
            if (i > 0) addInsetDivider(a, groupCard, p, 76);

            LinearLayout row = a.row();
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(a.dp(12), a.dp(11), a.dp(12), a.dp(11));
            MobileSectionGroup.bindPressHighlight(row, p.bgPressed);
            Runnable confirmRemoveHistory =
                    () ->
                            MobileBottomSheet.showConfirm(
                                    a,
                                    "移除观看记录？",
                                    "将从观看历史中移除《" + displayTitle + "》的播放进度。",
                                    "确认移除",
                                    true,
                                    () ->
                                            CloudSyncDialog.removeHistoryWithTombstone(
                                                    a, e.key(), reload));
            row.setOnClickListener(v -> a.resumeHistory(e));
            row.setOnLongClickListener(
                    v -> {
                        confirmRemoveHistory.run();
                        return true;
                    });

            ImageView pic = new ImageView(a);
            pic.setScaleType(ImageView.ScaleType.CENTER_CROP);
            pic.setBackground(MobileTheme.subtleBg(a, 10));
            pic.setClipToOutline(true);
            if (e.poster != null && !e.poster.isEmpty()) a.poster(e.poster, pic);
            LinearLayout.LayoutParams pLp = new LinearLayout.LayoutParams(a.dp(52), a.dp(74));
            pLp.rightMargin = a.dp(12);
            row.addView(pic, pLp);

            LinearLayout info = a.vertical();
            TextView t = a.text(displayTitle, 14.5f, p.textPrimary);
            t.setTypeface(null, Typeface.BOLD);
            t.setSingleLine(true);
            t.setEllipsize(TextUtils.TruncateAt.END);
            info.addView(t);

            TextView sub =
                    a.text(MobileHomePage.formatCleanHistorySubtitle(a, e), 12f, p.textSecondary);
            sub.setSingleLine(true);
            sub.setEllipsize(TextUtils.TruncateAt.END);
            sub.setPadding(0, a.dp(4), 0, 0);
            info.addView(sub);
            row.addView(info, new LinearLayout.LayoutParams(0, -2, 1f));

            FrameLayout delBtn = new FrameLayout(a);
            delBtn.setBackground(MobileTheme.subtleBg(a, 999));
            MobileIcons.IconView delIcon =
                    MobileIcons.create(a, MobileIcons.IC_TRASH, 15f, p.danger);
            delBtn.addView(
                    delIcon, new FrameLayout.LayoutParams(a.dp(15), a.dp(15), Gravity.CENTER));
            MobileMotion.bindPress(delBtn, 0.90f);
            delBtn.setOnClickListener(v -> confirmRemoveHistory.run());
            LinearLayout.LayoutParams dLp = new LinearLayout.LayoutParams(a.dp(32), a.dp(32));
            dLp.leftMargin = a.dp(10);
            row.addView(delBtn, dLp);

            groupCard.addView(row, new LinearLayout.LayoutParams(-1, -2));
        }
        parent.addView(groupCard, new LinearLayout.LayoutParams(-1, -2));
    }

    private static void renderFavoritesList(
            final MainActivity a, LinearLayout parent, final Runnable reload) {
        MobileTheme.Palette p = MobileTheme.of(a);
        List<Favorites.Entry> favs = Favorites.read(a.prefs.getString(Prefs.FAVORITES, "[]"));
        if (favs.isEmpty()) {
            renderEmptyState(
                    a,
                    parent,
                    MobileIcons.IC_HEART,
                    p.danger,
                    "暂无收藏影片",
                    "看到喜欢的影视作品，点一下详情页右上角爱心即可收藏",
                    "去发现影片",
                    () -> MobileRootShell.openTab(a, MobileRootShell.TAB_HOME));
            return;
        }

        LinearLayout groupCard = createGroupedListCard(a, p);
        for (int i = 0; i < favs.size(); i++) {
            final Favorites.Entry f = favs.get(i);
            if (i > 0) addInsetDivider(a, groupCard, p, 76);

            LinearLayout row = a.row();
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(a.dp(12), a.dp(11), a.dp(12), a.dp(11));
            MobileSectionGroup.bindPressHighlight(row, p.bgPressed);
            Runnable confirmRemoveFavorite =
                    () ->
                            MobileBottomSheet.showConfirm(
                                    a,
                                    "取消收藏影片？",
                                    "将把《" + f.title + "》移出收藏列表。",
                                    "取消收藏",
                                    true,
                                    () ->
                                            CloudSyncDialog.removeFavoriteWithTombstone(
                                                    a, f.site, f.id, reload));
            final ImageView pic = new ImageView(a);
            pic.setScaleType(ImageView.ScaleType.CENTER_CROP);
            pic.setBackground(MobileTheme.subtleBg(a, 10));
            pic.setClipToOutline(true);
            if (f.poster != null && !f.poster.isEmpty()) a.poster(f.poster, pic);

            row.setOnClickListener(
                    v -> {
                        if (PersonalNetdiskBrowser.tryOpenPersonalCloudEntry(a, f.site, f.id)) {
                            return;
                        }
                        Cms.Site targetSite = null;
                        if (a.config != null) {
                            for (Cms.Site s : a.config.sites) {
                                if (s.key.equals(f.site)) {
                                    targetSite = s;
                                    break;
                                }
                            }
                        }
                        if (targetSite == null) {
                            MobileRootShell.openSearch(a, f.title);
                            return;
                        }
                        final Cms.Site resolvedSite = targetSite;
                        final Cms.Video vid = f.video();
                        MobilePosterTransition.openDetailFromCard(
                                a, resolvedSite, vid, pic, 10f, false);
                    });
            row.setOnLongClickListener(
                    v -> {
                        confirmRemoveFavorite.run();
                        return true;
                    });

            LinearLayout.LayoutParams pLp = new LinearLayout.LayoutParams(a.dp(52), a.dp(74));
            pLp.rightMargin = a.dp(12);
            row.addView(pic, pLp);

            LinearLayout info = a.vertical();
            TextView t = a.text(f.title, 14.5f, p.textPrimary);
            t.setTypeface(null, Typeface.BOLD);
            t.setSingleLine(true);
            t.setEllipsize(TextUtils.TruncateAt.END);
            info.addView(t);

            String siteDisplay = f.site;
            if (a.config != null) {
                for (Cms.Site s : a.config.sites) {
                    if (s.key.equals(f.site)) {
                        siteDisplay = s.name;
                        break;
                    }
                }
            }
            TextView sub = a.text("来源：" + siteDisplay, 12f, p.textSecondary);
            sub.setSingleLine(true);
            sub.setEllipsize(TextUtils.TruncateAt.END);
            sub.setPadding(0, a.dp(4), 0, 0);
            info.addView(sub);
            row.addView(info, new LinearLayout.LayoutParams(0, -2, 1f));

            FrameLayout removeBtn = new FrameLayout(a);
            removeBtn.setBackground(MobileTheme.subtleBg(a, 999));
            MobileIcons.IconView heartIcon =
                    MobileIcons.create(a, MobileIcons.IC_HEART_FILLED, 15f, p.danger);
            removeBtn.addView(
                    heartIcon, new FrameLayout.LayoutParams(a.dp(15), a.dp(15), Gravity.CENTER));
            MobileMotion.bindPress(removeBtn, 0.90f);
            removeBtn.setOnClickListener(v -> confirmRemoveFavorite.run());
            LinearLayout.LayoutParams dLp = new LinearLayout.LayoutParams(a.dp(32), a.dp(32));
            dLp.leftMargin = a.dp(10);
            row.addView(removeBtn, dLp);

            groupCard.addView(row, new LinearLayout.LayoutParams(-1, -2));
        }
        parent.addView(groupCard, new LinearLayout.LayoutParams(-1, -2));
    }

    private static void renderFollowCalendar(final MainActivity a, final LinearLayout parent) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        final String[] dayLabels = {"周一", "周二", "周三", "周四", "周五", "周六", "周日"};
        HorizontalScrollView dayHsv = new HorizontalScrollView(a);
        dayHsv.setHorizontalScrollBarEnabled(false);
        final LinearLayout dayRow = a.row();
        dayHsv.addView(dayRow);
        parent.addView(dayHsv, new LinearLayout.LayoutParams(-1, -2));
        a.gap(parent, 12);

        final LinearLayout itemsBox = a.vertical();
        parent.addView(itemsBox, new LinearLayout.LayoutParams(-1, -2));
        final java.util.List<TrackingRatingService.CalendarEntry> entries =
                new java.util.ArrayList<>();
        final TextView status = a.text("正在获取本周放送排期…", 12, p.textSecondary);
        final TextView add = a.text("＋ 添加我的追剧排期", 14, p.accent);
        add.setGravity(Gravity.CENTER);
        parent.addView(add, 0, new LinearLayout.LayoutParams(-1, a.dp(42)));
        parent.addView(status, new LinearLayout.LayoutParams(-1, -2));
        final Runnable renderDay =
                new Runnable() {
                    @Override
                    public void run() {
                        dayRow.removeAllViews();
                        for (int d = 1; d <= 7; d++) {
                            final int dayNum = d;
                            boolean sel = (d == selectedWeekday);
                            TextView pill =
                                    a.text(
                                            dayLabels[d - 1],
                                            12.5f,
                                            sel ? p.accent : p.textSecondary);
                            pill.setTypeface(null, sel ? Typeface.BOLD : Typeface.NORMAL);
                            pill.setPadding(a.dp(13), a.dp(6), a.dp(13), a.dp(6));
                            pill.setBackground(MobileTheme.pillBg(a, sel, 999));
                            MobileMotion.bindPress(pill, 0.94f);
                            pill.setOnClickListener(
                                    v -> {
                                        selectedWeekday = dayNum;
                                        run();
                                    });
                            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
                            lp.rightMargin = a.dp(7);
                            dayRow.addView(pill, lp);
                        }

                        itemsBox.removeAllViews();
                        LinearLayout groupCard = createGroupedListCard(a, p);
                        int shown = 0;
                        List<TrackingRatingService.CalendarEntry> all = new java.util.ArrayList<>();
                        org.json.JSONObject saved = savedSchedule(a);
                        for (java.util.Iterator<String> it = saved.keys(); it.hasNext(); ) {
                            String title = it.next();
                            all.add(
                                    new TrackingRatingService.CalendarEntry(
                                            saved.optInt(title), title, "长按编辑排期", "", 0, "我的追剧"));
                        }
                        all.addAll(entries);
                        for (final TrackingRatingService.CalendarEntry ce : all) {
                            if (ce.weekday != selectedWeekday) continue;
                            if (shown > 0) addInsetDivider(a, groupCard, p, 74);
                            shown++;

                            LinearLayout row = a.row();
                            row.setGravity(Gravity.CENTER_VERTICAL);
                            row.setPadding(a.dp(12), a.dp(11), a.dp(12), a.dp(11));
                            MobileSectionGroup.bindPressHighlight(row, p.bgPressed);
                            row.setOnClickListener(v -> MobileRootShell.openSearch(a, ce.title));

                            if ("我的追剧".equals(ce.sourceBadge)) {
                                row.setOnLongClickListener(
                                        v -> {
                                            editSchedule(a, ce.title, ce.weekday, dayLabels, this);
                                            return true;
                                        });
                            }
                            ImageView pic = new ImageView(a);
                            pic.setScaleType(ImageView.ScaleType.CENTER_CROP);
                            pic.setBackground(MobileTheme.subtleBg(a, 10));
                            pic.setClipToOutline(true);
                            if (ce.posterUrl != null && !ce.posterUrl.isEmpty()) {
                                a.poster(ce.posterUrl, pic);
                            }
                            LinearLayout.LayoutParams pLp =
                                    new LinearLayout.LayoutParams(a.dp(50), a.dp(70));
                            pLp.rightMargin = a.dp(12);
                            row.addView(pic, pLp);

                            LinearLayout info = a.vertical();
                            TextView t = a.text(ce.title, 14.5f, p.textPrimary);
                            t.setTypeface(null, Typeface.BOLD);
                            t.setSingleLine(true);
                            t.setEllipsize(TextUtils.TruncateAt.END);
                            info.addView(t);

                            String meta =
                                    ce.sourceBadge
                                            + (ce.subtitle.isEmpty() ? "" : (" · " + ce.subtitle))
                                            + (ce.rating > 0
                                                    ? String.format(
                                                            Locale.US, " · %.1f 分", ce.rating)
                                                    : "");
                            TextView sub = a.text(meta, 12f, p.accent);
                            sub.setSingleLine(true);
                            sub.setEllipsize(TextUtils.TruncateAt.END);
                            sub.setPadding(0, a.dp(4), 0, 0);
                            info.addView(sub);
                            row.addView(info, new LinearLayout.LayoutParams(0, -2, 1f));

                            TextView searchTag = a.text("搜源", 12f, p.textSecondary);
                            LinearLayout.LayoutParams stLp = new LinearLayout.LayoutParams(-2, -2);
                            stLp.leftMargin = a.dp(8);
                            stLp.rightMargin = a.dp(4);
                            row.addView(searchTag, stLp);

                            MobileIcons.IconView chev =
                                    MobileIcons.create(
                                            a, MobileIcons.IC_CHEVRON_RIGHT, 13f, p.textTertiary);
                            row.addView(chev, new LinearLayout.LayoutParams(a.dp(13), a.dp(13)));

                            groupCard.addView(row, new LinearLayout.LayoutParams(-1, -2));
                        }
                        if (shown == 0) {
                            renderEmptyState(
                                    a,
                                    itemsBox,
                                    MobileIcons.IC_STAR,
                                    p.accent,
                                    "当天暂无追剧排期",
                                    "可以添加自己追的剧，或切换星期查看放送安排",
                                    null,
                                    null);
                        } else {
                            itemsBox.addView(groupCard, new LinearLayout.LayoutParams(-1, -2));
                        }
                    }
                };
        add.setOnClickListener(v -> editSchedule(a, "", selectedWeekday, dayLabels, renderDay));
        renderDay.run();
        Runnable fetch =
                () -> {
                    status.setText("正在获取本周放送排期…");
                    status.setEnabled(false);
                    TrackingRatingService.fetchFollowCalendarAsync(
                            a,
                            result -> {
                                if (!UiCompat.isAttached(itemsBox)) return;
                                entries.clear();
                                entries.addAll(result);
                                status.setText(
                                        result.isEmpty() ? "未取得在线排期 · 点击重试" : "本周在线排期 · 点击刷新");
                                status.setEnabled(true);
                                renderDay.run();
                            });
                };
        status.setOnClickListener(v -> fetch.run());
        fetch.run();
    }

    private static org.json.JSONObject savedSchedule(MainActivity a) {
        try {
            return new org.json.JSONObject(a.mobilePrefs().getString("follow_weekly", "{}"));
        } catch (org.json.JSONException ignored) {
            return new org.json.JSONObject();
        }
    }

    private static void editSchedule(
            MainActivity a, String original, int day, String[] labels, Runnable refresh) {
        LinearLayout fields = a.vertical();
        fields.setPadding(a.dp(20), 0, a.dp(20), 0);
        android.widget.AutoCompleteTextView title = new android.widget.AutoCompleteTextView(a);
        title.setSingleLine(true);
        title.setHint("输入剧名或选择收藏");
        java.util.List<String> favorites = new java.util.ArrayList<>();
        for (Favorites.Entry entry : Favorites.read(a.prefs.getString(Prefs.FAVORITES, "[]")))
            favorites.add(entry.title);
        title.setAdapter(
                new android.widget.ArrayAdapter<>(
                        a, android.R.layout.simple_dropdown_item_1line, favorites));
        title.setOnClickListener(v -> title.showDropDown());
        title.setText(original, false);
        fields.addView(title);
        android.widget.Spinner days = new android.widget.Spinner(a);
        days.setAdapter(
                new android.widget.ArrayAdapter<>(
                        a, android.R.layout.simple_spinner_dropdown_item, labels));
        days.setSelection(day - 1);
        fields.addView(days);
        android.app.AlertDialog.Builder editor =
                new android.app.AlertDialog.Builder(a)
                        .setTitle(original.isEmpty() ? "添加每周追剧" : "编辑每周追剧")
                        .setView(fields)
                        .setNegativeButton("取消", null)
                        .setPositiveButton("保存", null);
        if (!original.isEmpty())
            editor.setNeutralButton(
                    "移除",
                    (d, w) -> {
                        org.json.JSONObject saved = savedSchedule(a);
                        saved.remove(original);
                        a.mobilePrefs().edit().putString("follow_weekly", saved.toString()).apply();
                        refresh.run();
                    });
        android.app.AlertDialog dialog = editor.show();
        dialog.getButton(-1)
                .setOnClickListener(
                        v -> {
                            String value = title.getText().toString().trim();
                            if (value.isEmpty()) {
                                title.setError("请输入剧名");
                                return;
                            }
                            int next = days.getSelectedItemPosition() + 1;
                            org.json.JSONObject saved = savedSchedule(a);
                            if (!original.isEmpty()) saved.remove(original);
                            try {
                                saved.put(value, next);
                            } catch (org.json.JSONException e) {
                                return;
                            }
                            a.mobilePrefs()
                                    .edit()
                                    .putString("follow_weekly", saved.toString())
                                    .apply();
                            selectedWeekday = next;
                            dialog.dismiss();
                            refresh.run();
                        });
    }
}
