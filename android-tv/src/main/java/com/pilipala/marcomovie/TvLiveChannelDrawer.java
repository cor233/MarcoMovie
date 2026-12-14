// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.os.SystemClock;
import android.text.TextUtils;
import android.util.Log;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.view.animation.Interpolator;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import androidx.recyclerview.widget.RecyclerView;
import java.io.IOException;
import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** The in-player guide, sharing rows, groups, programme data, and actions with the channel page. */
final class TvLiveChannelDrawer {
    private static final String TAG = "TvLiveChannelDrawer";
    private static WeakReference<TvLiveChannelDrawer> activeDrawerRef;

    private final MainActivity a;
    private final LiveSession session;
    private final TvMenuAction.Release menuRelease = new TvMenuAction.Release();
    private final Runnable settleGroup = () -> bindChannelGroup(false);
    private final Runnable bindInspector = this::bindPendingInspector;
    private final Runnable prepareNext;
    private Dialog dialog;
    private LinearLayout panel;
    private TextView headerStatus;
    private TextView hints;
    private TvLiveGroupRail rail;
    private TvLiveChannelAdapter adapter;
    private TvLiveEpgCard epg;
    private TvLiveNumberInput numberInput;
    private TvLivePill favorite;
    private TvLivePill lines;
    private PreparedRows preparedRows;
    private int drawerWidth;
    private Interpolator slideCurve;
    private Set<String> favorites = Collections.emptySet();
    private List<LiveCatalog.Group> groups = Collections.emptyList();
    private LiveCatalog.Group boundGroup;
    private String activeGroupName = "";
    private int activeGroupIdx;
    private boolean reorderMode;
    private String reorderChannelKey = "";
    private String pendingFocusKey = "";
    private ChannelVm pendingInspector;
    private ChannelVm inspected;
    private long startedAt;
    private long windowReadyAt;
    private long rowsStartedAt;
    private long shownAt;
    private long rowsReadyAt;
    private boolean opening = true;
    private boolean logFirstFocus = true;
    private boolean changedOrder;
    private boolean closing;
    private Runnable afterClose;

    private static final class PreparedRows {
        final List<LiveCatalog.Channel> group;
        final List<LiveCatalog.Channel> order;
        final Set<String> favorites;
        final LiveEpgService.Guide guide;
        final long builtAt;
        final List<ChannelVm> rows;

        PreparedRows(List<LiveCatalog.Channel> group, List<LiveCatalog.Channel> order,
                Set<String> favorites, LiveEpgService.Guide guide) {
            this.group = group;
            this.order = order;
            this.favorites = favorites;
            this.guide = guide;
            builtAt = SystemClock.elapsedRealtime();
            rows = ChannelVm.build(group, order, favorites, guide, System.currentTimeMillis());
        }

        boolean matches(List<LiveCatalog.Channel> group, LiveSession session, Set<String> favorites) {
            return guide == session.epgGuide
                    && (guide == null || SystemClock.elapsedRealtime() - builtAt < 5000L)
                    && this.favorites.equals(favorites) && this.group.equals(group)
                    && order.equals(session.channels);
        }
    }

    private TvLiveChannelDrawer(MainActivity activity) {
        a = activity;
        session = activity.liveSession;
        prepareNext = () -> prepare(a);
    }

    static boolean isShowing() {
        TvLiveChannelDrawer active = activeDrawerRef == null ? null : activeDrawerRef.get();
        return active != null && active.dialog != null && active.dialog.isShowing();
    }

    static void clearNumber(MainActivity a) {
        TvLiveChannelDrawer active = activeDrawerRef == null ? null : activeDrawerRef.get();
        if (active != null && active.a == a && active.numberInput != null) active.numberInput.clear();
    }

    static void dismissIfShowing() {
        TvLiveChannelDrawer active = activeDrawerRef == null ? null : activeDrawerRef.get();
        if (active != null && active.dialog != null && active.dialog.isShowing()) {
            active.afterClose = null;
            active.panel.animate().cancel();
            active.dialog.dismiss();
        }
    }

    static void show(MainActivity a) {
        if (a == null || a.isFinishing() || a.liveSession == null) return;
        dismissIfShowing();
        TvLiveChannelDrawer drawer = a.preparedLiveDrawer;
        a.preparedLiveDrawer = null;
        if (drawer == null || drawer.session != a.liveSession) drawer = new TvLiveChannelDrawer(a);
        activeDrawerRef = new WeakReference<>(drawer);
        drawer.open();
    }

    static void prepareRows(MainActivity a) {
        if (a.isFinishing() || a.isDestroyed() || a.liveSession == null || !a.isTvDevice() || isShowing()) return;
        if (a.preparedLiveDrawer != null && a.preparedLiveDrawer.session == a.liveSession) return;
        TvLiveChannelDrawer drawer = new TvLiveChannelDrawer(a);
        a.preparedLiveDrawer = drawer;
        LiveCatalog.Group group = drawer.playingGroup(drawer.session.groups);
        if (group == null) return;
        List<LiveCatalog.Channel> channels = new ArrayList<>(group.channels);
        List<LiveCatalog.Channel> order = new ArrayList<>(drawer.session.channels);
        Set<String> favorites = new HashSet<>(LivePreferences.loadFavorites(a));
        LiveEpgService.Guide guide = drawer.session.epgGuide;
        a.pageWorker.submit(() -> {
            PreparedRows rows = new PreparedRows(channels, order, favorites, guide);
            a.ui.post(() -> {
                if (a.preparedLiveDrawer == drawer) drawer.preparedRows = rows;
            });
        });
    }

    static void prepare(MainActivity a) {
        if (a.isFinishing() || a.isDestroyed() || a.liveSession == null || a.current == null
                || !a.current.player || !LiveController.isLive(a) || !a.isTvDevice() || isShowing()) return;
        prepareRows(a);
        TvLiveChannelDrawer drawer = a.preparedLiveDrawer;
        if (drawer == null || drawer.dialog != null) return;
        drawer.buildWindow();
        drawer.adapter.prepareCompactRows();
    }

    private void buildWindow() {
        drawerWidth = Math.min(a.dp(620), Math.round(a.windowWidth() * .64f));
        dialog = new Dialog(a) {
            @Override
            public boolean dispatchKeyEvent(KeyEvent event) {
                if (closing) return true;
                if (numberInput.handle(session, event)) return true;
                if (event.getKeyCode() == KeyEvent.KEYCODE_BACK) {
                    if (event.getAction() == KeyEvent.ACTION_UP && !event.isCanceled()) {
                        if (reorderMode) finishReorder();
                        else close(null);
                    }
                    return true;
                }
                return super.dispatchKeyEvent(event);
            }

            @Override
            public void onWindowFocusChanged(boolean focused) {
                super.onWindowFocusChanged(focused);
                if (!focused) menuRelease.reset();
            }
        };
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(false);

        FrameLayout frame = new FrameLayout(a);
        frame.setClipChildren(false);
        frame.setClipToPadding(false);
        panel = a.vertical();
        panel.setTag("tv-live-channel-drawer");
        panel.setPadding(a.dp(16), a.dp(16), a.dp(16), a.dp(12));
        panel.setClipChildren(false);
        panel.setClipToPadding(false);
        frame.addView(panel, new FrameLayout.LayoutParams(-1, -1));
        buildHeader();
        buildColumns(drawerWidth);
        hints = a.text("", TvLiveStyle.T_CAP, TvLiveStyle.TEXT);
        hints.setGravity(Gravity.CENTER_VERTICAL);
        hints.setSingleLine();
        hints.setEllipsize(TextUtils.TruncateAt.END);
        TvLiveStyle.videoShadow(a, hints);
        panel.addView(hints, new LinearLayout.LayoutParams(-1, a.dp(28)));
        numberInput = new TvLiveNumberInput(a, this::tuneNumber);
        frame.addView(numberInput, numberInput.overlayParams());
        dialog.setContentView(frame);

        Window w = dialog.getWindow();
        if (w != null) {
            w.setBackgroundDrawable(new ColorDrawable(TvLiveStyle.ROW));
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setGravity(Gravity.TOP | Gravity.START);
            w.setWindowAnimations(0);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.width = drawerWidth;
            lp.height = WindowManager.LayoutParams.MATCH_PARENT;
            lp.flags |= WindowManager.LayoutParams.FLAG_FULLSCREEN
                    | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN;
            w.setAttributes(lp);
        }
    }

    private void open() {
        startedAt = SystemClock.elapsedRealtime();
        if (a.controlsVisible) PlaybackController.showControls(a, false);
        if (a.playbackControls != null) {
            a.playbackControls.dialogOpen = true;
            a.playbackControls.hideButtonTooltip(true);
        }
        refreshSession();
        LiveCatalog.Group group = playingGroup(groups);
        if (group != null) activeGroupName = group.name;
        if (dialog == null) buildWindow();
        panel.setBackground(TvLiveStyle.drawerBackdrop(a));
        windowReadyAt = SystemClock.elapsedRealtime();
        TvDialogFocusCoordinator.Token focusToken =
                TvDialogFocusCoordinator.captureAndRegister(a, dialog, null, null);
        dialog.setOnDismissListener(d -> {
            a.ui.removeCallbacks(settleGroup);
            a.ui.removeCallbacks(bindInspector);
            adapter.flushOrder();
            adapter.cancelPending();
            epg.releaseLogo();
            numberInput.clear();
            if (activeDrawerRef != null && activeDrawerRef.get() == this) {
                activeDrawerRef = null;
                if (a.playbackControls != null) {
                    Dialog child = a.playbackControls.activeDialog;
                    a.playbackControls.dialogOpen = child != null && child.isShowing();
                }
            }
            Runnable continuation = afterClose;
            afterClose = null;
            TvDialogFocusCoordinator.onDismiss(a, dialog, focusToken, continuation != null);
            if (continuation != null && a.liveSession == session && !a.isFinishing()) {
                continuation.run();
            }
            a.ui.post(prepareNext);
        });

        boolean reduced = FocusMotion.isReducedMotion(a);
        if (!reduced) {
            slideCurve = MotionTokens.createStandardInterpolator();
            panel.setTranslationX(-drawerWidth);
            panel.setAlpha(0f);
        }
        rowsStartedAt = SystemClock.elapsedRealtime();
        applyGroups(true);
        dialog.show();
        shownAt = SystemClock.elapsedRealtime();
        if (!reduced) {
            panel.animate().translationX(0f).alpha(1f)
                    .setDuration(TvLiveStyle.DRAWER_ENTER_MS).setInterpolator(slideCurve).start();
        }
        if (session.epgGuide == null) {
            LiveController.ensureEpgGuideAsync(a, session, () -> {
                if (!active() || activeGroup() != boundGroup) return;
                ChannelVm focused = pendingInspector != null ? pendingInspector : inspected;
                pendingFocusKey = focused == null ? "" : focused.channelOrderKey;
                renderChannelList(false);
            });
        }
    }

    private void close(Runnable next) {
        if (closing || dialog == null || !dialog.isShowing()) return;
        closing = true;
        afterClose = next;
        panel.animate().cancel();
        if (FocusMotion.isReducedMotion(a)) {
            dialog.dismiss();
            return;
        }
        panel.animate().translationX(-panel.getWidth()).alpha(0f)
                .setDuration(TvLiveStyle.DRAWER_EXIT_MS)
                .setInterpolator(MotionTokens.createAccelerateInterpolator())
                .withEndAction(dialog::dismiss).start();
    }

    private void buildHeader() {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        String source = session.source == null ? "电视直播" : session.source.name;
        if (session.source != null && LiveQualityPolicy.MERGED_SOURCE_URL.equals(session.source.url)) {
            source = "智能聚合";
        }
        TextView title = a.text("频道列表 · " + source, TvLiveStyle.T_H2, TvLiveStyle.TEXT);
        title.setTypeface(null, Typeface.BOLD);
        title.setSingleLine();
        title.setEllipsize(TextUtils.TruncateAt.END);
        TvLiveStyle.videoShadow(a, title);
        row.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));
        headerStatus = a.text("", TvLiveStyle.T_CAP, TvLiveStyle.TEXT);
        TvLiveStyle.videoShadow(a, headerStatus);
        row.addView(headerStatus, new LinearLayout.LayoutParams(-2, -2));
        TextView clock = TvPageSurface.clock(a);
        clock.setTextColor(TvLiveStyle.TEXT);
        clock.setTextSize(TvLiveStyle.T_SUB);
        clock.setTypeface(Typeface.MONOSPACE);
        TvLiveStyle.videoShadow(a, clock);
        LinearLayout.LayoutParams clockParams = new LinearLayout.LayoutParams(-2, -2);
        clockParams.leftMargin = a.dp(8);
        row.addView(clock, clockParams);
        panel.addView(row, new LinearLayout.LayoutParams(-1, a.dp(40)));
    }

    private void buildColumns(int drawerWidth) {
        LinearLayout columns = a.row();
        columns.setClipChildren(false);
        columns.setClipToPadding(false);

        rail = new TvLiveGroupRail(a, false, 0L, new TvLiveGroupRail.Listener() {
            @Override
            public void onGroup(int index, boolean enter) {
                if (enter) enterGroup(index);
                else onGroupFocused(index);
            }

            @Override
            public void onManage() {}

            @Override
            public boolean onKey(View row, int index, int key, KeyEvent event) {
                if (key == KeyEvent.KEYCODE_DPAD_LEFT) {
                    if (event.getAction() == KeyEvent.ACTION_DOWN) FocusMotion.nudgeBoundary(a, row, key);
                    return true;
                }
                if (key == KeyEvent.KEYCODE_DPAD_RIGHT && event.getAction() == KeyEvent.ACTION_DOWN) {
                    enterGroup(index);
                    return true;
                }
                return false;
            }
        });
        rail.setTag("drawer-group-rail");
        columns.addView(rail, new LinearLayout.LayoutParams(Math.min(a.dp(148), drawerWidth / 4), -1));
        columns.addView(separator(), separatorParams());

        adapter = new TvLiveChannelAdapter(a, true, new TvLiveChannelAdapter.Listener() {
            @Override
            public void onFocus(ChannelVm row, int position) {
                if (boundGroup != activeGroup()) return;
                menuRelease.reset();
                pendingInspector = row;
                a.ui.removeCallbacks(bindInspector);
                a.ui.postDelayed(bindInspector, TvLiveStyle.INSPECTOR_SETTLE_MS);
                if (logFirstFocus) {
                    logFirstFocus = false;
                    Log.d(TAG, "opened channels=" + adapter.getItemCount() + " focusMs="
                            + (SystemClock.elapsedRealtime() - startedAt)
                            + " setupMs=" + (windowReadyAt - startedAt)
                            + " showMs=" + (shownAt - rowsStartedAt)
                            + " rowsMs=" + (rowsReadyAt - rowsStartedAt));
                }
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
                if (reorderMode) finishReorder();
                else tune(session.channels.indexOf(row.channel));
            }

            @Override
            public boolean onKey(View view, ChannelVm row, int position, int key, KeyEvent event) {
                return channelKey(view, row, position, key, event);
            }

            @Override
            public void onMenu(ChannelVm row, int position) {
                if (boundGroup == activeGroup()) showMenu(row);
            }
        });
        RecyclerView list = adapter.createList();
        list.setTag("drawer-channel-list");
        columns.addView(list, new LinearLayout.LayoutParams(0, -1, 1f));
        columns.addView(separator(), separatorParams());
        columns.addView(buildProgrammeColumn(),
                new LinearLayout.LayoutParams(Math.min(a.dp(196), drawerWidth / 3), -1));

        panel.addView(columns, new LinearLayout.LayoutParams(-1, 0, 1f));
    }

    private View separator() {
        View line = new View(a);
        line.setBackgroundColor(TvLiveStyle.PANEL_HAIRLINE);
        return line;
    }

    private LinearLayout.LayoutParams separatorParams() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(1, -1);
        lp.leftMargin = a.dp(6);
        lp.rightMargin = a.dp(6);
        return lp;
    }

    private LinearLayout buildProgrammeColumn() {
        LinearLayout programme = a.vertical();
        programme.setPadding(a.dp(8), a.dp(4), 0, a.dp(4));

        TvScrollView epgScroll = new TvScrollView(a);
        epgScroll.setTag("drawer-epg-scroll");
        epgScroll.setFocusable(false);
        epgScroll.setFocusableInTouchMode(false);
        epgScroll.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        epgScroll.setVerticalScrollBarEnabled(false);
        epg = new TvLiveEpgCard(a, TvLiveEpgCard.Mode.DRAWER);
        epgScroll.addView(epg, new ScrollView.LayoutParams(-1, -2));
        programme.addView(epgScroll, new LinearLayout.LayoutParams(-1, 0, 1f));
        LinearLayout actions = a.row();
        actions.setGravity(Gravity.CENTER_VERTICAL);
        programme.addView(actions, new LinearLayout.LayoutParams(-1, a.dp(TvLiveStyle.PILL_HEIGHT)));
        favorite = new TvLivePill(a, "", TvLiveGlyphs.Icon.STAR_OUTLINE, "drawer-action-fav",
                () -> { if (inspected != null) toggleFavorite(inspected); });
        lines = new TvLivePill(a, "线路", TvLiveGlyphs.Icon.SIGNAL, "drawer-action-stream",
                this::chooseLines);
        TvLiveStyle.videoShadow(a, lines.label);
        actions.addView(favorite, new LinearLayout.LayoutParams(-2, -1));
        LinearLayout.LayoutParams lineParams = new LinearLayout.LayoutParams(0, -1, 1f);
        lineParams.leftMargin = a.dp(4);
        actions.addView(lines, lineParams);
        favorite.setOnKeyListener((view, key, event) -> {
            if (key != KeyEvent.KEYCODE_DPAD_LEFT || event.getAction() != KeyEvent.ACTION_DOWN) return false;
            int pos = inspected == null ? 0 : adapter.indexForKey(inspected.channelOrderKey);
            adapter.focusChannel(Math.max(0, pos), false);
            return true;
        });
        bindInspector(null);
        return programme;
    }

    private boolean active() {
        return !closing && dialog != null
                && (dialog.isShowing()
                        || (opening && activeDrawerRef != null && activeDrawerRef.get() == this))
                && !a.isFinishing() && a.liveSession == session;
    }

    private LiveCatalog.Channel currentPlayingChannel() {
        return session.index >= 0 && session.index < session.channels.size()
                ? session.channels.get(session.index) : null;
    }

    private LiveCatalog.Group playingGroup(List<LiveCatalog.Group> candidates) {
        LiveCatalog.Channel current = currentPlayingChannel();
        if (current != null) {
            for (LiveCatalog.Group group : candidates) {
                if (group.channels.contains(current)) return group;
            }
        }
        return candidates.isEmpty() ? null : candidates.get(0);
    }

    private LiveCatalog.Group activeGroup() {
        return activeGroupIdx >= 0 && activeGroupIdx < groups.size() ? groups.get(activeGroupIdx) : null;
    }

    private void refreshSession() {
        if (adapter != null) adapter.flushOrder();
        favorites = LivePreferences.loadFavorites(a);
        session.refresh(favorites, LivePreferences.loadBlockedGroups(a), LivePreferences.loadGroupOrders(a));
        groups = session.groups;
    }

    private void applyGroups(boolean moveFocus) {
        activeGroupIdx = TvV17LiveScreen.resolveActiveGroupIndex(groups, activeGroupName, activeGroupIdx);
        LiveCatalog.Group group = activeGroup();
        activeGroupName = group == null ? "" : group.name;
        if (reorderMode && (!TvLiveChannelActions.canReorder(group)
                || !LivePreferences.assignGroupChannelKeys(group.channels).contains(reorderChannelKey))) {
            reorderMode = false;
            reorderChannelKey = "";
        }
        rail.submitGroups(groups, activeGroupIdx);
        syncReorderUi();
        renderChannelList(moveFocus);
    }

    private void refreshKeeping(String key) {
        pendingFocusKey = key;
        refreshSession();
        applyGroups(adapter.hasListFocus());
    }

    private void syncReorderUi() {
        headerStatus.setText("共 " + session.channels.size() + " 台");
        hints.setText(reorderMode ? "上下键 移动频道    OK 或返回 完成排台"
                : "OK 播放    左键 分组    右键 节目    菜单 更多    收藏键 收藏");
    }

    private void onGroupFocused(int index) {
        if (opening) return;
        selectGroup(index);
        renderChannelList(false);
    }

    private void enterGroup(int index) {
        opening = false;
        selectGroup(index);
        renderChannelList(true);
    }

    private void selectGroup(int index) {
        if (index < 0 || index >= groups.size() || index == activeGroupIdx) return;
        activeGroupIdx = index;
        activeGroupName = groups.get(index).name;
        pendingFocusKey = "";
        reorderMode = false;
        reorderChannelKey = "";
        rail.setActive(index);
        syncReorderUi();
    }

    private void renderChannelList(boolean moveFocus) {
        a.ui.removeCallbacks(settleGroup);
        if (moveFocus) bindChannelGroup(true);
        else a.ui.postDelayed(settleGroup, TvLiveStyle.GROUP_SETTLE_MS);
    }

    private void bindChannelGroup(boolean moveFocus) {
        if (!active()) return;
        LiveCatalog.Group group = activeGroup();
        boolean sameGroup = group == boundGroup;
        String key = !pendingFocusKey.isEmpty() ? pendingFocusKey
                : sameGroup && inspected != null ? inspected.channelOrderKey : "";
        pendingFocusKey = "";
        a.ui.removeCallbacks(bindInspector);
        pendingInspector = null;
        if (!sameGroup && moveFocus) bindInspector(null);

        LiveCatalog.Channel playing = currentPlayingChannel();
        List<LiveCatalog.Channel> rows = group == null ? Collections.emptyList() : group.channels;
        adapter.setReorderKey(reorderChannelKey);
        Runnable onBound = () -> {
            if (!active() || activeGroup() != group) return;
            rowsReadyAt = SystemClock.elapsedRealtime();
            boundGroup = group;
            boolean centerFirst = opening;
            opening = false;
            int target = adapter.indexForKey(key);
            if (target < 0) target = adapter.indexForChannel(playing);
            target = Math.max(0, target);
            bindInspector(adapter.rowAt(target));
            if (moveFocus) {
                if (adapter.getItemCount() > 0) adapter.focusChannel(target, centerFirst);
                else {
                    rail.focusActive();
                }
            }
        };
        PreparedRows ready = preparedRows;
        preparedRows = null;
        if (opening && ready != null && ready.matches(rows, session, favorites)) {
            adapter.submitPrepared(ready.rows, playing, session.epgGuide, onBound);
        } else {
            adapter.submit(rows, session.channels, favorites, session.epgGuide, playing, false, onBound);
        }
    }

    private void bindPendingInspector() {
        if (active() && boundGroup == activeGroup()) bindInspector(pendingInspector);
    }

    private void bindInspector(ChannelVm row) {
        inspected = row;
        epg.bind(row);
        boolean isFavorite = row != null && row.favorite;
        favorite.setAvailable(row != null);
        favorite.setIcon(isFavorite ? TvLiveGlyphs.Icon.STAR : TvLiveGlyphs.Icon.STAR_OUTLINE);
        favorite.setContentDescription(isFavorite ? "取消收藏" : "收藏频道");
        lines.setAvailable(row != null && row.channel == currentPlayingChannel()
                && LiveController.liveQualityChoices(a.playbackControls).length() > 1);
    }

    private boolean channelKey(View view, ChannelVm row, int position, int key, KeyEvent event) {
        if (boundGroup != activeGroup()) return true;
        if (key == KeyEvent.KEYCODE_MENU) {
            if (menuRelease.key(event.getAction(), event.getRepeatCount(), event.getDownTime(),
                    event.isCanceled())) showMenu(row);
            return true;
        }
        menuRelease.reset();
        if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
        if (key == KeyEvent.KEYCODE_BOOKMARK || key == KeyEvent.KEYCODE_PROG_YELLOW
                || key == KeyEvent.KEYCODE_STAR) {
            if (event.getRepeatCount() == 0) toggleFavorite(row);
            return true;
        }
        if (reorderMode) {
            if (key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN) {
                moveOrderedChannel(view, position, key);
                return true;
            }
            if (key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT) return true;
        }
        if (key == KeyEvent.KEYCODE_DPAD_LEFT) {
            rail.focusActive();
            return true;
        }
        if (key == KeyEvent.KEYCODE_DPAD_RIGHT) {
            a.ui.removeCallbacks(bindInspector);
            pendingInspector = null;
            bindInspector(row);
            favorite.requestFocus();
            return true;
        }
        if ((position == 0 && key == KeyEvent.KEYCODE_DPAD_UP)
                || (position == adapter.getItemCount() - 1 && key == KeyEvent.KEYCODE_DPAD_DOWN)) {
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

    private void finishReorder() {
        String key = reorderChannelKey;
        reorderMode = false;
        reorderChannelKey = "";
        adapter.setReorderKey("");
        if (changedOrder) {
            changedOrder = false;
            refreshKeeping(key);
            return;
        }
        syncReorderUi();
    }

    private void toggleReorder(ChannelVm row) {
        if (reorderMode) {
            finishReorder();
            return;
        }
        if (!TvLiveChannelActions.canReorder(activeGroup())) return;
        reorderMode = true;
        reorderChannelKey = row.channelOrderKey;
        adapter.setReorderKey(reorderChannelKey);
        syncReorderUi();
        adapter.focusChannel(adapter.indexForKey(reorderChannelKey), false);
    }

    private void showMenu(ChannelVm row) {
        adapter.flushOrder();
        LiveCatalog.Group group = activeGroup();
        if (group == null) return;
        Runnable refresh = () -> refreshKeeping(row.channelOrderKey);
        TvLiveChannelActions.showMenu(a, session.catalog, group, row, group.channels.indexOf(row.channel),
                reorderMode, true, refresh, () -> toggleReorder(row), () -> {
                    finishReorder();
                    refresh.run();
                }, row.channel == currentPlayingChannel() ? this::chooseLines : null, null);
    }

    private void toggleFavorite(ChannelVm row) {
        TvLiveChannelActions.toggleFavorite(a, row.channel);
        refreshKeeping(row.channelOrderKey);
    }

    private void chooseLines() {
        if (inspected != null && inspected.channel == currentPlayingChannel()
                && LiveController.liveQualityChoices(a.playbackControls).length() > 1) {
            close(() -> LiveController.chooseLiveStream(a));
        }
    }

    private void tuneNumber(LiveSession owner, int index) {
        if (owner == session && active() && dialog.getWindow().getDecorView().hasWindowFocus()
                && TvDialogFocusCoordinator.peekTopShowingDialog(a, dialog) == null) tune(index);
    }

    private void tune(int index) {
        if (!active() || index < 0 || index >= session.channels.size()) return;
        close(() -> {
            if (session.index != index) LiveController.tuneLive(a, index, LiveController.AUTO_QUALITY);
        });
    }

    static int channelMonogramBgColor(String channelName) {
        return TvLiveStyle.channelMonogramBgColor(channelName);
    }

    static void bindChannelLogo(
            final MainActivity a,
            final ImageView logoView,
            final TextView monoView,
            final String logoUrl) {
        if (logoView == null) return;
        String cleanUrl = logoUrl == null ? "" : logoUrl.trim();
        logoView.setImageDrawable(null);
        logoView.setVisibility(View.GONE);
        if (monoView != null) monoView.setVisibility(View.VISIBLE);
        if (a == null || cleanUrl.isEmpty()) {
            if (a != null) ImageLoader.unbindBitmapTarget(a, logoView);
            return;
        }
        final int expectedTicket = a.generation;
        ImageLoader.loadTransparentArtworkBitmap(
                a,
                cleanUrl,
                a.dp(72),
                a.dp(72),
                expectedTicket,
                0,
                logoView,
                bmp -> {
                    if (a.isFinishing()
                            || a.generation != expectedTicket
                            || bmp == null
                            || bmp.isRecycled()
                            || bmp.getWidth() <= 0
                            || bmp.getHeight() <= 0) {
                        return;
                    }
                    logoView.setImageBitmap(bmp);
                    logoView.setVisibility(View.VISIBLE);
                    if (monoView != null) {
                        monoView.setVisibility(View.GONE);
                    }
                });
    }

    static String formatRecentTimeSlotEpg(
            LiveEpgService.Program nowProg,
            LiveEpgService.Program nextProg,
            String inlineEpg,
            String inlineNextEpg) {
        if (nowProg != null && !nowProg.title.isEmpty()) {
            String range = nowProg.timeRangeLabel();
            return range.isEmpty() ? nowProg.title : (range + " " + nowProg.title);
        }
        if (nextProg != null && !nextProg.title.isEmpty()) {
            String range = nextProg.timeRangeLabel();
            return range.isEmpty()
                    ? ("即将 " + nextProg.title)
                    : ("即将 " + range + " " + nextProg.title);
        }
        if (inlineEpg != null && !inlineEpg.trim().isEmpty()) {
            return inlineEpg.trim();
        }
        if (inlineNextEpg != null && !inlineNextEpg.trim().isEmpty()) {
            return "即将 " + inlineNextEpg.trim();
        }
        return "";
    }

    static List<LiveCatalog.Channel> defaultGroupChannels(
            MainActivity a, LiveCatalog.Catalog rawCatalog, String groupName) {
        return defaultGroupChannels(a, rawCatalog, groupName, false);
    }

    static List<LiveCatalog.Channel> defaultGroupChannels(
            MainActivity a,
            LiveCatalog.Catalog rawCatalog,
            String groupName,
            boolean playableOnly) {
        if (rawCatalog == null || groupName == null || groupName.trim().isEmpty()) {
            return null;
        }
        List<LiveCatalog.Group> defaults =
                LivePreferences.buildDisplayGroups(
                        rawCatalog,
                        LivePreferences.loadFavorites(a),
                        LivePreferences.loadBlockedGroups(a),
                        "",
                        java.util.Collections.emptyMap());
        for (LiveCatalog.Group g : defaults) {
            if (g != null && groupName.equals(g.name)) {
                if (!playableOnly) {
                    return g.channels;
                }
                List<LiveCatalog.Channel> filtered = new ArrayList<>();
                for (LiveCatalog.Channel ch : g.channels) {
                    if (ch != null && ch.streams != null && !ch.streams.isEmpty()) {
                        filtered.add(ch);
                    }
                }
                return filtered;
            }
        }
        return null;
    }

    static void showOrderQrDialog(
            MainActivity a, String groupName, List<LiveCatalog.Channel> channels,
            Runnable onChanged) {
        showOrderQrDialog(a, groupName, channels,
                defaultGroupChannels(a, a != null && a.liveSession != null ? a.liveSession.catalog : null,
                        groupName),
                onChanged);
    }

    static void showOrderQrDialog(
            MainActivity a, String groupName, List<LiveCatalog.Channel> channels,
            List<LiveCatalog.Channel> defaultChannels, Runnable onChanged) {
        TvLiveOrderDialog.show(a, groupName, channels, defaultChannels, onChanged);
    }

    /** Keeps the drawer's static server API while hosting the LAN implementation separately. */
    static final class LiveOrderServer extends com.pilipala.marcomovie.LiveOrderServer {
        static final long TTL_MS = com.pilipala.marcomovie.LiveOrderServer.TTL_MS;

        interface Listener extends com.pilipala.marcomovie.LiveOrderServer.Listener {}

        LiveOrderServer(String lanHost, String groupName, List<LiveCatalog.Channel> channels,
                Listener listener) throws IOException {
            super(lanHost, groupName, channels, listener);
        }

        LiveOrderServer(String lanHost, String groupName, List<LiveCatalog.Channel> channels,
                List<LiveCatalog.Channel> defaults, Listener listener) throws IOException {
            super(lanHost, groupName, channels, defaults, listener);
        }
    }
}
