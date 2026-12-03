package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;

import java.util.*;

final class FavoritesScreen {
    final MainActivity a;

    static final class CardLayout {
        final int columns;
        final int posterWidthPx;
        final int posterHeightPx;
        final int cardPadHPx;
        final int cellMarginHPx;

        CardLayout(
                int columns,
                int posterWidthPx,
                int posterHeightPx,
                int cardPadHPx,
                int cellMarginHPx) {
            this.columns = columns;
            this.posterWidthPx = posterWidthPx;
            this.posterHeightPx = posterHeightPx;
            this.cardPadHPx = cardPadHPx;
            this.cellMarginHPx = cellMarginHPx;
        }
    }

    /**
     * Pure-JVM responsive grid calculator ensuring total row width never overflows at 100%, 110%,
     * or 120% UI_SCALE_PERCENT across 720p/1080p/4K displays.
     */
    static CardLayout computeCardLayout(
            int windowWidthPx, float density, int bodyHorizontalPadPx, int requestedColumns) {
        float safeDensity = Math.max(0.5f, density);
        int availPx = Math.max(1, windowWidthPx - Math.max(0, bodyHorizontalPadPx));
        int columns = Math.max(4, Math.min(6, requestedColumns));
        int minCellPx = Math.round(122f * safeDensity);
        while (columns > 4 && (availPx / columns) < minCellPx) {
            columns--;
        }
        int cellMarginH = Math.max(1, Math.round(5f * safeDensity));
        int cardPadH = Math.max(1, Math.round(5f * safeDensity));
        int posterWPx = Math.max(1, (availPx / columns) - cellMarginH * 2 - cardPadH * 2);
        int posterHPx = Math.round(posterWPx * 1.5f);
        return new CardLayout(columns, posterWPx, posterHPx, cardPadH, cellMarginH);
    }

    FavoritesScreen(MainActivity a) {
        this.a = a;
    }

    void show() {
        a.renderPage("", "");
        int padHPx = a.dp(48);
        a.body.setPadding(padHPx, a.dp(24), padHPx, a.dp(36));
        a.body.setClipChildren(false);
        a.body.setClipToPadding(false);

        List<Favorites.Entry> entries = Favorites.read(a.prefs.getString(Prefs.FAVORITES, "[]"));
        LinearLayout header = a.row();
        header.setTag("favorites-modern-header");
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setClipChildren(false);
        header.setClipToPadding(false);

        TextView heading = a.text("我的收藏", 28, TvV17Theme.TEXT);
        heading.setTypeface(null, Typeface.BOLD);
        header.addView(heading, new LinearLayout.LayoutParams(-2, -2));

        TextView countPill =
                a.text(entries.isEmpty() ? "暂无片单" : entries.size() + " 部", 12, 0xccebebf5);
        countPill.setTypeface(null, Typeface.BOLD);
        countPill.setSingleLine(true);
        countPill.setPadding(a.dp(12), a.dp(5), a.dp(12), a.dp(5));
        countPill.setBackground(TvV17Surface.rounded(0x22ffffff, a.dp(999), 0, 0));
        LinearLayout.LayoutParams pillLp = new LinearLayout.LayoutParams(-2, -2);
        pillLp.leftMargin = a.dp(14);
        header.addView(countPill, pillLp);

        header.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));

        if (!a.privateMode) {
            Button syncBtn =
                    a.navButton(
                            "多端云同步",
                            "favorites-cloud-sync",
                            () -> CloudSyncDialog.show(a, a::refresh));
            syncBtn.setMinHeight(a.dp(38));
            syncBtn.setMinimumHeight(a.dp(38));
            syncBtn.setPadding(a.dp(16), 0, a.dp(16), 0);
            LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(-2, a.dp(38));
            slp.rightMargin = a.dp(10);
            header.addView(syncBtn, slp);
        }
        Button backBtn = a.navButton("‹ 返回", "favorites-back", a::onBackPressed);
        backBtn.setMinHeight(a.dp(38));
        backBtn.setMinimumHeight(a.dp(38));
        backBtn.setPadding(a.dp(16), 0, a.dp(16), 0);
        header.addView(backBtn, new LinearLayout.LayoutParams(-2, a.dp(38)));
        a.body.addView(header, new LinearLayout.LayoutParams(-1, -2));
        a.gap(a.body, 14);

        if (entries.isEmpty()) {
            a.paragraph("把喜欢的内容留在这里。打开影片详情，选择“加入收藏”。");
            return;
        }
        TextView summary =
                a.text(
                        entries.size() + " 部收藏 · 确认打开详情，长按确认或按菜单键管理",
                        13,
                        TvV17Theme.MUTED);
        a.body.addView(summary, new LinearLayout.LayoutParams(-1, -2));
        a.gap(a.body, 14);

        float scaledDensity = a.dp(100) / 100f;
        CardLayout layout =
                computeCardLayout(
                        a.windowWidth(),
                        scaledDensity,
                        padHPx * 2,
                        a.prefs.getInt(Prefs.HOME_COLUMNS, 6));
        int columns = layout.columns;
        LinearLayout row = null;
        for (int i = 0; i < entries.size(); i++) {
            Favorites.Entry e = entries.get(i);
            if (i % columns == 0) {
                row = a.row();
                row.setGravity(Gravity.TOP);
                row.setClipChildren(false);
                row.setClipToPadding(false);
                a.body.addView(row);
            }
            LinearLayout card = a.vertical();
            card.setPadding(layout.cardPadHPx, a.dp(5), layout.cardPadHPx, a.dp(8));
            card.setGravity(Gravity.CENTER_HORIZONTAL);
            card.setClipChildren(false);
            card.setClipToPadding(false);
            card.setId(View.generateViewId());
            card.setTag("favorite:" + e.key());
            card.setFocusable(a.isTvDevice());
            card.setFocusableInTouchMode(a.isTvDevice());
            card.setClickable(true);
            UiCompat.setDefaultFocusHighlightEnabled(card, false);
            ImageView poster = new ImageView(a);
            TvV17PosterCard.artwork(a, poster);
            card.addView(
                    poster,
                    new LinearLayout.LayoutParams(layout.posterWidthPx, layout.posterHeightPx));
            a.poster(e.poster, poster);
            TextView title = a.text(e.title, 13, TvV17Theme.TEXT);
            title.setTypeface(null, Typeface.BOLD);
            title.setSingleLine(true);
            title.setEllipsize(TextUtils.TruncateAt.END);
            title.setPadding(0, a.dp(9), 0, 0);
            card.addView(title, new LinearLayout.LayoutParams(-1, a.dp(30)));
            card.setOnClickListener(v -> open(e));
            card.setOnLongClickListener(
                    v -> {
                        manage(e);
                        return true;
                    });
            a.pressFeedback(card);
            card.setOnKeyListener(
                    (v, key, event) -> {
                        if (key == KeyEvent.KEYCODE_MENU) {
                            if (event.getAction() == KeyEvent.ACTION_UP) manage(e);
                            return true;
                        }
                        return false;
                    });
            if (a.isTvDevice()) {
                TvV17PosterCard.focus(a, card, title, false, 12);
            }
            card.setOnFocusChangeListener(
                    (v, f) -> {
                        if (a.isTvDevice()) {
                            TvV17PosterCard.focus(a, card, title, f, 12);
                        } else {
                            FocusMotion.style(
                                    a,
                                    card,
                                    f,
                                    0,
                                    TvV17Theme.SURFACE_CARD,
                                    16,
                                    MainActivity.WHITE,
                                    MainActivity.WHITE,
                                    true,
                                    1.035f);
                        }
                    });
            LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(0, -2, 1);
            size.setMargins(layout.cellMarginHPx, a.dp(5), layout.cellMarginHPx, a.dp(16));
            row.addView(card, size);
            if (i == 0) {
                a.tvInitialFocus = card;
                if (a.current != null && a.current.focus == null) {
                    a.ui.post(card::requestFocus);
                }
            }
        }
        if (row != null)
            for (int i = entries.size() % columns; i > 0 && i < columns; i++) {
                LinearLayout.LayoutParams blank = new LinearLayout.LayoutParams(0, 1, 1);
                blank.setMargins(layout.cellMarginHPx, a.dp(5), layout.cellMarginHPx, a.dp(16));
                row.addView(new View(a), blank);
            }
    }

    void open(Favorites.Entry e) {
        if (a.isTvDevice()
                && a.multiSourceStore != null
                && a.configStore != null
                && !a.privateMode) {
            TvMultiSourceStore.State msState = a.multiSourceStore.readState();
            if (msState.initialized) {
                ConfigLibrary lib = new ConfigLibrary(a.configStore.directory);
                TvMultiSourceStore.SiteResolution res =
                        a.multiSourceStore.resolveStoredSiteKey(e.site, a.config, lib);
                if (res.status == TvMultiSourceStore.SiteResolution.STATUS_ENABLED
                        && res.activeSite != null
                        && a.available(res.activeSite)) {
                    a.openListing(res.activeSite, e.video());
                    return;
                }
                if (res.status == TvMultiSourceStore.SiteResolution.STATUS_DISABLED_SUBSCRIPTION
                        && res.subscription != null) {
                    final TvMultiSourceStore.SubscriptionRecord sub = res.subscription;
                    final String targetStableKey = res.stableSiteKey;
                    new AppDialog.Builder(a)
                            .setTitle("「" + sub.name + "」当前已停用")
                            .setMessage("这条收藏来自已停用的订阅源「" + sub.name + "」。可重新启用来源并打开，或选择其他来源搜索。")
                            .setPositiveButton(
                                    "启用来源",
                                    (d, w) -> {
                                        try {
                                            a.multiSourceStore.setSubscriptionEnabled(sub.id, true);
                                            TvMultiSourceStore.EffectiveBuild built =
                                                    a.multiSourceStore.buildEffectiveConfig(
                                                            lib,
                                                            a.prefs.getString(
                                                                    Prefs.PREFERRED_SITE, ""),
                                                            (cfg, st) ->
                                                                    SourceController.available(
                                                                            a, cfg, st));
                                            a.applyMultiSourceEffectiveBuild(
                                                    built, false, 0, 0, "已重新启用「" + sub.name + "」");
                                            if (a.config != null) {
                                                for (Cms.Site s : a.config.sites) {
                                                    if (s != null
                                                            && targetStableKey.equals(s.key)
                                                            && a.available(s)) {
                                                        a.openListing(s, e.video());
                                                        return;
                                                    }
                                                }
                                            }
                                        } catch (Exception err) {
                                            a.notice("启用来源失败：" + a.message(err));
                                        }
                                    })
                            .setNeutralButton(
                                    "选择其他来源",
                                    (d, w) -> {
                                        if (e.title != null && !e.title.trim().isEmpty()) {
                                            a.openSearch(e.title);
                                        }
                                    })
                            .setNegativeButton("保留收藏", null)
                            .show();
                    return;
                }
                if (res.status == TvMultiSourceStore.SiteResolution.STATUS_DISABLED_SITE
                        && res.subscription != null) {
                    final TvMultiSourceStore.SubscriptionRecord sub = res.subscription;
                    final String rawKey = res.rawSiteKey;
                    final String targetStableKey = res.stableSiteKey;
                    new AppDialog.Builder(a)
                            .setTitle("线路「" + res.siteName + "」已停用")
                            .setMessage("该收藏对应的线路已单独停用。可重新启用并打开，或从其他来源搜索。")
                            .setPositiveButton(
                                    "启用线路",
                                    (d, w) -> {
                                        try {
                                            a.multiSourceStore.setSiteDisabled(
                                                    sub.id, rawKey, false);
                                            TvMultiSourceStore.EffectiveBuild built =
                                                    a.multiSourceStore.buildEffectiveConfig(
                                                            lib,
                                                            a.prefs.getString(
                                                                    Prefs.PREFERRED_SITE, ""),
                                                            (cfg, st) ->
                                                                    SourceController.available(
                                                                            a, cfg, st));
                                            a.applyMultiSourceEffectiveBuild(
                                                    built, false, 0, 0, "");
                                            if (a.config != null) {
                                                for (Cms.Site s : a.config.sites) {
                                                    if (s != null
                                                            && targetStableKey.equals(s.key)
                                                            && a.available(s)) {
                                                        a.openListing(s, e.video());
                                                        return;
                                                    }
                                                }
                                            }
                                        } catch (Exception err) {
                                            a.notice("启用线路失败：" + a.message(err));
                                        }
                                    })
                            .setNeutralButton(
                                    "选择其他来源",
                                    (d, w) -> {
                                        if (e.title != null && !e.title.trim().isEmpty()) {
                                            a.openSearch(e.title);
                                        }
                                    })
                            .setNegativeButton("保留收藏", null)
                            .show();
                    return;
                }
                if (res.status == TvMultiSourceStore.SiteResolution.STATUS_AMBIGUOUS
                        && !res.candidates.isEmpty()) {
                    String[] labels = new String[res.candidates.size()];
                    for (int i = 0; i < res.candidates.size(); i++) {
                        TvMultiSourceStore.SiteResolution.Candidate c = res.candidates.get(i);
                        labels[i] =
                                c.subscription.name
                                        + " · "
                                        + c.siteName
                                        + (c.subscription.enabled ? "" : "（已停用）");
                    }
                    new AppDialog.Builder(a)
                            .setTitle("选择该收藏的来源")
                            .setMessage("多个订阅存在同名片源，为避免串源，请选择具体来源打开：")
                            .setItems(
                                    labels,
                                    (d, idx) -> {
                                        TvMultiSourceStore.SiteResolution.Candidate pick =
                                                res.candidates.get(idx);
                                        try {
                                            if (!pick.subscription.enabled) {
                                                a.multiSourceStore.setSubscriptionEnabled(
                                                        pick.subscription.id, true);
                                            }
                                            if (pick.siteDisabled) {
                                                a.multiSourceStore.setSiteDisabled(
                                                        pick.subscription.id,
                                                        pick.rawSiteKey,
                                                        false);
                                            }
                                            TvMultiSourceStore.EffectiveBuild built =
                                                    a.multiSourceStore.buildEffectiveConfig(
                                                            lib,
                                                            a.prefs.getString(
                                                                    Prefs.PREFERRED_SITE, ""),
                                                            (cfg, st) ->
                                                                    SourceController.available(
                                                                            a, cfg, st));
                                            a.applyMultiSourceEffectiveBuild(
                                                    built, false, 0, 0, "");
                                            if (a.config != null) {
                                                for (Cms.Site s : a.config.sites) {
                                                    if (s != null
                                                            && pick.stableSiteKey.equals(s.key)
                                                            && a.available(s)) {
                                                        a.openListing(s, e.video());
                                                        return;
                                                    }
                                                }
                                            }
                                        } catch (Exception err) {
                                            a.notice("打开来源失败：" + a.message(err));
                                        }
                                    })
                            .setNegativeButton("保留收藏", null)
                            .show();
                    return;
                }
            }
        }
        Cms.Site found = null;
        if (a.config != null) for (Cms.Site s : a.config.sites) if (s.key.equals(e.site)) found = s;
        if (found == null || !a.available(found)) {
            if (a.config != null && e.title != null && !e.title.trim().isEmpty()) {
                if (!a.isTvDevice()) {
                    a.toast("原片源不在当前订阅中，已自动全网搜索该影片");
                    a.openSearch(e.title);
                } else {
                    new AppDialog.Builder(a)
                            .setTitle("原片源不在当前订阅中")
                            .setMessage("这条收藏来自其他设备或旧订阅源，是否在当前片库中全网搜索「" + e.title + "」？")
                            .setPositiveButton("全网搜索", (d, w) -> a.openSearch(e.title))
                            .setNegativeButton("保留收藏", null)
                            .show();
                }
                return;
            }
            a.notice("这个收藏的来源暂不可用，收藏仍保留。请检查配置。");
            return;
        }
        Cms.Site selected = found;
        a.openListing(selected, e.video());
    }

    void manage(Favorites.Entry e) {
        new AppDialog.Builder(a)
                .setTitle(e.title)
                .setItems(
                        new String[] {"打开详情", "取消收藏"},
                        (d, n) -> {
                            if (n == 0) open(e);
                            else {
                                a.prefs
                                        .edit()
                                        .putString(
                                                Prefs.FAVORITES,
                                                Favorites.toggle(
                                                        a.prefs.getString(Prefs.FAVORITES, "[]"),
                                                        e.site,
                                                        e.video()))
                                        .apply();
                                CloudSyncDialog.onFavoriteToggled(a, e.site, e.id, false);
                                a.refresh();
                            }
                        })
                .setNegativeButton("返回", null)
                .show();
    }
}
