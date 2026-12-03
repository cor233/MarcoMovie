package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Apple tvOS-inspired split-view Live TV hub. Loads straight into the active/merged source with
 * instant snapshot caching, favorite channels, hidden-group management, QR-assisted channel search,
 * 2-column glass channel cards, live EPG preview inspector, and D-pad/QR channel reordering.
 */
final class TvV17LiveScreen {
    private static final int PAGE_SIZE = 48;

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

        ReturnFocusMatch(int groupIndex, String groupName, int channelIndex, String channelOrderKey) {
            this.groupIndex = groupIndex;
            this.groupName = groupName == null ? "" : groupName;
            this.channelIndex = channelIndex;
            this.channelOrderKey = channelOrderKey == null ? "" : channelOrderKey;
        }
    }

    private static volatile ReturnFocusState lastReturnFocus;

    private final MainActivity a;
    private ReturnFocusState pendingReturnFocus;

    private List<LiveCatalog.Source> sources = new ArrayList<LiveCatalog.Source>();
    private int activeSourceIdx;
    private LiveCatalog.Catalog rawCatalog;
    private List<LiveCatalog.Group> displayGroups = new ArrayList<LiveCatalog.Group>();
    private int activeGroupIdx;
    private String activeGroupName = "";
    private int activePage;
    private String searchQuery = "";
    private String pendingFocusChannelKey = "";
    private boolean reorderMode;
    private String reorderChannelKey = "";
    private TvSearchContext context;
    private int loadSerial;

    // Pinned split-view UI slots
    private TextView headerStatusBadge;
    private TextView searchPillLabel;
    private TextView reorderHeaderLabel;
    private LinearLayout sourceRail;
    private LinearLayout groupRail;
    private TvScrollView channelScroll;
    private LinearLayout channelPane;
    private TextView inspectorLogoMono;
    private ImageView inspectorLogoImg;
    private TextView inspectorFavBadge;
    private TextView inspectorTitle;
    private TextView inspectorNowLabel;
    private TextView inspectorNowTitle;
    private View inspectorProgressTrack;
    private View inspectorProgressFill;
    private TextView inspectorNextLabel;
    private TextView inspectorNextTitle;
    private LinearLayout inspectorTagsRow;
    private LinearLayout inspectorFavBtn;
    private TextView inspectorFavBtnLabel;
    private LinearLayout inspectorReorderBtn;
    private TextView inspectorReorderBtnLabel;
    private LinearLayout inspectorQrOrderBtn;
    private View firstChannelFocusTarget;
    private View lastFocusedChannelView;
    private View activeGroupButton;
    private LiveCatalog.Channel inspectedChannel;
    private String inspectedChannelOrderKey = "";

    static int resolveActiveGroupIndex(
            List<LiveCatalog.Group> groups, String preferredGroupName, int fallbackIdx) {
        if (groups == null || groups.isEmpty()) return 0;
        if (preferredGroupName != null && !preferredGroupName.isEmpty()) {
            for (int i = 0; i < groups.size(); i++) {
                LiveCatalog.Group g = groups.get(i);
                if (g != null && preferredGroupName.equals(g.name)) return i;
            }
        }
        return Math.max(0, Math.min(fallbackIdx, groups.size() - 1));
    }

    static void clearReturnFocus() {
        lastReturnFocus = null;
    }

    static ReturnFocusState peekReturnFocus() {
        return lastReturnFocus;
    }

    static void rememberReturnFocus(
            String sourceUrl, String groupName, String orderKey, LiveCatalog.Channel channel) {
        if (channel == null) return;
        String streamUrl =
                channel.streams != null && !channel.streams.isEmpty() && channel.streams.get(0) != null
                        ? channel.streams.get(0).url
                        : "";
        lastReturnFocus =
                new ReturnFocusState(
                        sourceUrl, groupName, orderKey, channel.name, channel.id, streamUrl);
    }

    static void rememberLiveChannel(
            LiveCatalog.Source source, LiveSession session, LiveCatalog.Channel channel) {
        if (channel == null) return;
        String srcUrl = source != null && source.url != null ? source.url.trim() : "";
        ReturnFocusState prev = lastReturnFocus;
        String preferredGroup =
                prev != null && (srcUrl.isEmpty() || srcUrl.equals(prev.sourceUrl))
                        ? prev.groupName
                        : "";
        String matchedGroup = "";
        String matchedOrderKey = "";
        if (session != null && session.groups != null) {
            // Preserve the user's entry group (e.g. ★ 收藏频道) if the active channel still belongs to it.
            if (!preferredGroup.isEmpty()) {
                for (LiveCatalog.Group g : session.groups) {
                    if (g != null && preferredGroup.equals(g.name)) {
                        int idx = g.channels.indexOf(channel);
                        if (idx >= 0) {
                            matchedGroup = g.name;
                            matchedOrderKey = LivePreferences.channelOrderKeyAt(g.channels, idx);
                            break;
                        }
                    }
                }
            }
            if (matchedGroup.isEmpty()) {
                for (LiveCatalog.Group g : session.groups) {
                    if (g == null || LivePreferences.SEARCH_GROUP_NAME.equals(g.name)) continue;
                    int idx = g.channels.indexOf(channel);
                    if (idx >= 0) {
                        matchedGroup = g.name;
                        matchedOrderKey = LivePreferences.channelOrderKeyAt(g.channels, idx);
                        break;
                    }
                }
            }
        }
        if (matchedGroup.isEmpty()) matchedGroup = preferredGroup;
        rememberReturnFocus(srcUrl, matchedGroup, matchedOrderKey, channel);
    }

    static ReturnFocusMatch resolveReturnFocus(
            List<LiveCatalog.Group> displayGroups, ReturnFocusState state) {
        if (displayGroups == null || displayGroups.isEmpty() || state == null) return null;
        if (!state.groupName.isEmpty()) {
            for (int gIdx = 0; gIdx < displayGroups.size(); gIdx++) {
                LiveCatalog.Group g = displayGroups.get(gIdx);
                if (g == null || !state.groupName.equals(g.name)) continue;
                ReturnFocusMatch hit = matchChannelInGroup(gIdx, g, state, true);
                if (hit != null) return hit;
                break;
            }
        }
        for (int gIdx = 0; gIdx < displayGroups.size(); gIdx++) {
            LiveCatalog.Group g = displayGroups.get(gIdx);
            if (g == null || LivePreferences.SEARCH_GROUP_NAME.equals(g.name)) continue;
            if (!state.groupName.isEmpty() && state.groupName.equals(g.name)) continue;
            ReturnFocusMatch hit = matchChannelInGroup(gIdx, g, state, false);
            if (hit != null) return hit;
        }
        return null;
    }

    private static ReturnFocusMatch matchChannelInGroup(
            int gIdx, LiveCatalog.Group group, ReturnFocusState state, boolean allowOrderKey) {
        if (group == null || group.channels == null || group.channels.isEmpty()) return null;
        List<String> keys = LivePreferences.assignGroupChannelKeys(group.channels);
        if (allowOrderKey && !state.channelOrderKey.isEmpty()) {
            for (int i = 0; i < keys.size(); i++) {
                if (state.channelOrderKey.equals(keys.get(i))) {
                    return new ReturnFocusMatch(gIdx, group.name, i, keys.get(i));
                }
            }
        }
        if (!state.firstStreamUrl.isEmpty()) {
            for (int i = 0; i < group.channels.size(); i++) {
                LiveCatalog.Channel ch = group.channels.get(i);
                if (ch == null || ch.streams == null) continue;
                for (LiveCatalog.Stream st : ch.streams) {
                    if (st != null && state.firstStreamUrl.equals(st.url)) {
                        String key = i < keys.size() ? keys.get(i) : "";
                        return new ReturnFocusMatch(gIdx, group.name, i, key);
                    }
                }
            }
        }
        if (!state.channelId.isEmpty() && !state.channelName.isEmpty()) {
            for (int i = 0; i < group.channels.size(); i++) {
                LiveCatalog.Channel ch = group.channels.get(i);
                if (ch != null
                        && state.channelId.equals(ch.id)
                        && state.channelName.equals(ch.name)) {
                    String key = i < keys.size() ? keys.get(i) : "";
                    return new ReturnFocusMatch(gIdx, group.name, i, key);
                }
            }
        }
        if (!state.channelName.isEmpty()) {
            for (int i = 0; i < group.channels.size(); i++) {
                LiveCatalog.Channel ch = group.channels.get(i);
                if (ch != null && state.channelName.equals(ch.name)) {
                    String key = i < keys.size() ? keys.get(i) : "";
                    return new ReturnFocusMatch(gIdx, group.name, i, key);
                }
            }
        }
        return null;
    }

    TvV17LiveScreen(MainActivity activity) {
        a = activity;
    }

    void show() {
        a.renderPage("", "");
        context = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        sources = LiveController.sourcesFor(a);
        pendingReturnFocus = lastReturnFocus;

        if (a.scroll != null) a.root.removeView(a.scroll);

        LinearLayout shell = a.vertical();
        shell.setTag("v17-live-shell");
        shell.setClipChildren(false);
        shell.setClipToPadding(false);
        shell.setPadding(a.dp(48), a.dp(24), a.dp(48), a.dp(20));
        a.root.addView(shell, new FrameLayout.LayoutParams(-1, -1));

        buildHeader(shell);
        a.gap(shell, 16);

        if (sources.isEmpty()) {
            buildEmptyState(shell);
            return;
        }

        String lastUrl = a.prefs != null ? a.prefs.getString(Prefs.LIVE_LAST_SOURCE_URL, "") : "";
        activeSourceIdx = LivePreferences.resolveInitialSourceIndex(sources, lastUrl);
        buildSourceRail(shell);
        buildSplitBody(shell);
        loadActiveSource(false);
    }

    private void buildHeader(LinearLayout shell) {
        LinearLayout header = a.row();
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setClipChildren(false);
        header.setClipToPadding(false);

        TextView title = a.text("电视直播", 30, TvV17Theme.TEXT);
        title.setTypeface(null, Typeface.BOLD);
        header.addView(title, new LinearLayout.LayoutParams(-2, -2));

        headerStatusBadge = a.text("准备就绪", 12, 0xccebebf5);
        headerStatusBadge.setSingleLine(true);
        headerStatusBadge.setEllipsize(TextUtils.TruncateAt.END);
        headerStatusBadge.setMaxWidth(a.dp(240));
        headerStatusBadge.setPadding(a.dp(12), a.dp(5), a.dp(12), a.dp(5));
        headerStatusBadge.setBackground(
                TvV17Surface.rounded(0x24ffffff, a.dp(999), 0x26ffffff, a.dp(1)));
        LinearLayout.LayoutParams badgeLp = new LinearLayout.LayoutParams(-2, -2);
        badgeLp.leftMargin = a.dp(14);
        header.addView(headerStatusBadge, badgeLp);

        header.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));

        if (!sources.isEmpty()) {
            LinearLayout searchBtn =
                    headerActionPill("搜索频道", "v17-live-search", this::onSearchActionClicked);
            searchPillLabel = (TextView) searchBtn.getChildAt(0);
            addHeaderPill(header, searchBtn);

            LinearLayout reorderBtn =
                    headerActionPill("↕ 排台", "v17-live-reorder", this::toggleReorderModeFromCurrent);
            reorderHeaderLabel = (TextView) reorderBtn.getChildAt(0);
            addHeaderPill(header, reorderBtn);

            addHeaderPill(
                    header,
                    headerActionPill(
                            "分组管理", "v17-live-manage-groups", this::showGroupManagerDialog));
            addHeaderPill(
                    header,
                    headerActionPill("刷新", "v17-live-refresh", () -> loadActiveSource(true)));
        }
        addHeaderPill(
                header,
                headerActionPill(
                        "＋ 导入源",
                        "v17-live-import",
                        () -> SourceController.showLiveImportDialog(a)));

        TextView clock = TvPageSurface.clock(a);
        clock.setTypeface(null, Typeface.BOLD);
        LinearLayout.LayoutParams clkLp = new LinearLayout.LayoutParams(-2, -2);
        clkLp.leftMargin = a.dp(14);
        header.addView(clock, clkLp);

        shell.addView(header, new LinearLayout.LayoutParams(-1, -2));
    }

    private void addHeaderPill(LinearLayout header, View pill) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, a.dp(36));
        lp.leftMargin = a.dp(8);
        header.addView(pill, lp);
    }

    private LinearLayout headerActionPill(String label, String tag, Runnable onClick) {
        LinearLayout pill = a.row();
        pill.setTag(tag);
        pill.setGravity(Gravity.CENTER);
        pill.setFocusable(true);
        pill.setFocusableInTouchMode(true);
        pill.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(pill, false);
        pill.setPadding(a.dp(14), 0, a.dp(14), 0);
        pill.setBackground(TvPageSurface.controls(a, 999, false));

        TextView tv = a.text(label, 12.5f, 0xebffffff);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        tv.setSingleLine(true);
        tv.setIncludeFontPadding(false);
        pill.addView(tv, new LinearLayout.LayoutParams(-2, -2));

        a.pressFeedback(pill);
        pill.setOnClickListener(v -> onClick.run());
        pill.setOnFocusChangeListener(
                (v, focused) -> {
                    FocusMotion.unclipAncestors(pill);
                    tv.setTextColor(focused ? 0xff0b0e14 : 0xebffffff);
                    UiCompat.setElevation(pill, focused ? a.dp(8) : 0);
                    pill.animate()
                            .scaleX(focused ? 1.05f : 1f)
                            .scaleY(focused ? 1.05f : 1f)
                            .setDuration(a.reduced ? 0 : 120)
                            .start();
                });
        return pill;
    }

    private void buildEmptyState(LinearLayout shell) {
        FrameLayout centerHost = new FrameLayout(a);
        LinearLayout card = a.vertical();
        card.setGravity(Gravity.CENTER_HORIZONTAL);
        card.setPadding(a.dp(40), a.dp(36), a.dp(40), a.dp(34));
        card.setBackground(TvPageSurface.panel(a));
        UiCompat.setElevation(card, a.dp(12));

        BroadcastGlyph emblem = new BroadcastGlyph(a, 0xff7cb8ff);
        card.addView(emblem, new LinearLayout.LayoutParams(a.dp(56), a.dp(56)));
        a.gap(card, 16);

        TextView heading = a.text("尚未添加电视直播源", 22, TvV17Theme.TEXT);
        heading.setTypeface(null, Typeface.BOLD);
        card.addView(heading);
        a.gap(card, 8);

        TextView sub =
                a.text(
                        "支持导入多份 M3U、TXT (#genre#) 与 JSON 直播源，自动聚合同名频道、支持 IPv6 优选、udpxy 组播转单播与 XMLTV 实时节目单。",
                        14,
                        TvV17Theme.MUTED);
        sub.setGravity(Gravity.CENTER);
        sub.setLineSpacing(a.dp(4), 1f);
        card.addView(sub);
        a.gap(card, 22);

        Button importBtn =
                a.navButton(
                        "＋ 导入电视直播源",
                        "v17-live-empty-import",
                        () -> SourceController.showLiveImportDialog(a));
        importBtn.setPadding(a.dp(28), a.dp(12), a.dp(28), a.dp(12));
        card.addView(importBtn, new LinearLayout.LayoutParams(-2, -2));

        centerHost.addView(card, new FrameLayout.LayoutParams(a.dp(560), -2, Gravity.CENTER));
        shell.addView(centerHost, new LinearLayout.LayoutParams(-1, 0, 1f));
        a.ui.post(importBtn::requestFocus);
    }

    private void buildSplitBody(LinearLayout shell) {
        LinearLayout columns = a.row();
        columns.setGravity(Gravity.TOP);
        columns.setClipChildren(false);
        columns.setClipToPadding(false);
        shell.addView(columns, new LinearLayout.LayoutParams(-1, 0, 1f));

        // Left rail: Channel Groups
        TvScrollView groupScroll = new TvScrollView(a);
        groupScroll.setVerticalScrollBarEnabled(false);
        groupScroll.setClipChildren(false);
        groupScroll.setClipToPadding(false);
        UiCompat.setDefaultFocusHighlightEnabled(groupScroll, false);
        groupRail = a.vertical();
        groupRail.setTag("v17-live-group-rail");
        groupRail.setClipChildren(false);
        groupRail.setClipToPadding(false);
        groupRail.setPadding(a.dp(2), a.dp(4), a.dp(6), a.dp(18));
        groupScroll.addView(groupRail, new ScrollView.LayoutParams(-1, -2));
        LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(a.dp(206), -1);
        leftLp.rightMargin = a.dp(20);
        columns.addView(groupScroll, leftLp);

        // Center stage: 2-column Glass Channel Grid
        channelScroll = new TvScrollView(a);
        channelScroll.setVerticalScrollBarEnabled(false);
        channelScroll.setClipChildren(false);
        channelScroll.setClipToPadding(false);
        UiCompat.setDefaultFocusHighlightEnabled(channelScroll, false);
        channelPane = a.vertical();
        channelPane.setTag("v17-live-channel-pane");
        channelPane.setClipChildren(false);
        channelPane.setClipToPadding(false);
        channelPane.setPadding(a.dp(4), a.dp(4), a.dp(8), a.dp(24));
        channelScroll.addView(channelPane, new ScrollView.LayoutParams(-1, -2));
        LinearLayout.LayoutParams centerLp = new LinearLayout.LayoutParams(0, -1, 1f);
        centerLp.rightMargin = a.dp(20);
        columns.addView(channelScroll, centerLp);

        // Right floating Inspector Preview Card
        LinearLayout inspector = buildInspectorCard();
        columns.addView(inspector, new LinearLayout.LayoutParams(a.dp(266), -2));
    }

    private LinearLayout buildInspectorCard() {
        LinearLayout card = a.vertical();
        card.setTag("v17-live-inspector");
        card.setPadding(a.dp(20), a.dp(20), a.dp(20), a.dp(18));
        card.setBackground(TvPageSurface.panel(a));
        UiCompat.setElevation(card, a.dp(10));

        LinearLayout topRow = a.row();
        topRow.setGravity(Gravity.CENTER_VERTICAL);

        FrameLayout logoSlot = new FrameLayout(a);
        logoSlot.setBackground(TvV17Surface.rounded(0x28ffffff, a.dp(14), 0x26ffffff, a.dp(1)));
        inspectorLogoMono = a.text("TV", 18, 0xffd6e4ff);
        inspectorLogoMono.setTypeface(null, Typeface.BOLD);
        inspectorLogoMono.setGravity(Gravity.CENTER);
        logoSlot.addView(inspectorLogoMono, new FrameLayout.LayoutParams(-1, -1));
        inspectorLogoImg = new ImageView(a);
        inspectorLogoImg.setScaleType(ImageView.ScaleType.FIT_CENTER);
        inspectorLogoImg.setPadding(a.dp(6), a.dp(6), a.dp(6), a.dp(6));
        logoSlot.addView(inspectorLogoImg, new FrameLayout.LayoutParams(-1, -1));
        LinearLayout.LayoutParams logoLp = new LinearLayout.LayoutParams(a.dp(56), a.dp(56));
        logoLp.rightMargin = a.dp(12);
        topRow.addView(logoSlot, logoLp);

        LinearLayout titleCol = a.vertical();
        LinearLayout pillRow = a.row();
        pillRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView liveDot = a.text("● LIVE", 10.5f, 0xffff6b6b);
        liveDot.setTypeface(null, Typeface.BOLD);
        liveDot.setPadding(a.dp(8), a.dp(2), a.dp(8), a.dp(2));
        liveDot.setBackground(TvV17Surface.rounded(0x26ff453a, a.dp(999), 0x44ff453a, a.dp(1)));
        pillRow.addView(liveDot);

        inspectorFavBadge = a.text("★ 已收藏", 10.5f, 0xfffbbf24);
        inspectorFavBadge.setTypeface(null, Typeface.BOLD);
        inspectorFavBadge.setPadding(a.dp(8), a.dp(2), a.dp(8), a.dp(2));
        inspectorFavBadge.setBackground(
                TvV17Surface.rounded(0x24fbbf24, a.dp(999), 0x44fbbf24, a.dp(1)));
        LinearLayout.LayoutParams favLp = new LinearLayout.LayoutParams(-2, -2);
        favLp.leftMargin = a.dp(6);
        inspectorFavBadge.setVisibility(View.GONE);
        pillRow.addView(inspectorFavBadge, favLp);
        titleCol.addView(pillRow);

        inspectorTitle = a.text("选择频道开始观看", 18, TvV17Theme.TEXT);
        inspectorTitle.setTypeface(null, Typeface.BOLD);
        inspectorTitle.setMaxLines(2);
        inspectorTitle.setEllipsize(TextUtils.TruncateAt.END);
        inspectorTitle.setPadding(0, a.dp(6), 0, 0);
        titleCol.addView(inspectorTitle);
        topRow.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));
        card.addView(topRow, new LinearLayout.LayoutParams(-1, -2));

        View divider = new View(a);
        divider.setBackgroundColor(0x1effffff);
        LinearLayout.LayoutParams divLp = new LinearLayout.LayoutParams(-1, Math.max(1, a.dp(1)));
        divLp.topMargin = a.dp(14);
        divLp.bottomMargin = a.dp(14);
        card.addView(divider, divLp);

        inspectorNowLabel = a.text("正在播出", 11.5f, 0xff7cb8ff);
        inspectorNowLabel.setTypeface(null, Typeface.BOLD);
        card.addView(inspectorNowLabel);

        inspectorNowTitle = a.text("暂无实时节目单", 14.5f, TvV17Theme.TEXT);
        inspectorNowTitle.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        inspectorNowTitle.setMaxLines(2);
        inspectorNowTitle.setEllipsize(TextUtils.TruncateAt.END);
        inspectorNowTitle.setPadding(0, a.dp(4), 0, a.dp(8));
        card.addView(inspectorNowTitle);

        FrameLayout progressBar = new FrameLayout(a);
        inspectorProgressTrack = progressBar;
        progressBar.setBackground(TvV17Surface.rounded(0x24ffffff, a.dp(999), 0, 0));
        inspectorProgressFill = new View(a);
        inspectorProgressFill.setBackground(TvV17Surface.rounded(0xff60a5fa, a.dp(999), 0, 0));
        progressBar.addView(inspectorProgressFill, new FrameLayout.LayoutParams(0, -1));
        progressBar.setVisibility(View.GONE);
        LinearLayout.LayoutParams pbLp = new LinearLayout.LayoutParams(-1, a.dp(4));
        pbLp.bottomMargin = a.dp(12);
        card.addView(progressBar, pbLp);

        inspectorNextLabel = a.text("即将播出", 11.5f, TvV17Theme.MUTED);
        inspectorNextLabel.setVisibility(View.GONE);
        card.addView(inspectorNextLabel);

        inspectorNextTitle = a.text("", 13, 0xd4ebebf5);
        inspectorNextTitle.setMaxLines(2);
        inspectorNextTitle.setEllipsize(TextUtils.TruncateAt.END);
        inspectorNextTitle.setPadding(0, a.dp(3), 0, a.dp(12));
        inspectorNextTitle.setVisibility(View.GONE);
        card.addView(inspectorNextTitle);

        inspectorTagsRow = a.vertical();
        card.addView(inspectorTagsRow, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout actionRow = a.row();
        actionRow.setGravity(Gravity.CENTER_VERTICAL);
        actionRow.setClipChildren(false);
        actionRow.setClipToPadding(false);
        LinearLayout.LayoutParams actRowLp = new LinearLayout.LayoutParams(-1, -2);
        actRowLp.topMargin = a.dp(12);

        inspectorFavBtn =
                buildInspectorActionPill(
                        "★ 收藏",
                        "v17-live-inspector-fav",
                        () -> toggleFavoriteForInspected());
        inspectorFavBtnLabel = (TextView) inspectorFavBtn.getChildAt(0);
        LinearLayout.LayoutParams favBtnLp = new LinearLayout.LayoutParams(0, a.dp(32), 1f);
        favBtnLp.rightMargin = a.dp(6);
        actionRow.addView(inspectorFavBtn, favBtnLp);

        inspectorReorderBtn =
                buildInspectorActionPill(
                        "↕ 排台",
                        "v17-live-inspector-reorder",
                        this::toggleReorderModeFromCurrent);
        inspectorReorderBtnLabel = (TextView) inspectorReorderBtn.getChildAt(0);
        LinearLayout.LayoutParams reBtnLp = new LinearLayout.LayoutParams(0, a.dp(32), 1f);
        actionRow.addView(inspectorReorderBtn, reBtnLp);
        card.addView(actionRow, actRowLp);

        inspectorQrOrderBtn =
                buildInspectorActionPill(
                        "📱 手机扫码排台",
                        "v17-live-inspector-qr-order",
                        this::openQrOrderForActiveGroup);
        LinearLayout.LayoutParams qrOrderLp = new LinearLayout.LayoutParams(-1, a.dp(32));
        qrOrderLp.topMargin = a.dp(6);
        card.addView(inspectorQrOrderBtn, qrOrderLp);

        View divider2 = new View(a);
        divider2.setBackgroundColor(0x1affffff);
        LinearLayout.LayoutParams div2Lp = new LinearLayout.LayoutParams(-1, Math.max(1, a.dp(1)));
        div2Lp.topMargin = a.dp(12);
        div2Lp.bottomMargin = a.dp(8);
        card.addView(divider2, div2Lp);

        TextView legend = a.text("确认 播台 · 菜单 收藏/排台/置顶", 11.5f, 0x99ebebf5);
        legend.setLineSpacing(a.dp(3), 1f);
        card.addView(legend);
        return card;
    }

    private LinearLayout buildInspectorActionPill(String label, String tag, Runnable onClick) {
        LinearLayout pill = a.row();
        pill.setTag(tag);
        pill.setId(View.generateViewId());
        pill.setGravity(Gravity.CENTER);
        pill.setFocusable(true);
        pill.setFocusableInTouchMode(true);
        pill.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(pill, false);
        pill.setPadding(a.dp(8), 0, a.dp(8), 0);
        pill.setBackground(TvV17Surface.rounded(0x22ffffff, a.dp(10), 0, 0));

        TextView tv = a.text(label, 11.5f, 0xebffffff);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        tv.setSingleLine(true);
        tv.setIncludeFontPadding(false);
        pill.addView(tv, new LinearLayout.LayoutParams(-2, -2));

        a.pressFeedback(pill);
        pill.setOnClickListener(v -> onClick.run());
        pill.setOnFocusChangeListener(
                (v, focused) -> {
                    FocusMotion.unclipAncestors(pill);
                    pill.setBackground(
                            TvV17Surface.rounded(
                                    focused ? TvV17Theme.FOCUS : 0x22ffffff,
                                    a.dp(10),
                                    0,
                                    0));
                    tv.setTextColor(focused ? TvV17Theme.FOCUS_TEXT : 0xebffffff);
                });
        pill.setOnKeyListener(
                (v, keyCode, event) -> {
                    if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                            && event.getAction() == KeyEvent.ACTION_DOWN
                            && (v == inspectorFavBtn || v == inspectorQrOrderBtn)) {
                        View target =
                                lastFocusedChannelView != null
                                        ? lastFocusedChannelView
                                        : firstChannelFocusTarget;
                        if (target != null && target.isShown()) {
                            target.requestFocus();
                            return true;
                        }
                    }
                    return false;
                });
        return pill;
    }

    private void loadActiveSource(boolean forceRefresh) {
        if (sources.isEmpty()) return;
        activeSourceIdx = Math.max(0, Math.min(activeSourceIdx, sources.size() - 1));
        final LiveCatalog.Source source = sources.get(activeSourceIdx);
        if (a.prefs != null && source.url != null) {
            a.prefs.edit().putString(Prefs.LIVE_LAST_SOURCE_URL, source.selectionKey()).apply();
        }
        final int serial = ++loadSerial;
        for (int i = 0; i < sourceRail.getChildCount(); i++) {
            View chip = sourceRail.getChildAt(i);
            chip.setSelected(source.owner.contentEquals(chip.getContentDescription()));
        }
        headerStatusBadge.setText(
                forceRefresh ? "正在刷新 " + source.name + "…" : "正在加载 " + source.name + "…");

        if (!forceRefresh) {
            LiveCatalog.Catalog cached = LiveController.peekCachedCatalog(a, source);
            if (cached != null) {
                rawCatalog = cached;
                a.liveSession = LivePreferences.openSession(a, source, cached);
                a.liveSession.epgGuide = LiveController.peekCachedGuide(a, source);
                activeGroupIdx = 0;
                activeGroupName = "";
                activePage = 0;
                reorderMode = false;
                reorderChannelKey = "";
                rebuildDisplay();
                return;
            }
        }

        groupRail.removeAllViews();
        channelPane.removeAllViews();
        TextView loadingMsg = a.text("正在读取频道列表与节目单…", 15, TvV17Theme.MUTED);
        loadingMsg.setPadding(a.dp(12), a.dp(24), a.dp(12), a.dp(12));
        channelPane.addView(loadingMsg);

        final int ticket = a.generation;
        a.submitPage(
                () -> {
                    try {
                        final LiveCatalog.Catalog loaded =
                                LiveController.loadCatalog(a, source, forceRefresh);
                        a.ui.post(
                                () -> {
                                    if (serial != loadSerial
                                            || ticket != a.generation
                                            || a.isFinishing()
                                            || !context.matches(
                                                    a.config, a.privateMode, a.engineEpoch)) {
                                        return;
                                    }
                                    rawCatalog = loaded;
                                    a.liveSession = LivePreferences.openSession(a, source, loaded);
                                    a.liveSession.epgGuide =
                                            LiveController.peekCachedGuide(a, source);
                                    activeGroupIdx = 0;
                                    activeGroupName = "";
                                    activePage = 0;
                                    reorderMode = false;
                                    reorderChannelKey = "";
                                    rebuildDisplay();
                                    if (forceRefresh) {
                                        a.toast("已刷新 " + loaded.channelCount() + " 个直播频道");
                                    }
                                });
                    } catch (final Exception err) {
                        a.ui.post(
                                () -> {
                                    if (serial != loadSerial
                                            || ticket != a.generation
                                            || a.isFinishing()) {
                                        return;
                                    }
                                    headerStatusBadge.setText("加载失败");
                                    channelPane.removeAllViews();
                                    LinearLayout errCard = a.vertical();
                                    errCard.setPadding(a.dp(24), a.dp(22), a.dp(24), a.dp(22));
                                    errCard.setBackground(glassSurface(0x661a1418, 18, 0x33ff6961));
                                    TextView msg =
                                            a.text("读取直播源失败：" + a.message(err), 15, 0xffffb4ad);
                                    errCard.addView(msg);
                                    a.gap(errCard, 14);
                                    Button retry =
                                            a.navButton(
                                                    "重新加载",
                                                    "v17-live-retry",
                                                    () -> loadActiveSource(true));
                                    errCard.addView(retry, new LinearLayout.LayoutParams(-2, -2));
                                    channelPane.addView(
                                            errCard, new LinearLayout.LayoutParams(-1, -2));
                                    a.ui.post(retry::requestFocus);
                                });
                    }
                });
    }

    private void updateHeaderStatus() {
        if (rawCatalog == null || headerStatusBadge == null) return;
        LiveCatalog.Source source =
                (activeSourceIdx >= 0 && activeSourceIdx < sources.size())
                        ? sources.get(activeSourceIdx)
                        : null;
        int hiddenCount = LivePreferences.loadBlockedGroups(a).size();
        String srcName = source != null ? source.name : "直播源";
        String status =
                reorderMode
                        ? "↕ 排台模式：上下键移动 · 确认完成 · 菜单置顶/重置"
                        : (!searchQuery.isEmpty()
                                ? "搜索「"
                                        + searchQuery
                                        + "」· "
                                        + (displayGroups.isEmpty()
                                                ? 0
                                                : displayGroups.get(0).channels.size())
                                        + " 频道"
                                : srcName
                                        + " · "
                                        + rawCatalog.channelCount()
                                        + " 频道"
                                        + (hiddenCount > 0 ? "（隐藏 " + hiddenCount + " 类）" : ""));
        headerStatusBadge.setText(status);
        if (searchPillLabel != null) {
            searchPillLabel.setText(searchQuery.isEmpty() ? "搜索频道" : "清除搜索 ×");
        }
        if (reorderHeaderLabel != null) {
            reorderHeaderLabel.setText(reorderMode ? "完成排台 ✓" : "↕ 排台");
        }
        if (inspectorReorderBtnLabel != null) {
            inspectorReorderBtnLabel.setText(reorderMode ? "完成排台" : "↕ 排台");
        }
    }

    private void rebuildDisplay() {
        if (rawCatalog == null) return;
        Set<String> favs = LivePreferences.loadFavorites(a);
        Set<String> blocked = LivePreferences.loadBlockedGroups(a);
        Map<String, List<String>> orders = LivePreferences.loadGroupOrders(a);
        displayGroups =
                LivePreferences.buildDisplayGroups(rawCatalog, favs, blocked, searchQuery, orders);

        if (a.liveSession != null && a.liveSession.catalog == rawCatalog) {
            a.liveSession.refresh(favs, blocked, orders);
        }

        if (pendingReturnFocus != null && searchQuery.isEmpty() && !displayGroups.isEmpty()) {
            String activeSrcUrl =
                    (activeSourceIdx >= 0
                                    && activeSourceIdx < sources.size()
                                    && sources.get(activeSourceIdx) != null
                                    && sources.get(activeSourceIdx).url != null)
                            ? sources.get(activeSourceIdx).url.trim()
                            : "";
            boolean srcMatches =
                    pendingReturnFocus.sourceUrl.isEmpty()
                            || activeSrcUrl.isEmpty()
                            || activeSrcUrl.equals(pendingReturnFocus.sourceUrl);
            if (srcMatches) {
                ReturnFocusMatch match = resolveReturnFocus(displayGroups, pendingReturnFocus);
                if (match != null) {
                    activeGroupIdx = match.groupIndex;
                    activeGroupName = match.groupName;
                    activePage = match.channelIndex / PAGE_SIZE;
                    pendingFocusChannelKey = match.channelOrderKey;
                }
            }
            pendingReturnFocus = null;
        }

        String prevGroupName = activeGroupName;
        activeGroupIdx = resolveActiveGroupIndex(displayGroups, activeGroupName, activeGroupIdx);
        activeGroupName = displayGroups.isEmpty() ? "" : displayGroups.get(activeGroupIdx).name;

        if (reorderMode) {
            boolean validReorder =
                    !displayGroups.isEmpty()
                            && !LivePreferences.SEARCH_GROUP_NAME.equals(activeGroupName)
                            && (prevGroupName.isEmpty() || prevGroupName.equals(activeGroupName))
                            && !reorderChannelKey.isEmpty()
                            && LivePreferences.assignGroupChannelKeys(
                                            displayGroups.get(activeGroupIdx).channels)
                                    .contains(reorderChannelKey);
            if (!validReorder) {
                reorderMode = false;
                reorderChannelKey = "";
            }
        }

        if (!pendingFocusChannelKey.isEmpty() && !displayGroups.isEmpty()) {
            List<LiveCatalog.Channel> curChs = displayGroups.get(activeGroupIdx).channels;
            List<String> keys = LivePreferences.assignGroupChannelKeys(curChs);
            for (int i = 0; i < keys.size(); i++) {
                if (pendingFocusChannelKey.equals(keys.get(i))) {
                    activePage = i / PAGE_SIZE;
                    break;
                }
            }
        }

        updateHeaderStatus();

        renderGroupRail();
        renderChannelGrid(true);
    }

    private void renderGroupRail() {
        groupRail.removeAllViews();
        activeGroupButton = null;
        if (displayGroups.isEmpty()) {
            TextView empty = a.text("无可用分组", 13, TvV17Theme.MUTED);
            empty.setPadding(a.dp(12), a.dp(16), a.dp(12), a.dp(12));
            groupRail.addView(empty);
            return;
        }
        for (int i = 0; i < displayGroups.size(); i++) {
            final int gIdx = i;
            final LiveCatalog.Group group = displayGroups.get(i);
            final boolean isFavGroup = LivePreferences.FAVORITES_GROUP_NAME.equals(group.name);
            LinearLayout pill = a.row();
            pill.setTag("v17-live-group:" + i);
            pill.setGravity(Gravity.CENTER_VERTICAL);
            pill.setFocusable(true);
            pill.setFocusableInTouchMode(true);
            pill.setClickable(true);
            UiCompat.setDefaultFocusHighlightEnabled(pill, false);
            pill.setPadding(a.dp(14), a.dp(11), a.dp(12), a.dp(11));

            View dot = new View(a);
            LinearLayout.LayoutParams dotLp = new LinearLayout.LayoutParams(a.dp(6), a.dp(6));
            dotLp.rightMargin = a.dp(9);
            pill.addView(dot, dotLp);

            TextView label = a.text(group.name, 14, TvV17Theme.TEXT);
            label.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            label.setSingleLine(true);
            label.setEllipsize(TextUtils.TruncateAt.END);
            pill.addView(label, new LinearLayout.LayoutParams(0, -2, 1f));

            TextView count = a.text(String.valueOf(group.channels.size()), 11.5f, TvV17Theme.MUTED);
            count.setPadding(a.dp(6), 0, 0, 0);
            pill.addView(count, new LinearLayout.LayoutParams(-2, -2));

            boolean selected = gIdx == activeGroupIdx;
            if (selected) activeGroupButton = pill;
            styleGroupPill(pill, dot, label, count, selected, false, isFavGroup);

            pill.setOnClickListener(
                    v -> {
                        if (activeGroupIdx != gIdx) {
                            activeGroupIdx = gIdx;
                            activeGroupName = group.name;
                            activePage = 0;
                            reorderMode = false;
                            reorderChannelKey = "";
                            updateHeaderStatus();
                            refreshGroupRailHighlights();
                            renderChannelGrid(false);
                        }
                        if (firstChannelFocusTarget != null) {
                            firstChannelFocusTarget.requestFocus();
                        }
                    });
            final boolean canHide =
                    !isFavGroup && !LivePreferences.SEARCH_GROUP_NAME.equals(group.name);
            final Runnable hideAction = canHide ? () -> confirmHideGroup(group.name) : null;
            final TvMenuAction.Release menuRelease = canHide ? new TvMenuAction.Release() : null;
            pill.setOnFocusChangeListener(
                    (v, focused) -> {
                        if (!focused && menuRelease != null) menuRelease.reset();
                        FocusMotion.unclipAncestors(pill);
                        if (focused && activeGroupIdx != gIdx) {
                            activeGroupIdx = gIdx;
                            activeGroupName = group.name;
                            activePage = 0;
                            reorderMode = false;
                            reorderChannelKey = "";
                            activeGroupButton = pill;
                            updateHeaderStatus();
                            refreshGroupRailHighlights();
                            renderChannelGrid(false);
                        } else {
                            styleGroupPill(
                                    pill,
                                    dot,
                                    label,
                                    count,
                                    gIdx == activeGroupIdx,
                                    focused,
                                    isFavGroup);
                        }
                    });
            pill.setOnKeyListener(
                    (v, keyCode, event) -> {
                        if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT
                                && event.getAction() == KeyEvent.ACTION_DOWN
                                && firstChannelFocusTarget != null) {
                            if (menuRelease != null) menuRelease.reset();
                            firstChannelFocusTarget.requestFocus();
                            return true;
                        }
                        if (canHide && keyCode == KeyEvent.KEYCODE_MENU) {
                            if (!v.hasFocus() || !v.isShown()) {
                                menuRelease.reset();
                                return true;
                            }
                            if (menuRelease.key(
                                    event.getAction(),
                                    event.getRepeatCount(),
                                    event.getDownTime(),
                                    event.isCanceled())) {
                                hideAction.run();
                            }
                            return true;
                        }
                        if (menuRelease != null) menuRelease.reset();
                        return false;
                    });
            if (canHide) {
                pill.setOnLongClickListener(
                        v -> {
                            hideAction.run();
                            return true;
                        });
            }
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(44));
            lp.bottomMargin = a.dp(6);
            groupRail.addView(pill, lp);
        }
    }

    private void refreshGroupRailHighlights() {
        for (int i = 0; i < groupRail.getChildCount() && i < displayGroups.size(); i++) {
            View child = groupRail.getChildAt(i);
            if (!(child instanceof LinearLayout)) continue;
            LinearLayout pill = (LinearLayout) child;
            if (pill.getChildCount() < 3) continue;
            View dot = pill.getChildAt(0);
            TextView label = (TextView) pill.getChildAt(1);
            TextView count = (TextView) pill.getChildAt(2);
            boolean isFav = LivePreferences.FAVORITES_GROUP_NAME.equals(displayGroups.get(i).name);
            boolean selected = i == activeGroupIdx;
            if (selected) activeGroupButton = pill;
            styleGroupPill(pill, dot, label, count, selected, pill.hasFocus(), isFav);
        }
    }

    private void styleGroupPill(
            LinearLayout pill,
            View dot,
            TextView label,
            TextView count,
            boolean selected,
            boolean focused,
            boolean isFavGroup) {
        int bgColor = focused ? 0xf8ffffff : (selected ? 0x2cffffff : 0x12ffffff);
        int border = focused ? 0xffffffff : (selected ? 0x42ffffff : 0x00000000);
        pill.setBackground(TvV17Surface.rounded(bgColor, a.dp(13), border, a.dp(1)));
        label.setTextColor(
                focused
                        ? 0xff0b0e14
                        : (isFavGroup ? 0xfffbbf24 : (selected ? Color.WHITE : 0xccebebf5)));
        count.setTextColor(focused ? 0xff4b5563 : (selected ? 0xd9ffffff : 0x80ebebf5));
        int dotColor =
                focused
                        ? 0xff0a84ff
                        : (isFavGroup ? 0xfffbbf24 : (selected ? 0xff60a5fa : Color.TRANSPARENT));
        dot.setBackground(TvV17Surface.rounded(dotColor, a.dp(999), 0, 0));
        UiCompat.setElevation(pill, focused ? a.dp(8) : 0);
        pill.animate()
                .scaleX(focused ? 1.035f : 1f)
                .scaleY(focused ? 1.035f : 1f)
                .setDuration(a.reduced ? 0 : 110)
                .start();
    }

    private void renderChannelGrid(boolean moveInitialFocus) {
        channelPane.removeAllViews();
        firstChannelFocusTarget = null;
        lastFocusedChannelView = null;
        View pendingFocusTarget = null;
        if (channelScroll != null) channelScroll.scrollTo(0, 0);

        if (displayGroups.isEmpty()) {
            TextView empty = a.text("所有分组均已隐藏，点击顶部「分组管理」可恢复。", 15, TvV17Theme.MUTED);
            empty.setPadding(a.dp(12), a.dp(24), a.dp(12), a.dp(12));
            channelPane.addView(empty);
            updateInspector(null, "");
            return;
        }
        final LiveCatalog.Group group = displayGroups.get(activeGroupIdx);
        if (group.channels.isEmpty()) {
            TextView empty =
                    a.text(
                            searchQuery.isEmpty() ? "此分组暂无频道。" : "没有找到匹配「" + searchQuery + "」的频道。",
                            15,
                            TvV17Theme.MUTED);
            empty.setPadding(a.dp(12), a.dp(24), a.dp(12), a.dp(12));
            channelPane.addView(empty);
            updateInspector(null, "");
            return;
        }

        int maxPage = (group.channels.size() - 1) / PAGE_SIZE;
        activePage = Math.max(0, Math.min(activePage, maxPage));
        int start = activePage * PAGE_SIZE;
        int end = Math.min(group.channels.size(), start + PAGE_SIZE);
        Set<String> favs = LivePreferences.loadFavorites(a);
        LiveCatalog.Source source = sources.get(activeSourceIdx);
        List<String> orderKeys = LivePreferences.assignGroupChannelKeys(group.channels);

        LinearLayout currentRow = null;
        for (int i = start; i < end; i++) {
            final int localIdx = i - start;
            if (localIdx % 2 == 0) {
                currentRow = a.row();
                currentRow.setClipChildren(false);
                currentRow.setClipToPadding(false);
                LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                rlp.bottomMargin = a.dp(10);
                channelPane.addView(currentRow, rlp);
            }
            final LiveCatalog.Channel ch = group.channels.get(i);
            final String orderKey = i < orderKeys.size() ? orderKeys.get(i) : "";
            final boolean isFav = LivePreferences.isFavorite(favs, ch);
            final boolean isLeftCol = (localIdx % 2 == 0);
            final boolean isRightEdge = (!isLeftCol || i == end - 1);
            LinearLayout card =
                    buildChannelCard(source, group, ch, i, orderKey, isFav, isLeftCol, isRightEdge);
            if (firstChannelFocusTarget == null) firstChannelFocusTarget = card;
            if (!pendingFocusChannelKey.isEmpty() && pendingFocusChannelKey.equals(orderKey)) {
                pendingFocusTarget = card;
            }
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, a.dp(76), 1f);
            if (isLeftCol) clp.rightMargin = a.dp(10);
            currentRow.addView(card, clp);
        }
        if ((end - start) % 2 == 1 && currentRow != null) {
            currentRow.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));
        }

        if (maxPage > 0) {
            LinearLayout pager = a.row();
            pager.setGravity(Gravity.CENTER_VERTICAL);
            pager.setPadding(0, a.dp(6), 0, a.dp(6));
            if (activePage > 0) {
                Button prev =
                        a.navButton(
                                "← 上一页",
                                "v17-live-prev",
                                () -> {
                                    activePage--;
                                    renderChannelGrid(true);
                                });
                LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, -2);
                plp.rightMargin = a.dp(10);
                pager.addView(prev, plp);
            }
            TextView pageInfo =
                    a.text(
                            "第 " + (activePage + 1) + " / " + (maxPage + 1) + " 页",
                            12.5f,
                            TvV17Theme.MUTED);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(-2, -2);
            ilp.rightMargin = a.dp(10);
            pager.addView(pageInfo, ilp);
            if (activePage < maxPage) {
                Button next =
                        a.navButton(
                                "下一页 →",
                                "v17-live-next",
                                () -> {
                                    activePage++;
                                    renderChannelGrid(true);
                                });
                pager.addView(next, new LinearLayout.LayoutParams(-2, -2));
            }
            channelPane.addView(pager, new LinearLayout.LayoutParams(-1, -2));
        }

        LiveCatalog.Channel initialInspected = group.channels.get(start);
        String initialKey = start < orderKeys.size() ? orderKeys.get(start) : "";
        if (pendingFocusTarget != null) {
            for (int i = start; i < end; i++) {
                String k = i < orderKeys.size() ? orderKeys.get(i) : "";
                if (pendingFocusChannelKey.equals(k)) {
                    initialInspected = group.channels.get(i);
                    initialKey = k;
                    break;
                }
            }
        }
        updateInspector(initialInspected, initialKey);
        final View target =
                pendingFocusTarget != null
                        ? pendingFocusTarget
                        : (moveInitialFocus ? firstChannelFocusTarget : null);
        pendingFocusChannelKey = "";
        if (target != null) {
            lastFocusedChannelView = target;
            final boolean shouldScrollToTarget = target != firstChannelFocusTarget;
            a.ui.post(
                    () -> {
                        if (shouldScrollToTarget && channelScroll != null && target.isAttachedToWindow()) {
                            int targetTop = 0;
                            View cur = target;
                            while (cur != null && cur != channelScroll) {
                                targetTop += cur.getTop();
                                if (!(cur.getParent() instanceof View)) break;
                                cur = (View) cur.getParent();
                            }
                            int viewH = channelScroll.getHeight();
                            int scrollY =
                                    Math.max(0, targetTop - Math.max(a.dp(88), viewH / 3));
                            channelScroll.scrollTo(0, scrollY);
                        }
                        target.requestFocus();
                    });
        }
    }

    private LinearLayout buildChannelCard(
            final LiveCatalog.Source source,
            final LiveCatalog.Group group,
            final LiveCatalog.Channel channel,
            final int index,
            final String orderKey,
            final boolean isFav,
            final boolean isLeftCol,
            final boolean isRightEdge) {
        final boolean isGrabbed =
                reorderMode
                        && !orderKey.isEmpty()
                        && orderKey.equals(reorderChannelKey)
                        && !LivePreferences.SEARCH_GROUP_NAME.equals(group.name);
        LinearLayout card = a.row();
        card.setTag("v17-live-channel:" + index);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setFocusable(true);
        card.setFocusableInTouchMode(true);
        card.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(card, false);
        card.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        card.setBackground(
                isGrabbed
                        ? TvV17Surface.rounded(0x4234d399, a.dp(15), 0xff34d399, a.dp(2))
                        : glassSurface(0x52161c26, 15, 0x18ffffff));

        // Logo / Monogram avatar
        FrameLayout logoBox = new FrameLayout(a);
        logoBox.setBackground(
                TvV17Surface.rounded(
                        TvLiveChannelDrawer.channelMonogramBgColor(channel.name),
                        a.dp(11),
                        0x1effffff,
                        a.dp(1)));
        TextView mono = a.text(LivePreferences.channelMonogram(channel.name), 13, 0xffe2ecff);
        mono.setTypeface(null, Typeface.BOLD);
        mono.setGravity(Gravity.CENTER);
        logoBox.addView(mono, new FrameLayout.LayoutParams(-1, -1));
        if (channel.logo != null && !channel.logo.trim().isEmpty()) {
            ImageView logo = new ImageView(a);
            logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
            logo.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));
            logoBox.addView(logo, new FrameLayout.LayoutParams(-1, -1));
            TvLiveChannelDrawer.bindChannelLogo(a, logo, mono, channel.logo.trim());
        }
        LinearLayout.LayoutParams logoLp = new LinearLayout.LayoutParams(a.dp(42), a.dp(42));
        logoLp.rightMargin = a.dp(11);
        card.addView(logoBox, logoLp);

        // Channel title + EPG line
        LinearLayout copy = a.vertical();
        String titleStr = (isFav ? "★ " : "") + channel.name;
        TextView nameView = a.text(titleStr, 14.5f, TvV17Theme.TEXT);
        nameView.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        nameView.setSingleLine(true);
        nameView.setEllipsize(TextUtils.TruncateAt.END);
        copy.addView(nameView);

        LiveEpgService.Program liveProg = null;
        LiveEpgService.Program nextProg = null;
        if (a.liveSession != null && a.liveSession.epgGuide != null) {
            long nowMs = System.currentTimeMillis();
            String tvgName = channel.options.get("tvg-name");
            liveProg =
                    a.liveSession.epgGuide.currentProgram(
                            channel.id, tvgName, channel.name, nowMs);
            if (liveProg == null) {
                List<LiveEpgService.Program> up =
                        a.liveSession.epgGuide.upcomingPrograms(
                                channel.id, tvgName, channel.name, nowMs, 1);
                if (!up.isEmpty()) nextProg = up.get(0);
            }
        }
        String recentSlotEpg =
                TvLiveChannelDrawer.formatRecentTimeSlotEpg(
                        liveProg,
                        nextProg,
                        channel.options.get("epg"),
                        channel.options.get("epg-next"));
        String subStr =
                isGrabbed
                        ? "↕ 移动中 · 上下键调序 · 确认完成"
                        : (!recentSlotEpg.isEmpty()
                                ? recentSlotEpg
                                : (channel.streams.size() > 1
                                        ? channel.streams.size() + " 条高清备份线路"
                                        : "实时直播流"));
        TextView subView = a.text(subStr, 11.5f, isGrabbed ? 0xffa7f3d0 : 0x99ebebf5);
        subView.setSingleLine(true);
        subView.setEllipsize(TextUtils.TruncateAt.END);
        subView.setPadding(0, a.dp(3), 0, 0);
        copy.addView(subView);
        card.addView(copy, new LinearLayout.LayoutParams(0, -2, 1f));

        // Micro capability pill
        TextView metaPill = null;
        String metaLabel =
                isGrabbed
                        ? "移动中"
                        : (LiveEpgService.supportsCatchup(channel)
                                ? "回看"
                                : (channel.streams.size() > 1
                                        ? channel.streams.size() + "线"
                                        : ""));
        if (!metaLabel.isEmpty()) {
            metaPill = a.text(metaLabel, 10.5f, isGrabbed ? 0xff06231a : 0xff8ec5ff);
            metaPill.setTypeface(null, Typeface.BOLD);
            metaPill.setPadding(a.dp(7), a.dp(3), a.dp(7), a.dp(3));
            metaPill.setBackground(
                    TvV17Surface.rounded(
                            isGrabbed ? 0xff34d399 : 0x2260a5fa, a.dp(999), 0, 0));
            LinearLayout.LayoutParams mpLp = new LinearLayout.LayoutParams(-2, -2);
            mpLp.leftMargin = a.dp(6);
            card.addView(metaPill, mpLp);
        }
        final TextView pillRef = metaPill;

        a.pressFeedback(card);
        card.setOnClickListener(
                v -> {
                    if (isGrabbed) {
                        reorderMode = false;
                        reorderChannelKey = "";
                        pendingFocusChannelKey = orderKey;
                        rebuildDisplay();
                        return;
                    }
                    playChannelImmediate(source, group, channel, orderKey);
                });
        final Runnable menuAction =
                () -> showChannelContextMenu(source, group, channel, index, orderKey);
        final TvMenuAction.Release menuRelease = new TvMenuAction.Release();
        card.setOnLongClickListener(
                v -> {
                    menuAction.run();
                    return true;
                });
        card.setOnFocusChangeListener(
                (v, focused) -> {
                    if (!focused) menuRelease.reset();
                    FocusMotion.unclipAncestors(card);
                    if (isGrabbed) {
                        card.setBackground(
                                TvV17Surface.rounded(
                                        focused ? 0xff34d399 : 0x4234d399,
                                        a.dp(15),
                                        focused ? 0xffffffff : 0xff34d399,
                                        a.dp(2)));
                        nameView.setTextColor(focused ? 0xff06231a : 0xffecfdf5);
                        subView.setTextColor(focused ? 0xff064e3b : 0xffa7f3d0);
                        logoBox.setBackground(
                                TvV17Surface.rounded(
                                        focused ? 0x2006231a : 0x22ffffff,
                                        a.dp(11),
                                        0,
                                        0));
                        mono.setTextColor(focused ? 0xff06231a : 0xffd0e2ff);
                    } else {
                        card.setBackground(
                                focused
                                        ? TvV17Surface.focusPill(a.dp(15))
                                        : glassSurface(0x52161c26, 15, 0x18ffffff));
                        nameView.setTextColor(focused ? TvV17Theme.FOCUS_TEXT : TvV17Theme.TEXT);
                        subView.setTextColor(focused ? 0xff475569 : 0x99ebebf5);
                        logoBox.setBackground(
                                TvV17Surface.rounded(
                                        focused
                                                ? 0x140b0e14
                                                : TvLiveChannelDrawer.channelMonogramBgColor(
                                                        channel.name),
                                        a.dp(11),
                                        focused ? 0x220b0e14 : 0x1effffff,
                                        a.dp(1)));
                        mono.setTextColor(focused ? 0xff1e293b : 0xffd0e2ff);
                        if (pillRef != null) {
                            pillRef.setTextColor(focused ? 0xff0f172a : 0xff8ec5ff);
                            pillRef.setBackground(
                                    TvV17Surface.rounded(
                                            focused ? 0x1c0f172a : 0x2260a5fa, a.dp(999), 0, 0));
                        }
                    }
                    UiCompat.setElevation(card, focused ? a.dp(10) : 0);
                    card.animate()
                            .scaleX(focused ? 1.03f : 1f)
                            .scaleY(focused ? 1.03f : 1f)
                            .setDuration(a.reduced ? 0 : 115)
                            .start();
                    if (focused) {
                        lastFocusedChannelView = card;
                        updateInspector(channel, orderKey);
                    }
                });
        card.setOnKeyListener(
                (v, keyCode, event) -> {
                    if (isGrabbed) {
                        if (event.getAction() == KeyEvent.ACTION_DOWN) {
                            if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
                                LivePreferences.reorderChannel(
                                        a,
                                        group.name,
                                        group.channels,
                                        index,
                                        LivePreferences.ORDER_UP);
                                pendingFocusChannelKey = orderKey;
                                rebuildDisplay();
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                                LivePreferences.reorderChannel(
                                        a,
                                        group.name,
                                        group.channels,
                                        index,
                                        LivePreferences.ORDER_DOWN);
                                pendingFocusChannelKey = orderKey;
                                rebuildDisplay();
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                                    || keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER
                                    || keyCode == KeyEvent.KEYCODE_ENTER
                                    || keyCode == KeyEvent.KEYCODE_BACK) {
                                reorderMode = false;
                                reorderChannelKey = "";
                                pendingFocusChannelKey = orderKey;
                                rebuildDisplay();
                                return true;
                            }
                        }
                        if (keyCode == KeyEvent.KEYCODE_BACK) {
                            return true;
                        }
                        if (keyCode == KeyEvent.KEYCODE_MENU) {
                            if (!v.hasFocus() || !v.isShown()) {
                                menuRelease.reset();
                                return true;
                            }
                            if (menuRelease.key(
                                    event.getAction(),
                                    event.getRepeatCount(),
                                    event.getDownTime(),
                                    event.isCanceled())) {
                                menuAction.run();
                            }
                            return true;
                        }
                        menuRelease.reset();
                        return false;
                    }
                    if ((keyCode == KeyEvent.KEYCODE_BOOKMARK
                                    || keyCode == KeyEvent.KEYCODE_PROG_YELLOW
                                    || keyCode == KeyEvent.KEYCODE_STAR)
                            && event.getAction() == KeyEvent.ACTION_DOWN
                            && event.getRepeatCount() == 0) {
                        boolean nowFav = LivePreferences.toggleFavorite(a, channel);
                        a.toast(nowFav ? "★ 已收藏：" + channel.name : "已取消收藏：" + channel.name);
                        pendingFocusChannelKey = orderKey;
                        rebuildDisplay();
                        return true;
                    }
                    if (isLeftCol
                            && keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                            && event.getAction() == KeyEvent.ACTION_DOWN
                            && activeGroupButton != null) {
                        menuRelease.reset();
                        activeGroupButton.requestFocus();
                        return true;
                    }
                    if (isRightEdge
                            && keyCode == KeyEvent.KEYCODE_DPAD_RIGHT
                            && event.getAction() == KeyEvent.ACTION_DOWN
                            && inspectorFavBtn != null
                            && inspectorFavBtn.isShown()) {
                        menuRelease.reset();
                        inspectorFavBtn.requestFocus();
                        return true;
                    }
                    if (keyCode == KeyEvent.KEYCODE_MENU) {
                        if (!v.hasFocus() || !v.isShown()) {
                            menuRelease.reset();
                            return true;
                        }
                        if (menuRelease.key(
                                event.getAction(),
                                event.getRepeatCount(),
                                event.getDownTime(),
                                event.isCanceled())) {
                            menuAction.run();
                        }
                        return true;
                    }
                    menuRelease.reset();
                    return false;
                });
        return card;
    }

    private void updateInspector(LiveCatalog.Channel channel, String orderKey) {
        inspectedChannel = channel;
        inspectedChannelOrderKey = orderKey == null ? "" : orderKey;
        if (inspectorTitle == null) return;
        if (channel == null) {
            inspectorLogoMono.setText("TV");
            inspectorLogoImg.setImageDrawable(null);
            inspectorFavBadge.setVisibility(View.GONE);
            if (inspectorFavBtnLabel != null) inspectorFavBtnLabel.setText("★ 收藏");
            inspectorTitle.setText("选择频道开始观看");
            inspectorNowLabel.setText("正在播出");
            inspectorNowTitle.setText("暂无频道");
            inspectorProgressTrack.setVisibility(View.GONE);
            inspectorNextLabel.setVisibility(View.GONE);
            inspectorNextTitle.setVisibility(View.GONE);
            inspectorTagsRow.removeAllViews();
            return;
        }
        inspectorLogoMono.setText(LivePreferences.channelMonogram(channel.name));
        TvLiveChannelDrawer.bindChannelLogo(a, inspectorLogoImg, inspectorLogoMono, channel.logo);
        boolean fav = LivePreferences.isFavorite(LivePreferences.loadFavorites(a), channel);
        inspectorFavBadge.setVisibility(fav ? View.VISIBLE : View.GONE);
        if (inspectorFavBtnLabel != null) {
            inspectorFavBtnLabel.setText(fav ? "★ 已收藏" : "☆ 收藏");
        }
        inspectorTitle.setText(channel.name);

        // Live EPG + progress bar
        LiveEpgService.Program liveProg = null;
        if (a.liveSession != null && a.liveSession.epgGuide != null) {
            liveProg =
                    a.liveSession.epgGuide.currentProgram(
                            channel.id,
                            channel.options.get("tvg-name"),
                            channel.name,
                            System.currentTimeMillis());
        }
        String epgNow = channel.options.get("epg");
        if (liveProg != null && !liveProg.title.isEmpty()) {
            inspectorNowLabel.setText("正在播出 · " + liveProg.timeRangeLabel());
            inspectorNowTitle.setText(liveProg.title);
            float progress =
                    LivePreferences.computeEpgProgress(
                            liveProg.startMs, liveProg.stopMs, System.currentTimeMillis());
            if (progress >= 0f) {
                inspectorProgressTrack.setVisibility(View.VISIBLE);
                int trackW = a.dp(226);
                ViewGroup.LayoutParams flp = inspectorProgressFill.getLayoutParams();
                flp.width = Math.max(a.dp(6), Math.round(trackW * progress));
                inspectorProgressFill.setLayoutParams(flp);
            } else {
                inspectorProgressTrack.setVisibility(View.GONE);
            }
        } else if (epgNow != null && !epgNow.trim().isEmpty()) {
            inspectorNowLabel.setText("正在播出");
            inspectorNowTitle.setText(epgNow.trim());
            inspectorProgressTrack.setVisibility(View.GONE);
        } else {
            inspectorNowLabel.setText("节目单");
            inspectorNowTitle.setText("暂无实时 EPG（可在设置配置 XMLTV）");
            inspectorProgressTrack.setVisibility(View.GONE);
        }

        LiveEpgService.Program nextXmltv = null;
        if (a.liveSession != null && a.liveSession.epgGuide != null) {
            List<LiveEpgService.Program> up =
                    a.liveSession.epgGuide.upcomingPrograms(
                            channel.id,
                            channel.options.get("tvg-name"),
                            channel.name,
                            System.currentTimeMillis(),
                            1);
            if (!up.isEmpty()) nextXmltv = up.get(0);
        }
        String nextEpg = channel.options.get("epg-next");
        if (nextXmltv != null && !nextXmltv.title.isEmpty()) {
            inspectorNextLabel.setVisibility(View.VISIBLE);
            inspectorNextTitle.setVisibility(View.VISIBLE);
            String range = nextXmltv.timeRangeLabel();
            inspectorNextTitle.setText(
                    range.isEmpty() ? nextXmltv.title : (range + " " + nextXmltv.title));
        } else if (nextEpg != null && !nextEpg.trim().isEmpty()) {
            inspectorNextLabel.setVisibility(View.VISIBLE);
            inspectorNextTitle.setVisibility(View.VISIBLE);
            inspectorNextTitle.setText(nextEpg.trim());
        } else {
            inspectorNextLabel.setVisibility(View.GONE);
            inspectorNextTitle.setVisibility(View.GONE);
        }

        inspectorTagsRow.removeAllViews();
        String[] labels = LiveController.streamLabelsFor(a, channel);
        if (labels.length > 0) {
            addInspectorMeta(inspectorTagsRow, "优选线路", labels[0], 0xff66d4cf);
        }
        if (labels.length > 1) {
            addInspectorMeta(
                    inspectorTagsRow, "备份线路", "共 " + labels.length + " 条，断流自动切换", 0xff93c5fd);
        }
        if (LiveEpgService.supportsCatchup(channel)) {
            addInspectorMeta(inspectorTagsRow, "回看时移", "支持（播放中按菜单打开）", 0xfffbbf24);
        }
    }

    private void addInspectorMeta(LinearLayout parent, String key, String value, int valueColor) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(0, a.dp(3), 0, a.dp(3));
        TextView k = a.text(key, 11.5f, TvV17Theme.MUTED);
        row.addView(k, new LinearLayout.LayoutParams(a.dp(58), -2));
        TextView v = a.text(value, 12f, valueColor);
        v.setSingleLine(true);
        v.setEllipsize(TextUtils.TruncateAt.END);
        row.addView(v, new LinearLayout.LayoutParams(0, -2, 1f));
        parent.addView(row, new LinearLayout.LayoutParams(-1, -2));
    }

    private void playChannelImmediate(
            LiveCatalog.Source source,
            LiveCatalog.Group group,
            LiveCatalog.Channel channel,
            String orderKey) {
        if (!context.matches(a.config, a.privateMode, a.engineEpoch)) {
            a.notice("来源已更改，请重新打开直播。");
            return;
        }
        if (channel == null || channel.streams.isEmpty()) {
            a.notice("此频道没有可播放的线路。");
            return;
        }
        rememberReturnFocus(
                source != null ? source.url : "",
                group != null ? group.name : activeGroupName,
                orderKey,
                channel);
        LiveController.playFromCatalog(
                a, source, rawCatalog, channel, channel.streams.get(0), context);
    }

    private void toggleFavoriteForInspected() {
        if (inspectedChannel == null) {
            a.toast("请先选择一个频道");
            return;
        }
        boolean nowFav = LivePreferences.toggleFavorite(a, inspectedChannel);
        a.toast(nowFav ? "★ 已收藏：" + inspectedChannel.name : "已取消收藏：" + inspectedChannel.name);
        pendingFocusChannelKey = inspectedChannelOrderKey;
        rebuildDisplay();
    }

    private void toggleReorderModeFromCurrent() {
        if (displayGroups.isEmpty() || activeGroupIdx < 0 || activeGroupIdx >= displayGroups.size()) {
            return;
        }
        LiveCatalog.Group curGroup = displayGroups.get(activeGroupIdx);
        if (LivePreferences.SEARCH_GROUP_NAME.equals(curGroup.name) || curGroup.channels.isEmpty()) {
            a.toast("当前分组暂不支持排台");
            return;
        }
        if (reorderMode) {
            reorderMode = false;
            reorderChannelKey = "";
            pendingFocusChannelKey = inspectedChannelOrderKey;
            rebuildDisplay();
            return;
        }
        String targetKey = inspectedChannelOrderKey;
        if (targetKey.isEmpty()) {
            targetKey = LivePreferences.channelOrderKeyAt(curGroup.channels, 0);
        }
        reorderMode = true;
        reorderChannelKey = targetKey;
        pendingFocusChannelKey = targetKey;
        a.toast("已进入排台模式：按上下键移动频道，确认键完成");
        rebuildDisplay();
    }

    private void openQrOrderForActiveGroup() {
        if (displayGroups.isEmpty() || activeGroupIdx < 0 || activeGroupIdx >= displayGroups.size()) {
            return;
        }
        LiveCatalog.Group curGroup = displayGroups.get(activeGroupIdx);
        if (LivePreferences.SEARCH_GROUP_NAME.equals(curGroup.name) || curGroup.channels.isEmpty()) {
            a.toast("搜索结果不支持扫码排台");
            return;
        }
        TvLiveChannelDrawer.showOrderQrDialog(
                a,
                curGroup.name,
                curGroup.channels,
                TvLiveChannelDrawer.defaultGroupChannels(a, rawCatalog, curGroup.name),
                this::rebuildDisplay);
    }

    private void showChannelContextMenu(
            final LiveCatalog.Source source,
            final LiveCatalog.Group group,
            final LiveCatalog.Channel channel,
            final int channelIdx,
            final String orderKey) {
        if (channel == null) return;
        boolean fav = LivePreferences.isFavorite(LivePreferences.loadFavorites(a), channel);
        final List<String> items = new ArrayList<String>();
        final List<Runnable> actions = new ArrayList<Runnable>();
        items.add(fav ? "取消收藏此频道" : "★ 收藏到置顶「收藏频道」");
        actions.add(
                () -> {
                    boolean nowFav = LivePreferences.toggleFavorite(a, channel);
                    a.toast(nowFav ? "已收藏频道：" + channel.name : "已取消收藏：" + channel.name);
                    pendingFocusChannelKey = orderKey;
                    rebuildDisplay();
                });
        if (channel.streams.size() > 1) {
            items.add("选择播放线路（共 " + channel.streams.size() + " 条）");
            actions.add(() -> showStreamPickerDialog(source, channel));
        }
        final String curGroupName = group != null ? group.name : "";
        final boolean canOrder =
                group != null
                        && !curGroupName.isEmpty()
                        && !LivePreferences.SEARCH_GROUP_NAME.equals(curGroupName);
        if (canOrder) {
            items.add(reorderMode ? "完成频道排台" : "↕ 调整频道顺序（遥控器上下键）");
            actions.add(
                    () -> {
                        reorderMode = !reorderMode;
                        reorderChannelKey = reorderMode ? orderKey : "";
                        pendingFocusChannelKey = orderKey;
                        rebuildDisplay();
                    });
            items.add("⬆ 置顶此频道");
            actions.add(
                    () -> {
                        LivePreferences.reorderChannel(
                                a,
                                curGroupName,
                                group.channels,
                                channelIdx,
                                LivePreferences.ORDER_TOP);
                        pendingFocusChannelKey = orderKey;
                        rebuildDisplay();
                    });
            items.add("⬇ 置底此频道");
            actions.add(
                    () -> {
                        LivePreferences.reorderChannel(
                                a,
                                curGroupName,
                                group.channels,
                                channelIdx,
                                LivePreferences.ORDER_BOTTOM);
                        pendingFocusChannelKey = orderKey;
                        rebuildDisplay();
                    });
            items.add("📱 手机扫码拖动排台");
            actions.add(
                    () ->
                            TvLiveChannelDrawer.showOrderQrDialog(
                                    a,
                                    curGroupName,
                                    group.channels,
                                    TvLiveChannelDrawer.defaultGroupChannels(
                                            a, rawCatalog, curGroupName),
                                    this::rebuildDisplay));
            items.add("↺ 恢复本组默认排序");
            actions.add(
                    () -> {
                        LivePreferences.reorderChannel(
                                a,
                                curGroupName,
                                group.channels,
                                channelIdx,
                                LivePreferences.ORDER_RESET);
                        reorderMode = false;
                        reorderChannelKey = "";
                        pendingFocusChannelKey = orderKey;
                        a.toast("已恢复「" + curGroupName + "」默认排序");
                        rebuildDisplay();
                    });
        }
        final boolean canHideGroup =
                !curGroupName.isEmpty()
                        && !LivePreferences.FAVORITES_GROUP_NAME.equals(curGroupName)
                        && !LivePreferences.SEARCH_GROUP_NAME.equals(curGroupName);
        if (canHideGroup) {
            items.add("隐藏当前分组「" + curGroupName + "」");
            actions.add(() -> confirmHideGroup(curGroupName));
        }
        new AppDialog.Builder(a)
                .setTitle(channel.name)
                .setItems(
                        items.toArray(new String[0]),
                        (d, which) -> {
                            if (which >= 0 && which < actions.size()) {
                                actions.get(which).run();
                            }
                        })
                .setNegativeButton("取消", null)
                .show();
    }

    private void showStreamPickerDialog(
            final LiveCatalog.Source source, final LiveCatalog.Channel channel) {
        String[] labels = LiveController.streamLabelsFor(a, channel);
        new AppDialog.Builder(a)
                .setTitle(channel.name + " · 选择线路")
                .setItems(
                        labels,
                        (dialog, index) ->
                                LiveController.playFromCatalog(
                                        a,
                                        source,
                                        rawCatalog,
                                        channel,
                                        channel.streams.get(index),
                                        context))
                .setNegativeButton("取消", null)
                .show();
    }

    private void buildSourceRail(LinearLayout shell) {
        android.widget.HorizontalScrollView strip = new android.widget.HorizontalScrollView(a);
        strip.setHorizontalScrollBarEnabled(false);
        strip.setFocusable(false);
        strip.setTag("v17-live-source-rail");
        sourceRail = a.row();
        sourceRail.setGravity(Gravity.CENTER_VERTICAL);
        strip.addView(sourceRail);
        java.util.LinkedHashMap<String,List<Integer>> owners = new java.util.LinkedHashMap<>();
        for (int i = 0; i < sources.size(); i++) {
            String owner = sources.get(i).owner;
            List<Integer> ids = owners.get(owner);
            if (ids == null) { ids = new ArrayList<>(); owners.put(owner, ids); }
            ids.add(i);
        }
        for (java.util.Map.Entry<String,List<Integer>> entry : owners.entrySet()) {
            final List<Integer> ids = entry.getValue();
            final String name = entry.getKey();
            LinearLayout pill = headerActionPill(truncateLabel(name, 14) +
                    (ids.size() > 1 ? " · " + ids.size() + " ▾" : ""), "v17-live-owner",
                    () -> {
                        if (ids.size() == 1) { selectFeed(ids.get(0)); return; }
                        String[] labels = new String[ids.size()];
                        for (int i = 0; i < labels.length; i++)
                            labels[i] = sources.get(ids.get(i)).name;
                        new AppDialog.Builder(a).setTitle(name + " · 直播源")
                                .setSingleChoiceItems(labels, ids.indexOf(activeSourceIdx),
                                        (d, i) -> selectFeed(ids.get(i)))
                                .setNegativeButton("返回", null).show();
                    });
            pill.setContentDescription(name);
            ((TextView)pill.getChildAt(0)).setEllipsize(TextUtils.TruncateAt.END);
            ((TextView)pill.getChildAt(0)).setMaxWidth(a.dp(180));
            addHeaderPill(sourceRail, pill);
        }
        shell.addView(strip, new LinearLayout.LayoutParams(-1, a.dp(44)));
        a.gap(shell, 6);
    }

    private void selectFeed(int index) {
        if (index == activeSourceIdx) return;
        activeSourceIdx = index;
        searchQuery = "";
        rawCatalog = null;
        updateInspector(null, "");
        loadActiveSource(false);
    }

    private void onSearchActionClicked() {
        if (!searchQuery.isEmpty()) {
            searchQuery = "";
            activeGroupIdx = 0;
            activeGroupName = "";
            activePage = 0;
            reorderMode = false;
            reorderChannelKey = "";
            rebuildDisplay();
            return;
        }
        LinearLayout box = a.vertical();
        box.setPadding(a.dp(4), a.dp(6), a.dp(4), a.dp(4));
        TextView tip = a.text("支持按频道名或当前节目名称检索（可点击右侧二维码图标手机扫码输入）：", 13, MainActivity.MUTED);
        box.addView(tip);
        a.gap(box, 10);
        final EditText input = new EditText(a);
        input.setSingleLine(true);
        input.setHint("例如：CCTV / 卫视 / 4K / 体育");
        input.setTextColor(MainActivity.WHITE);
        input.setHintTextColor(0xff6b7280);
        input.setTextSize(14.5f);
        input.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
        input.setBackground(a.bg(0xff242834, 12));
        box.addView(
                TvQrInputHelper.wrap(a, input, "搜索直播频道"), new LinearLayout.LayoutParams(-1, -2));
        new AppDialog.Builder(a)
                .setTitle("搜索直播频道")
                .setView(box)
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "搜索",
                        (d, w) -> {
                            searchQuery =
                                    input.getText() == null
                                            ? ""
                                            : input.getText().toString().trim();
                            activeGroupIdx = 0;
                            activeGroupName = "";
                            activePage = 0;
                            reorderMode = false;
                            reorderChannelKey = "";
                            rebuildDisplay();
                        })
                .show();
    }

    private void confirmHideGroup(final String groupName) {
        new AppDialog.Builder(a)
                .setTitle("隐藏分组「" + groupName + "」？")
                .setMessage("隐藏后该分类下的频道将不再显示，可随时点击顶部「分组管理」恢复显示。")
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "隐藏分组",
                        (d, w) -> {
                            LivePreferences.toggleBlockedGroup(a, groupName);
                            a.toast("已隐藏分组：" + groupName);
                            activeGroupIdx = 0;
                            activeGroupName = "";
                            activePage = 0;
                            reorderMode = false;
                            reorderChannelKey = "";
                            rebuildDisplay();
                        })
                .show();
    }

    private void showGroupManagerDialog() {
        if (rawCatalog == null || rawCatalog.groups.isEmpty()) {
            a.toast("当前直播源暂无可管理的分组");
            return;
        }
        Set<String> blocked = LivePreferences.loadBlockedGroups(a);
        final String[] labels = new String[rawCatalog.groups.size()];
        for (int i = 0; i < rawCatalog.groups.size(); i++) {
            LiveCatalog.Group g = rawCatalog.groups.get(i);
            boolean isBlocked = blocked.contains(g.name);
            labels[i] =
                    (isBlocked ? "✕ [已隐藏]  " : "✓  ") + g.name + "  (" + g.channels.size() + ")";
        }
        AppDialog.Builder b =
                new AppDialog.Builder(a)
                        .setTitle("频道分组显示管理（点击切换显示/隐藏）")
                        .setItems(
                                labels,
                                (d, which) -> {
                                    String gName = rawCatalog.groups.get(which).name;
                                    boolean nowHidden =
                                            LivePreferences.toggleBlockedGroup(a, gName);
                                    a.toast(nowHidden ? "已隐藏分组：" + gName : "已恢复显示：" + gName);
                                    activeGroupIdx = 0;
                                    activeGroupName = "";
                                    activePage = 0;
                                    reorderMode = false;
                                    reorderChannelKey = "";
                                    rebuildDisplay();
                                })
                        .setNegativeButton("完成", null);
        if (!blocked.isEmpty()) {
            b.setNeutralButton(
                    "全部恢复显示",
                    (d, w) -> {
                        LivePreferences.clearBlockedGroups(a);
                        a.toast("已恢复全部直播分组");
                        activeGroupIdx = 0;
                        activeGroupName = "";
                        activePage = 0;
                        reorderMode = false;
                        reorderChannelKey = "";
                        rebuildDisplay();
                    });
        }
        b.show();
    }

    private GradientDrawable glassSurface(int fill, float radiusDp, int stroke) {
        boolean reducedTrans =
                a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        int bg = reducedTrans ? TvV17Theme.OPAQUE_SURFACE : fill;
        return TvV17Surface.rounded(bg, a.dp(radiusDp), stroke, a.dp(1));
    }

    private static String truncateLabel(String text, int max) {
        if (text == null) return "";
        String t = text.trim();
        return t.length() <= max ? t : t.substring(0, max - 1) + "…";
    }

    /** Lightweight vector broadcast-signal emblem for the Live TV empty hero state. */
    private static final class BroadcastGlyph extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF arc = new RectF();

        BroadcastGlyph(Context ctx, int color) {
            super(ctx);
            paint.setColor(color);
            paint.setStrokeCap(Paint.Cap.ROUND);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            int w = getWidth();
            int h = getHeight();
            if (w <= 0 || h <= 0) return;
            float cx = w * 0.5f;
            float cy = h * 0.54f;
            float r = Math.min(w, h) * 0.42f;

            paint.setStyle(Paint.Style.FILL);
            canvas.drawCircle(cx, cy, r * 0.16f, paint);

            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(Math.max(2.5f, r * 0.11f));
            for (float scale : new float[] {0.48f, 0.82f}) {
                float rad = r * scale;
                arc.set(cx - rad, cy - rad, cx + rad, cy + rad);
                canvas.drawArc(arc, -42f, 84f, false, paint);
                canvas.drawArc(arc, 138f, 84f, false, paint);
            }
            canvas.drawLine(cx, cy + r * 0.22f, cx, cy + r * 0.85f, paint);
            canvas.drawLine(cx - r * 0.36f, cy + r * 0.85f, cx + r * 0.36f, cy + r * 0.85f, paint);
        }
    }
}
