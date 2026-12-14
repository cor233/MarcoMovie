package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.recyclerview.widget.RecyclerView;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Date;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

final class TvV17LiveScreen {
    static final class ReturnFocusState {
        final String sourceUrl;
        final String groupName;
        final String channelOrderKey;
        final String channelName;
        final String channelId;
        final String firstStreamUrl;

        ReturnFocusState(
                String sourceUrl,
                String groupName,
                String channelOrderKey,
                String channelName,
                String channelId,
                String firstStreamUrl) {
            this.sourceUrl = sourceUrl == null ? "" : sourceUrl.trim();
            this.groupName = groupName == null ? "" : groupName.trim();
            this.channelOrderKey = channelOrderKey == null ? "" : channelOrderKey.trim();
            this.channelName = channelName == null ? "" : channelName.trim();
            this.channelId = channelId == null ? "" : channelId.trim();
            this.firstStreamUrl = firstStreamUrl == null ? "" : firstStreamUrl.trim();
        }
    }

    static final class ReturnFocusMatch {
        final int groupIndex;
        final String groupName;
        final int channelIndex;
        final String channelOrderKey;

        ReturnFocusMatch(
                int groupIndex, String groupName, int channelIndex, String channelOrderKey) {
            this.groupIndex = groupIndex;
            this.groupName = groupName == null ? "" : groupName;
            this.channelIndex = channelIndex;
            this.channelOrderKey = channelOrderKey == null ? "" : channelOrderKey;
        }
    }


    private final MainActivity a;
    private final TvMenuAction.Release menuRelease = new TvMenuAction.Release();
    private final Runnable bindInspector = this::bindPendingInspector;
    private final SimpleDateFormat clockFormat = new SimpleDateFormat("HH:mm", Locale.ROOT);
    private ReturnFocusState pendingReturnFocus;
    private FrameLayout pageRoot;
    private FrameLayout body;
    private FrameLayout message;
    private LinearLayout columns;
    private TvLiveGroupRail rail;
    private TvLiveChannelAdapter adapter;
    private RecyclerView channels;
    private TvLiveEpgCard inspector;
    private TvLiveNumberInput numberInput;
    private TextView headerStatus;
    private LinearLayout headerEnd;
    private TextView hints;
    private TvLivePill sourcePill;
    private TvLivePill searchPill;
    private TvLivePill watch;
    private TvLivePill favorite;
    private TvLivePill programme;

    private TvSearchContext context;
    private List<LiveCatalog.Source> sources = Collections.emptyList();
    private List<LiveCatalog.Group> displayGroups = Collections.emptyList();
    private Set<String> favorites = Collections.emptySet();
    private LiveCatalog.Catalog rawCatalog;
    private LiveCatalog.Group boundGroup;
    private LiveSession session;
    private ChannelVm pendingInspector;
    private ChannelVm inspected;
    private int activeSourceIdx;
    private int activeGroupIdx;
    private int loadSerial;
    private String activeGroupName = "";
    private String searchQuery = "";
    private String pendingFocusChannelKey = "";
    private String reorderChannelKey = "";
    private boolean reordering;
    private boolean changedOrder;
    private boolean loading;
    private boolean firstCatalog;
    private long openedAt;
    private long shellReadyAt;
    private long catalogReadyAt;
    private String failure = "";
    private long loadedAt;

    static int resolveActiveGroupIndex(
            List<LiveCatalog.Group> groups, String preferredGroupName, int fallbackIdx) {
        return TvLiveReturnFocus.resolveActiveGroupIndex(groups, preferredGroupName, fallbackIdx);
    }

    static void clearReturnFocus() {
        TvLiveReturnFocus.clearReturnFocus();
    }

    static ReturnFocusState peekReturnFocus() {
        return TvLiveReturnFocus.peekReturnFocus();
    }

    static void rememberReturnFocus(
            String sourceUrl, String groupName, String orderKey, LiveCatalog.Channel channel) {
        TvLiveReturnFocus.rememberReturnFocus(sourceUrl, groupName, orderKey, channel);
    }

    static void rememberLiveChannel(
            LiveCatalog.Source source, LiveSession session, LiveCatalog.Channel channel) {
        TvLiveReturnFocus.rememberLiveChannel(source, session, channel);
    }

    static ReturnFocusMatch resolveReturnFocus(
            List<LiveCatalog.Group> displayGroups, ReturnFocusState state) {
        return TvLiveReturnFocus.resolveReturnFocus(displayGroups, state);
    }

    TvV17LiveScreen(MainActivity activity) {
        a = activity;
    }

    void show() {
        openedAt = android.os.SystemClock.elapsedRealtime();
        a.renderPage("", "");
        context = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        sources = LiveController.sourcesFor(a);
        pendingReturnFocus = peekReturnFocus();
        firstCatalog = true;
        activeSourceIdx = LivePreferences.resolveInitialSourceIndex(
                sources, a.prefs.getString(Prefs.LIVE_LAST_SOURCE_URL, ""));
        pageRoot = a.root;
        if (a.scroll != null) pageRoot.removeView(a.scroll);
        TvLiveStyle.applyBackdrop(a, pageRoot);

        LinearLayout shell = new GuideShell();
        shell.setTag("v17-live-shell");
        shell.setOrientation(LinearLayout.VERTICAL);
        shell.setClipChildren(false);
        shell.setClipToPadding(false);
        shell.setPadding(a.dp(TvLiveStyle.PAGE_X), a.dp(TvLiveStyle.PAGE_TOP),
                a.dp(TvLiveStyle.PAGE_X), a.dp(16));
        pageRoot.addView(shell, new FrameLayout.LayoutParams(-1, -1));
        buildHeader(shell);
        body = new FrameLayout(a);
        body.setClipChildren(false);
        LinearLayout.LayoutParams bodyParams = new LinearLayout.LayoutParams(-1, 0, 1f);
        bodyParams.topMargin = a.dp(TvLiveStyle.GRID);
        shell.addView(body, bodyParams);
        buildColumns();
        message = new FrameLayout(a);
        body.addView(message, new FrameLayout.LayoutParams(-1, -1));
        hints = a.text("", TvLiveStyle.T_CAP, TvLiveStyle.MUTED);
        hints.setGravity(Gravity.CENTER_VERTICAL);
        shell.addView(hints, new LinearLayout.LayoutParams(-1, a.dp(28)));
        numberInput = new TvLiveNumberInput(a, this::tuneNumber);
        numberInput.setOnInputVisibility(visible -> {
            headerEnd.animate().cancel();
            float alpha = visible ? 0f : 1f;
            if (FocusMotion.isReducedMotion(a)) headerEnd.setAlpha(alpha);
            else headerEnd.animate().alpha(alpha).setDuration(MotionTokens.DURATION_FAST_MS).start();
        });
        pageRoot.addView(numberInput, numberInput.overlayParams());
        shellReadyAt = android.os.SystemClock.elapsedRealtime();

        updateHeaderStatus();
        if (sources.isEmpty()) showMessage("尚未添加直播源", "导入 M3U、TXT 或 JSON 频道列表。", false, false);
        else loadActiveSource(false);
    }

    private void buildHeader(LinearLayout shell) {
        LinearLayout bar = a.row();
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setClipChildren(false);
        LinearLayout heading = a.vertical();
        TextView title = a.text("直播", TvLiveStyle.T_TITLE, TvLiveStyle.TEXT);
        title.setTypeface(null, Typeface.BOLD);
        heading.addView(title, new LinearLayout.LayoutParams(-2, -2));
        headerStatus = a.text("", TvLiveStyle.T_CAP, TvLiveStyle.FAINT);
        headerStatus.setSingleLine(true);
        headerStatus.setMaxWidth(a.dp(168));
        headerStatus.setEllipsize(TextUtils.TruncateAt.END);
        heading.addView(headerStatus, new LinearLayout.LayoutParams(-2, -2));
        bar.addView(heading, new LinearLayout.LayoutParams(-2, -2));

        sourcePill = new TvLivePill(a, "直播源", TvLiveGlyphs.Icon.CHEVRON_DOWN, "v17-live-source", this::chooseSource);
        sourcePill.label.setMaxWidth(a.dp(180));
        addHeaderPill(bar, sourcePill);
        bar.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));
        searchPill = new TvLivePill(a, "搜索", TvLiveGlyphs.Icon.SEARCH, "v17-live-search", this::onSearchActionClicked);
        addHeaderPill(bar, searchPill);
        headerEnd = a.row();
        headerEnd.setGravity(Gravity.CENTER_VERTICAL);
        addHeaderPill(headerEnd, new TvLivePill(a, "更多", TvLiveGlyphs.Icon.MORE, "v17-live-more", this::showMore));
        TextView clock = TvPageSurface.clock(a);
        clock.setTextColor(TvLiveStyle.MUTED);
        clock.setTextSize(TvLiveStyle.T_SUB);
        clock.setTypeface(Typeface.MONOSPACE);
        LinearLayout.LayoutParams clockParams = new LinearLayout.LayoutParams(-2, -2);
        clockParams.leftMargin = a.dp(12);
        headerEnd.addView(clock, clockParams);
        bar.addView(headerEnd, new LinearLayout.LayoutParams(-2, -1));
        shell.addView(bar, new LinearLayout.LayoutParams(-1, a.dp(56)));
    }

    private void addHeaderPill(LinearLayout bar, TvLivePill pill) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, a.dp(TvLiveStyle.PILL_HEIGHT));
        lp.leftMargin = a.dp(TvLiveStyle.GRID);
        bar.addView(pill, lp);
    }

    private void buildColumns() {
        columns = a.row();
        columns.setClipChildren(false);
        columns.setClipToPadding(false);
        body.addView(columns, new FrameLayout.LayoutParams(-1, -1));
        int widthDp = Math.round(a.windowWidth() / a.getResources().getDisplayMetrics().density);
        int usableWidth = Math.max(360, widthDp - 2 * TvLiveStyle.PAGE_X);
        rail = new TvLiveGroupRail(a, true, TvLiveStyle.GROUP_SETTLE_MS, new TvLiveGroupRail.Listener() {
            @Override
            public void onGroup(int index, boolean enter) {
                selectGroup(index, enter);
            }

            @Override
            public void onManage() {
                showGroupManager();
            }

            @Override
            public boolean onKey(View row, int index, int key, KeyEvent event) {
                if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                if (key == KeyEvent.KEYCODE_DPAD_LEFT) {
                    FocusMotion.nudgeBoundary(a, row, key);
                    return true;
                }
                if (key == KeyEvent.KEYCODE_DPAD_UP && index == 0) {
                    sourcePill.requestFocus();
                    return true;
                }
                return false;
            }
        });
        columns.addView(rail, new LinearLayout.LayoutParams(a.dp(Math.min(200, usableWidth / 4)), -1));

        adapter = new TvLiveChannelAdapter(a, false, new TvLiveChannelAdapter.Listener() {
            @Override
            public void onFocus(ChannelVm row, int position) {
                if (boundGroup != activeGroup()) return;
                if (openedAt > 0) {
                    long now = android.os.SystemClock.elapsedRealtime();
                    android.util.Log.d("TvV17LiveScreen", "first focusMs=" + (now - openedAt)
                            + " shellMs=" + (shellReadyAt - openedAt)
                            + " catalogueMs=" + (catalogReadyAt - shellReadyAt));
                    openedAt = 0;
                }
                menuRelease.reset();
                pendingInspector = row;
                a.ui.removeCallbacks(bindInspector);
                a.ui.postDelayed(bindInspector, TvLiveStyle.INSPECTOR_SETTLE_MS);
            }

            @Override
            public void onBlur() {
                menuRelease.reset();
            }

            @Override
            public void onProgrammeChanged(ChannelVm row) {
                if (pendingInspector != null && pendingInspector.channel == row.channel) pendingInspector = row;
                if (inspected != null && inspected.channel == row.channel) bindInspector(row);
            }

            @Override
            public void onPlay(ChannelVm row, int position) {
                if (boundGroup != activeGroup()) return;
                if (reordering) finishReorder(row.channelOrderKey);
                else play(row.channel, row.channelOrderKey, 0);
            }

            @Override
            public boolean onKey(View view, ChannelVm row, int position, int key, KeyEvent event) {
                return onChannelKey(view, row, position, key, event);
            }

            @Override
            public void onMenu(ChannelVm row, int position) {
                if (boundGroup == activeGroup()) showChannelMenu(row);
            }
        });
        channels = adapter.createList();
        channels.setTag("v17-live-channel-list");
        LinearLayout.LayoutParams listParams = new LinearLayout.LayoutParams(0, -1, 1f);
        listParams.leftMargin = a.dp(TvLiveStyle.GRID);
        listParams.rightMargin = a.dp(TvLiveStyle.GRID);
        columns.addView(channels, listParams);

        LinearLayout panel = a.vertical();
        int inset = a.dp(20);
        panel.setPadding(inset, inset, inset, inset);
        panel.setBackground(TvLiveStyle.panel(a, TvLiveStyle.PANEL_RADIUS));
        columns.addView(panel, new LinearLayout.LayoutParams(
                a.dp(Math.min(320, (usableWidth * 3) / 8)), -1));
        inspector = new TvLiveEpgCard(a, TvLiveEpgCard.Mode.GUIDE);
        panel.addView(inspector, new LinearLayout.LayoutParams(-1, 0, 1f));
        watch = new TvLivePill(a, "观看", TvLiveGlyphs.Icon.PLAY, "v17-live-inspector-play", () -> {
            if (inspected != null) play(inspected.channel, inspected.channelOrderKey, 0);
        });
        watch.outlinePrimary();
        int pillHeight = a.dp(TvLiveStyle.PILL_HEIGHT);
        panel.addView(watch, new LinearLayout.LayoutParams(-1, pillHeight));
        LinearLayout actions = a.row();
        actions.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams actionParams = new LinearLayout.LayoutParams(-1, pillHeight);
        actionParams.topMargin = a.dp(TvLiveStyle.PILL_PADDING);
        panel.addView(actions, actionParams);
        favorite = new TvLivePill(a, "", TvLiveGlyphs.Icon.STAR_OUTLINE, "v17-live-inspector-fav", () -> {
            if (inspected != null) toggleFavorite(inspected);
        });
        favorite.setContentDescription("收藏频道");
        programme = new TvLivePill(a, "节目单", null, "v17-live-inspector-epg", () -> showProgramme(inspected));
        addInspectorPill(actions, favorite, 1f);
        addInspectorPill(actions, programme, 1.7f);
        for (TvLivePill pill : new TvLivePill[] {watch, favorite, programme}) {
            pill.setOnKeyListener((view, key, event) -> {
                if (key != KeyEvent.KEYCODE_DPAD_LEFT || event.getAction() != KeyEvent.ACTION_DOWN
                        || pill != watch) return false;
                int pos = inspected == null ? 0 : adapter.indexForKey(inspected.channelOrderKey);
                adapter.focusChannel(Math.max(0, pos), false);
                return true;
            });
        }
        bindInspector(null);
    }

    private void addInspectorPill(LinearLayout actions, TvLivePill pill, float weight) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -1, weight);
        if (actions.getChildCount() != 0) lp.leftMargin = a.dp(TvLiveStyle.PILL_PADDING);
        actions.addView(pill, lp);
    }

    private void showMessage(String title, String details, boolean failed, boolean busy) {
        boundGroup = null;
        adapter.cancelPending();
        columns.setVisibility(View.GONE);
        message.setVisibility(View.VISIBLE);
        message.removeAllViews();
        LinearLayout card = a.vertical();
        card.setGravity(Gravity.CENTER_HORIZONTAL);
        card.setPadding(a.dp(24), a.dp(24), a.dp(24), a.dp(24));
        card.setBackground(TvLiveStyle.panel(a, TvLiveStyle.PANEL_RADIUS));
        if (!failed && !busy) {
            card.addView(new BroadcastGlyph(a, TvLiveStyle.TEXT),
                    new LinearLayout.LayoutParams(a.dp(48), a.dp(48)));
            a.gap(card, TvLiveStyle.GRID);
        }
        TextView heading = a.text(title, TvLiveStyle.T_H1, TvLiveStyle.TEXT);
        heading.setGravity(Gravity.CENTER);
        card.addView(heading, new LinearLayout.LayoutParams(-1, -2));
        if (!details.isEmpty()) {
            a.gap(card, TvLiveStyle.GRID);
            TextView text = a.text(details, TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
            text.setGravity(Gravity.CENTER);
            card.addView(text, new LinearLayout.LayoutParams(-1, -2));
        }
        if (!busy) {
            a.gap(card, 16);
            LinearLayout buttons = a.row();
            buttons.setGravity(Gravity.CENTER);
            card.addView(buttons, new LinearLayout.LayoutParams(-1, a.dp(40)));
            if (failed) {
                addMessagePill(buttons, "重试", TvLiveGlyphs.Icon.REFRESH, "v17-live-retry",
                        () -> loadActiveSource(true));
                addMessagePill(buttons, "切换源", TvLiveGlyphs.Icon.CHEVRON_DOWN, "v17-live-switch-source",
                        this::chooseSource);
            } else {
                addMessagePill(buttons, "导入直播源", null, "v17-live-empty-import",
                        () -> SourceController.showLiveImportDialog(a));
                addMessagePill(buttons, "扫码导入", TvLiveGlyphs.Icon.QR, "v17-live-qr-import",
                        this::openQrImport);
            }
            View target = buttons.getChildAt(0);
            a.tvInitialFocus = target;
            card.post(() -> {
                if (active() && target.isShown() && (a.getCurrentFocus() == null
                        || !a.getCurrentFocus().isShown())) target.requestFocus();
            });
        }
        FrameLayout.LayoutParams cardParams = new FrameLayout.LayoutParams(-1, -2, Gravity.CENTER);
        cardParams.setMargins(a.dp(32), 0, a.dp(32), 0);
        message.addView(card, cardParams);
    }

    private void addMessagePill(
            LinearLayout buttons, String text, TvLiveGlyphs.Icon icon, String tag, Runnable action) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -1);
        if (buttons.getChildCount() != 0) lp.leftMargin = a.dp(8);
        buttons.addView(new TvLivePill(a, text, icon, tag, action), lp);
    }

    private boolean active() {
        return a.root == pageRoot && !a.isFinishing()
                && context.matches(a.config, a.privateMode, a.engineEpoch);
    }

    private LiveCatalog.Source activeSource() {
        return sources.isEmpty() ? null : sources.get(activeSourceIdx);
    }

    private LiveCatalog.Group activeGroup() {
        return activeGroupIdx >= 0 && activeGroupIdx < displayGroups.size()
                ? displayGroups.get(activeGroupIdx) : null;
    }

    private void loadActiveSource(boolean force) {
        LiveCatalog.Source source = activeSource();
        if (source == null) return;
        adapter.flushOrder();
        resetReorder();
        a.prefs.edit().putString(Prefs.LIVE_LAST_SOURCE_URL, source.selectionKey()).apply();
        final int serial = ++loadSerial;
        if (inspected != null && rawCatalog != null) pendingFocusChannelKey = inspected.channelOrderKey;
        rawCatalog = null;
        session = null;
        failure = "";
        loading = true;
        numberInput.clear();
        bindInspector(null);
        updateHeaderStatus();
        if (!force) {
            LiveCatalog.Catalog cached = LiveController.peekCachedCatalog(a, source);
            if (cached != null) {
                acceptCatalog(source, cached);
                return;
            }
        }
        showMessage(force ? "正在刷新频道" : "正在读取频道列表", "", false, true);
        a.submitPage(() -> {
            try {
                LiveCatalog.Catalog catalog = LiveController.loadCatalog(a, source, force);
                a.ui.post(() -> {
                    if (serial == loadSerial && active()) acceptCatalog(source, catalog);
                });
            } catch (Exception error) {
                a.ui.post(() -> {
                    if (serial != loadSerial || !active()) return;
                    loading = false;
                    failure = a.message(error);
                    updateHeaderStatus();
                    showMessage("直播源加载失败", failure, true, false);
                });
            }
        });
    }

    private void acceptCatalog(LiveCatalog.Source source, LiveCatalog.Catalog catalog) {
        catalogReadyAt = android.os.SystemClock.elapsedRealtime();
        boolean initial = firstCatalog;
        firstCatalog = false;
        boolean returning = pendingReturnFocus != null
                && (pendingReturnFocus.sourceUrl.isEmpty() || pendingReturnFocus.sourceUrl.equals(source.url));
        if (initial && returning) clearReturnFocus();
        rawCatalog = catalog;
        LiveSession opened = LivePreferences.openSession(a, source, catalog);
        opened.epgGuide = LiveController.peekCachedGuide(a, source);
        session = opened;
        a.liveSession = opened;
        loading = false;
        loadedAt = System.currentTimeMillis();
        rebuildDisplay(true, false);
        LiveCatalog.Channel last = focusRememberedChannel(source, opened, returning);
        if (initial && !returning && last != null && LiveController.lineMemory(a).autoPlayLastChannel()) {
            play(last, pendingFocusChannelKey, 0);
        }
        LiveController.ensureEpgGuideAsync(a, opened, () -> {
            if (!active() || session != opened || a.liveSession != opened) return;
            updateHeaderStatus();
            if (searchQuery.isEmpty()) renderChannels(false);
            else rebuildDisplay(false);
        });
    }

    private LiveCatalog.Channel focusRememberedChannel(LiveCatalog.Source source, LiveSession opened,
            boolean returning) {
        if (returning || a.privateMode) return null;
        String key = LiveController.lineMemory(a).lastChannel(source.selectionKey());
        if (key.isEmpty()) return null;
        for (LiveCatalog.Channel remembered : opened.channels) {
            if (!key.equals(LiveLineMemory.channelKey(remembered))) continue;
            for (int i = 0; i < displayGroups.size(); i++) {
                LiveCatalog.Group group = displayGroups.get(i);
                int position = group.channels.indexOf(remembered);
                if (position < 0) continue;
                activeGroupIdx = i;
                activeGroupName = group.name;
                pendingFocusChannelKey = LivePreferences.channelOrderKeyAt(group.channels, position);
                rail.setActive(i);
                renderChannels(true);
                return remembered;
            }
        }
        return null;
    }

    private String sourceLabel(LiveCatalog.Source source) {
        return LiveQualityPolicy.MERGED_SOURCE_URL.equals(source.url) ? "智能聚合" : source.name;
    }

    private void updateHeaderStatus() {
        LiveCatalog.Source source = activeSource();
        int count = sources.size();
        for (LiveCatalog.Source feed : sources) {
            if (LiveQualityPolicy.MERGED_SOURCE_URL.equals(feed.url)) {
                count--;
                break;
            }
        }
        sourcePill.setVisibility(source == null ? View.GONE : View.VISIBLE);
        sourcePill.label.setText(source == null ? "" : sourceLabel(source) + " · " + count + " 个源");
        searchPill.setVisibility(source == null ? View.GONE : View.VISIBLE);
        searchPill.label.setText(searchQuery.isEmpty() ? "搜索" : "清除搜索");
        if (loading) headerStatus.setText("正在读取频道");
        else if (!failure.isEmpty()) headerStatus.setText("加载失败");
        else if (rawCatalog == null) headerStatus.setText("暂无直播源");
        else if (searchQuery.isEmpty()) {
            headerStatus.setText("共 " + rawCatalog.channelCount() + " 台 · 更新于 "
                    + clockFormat.format(new Date(loadedAt)));
        } else {
            LiveCatalog.Group group = activeGroup();
            headerStatus.setText("搜索「" + searchQuery + "」 · "
                    + (group == null ? 0 : group.channels.size()) + " 台");
        }
        if (!loading && session != null && session.epgGuide != null && session.epgGuide.truncated()) {
            headerStatus.append(" · 节目单过大，已截断");
        }
        hints.setText(reordering ? "上下键 移动频道    OK 或返回 完成排台"
                : "OK 观看    菜单 更多操作    收藏键 收藏    数字 跳转频道");
    }

    private void rebuildDisplay(boolean moveFocus) {
        rebuildDisplay(moveFocus, true);
    }

    private void rebuildDisplay(boolean moveFocus, boolean refreshSession) {
        if (rawCatalog == null || session == null) return;
        if (refreshSession) adapter.flushOrder();
        favorites = LivePreferences.loadFavorites(a);
        Set<String> blocked = LivePreferences.loadBlockedGroups(a);
        Map<String, List<String>> orders = LivePreferences.loadGroupOrders(a);
        if (refreshSession) session.refresh(favorites, blocked, orders);
        displayGroups = searchQuery.isEmpty() ? session.displayGroups : LivePreferences.buildDisplayGroups(
                rawCatalog, favorites, blocked, searchQuery, orders, session.epgGuide);
        if (pendingReturnFocus != null && searchQuery.isEmpty() && !displayGroups.isEmpty()) {
            String url = activeSource().url;
            if (pendingReturnFocus.sourceUrl.isEmpty() || url == null || url.isEmpty()
                    || url.equals(pendingReturnFocus.sourceUrl)) {
                ReturnFocusMatch match = resolveReturnFocus(displayGroups, pendingReturnFocus);
                if (match != null) {
                    activeGroupIdx = match.groupIndex;
                    activeGroupName = match.groupName;
                    pendingFocusChannelKey = match.channelOrderKey;
                }
            }
            pendingReturnFocus = null;
        }
        activeGroupIdx = resolveActiveGroupIndex(displayGroups, activeGroupName, activeGroupIdx);
        LiveCatalog.Group group = activeGroup();
        String previousName = activeGroupName;
        activeGroupName = group == null ? "" : group.name;
        if (reordering && (!TvLiveChannelActions.canReorder(group)
                || (!previousName.isEmpty() && !previousName.equals(activeGroupName))
                || !LivePreferences.assignGroupChannelKeys(group.channels).contains(reorderChannelKey))) {
            resetReorder();
        }
        updateHeaderStatus();
        if (displayGroups.isEmpty() && searchQuery.isEmpty() && rawCatalog.channelCount() == 0) {
            showMessage("直播源暂无频道", "可刷新频道或导入其他直播源。", false, false);
            return;
        }
        message.setVisibility(View.GONE);
        columns.setVisibility(View.VISIBLE);
        rail.submitGroups(displayGroups, activeGroupIdx);
        renderChannels(moveFocus);
    }

    private void selectGroup(int index, boolean moveFocus) {
        if (index < 0 || index >= displayGroups.size()) return;
        rail.cancelPending();
        if (index == activeGroupIdx && boundGroup == activeGroup()) {
            if (moveFocus) {
                renderChannels(true);
            }
            return;
        }
        if (reordering) {
            String destination = displayGroups.get(index).name;
            finishReorder(null);
            index = resolveActiveGroupIndex(displayGroups, destination, index);
            if (index < 0) return;
        }
        activeGroupIdx = index;
        activeGroupName = displayGroups.get(index).name;
        pendingFocusChannelKey = "";
        rail.setActive(index);
        updateHeaderStatus();
        renderChannels(moveFocus);
    }

    private void renderChannels(boolean moveFocus) {
        LiveCatalog.Group group = activeGroup();
        LiveSession current = session;
        if (current == null) return;
        boolean sameGroup = boundGroup == group;
        String key = !pendingFocusChannelKey.isEmpty() ? pendingFocusChannelKey
                : sameGroup && inspected != null ? inspected.channelOrderKey : "";
        pendingFocusChannelKey = "";
        a.ui.removeCallbacks(bindInspector);
        pendingInspector = null;
        if (!sameGroup && moveFocus) bindInspector(null);
        channels.setVisibility(group == null || group.channels.isEmpty() ? View.INVISIBLE : View.VISIBLE);
        adapter.setReorderKey(reorderChannelKey);
        List<LiveCatalog.Channel> rows = group == null ? Collections.emptyList() : group.channels;
        adapter.submit(rows, current.channels, favorites, current.epgGuide, null, false, () -> {
            if (!active() || session != current || activeGroup() != group) return;
            boundGroup = group;
            int selected = Math.max(0, adapter.indexForKey(key));
            bindInspector(adapter.rowAt(selected));
            if (moveFocus && !a.isOwnModalDialogShowing()) {
                if (adapter.getItemCount() > 0) adapter.focusChannel(selected, !sameGroup && selected > 0);
                else rail.focusActive();
            }
        });
    }

    private void bindPendingInspector() {
        if (active() && boundGroup == activeGroup()) bindInspector(pendingInspector);
    }

    private void bindInspector(ChannelVm row) {
        inspected = row;
        inspector.bind(row);
        watch.setAvailable(row != null && row.lineCount > 0);
        favorite.setAvailable(row != null);
        programme.setAvailable(row != null);
        favorite.setContentDescription(row != null && row.favorite ? "取消收藏" : "收藏频道");
        favorite.setIcon(row != null && row.favorite ? TvLiveGlyphs.Icon.STAR : TvLiveGlyphs.Icon.STAR_OUTLINE);
        programme.label.setText(row != null && row.catchup ? "节目单 · 回看" : "节目单");
    }

    private ChannelVm currentInspectorTarget() { return pendingInspector != null ? pendingInspector : inspected; }

    private boolean onChannelKey(View view, ChannelVm row, int position, int key, KeyEvent event) {
        if (boundGroup != activeGroup()) return true;
        if (key == KeyEvent.KEYCODE_MENU) {
            if (menuRelease.key(event.getAction(), event.getRepeatCount(), event.getDownTime(),
                    event.isCanceled())) showChannelMenu(row);
            return true;
        }
        menuRelease.reset();
        if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
        if (key == KeyEvent.KEYCODE_BOOKMARK || key == KeyEvent.KEYCODE_PROG_YELLOW
                || key == KeyEvent.KEYCODE_STAR) {
            if (event.getRepeatCount() == 0) toggleFavorite(row);
            return true;
        }
        if (reordering) {
            if (key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT) return true;
            if (key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN) {
                moveOrderedChannel(view, position, key);
                return true;
            }
        }
        if (key == KeyEvent.KEYCODE_DPAD_RIGHT) {
            a.ui.removeCallbacks(bindInspector);
            pendingInspector = null;
            bindInspector(row);
            if (watch.isFocusable()) watch.requestFocus();
            else programme.requestFocus();
            return true;
        }
        if (key == KeyEvent.KEYCODE_DPAD_UP && position == 0) {
            sourcePill.requestFocus();
            return true;
        }
        if (key == KeyEvent.KEYCODE_DPAD_DOWN && position == adapter.getItemCount() - 1) {
            FocusMotion.nudgeBoundary(a, view, key);
            return true;
        }
        return false;
    }

    private void moveOrderedChannel(View view, int position, int key) {
        LiveCatalog.Group group = activeGroup();
        if (!TvLiveChannelActions.canReorder(group)) return;
        int direction = key == KeyEvent.KEYCODE_DPAD_UP ? -1 : 1;
        if (adapter.moveInGroup(group, position, direction)) changedOrder = true;
        else FocusMotion.nudgeBoundary(a, view, key);
    }

    private void resetReorder() {
        reordering = false;
        changedOrder = false;
        reorderChannelKey = "";
        adapter.setReorderKey("");
    }

    private void finishReorder(String key) {
        boolean moved = changedOrder;
        resetReorder();
        if (moved) {
            if (key == null) {
                rebuildDisplay(false);
                return;
            }
            refreshKeeping(key);
            return;
        }
        updateHeaderStatus();
        if (key != null) {
            int position = adapter.indexForKey(key);
            if (position != RecyclerView.NO_POSITION) adapter.focusChannel(position, false);
        }
    }

    private void toggleReorder(ChannelVm row) {
        if (reordering) {
            finishReorder(row == null ? reorderChannelKey : row.channelOrderKey);
            return;
        }
        if (row == null || !TvLiveChannelActions.canReorder(activeGroup())) {
            a.toast("当前分组暂不支持排台");
            return;
        }
        reordering = true;
        reorderChannelKey = row.channelOrderKey;
        adapter.setReorderKey(reorderChannelKey);
        updateHeaderStatus();
        adapter.focusChannel(adapter.indexForKey(reorderChannelKey), false);
    }

    private void toggleFavorite(ChannelVm row) {
        TvLiveChannelActions.toggleFavorite(a, row.channel);
        refreshKeeping(row.channelOrderKey);
    }

    private void refreshKeeping(String key) {
        pendingFocusChannelKey = key == null ? "" : key;
        rebuildDisplay(channels.hasFocus());
    }

    private void showChannelMenu(ChannelVm row) {
        adapter.flushOrder();
        LiveCatalog.Group group = activeGroup();
        if (group == null) return;
        Runnable refresh = () -> refreshKeeping(row.channelOrderKey);
        TvLiveChannelActions.showMenu(a, rawCatalog, group, row, group.channels.indexOf(row.channel),
                reordering, false, refresh, () -> toggleReorder(row), () -> {
                    resetReorder();
                    refresh.run();
                }, () -> chooseStream(row),
                () -> TvLiveChannelActions.confirmHide(a, group, () -> rebuildDisplay(true)));
    }

    private void chooseStream(ChannelVm row) {
        String[] names = LiveController.streamLabelsFor(a, row.channel);
        new AppDialog.Builder(a).setTitle(row.name + " · 选择线路")
                .setItems(names, (dialog, which) -> play(row.channel, row.channelOrderKey, which, true))
                .setNegativeButton("取消", null).show();
    }

    private void play(LiveCatalog.Channel channel, String orderKey, int stream) {
        play(channel, orderKey, stream, false);
    }

    private void play(LiveCatalog.Channel channel, String orderKey, int stream, boolean manual) {
        if (!active()) return;
        if (channel == null || stream < 0 || stream >= channel.streams.size()) {
            a.notice("此频道没有可播放的线路。");
            return;
        }
        LiveCatalog.Source source = activeSource();
        rememberReturnFocus(source.url, activeGroupName, orderKey, channel);
        LiveController.playFromCatalog(a, source, rawCatalog, channel, channel.streams.get(stream), context, manual);
    }

    private void tuneNumber(LiveSession owner, int index) {
        if (!active() || owner != session || !pageRoot.hasWindowFocus()
                || TvDialogFocusCoordinator.peekTopShowingDialog(a, null) != null
                || index < 0 || index >= owner.channels.size()) return;
        LiveCatalog.Channel channel = owner.channels.get(index);
        LiveCatalog.Group group = activeGroup();
        String key = group == null ? "" : LivePreferences.channelOrderKeyAt(
                group.channels, group.channels.indexOf(channel));
        play(channel, key, 0);
    }

    private void showProgramme(ChannelVm row) {
        if (row != null) LiveController.showEpgAndCatchupDialog(a, session, row.channel);
    }

    private void chooseSource() {
        if (sources.isEmpty()) return;
        LinkedHashMap<String, List<Integer>> sections = new LinkedHashMap<>();
        for (int i = 0; i < sources.size(); i++) {
            String owner = sources.get(i).owner;
            if (owner == null || owner.isEmpty()) owner = "直播源";
            List<Integer> list = sections.get(owner);
            if (list == null) {
                list = new ArrayList<>();
                sections.put(owner, list);
            }
            list.add(i);
        }
        LinearLayout list = a.vertical();
        AppDialog dialog = new AppDialog.Builder(a).setTitle("选择直播源").setView(list)
                .setNegativeButton("取消", null).create();
        TvLivePill selected = null;
        for (Map.Entry<String, List<Integer>> section : sections.entrySet()) {
            TextView title = a.text(section.getKey(), TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
            title.setPadding(a.dp(8), a.dp(8), 0, a.dp(4));
            list.addView(title, new LinearLayout.LayoutParams(-1, -2));
            for (int i : section.getValue()) {
                boolean checked = i == activeSourceIdx;
                TvLivePill choice = new TvLivePill(a, sourceLabel(sources.get(i)) + (checked ? " · 当前" : ""), null,
                        "v17-live-source-choice", () -> {
                            dialog.dismiss();
                            selectFeed(i);
                        });
                choice.setIdle(checked ? TvLiveStyle.ROW_SELECTED : TvLiveStyle.ROW);
                choice.setSelected(checked);
                list.addView(choice, new LinearLayout.LayoutParams(-1, a.dp(40)));
                if (checked) selected = choice;
            }
        }
        dialog.show();
        if (selected != null) selected.post(selected::requestFocus);
    }

    private void selectFeed(int index) {
        if (index == activeSourceIdx) return;
        activeSourceIdx = index;
        searchQuery = "";
        activeGroupIdx = 0;
        activeGroupName = "";
        rawCatalog = null;
        pendingFocusChannelKey = "";
        loadActiveSource(false);
    }

    private void showMore() {
        String[] labels = {
            reordering ? "完成排台" : "排台模式", "分组管理", "刷新",
            "导入直播源", "手机扫码排台", "直播设置"
        };
        new AppDialog.Builder(a).setTitle("直播").setItems(labels, (dialog, which) -> {
            switch (which) {
                case 0: toggleReorder(currentInspectorTarget()); break;
                case 1: showGroupManager(); break;
                case 2: loadActiveSource(true); break;
                case 3: SourceController.showLiveImportDialog(a); break;
                case 4: TvLiveChannelActions.showQrOrder(a, rawCatalog,
                        activeGroup(), false, () -> rebuildDisplay(true)); break;
                case 5: showSettings(); break;
                default: break;
            }
        }).setNegativeButton("取消", null).show();
    }

    private void showGroupManager() {
        TvLiveChannelActions.showGroupManager(a, rawCatalog, () -> rebuildDisplay(true));
    }

    private void showSettings() {
        boolean preferQuality = a.prefs.getBoolean(Prefs.LIVE_HIGH_QUALITY, true);
        boolean mergeSources = a.prefs.getBoolean(Prefs.LIVE_MERGE_SOURCES, true);
        LiveLineMemory memory = LiveController.lineMemory(a);
        String[] settings = {
            "节目单地址", "组播转单播网关",
            "优先高清 · " + (preferQuality ? "开" : "关"),
            "智能聚合 · " + (mergeSources ? "开" : "关"),
            "上下键换台 · " + (memory.reverseSteps() ? "上键下一台" : "上键上一台"),
            "进入直播自动播放上次频道 · " + (memory.autoPlayLastChannel() ? "开" : "关")
        };
        new AppDialog.Builder(a).setTitle("直播设置").setItems(settings, (d, which) -> {
            if (which == 0) SourceController.showEpgDialog(a);
            if (which == 1) SourceController.showUdpxyDialog(a);
            if (which == 2) {
                a.prefs.edit().putBoolean(Prefs.LIVE_HIGH_QUALITY, !preferQuality).apply();
                loadActiveSource(true);
            }
            if (which == 3) {
                a.prefs.edit().putBoolean(Prefs.LIVE_MERGE_SOURCES, !mergeSources).apply();
                new TvV17LiveScreen(a).show();
            }
            if (which == 4) memory.reverseSteps(!memory.reverseSteps());
            if (which == 5) memory.autoPlayLastChannel(!memory.autoPlayLastChannel());
        }).setNegativeButton("完成", null).show();
    }

    private void openQrImport() {
        SourceController.showLiveImportDialog(a);
        AppDialog dialog = a.appDialog;
        if (dialog == null || dialog.getWindow() == null) return;
        View qr = dialog.getWindow().getDecorView().findViewWithTag(TvQrInputHelper.TAG_QR_BUTTON);
        if (qr != null) qr.post(() -> {
            if (dialog.isShowing()) qr.performClick();
        });
    }

    private void onSearchActionClicked() {
        if (!searchQuery.isEmpty()) {
            applyQuery("");
            return;
        }
        EditText input = new EditText(a);
        input.setSingleLine(true);
        input.setHint("频道名或当前节目");
        input.setTextColor(TvLiveStyle.TEXT);
        input.setHintTextColor(TvLiveStyle.FAINT);
        input.setTextSize(TvLiveStyle.T_SUB);
        input.setPadding(a.dp(12), a.dp(8), a.dp(12), a.dp(8));
        input.setBackground(TvLiveStyle.badge(a, TvLiveStyle.RAIL));
        new AppDialog.Builder(a).setTitle("搜索直播频道")
                .setView(TvQrInputHelper.wrap(a, input, "搜索直播频道"))
                .setPositiveButton("搜索", (d, which) -> applyQuery(input.getText().toString().trim()))
                .setNegativeButton("取消", null).show();
    }

    private void applyQuery(String query) {
        searchQuery = query;
        activeGroupIdx = 0;
        activeGroupName = "";
        resetReorder();
        pendingFocusChannelKey = "";
        rebuildDisplay(true);
    }

    private final class GuideShell extends LinearLayout {
        GuideShell() {
            super(a);
        }

        @Override
        public boolean dispatchKeyEvent(KeyEvent event) {
            if (numberInput != null && numberInput.handle(session, event)) return true;
            int key = event.getKeyCode();
            if (key == KeyEvent.KEYCODE_DPAD_LEFT && channels != null && channels.hasFocus()) {
                if (reordering) return true;
                if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                    menuRelease.reset();
                    rail.focusActive();
                }
                return true;
            }
            if (key == KeyEvent.KEYCODE_DPAD_RIGHT && rail != null && rail.hasGroupFocus()) {
                if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                    selectGroup(rail.focusedGroupIndex(), true);
                }
                return true;
            }
            if (key == KeyEvent.KEYCODE_BACK && reordering) {
                if (event.getAction() == KeyEvent.ACTION_UP && !event.isCanceled()) finishReorder(reorderChannelKey);
                return true;
            }
            if (key == KeyEvent.KEYCODE_GUIDE || key == KeyEvent.KEYCODE_INFO) {
                if (event.getAction() == KeyEvent.ACTION_UP && !event.isCanceled()) showProgramme(currentInspectorTarget());
                return true;
            }
            return super.dispatchKeyEvent(event);
        }

        @Override
        protected void onDetachedFromWindow() {
            a.ui.removeCallbacks(bindInspector);
            if (adapter != null) {
                adapter.flushOrder();
                adapter.cancelPending();
            }
            if (inspector != null) inspector.releaseLogo();
            menuRelease.reset();
            super.onDetachedFromWindow();
        }
    }

}
