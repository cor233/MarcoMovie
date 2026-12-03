// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.view.animation.DecelerateInterpolator;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.ref.WeakReference;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * In-player translucent 3-column Live TV channel drawer invoked via {@code OK} / {@code DPAD_LEFT}
 * (or playback toolbar channel button) without interrupting live playback. Supports instant one-key
 * favorites, live DPAD {@code UP/DOWN} channel reordering, inline EPG progress bars, and LAN phone
 * QR channel drag-and-drop ordering via {@link LiveOrderServer}.
 */
final class TvLiveChannelDrawer {
    private static WeakReference<TvLiveChannelDrawer> activeDrawerRef;

    private final MainActivity a;
    private Dialog dialog;
    private LinearLayout shell;
    private TextView headerStatusView;
    private TextView keyHintsView;
    private LinearLayout groupRail;
    private TvScrollView channelScroll;
    private LinearLayout channelList;
    private TextView epgMonoView;
    private ImageView epgLogoView;
    private TextView epgChannelTitleView;
    private TextView epgFavBadgeView;
    private TextView epgNowLabelView;
    private TextView epgNowTitleView;
    private View epgProgressTrack;
    private View epgProgressFill;
    private TextView epgNextLabelView;
    private TextView epgNextTitleView;
    private TextView epgStreamsMetaView;
    private LinearLayout favActionBtn;
    private TextView favActionLabel;
    private LinearLayout reorderActionBtn;
    private TextView reorderActionLabel;
    private LinearLayout qrOrderActionBtn;
    private LinearLayout streamActionBtn;

    private List<LiveCatalog.Group> groups = new ArrayList<>();
    private Map<LiveCatalog.Channel, Integer> globalChannelNumbers = new IdentityHashMap<>();
    private String activeGroupName = "";
    private int activeGroupIdx;
    private String pendingFocusChannelKey = "";
    private boolean reorderMode;
    private String reorderChannelKey = "";
    private LiveCatalog.Channel inspectedChannel;
    private String inspectedChannelOrderKey = "";
    private View activeGroupButton;
    private View firstChannelFocusView;
    private View lastFocusedChannelView;
    private int renderBatchSerial;

    private TvLiveChannelDrawer(MainActivity activity) {
        this.a = activity;
    }

    static boolean isShowing() {
        TvLiveChannelDrawer active = activeDrawerRef == null ? null : activeDrawerRef.get();
        return active != null && active.dialog != null && active.dialog.isShowing();
    }

    static void dismissIfShowing() {
        TvLiveChannelDrawer active = activeDrawerRef == null ? null : activeDrawerRef.get();
        if (active != null && active.dialog != null && active.dialog.isShowing()) {
            active.dialog.dismiss();
        }
    }

    static void show(MainActivity a) {
        if (a == null || a.isFinishing() || a.liveSession == null) return;
        dismissIfShowing();
        TvLiveChannelDrawer drawer = new TvLiveChannelDrawer(a);
        activeDrawerRef = new WeakReference<>(drawer);
        drawer.open();
    }

    private void open() {
        if (a.controlsVisible) {
            PlaybackController.showControls(a, false);
        }
        if (a.playbackControls != null) {
            a.playbackControls.dialogOpen = true;
            a.playbackControls.hideButtonTooltip(true);
        }

        LivePreferences.refreshSession(a, a.liveSession);
        LiveCatalog.Channel currentPlaying = currentPlayingChannel();
        if (currentPlaying != null) {
            List<LiveCatalog.Group> initialGroups = a.liveSession.groups;
            for (LiveCatalog.Group g : initialGroups) {
                if (g.channels.contains(currentPlaying)) {
                    activeGroupName = g.name;
                    break;
                }
            }
            List<LiveCatalog.Group> cur = initialGroups;
            for (LiveCatalog.Group g : cur) {
                if (activeGroupName.equals(g.name)) {
                    int idx = g.channels.indexOf(currentPlaying);
                    if (idx >= 0) {
                        pendingFocusChannelKey =
                                LivePreferences.channelOrderKeyAt(g.channels, idx);
                    }
                    break;
                }
            }
        }

        dialog =
                new Dialog(a) {
                    @Override
                    public boolean dispatchKeyEvent(KeyEvent event) {
                        if (event.getKeyCode() == KeyEvent.KEYCODE_BACK) {
                            if (reorderMode) {
                                if (event.getAction() == KeyEvent.ACTION_UP
                                        && !event.isCanceled()) {
                                    reorderMode = false;
                                    reorderChannelKey = "";
                                    pendingFocusChannelKey = inspectedChannelOrderKey;
                                    rebuildAndRender();
                                }
                                return true;
                            }
                            if (event.getAction() == KeyEvent.ACTION_UP && !event.isCanceled()) {
                                dismiss();
                            }
                            return true;
                        }
                        return super.dispatchKeyEvent(event);
                    }
                };
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);

        boolean reducedTrans =
                a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        int drawerW = Math.min(a.dp(668), Math.round(a.windowWidth() * 0.70f));

        FrameLayout outer = new FrameLayout(a);
        outer.setClipChildren(false);
        outer.setClipToPadding(false);

        LinearLayout container = a.row();
        container.setTag("tv-live-channel-drawer");
        if (reducedTrans) {
            container.setBackground(
                    new GradientDrawable(
                            GradientDrawable.Orientation.LEFT_RIGHT,
                            new int[] {0xd8080c14, 0xc20a101a, 0x900b121e, 0x000b121e}));
        } else {
            // Pure frameless translucent fade: dissolves smoothly into unobstructed live video
            GradientDrawable glassBg =
                    new GradientDrawable(
                            GradientDrawable.Orientation.LEFT_RIGHT,
                            new int[] {
                                0x8e04070e,
                                0x72060b16,
                                0x4e080f1d,
                                0x240a1222,
                                0x000a1222
                            });
            container.setBackground(glassBg);
        }
        container.setClipChildren(false);
        container.setClipToPadding(false);

        shell = a.vertical();
        shell.setPadding(a.dp(20), a.dp(18), a.dp(44), a.dp(14));
        shell.setClipChildren(false);
        shell.setClipToPadding(false);
        buildDrawerHeader();
        a.gap(shell, 12);
        buildThreeColumns();
        a.gap(shell, 10);
        buildKeyHintsFooter();

        container.addView(shell, new LinearLayout.LayoutParams(0, -1, 1f));

        outer.addView(container, new FrameLayout.LayoutParams(drawerW, -1, Gravity.START));
        dialog.setContentView(outer);

        Window w = dialog.getWindow();
        if (w != null) {
            w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setGravity(Gravity.TOP | Gravity.START);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.width = drawerW;
            lp.height = WindowManager.LayoutParams.MATCH_PARENT;
            lp.flags |=
                    WindowManager.LayoutParams.FLAG_FULLSCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN;
            w.setAttributes(lp);
        }

        final TvDialogFocusCoordinator.Token focusToken =
                TvDialogFocusCoordinator.captureAndRegister(a, dialog, null, null);
        dialog.setOnDismissListener(
                d -> {
                    activeDrawerRef = null;
                    if (a.playbackControls != null) {
                        boolean otherOpen =
                                a.playbackControls.activeDialog != null
                                        && a.playbackControls.activeDialog.isShowing();
                        a.playbackControls.dialogOpen = otherOpen;
                    }
                    TvDialogFocusCoordinator.onDismiss(a, dialog, focusToken, false);
                });

        rebuildAndRender();
        if (a.liveSession != null && a.liveSession.epgGuide == null) {
            LiveController.ensureEpgGuideAsync(
                    a,
                    a.liveSession,
                    () -> {
                        if (dialog != null && dialog.isShowing()) {
                            pendingFocusChannelKey = inspectedChannelOrderKey;
                            rebuildAndRender();
                        }
                    });
        }

        if (!a.reduced) {
            container.setTranslationX(-drawerW);
            container.animate()
                    .translationX(0f)
                    .setDuration(160L)
                    .setInterpolator(new DecelerateInterpolator())
                    .start();
        }
        dialog.show();
        final View initialFocus = lastFocusedChannelView != null ? lastFocusedChannelView : firstChannelFocusView;
        if (initialFocus != null) {
            a.ui.postDelayed(
                    () -> {
                        if (dialog != null && dialog.isShowing() && initialFocus.isAttachedToWindow()) {
                            if (channelScroll != null && initialFocus != firstChannelFocusView) {
                                int viewH = channelScroll.getHeight();
                                int scrollY =
                                        Math.max(
                                                0,
                                                initialFocus.getTop()
                                                        - Math.max(a.dp(72), viewH / 3));
                                channelScroll.scrollTo(0, scrollY);
                            }
                            initialFocus.requestFocus();
                        }
                    },
                    40L);
        }
    }

    private LiveCatalog.Channel currentPlayingChannel() {
        if (a.liveSession == null) return null;
        int idx = a.liveSession.index;
        if (idx >= 0 && idx < a.liveSession.channels.size()) {
            return a.liveSession.channels.get(idx);
        }
        return null;
    }

    private void buildDrawerHeader() {
        LinearLayout header = a.row();
        header.setGravity(Gravity.CENTER_VERTICAL);
        String srcName =
                a.liveSession != null && a.liveSession.source != null
                        ? a.liveSession.source.name
                        : "电视直播";
        TextView title = a.text("频道列表 · " + srcName, 17f, Color.WHITE);
        title.setTypeface(null, Typeface.BOLD);
        title.setSingleLine(true);
        title.setEllipsize(TextUtils.TruncateAt.END);
        UiCompat.setShadowLayer(title, a.dp(3), 0, a.dp(1), 0xb8000000);
        header.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));

        headerStatusView = a.text("", 11.5f, 0xd8d8e6f8);
        headerStatusView.setSingleLine(true);
        headerStatusView.setPadding(a.dp(6), a.dp(2), a.dp(4), a.dp(2));
        UiCompat.setShadowLayer(headerStatusView, a.dp(2), 0, a.dp(1), 0xaa000000);
        header.addView(headerStatusView, new LinearLayout.LayoutParams(-2, -2));
        shell.addView(header, new LinearLayout.LayoutParams(-1, -2));
    }

    private View buildSoftVerticalHairline() {
        View line = new View(a);
        line.setBackground(
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {0x00ffffff, 0x22ffffff, 0x1affffff, 0x00ffffff}));
        return line;
    }

    private GradientDrawable auroraFocusRibbon(float radiusDp, int accentArgb) {
        int leftGlow = (accentArgb & 0x00ffffff) | 0x4c000000;
        int midGlow = (accentArgb & 0x00ffffff) | 0x26000000;
        int tailGlow = (accentArgb & 0x00ffffff) | 0x0a000000;
        // Pure borderless directional aurora light-beam (zero 4-sided rectangle box)
        GradientDrawable d =
                new GradientDrawable(
                        GradientDrawable.Orientation.LEFT_RIGHT,
                        new int[] {leftGlow, midGlow, tailGlow, 0x00000000});
        d.setCornerRadius(a.dp(radiusDp));
        return d;
    }

    private GradientDrawable playingIdleWash(float radiusDp) {
        GradientDrawable d =
                new GradientDrawable(
                        GradientDrawable.Orientation.LEFT_RIGHT,
                        new int[] {0x2234d399, 0x0c34d399, 0x0034d399});
        d.setCornerRadius(a.dp(radiusDp));
        return d;
    }

    private void buildThreeColumns() {
        LinearLayout cols = a.row();
        cols.setGravity(Gravity.TOP);
        cols.setClipChildren(false);
        cols.setClipToPadding(false);

        // Col 1: Frameless Group Rail
        TvScrollView groupScroll = new TvScrollView(a);
        groupScroll.setVerticalScrollBarEnabled(false);
        groupScroll.setClipChildren(false);
        groupScroll.setClipToPadding(false);
        groupRail = a.vertical();
        groupRail.setTag("drawer-group-rail");
        groupRail.setClipChildren(false);
        groupRail.setClipToPadding(false);
        groupRail.setPadding(a.dp(2), a.dp(2), a.dp(4), a.dp(8));
        groupScroll.addView(groupRail, new ScrollView.LayoutParams(-1, -2));
        LinearLayout.LayoutParams col1Lp = new LinearLayout.LayoutParams(a.dp(132), -1);
        col1Lp.rightMargin = a.dp(6);
        cols.addView(groupScroll, col1Lp);

        LinearLayout.LayoutParams h1Lp = new LinearLayout.LayoutParams(Math.max(1, a.dp(1)), -1);
        h1Lp.rightMargin = a.dp(8);
        cols.addView(buildSoftVerticalHairline(), h1Lp);

        // Col 2: Frameless Channel List
        channelScroll = new TvScrollView(a);
        channelScroll.setVerticalScrollBarEnabled(false);
        channelScroll.setClipChildren(false);
        channelScroll.setClipToPadding(false);
        channelList = a.vertical();
        channelList.setTag("drawer-channel-list");
        channelList.setClipChildren(false);
        channelList.setClipToPadding(false);
        channelList.setPadding(a.dp(2), a.dp(2), a.dp(6), a.dp(8));
        channelScroll.addView(channelList, new ScrollView.LayoutParams(-1, -2));
        LinearLayout.LayoutParams col2Lp = new LinearLayout.LayoutParams(0, -1, 1f);
        col2Lp.rightMargin = a.dp(8);
        cols.addView(channelScroll, col2Lp);

        LinearLayout.LayoutParams h2Lp = new LinearLayout.LayoutParams(Math.max(1, a.dp(1)), -1);
        h2Lp.rightMargin = a.dp(10);
        cols.addView(buildSoftVerticalHairline(), h2Lp);

        // Col 3: Frameless Live EPG + Quick Actions
        LinearLayout infoCol = buildEpgAndActionsPanel();
        cols.addView(infoCol, new LinearLayout.LayoutParams(a.dp(166), -1));

        shell.addView(cols, new LinearLayout.LayoutParams(-1, 0, 1f));
    }

    private LinearLayout buildEpgAndActionsPanel() {
        LinearLayout panel = a.vertical();
        panel.setTag("drawer-epg-panel");
        panel.setPadding(a.dp(4), a.dp(6), a.dp(4), a.dp(4));
        panel.setBackground(null);
        panel.setClipChildren(false);
        panel.setClipToPadding(false);

        TvScrollView epgScroll = new TvScrollView(a);
        epgScroll.setTag("drawer-epg-scroll");
        epgScroll.setFocusable(false);
        epgScroll.setFocusableInTouchMode(false);
        epgScroll.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        epgScroll.setVerticalScrollBarEnabled(false);
        LinearLayout epgBody = a.vertical();

        LinearLayout top = a.row();
        top.setGravity(Gravity.CENTER_VERTICAL);
        FrameLayout logoBox = new FrameLayout(a);
        logoBox.setBackground(TvV17Surface.rounded(0x22ffffff, a.dp(10), 0, 0));
        epgMonoView = a.text("TV", 13f, 0xffd0e2ff);
        epgMonoView.setTypeface(null, Typeface.BOLD);
        epgMonoView.setGravity(Gravity.CENTER);
        logoBox.addView(epgMonoView, new FrameLayout.LayoutParams(-1, -1));
        epgLogoView = new ImageView(a);
        epgLogoView.setScaleType(ImageView.ScaleType.FIT_CENTER);
        epgLogoView.setPadding(a.dp(3), a.dp(3), a.dp(3), a.dp(3));
        logoBox.addView(epgLogoView, new FrameLayout.LayoutParams(-1, -1));
        LinearLayout.LayoutParams lLp = new LinearLayout.LayoutParams(a.dp(36), a.dp(36));
        lLp.rightMargin = a.dp(8);
        top.addView(logoBox, lLp);

        LinearLayout titleCol = a.vertical();
        epgFavBadgeView = a.text("★ 已收藏", 10f, 0xfffbbf24);
        epgFavBadgeView.setTypeface(null, Typeface.BOLD);
        epgFavBadgeView.setVisibility(View.GONE);
        titleCol.addView(epgFavBadgeView);
        epgChannelTitleView = a.text("选择频道", 14f, Color.WHITE);
        epgChannelTitleView.setTypeface(null, Typeface.BOLD);
        epgChannelTitleView.setMaxLines(2);
        epgChannelTitleView.setEllipsize(TextUtils.TruncateAt.END);
        UiCompat.setShadowLayer(epgChannelTitleView, a.dp(2.5f), 0, a.dp(1), 0xb8000000);
        titleCol.addView(epgChannelTitleView);
        top.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));
        epgBody.addView(top, new LinearLayout.LayoutParams(-1, -2));

        a.gap(epgBody, 8);
        epgNowLabelView = a.text("正在播出", 11f, 0xff7dd3fc);
        epgNowLabelView.setTypeface(null, Typeface.BOLD);
        UiCompat.setShadowLayer(epgNowLabelView, a.dp(2), 0, a.dp(1), 0xaa000000);
        epgBody.addView(epgNowLabelView);

        epgNowTitleView = a.text("暂无实时节目单", 12.5f, 0xf0ffffff);
        epgNowTitleView.setMaxLines(2);
        epgNowTitleView.setEllipsize(TextUtils.TruncateAt.END);
        epgNowTitleView.setPadding(0, a.dp(2), 0, a.dp(5));
        UiCompat.setShadowLayer(epgNowTitleView, a.dp(2), 0, a.dp(1), 0xb0000000);
        epgBody.addView(epgNowTitleView);

        FrameLayout track = new FrameLayout(a);
        epgProgressTrack = track;
        track.setBackground(TvV17Surface.rounded(0x28ffffff, a.dp(999), 0, 0));
        epgProgressFill = new View(a);
        epgProgressFill.setBackground(TvV17Surface.rounded(0xfff5f5f7, a.dp(999), 0, 0));
        track.addView(epgProgressFill, new FrameLayout.LayoutParams(0, -1));
        track.setVisibility(View.GONE);
        LinearLayout.LayoutParams trLp = new LinearLayout.LayoutParams(-1, a.dp(3.5f));
        trLp.bottomMargin = a.dp(6);
        epgBody.addView(track, trLp);

        epgNextLabelView = a.text("即将播出", 10.5f, TvV17Theme.MUTED);
        epgNextLabelView.setVisibility(View.GONE);
        epgBody.addView(epgNextLabelView);

        epgNextTitleView = a.text("", 11.5f, 0xd4ebebf5);
        epgNextTitleView.setMaxLines(2);
        epgNextTitleView.setEllipsize(TextUtils.TruncateAt.END);
        epgNextTitleView.setPadding(0, a.dp(2), 0, a.dp(5));
        epgNextTitleView.setVisibility(View.GONE);
        epgBody.addView(epgNextTitleView);

        epgStreamsMetaView = a.text("", 11f, 0xff9fb0cc);
        epgStreamsMetaView.setSingleLine(true);
        epgStreamsMetaView.setEllipsize(TextUtils.TruncateAt.END);
        epgBody.addView(epgStreamsMetaView);

        epgScroll.addView(epgBody, new ScrollView.LayoutParams(-1, -2));
        LinearLayout.LayoutParams epgScrollLp = new LinearLayout.LayoutParams(-1, 0, 1f);
        epgScrollLp.bottomMargin = a.dp(4);
        panel.addView(epgScroll, epgScrollLp);

        favActionBtn =
                buildPanelActionButton(
                        "☆ 收藏频道",
                        "drawer-action-fav",
                        () -> {
                            if (inspectedChannel == null) return;
                            boolean nowFav = LivePreferences.toggleFavorite(a, inspectedChannel);
                            a.toast(
                                    nowFav
                                            ? "★ 已收藏：" + inspectedChannel.name
                                            : "已取消收藏：" + inspectedChannel.name);
                            pendingFocusChannelKey = inspectedChannelOrderKey;
                            rebuildAndRender();
                        });
        favActionLabel = (TextView) favActionBtn.getChildAt(1);
        addPanelButton(panel, favActionBtn);

        reorderActionBtn =
                buildPanelActionButton(
                        "↕ 上下键排台",
                        "drawer-action-reorder",
                        () -> {
                            if (groups.isEmpty() || activeGroupIdx < 0 || activeGroupIdx >= groups.size()) {
                                return;
                            }
                            reorderMode = !reorderMode;
                            reorderChannelKey = reorderMode ? inspectedChannelOrderKey : "";
                            pendingFocusChannelKey = inspectedChannelOrderKey;
                            rebuildAndRender();
                        });
        reorderActionLabel = (TextView) reorderActionBtn.getChildAt(1);
        addPanelButton(panel, reorderActionBtn);

        qrOrderActionBtn =
                buildPanelActionButton(
                        "📱 扫码拖动排台",
                        "drawer-action-qr-order",
                        () -> {
                            if (groups.isEmpty() || activeGroupIdx < 0 || activeGroupIdx >= groups.size()) {
                                return;
                            }
                            LiveCatalog.Group g = groups.get(activeGroupIdx);
                            showOrderQrDialog(
                                    a,
                                    g.name,
                                    g.channels,
                                    defaultGroupChannels(
                                            a,
                                            a.liveSession != null ? a.liveSession.catalog : null,
                                            g.name,
                                            true),
                                    () -> {
                                        pendingFocusChannelKey = inspectedChannelOrderKey;
                                        rebuildAndRender();
                                    });
                        });
        addPanelButton(panel, qrOrderActionBtn);

        streamActionBtn =
                buildPanelActionButton(
                        "📺 切换线路",
                        "drawer-action-stream",
                        () -> {
                            if (dialog != null && dialog.isShowing()) dialog.dismiss();
                            LiveController.chooseLiveStream(a);
                        });
        streamActionBtn.setVisibility(View.GONE);
        addPanelButton(panel, streamActionBtn);
        return panel;
    }

    private void addPanelButton(LinearLayout panel, View btn) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(30));
        lp.topMargin = a.dp(6);
        panel.addView(btn, lp);
    }

    private LinearLayout buildPanelActionButton(String label, String tag, Runnable onClick) {
        LinearLayout btn = a.row();
        btn.setTag(tag);
        btn.setId(View.generateViewId());
        btn.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        btn.setFocusable(true);
        btn.setFocusableInTouchMode(true);
        btn.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(btn, false);
        btn.setPadding(a.dp(6), 0, a.dp(10), 0);
        btn.setBackground(null);

        View bar = new View(a);
        bar.setBackground(TvV17Surface.rounded(0xff38bdf8, a.dp(999), 0, 0));
        bar.setAlpha(0f);
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(a.dp(3), a.dp(16));
        barLp.rightMargin = a.dp(8);
        btn.addView(bar, barLp);

        TextView tv = a.text(label, 11.5f, 0xdcf1f5f9);
        tv.setTypeface(null, Typeface.BOLD);
        tv.setSingleLine(true);
        tv.setIncludeFontPadding(false);
        UiCompat.setShadowLayer(tv, a.dp(2.5f), 0, a.dp(1), 0xb8000000);
        btn.addView(tv, new LinearLayout.LayoutParams(-2, -2));

        a.pressFeedback(btn);
        btn.setOnClickListener(v -> onClick.run());
        btn.setOnFocusChangeListener(
                (v, focused) -> {
                    btn.setBackground(focused ? auroraFocusRibbon(9f, 0xff38bdf8) : null);
                    bar.setAlpha(focused ? 1f : 0f);
                    tv.setTextColor(focused ? Color.WHITE : 0xdcf1f5f9);
                    btn.animate()
                            .translationX(focused ? a.dp(4) : 0f)
                            .setDuration(a.reduced ? 0 : 100)
                            .start();
                });
        btn.setOnKeyListener(
                (v, keyCode, event) -> {
                    if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                            && event.getAction() == KeyEvent.ACTION_DOWN) {
                        View target =
                                lastFocusedChannelView != null
                                        ? lastFocusedChannelView
                                        : firstChannelFocusView;
                        if (target != null && target.isShown()) {
                            target.requestFocus();
                            return true;
                        }
                    }
                    return false;
                });
        return btn;
    }

    private void buildKeyHintsFooter() {
        keyHintsView = a.text("", 11f, TvV17Theme.MUTED);
        keyHintsView.setSingleLine(true);
        keyHintsView.setEllipsize(TextUtils.TruncateAt.END);
        keyHintsView.setGravity(Gravity.CENTER_VERTICAL);
        keyHintsView.setPadding(a.dp(4), a.dp(2), a.dp(4), 0);
        shell.addView(keyHintsView, new LinearLayout.LayoutParams(-1, -2));
    }

    private void syncReorderUi() {
        int total = a.liveSession != null ? a.liveSession.channels.size() : 0;
        if (headerStatusView != null) {
            headerStatusView.setText(reorderMode ? "↕ 排台模式中" : ("共 " + total + " 台"));
        }
        if (keyHintsView != null) {
            keyHintsView.setText(
                    reorderMode
                            ? "↕ 排台：上/下键 移动  ·  确认 完成  ·  菜单 置顶/置底/重置  ·  返回 退出排台"
                            : "确认 换台  ·  左/右 切栏  ·  菜单 收藏/排台/置顶  ·  返回 关闭");
        }
        if (reorderActionLabel != null) {
            reorderActionLabel.setText(reorderMode ? "完成排台 ✓" : "↕ 上下键排台");
        }
    }

    private void rebuildAndRender() {
        if (a.liveSession == null) return;
        LivePreferences.refreshSession(a, a.liveSession);
        groups = a.liveSession.groups;
        globalChannelNumbers.clear();
        for (int i = 0; i < a.liveSession.channels.size(); i++) {
            globalChannelNumbers.put(a.liveSession.channels.get(i), i + 1);
        }

        String prevGroupName = activeGroupName;
        activeGroupIdx =
                TvV17LiveScreen.resolveActiveGroupIndex(groups, activeGroupName, activeGroupIdx);
        activeGroupName = groups.isEmpty() ? "" : groups.get(activeGroupIdx).name;

        if (reorderMode) {
            boolean validReorder =
                    !groups.isEmpty()
                            && !LivePreferences.SEARCH_GROUP_NAME.equals(activeGroupName)
                            && (prevGroupName.isEmpty() || prevGroupName.equals(activeGroupName))
                            && !reorderChannelKey.isEmpty()
                            && LivePreferences.assignGroupChannelKeys(
                                            groups.get(activeGroupIdx).channels)
                                    .contains(reorderChannelKey);
            if (!validReorder) {
                reorderMode = false;
                reorderChannelKey = "";
            }
        }

        syncReorderUi();

        renderGroupRail();
        renderChannelList(true);
    }

    private void renderGroupRail() {
        groupRail.removeAllViews();
        activeGroupButton = null;
        if (groups.isEmpty()) {
            groupRail.addView(a.text("暂无分组", 12.5f, TvV17Theme.MUTED));
            return;
        }
        for (int i = 0; i < groups.size(); i++) {
            final int gIdx = i;
            final LiveCatalog.Group g = groups.get(i);
            final boolean isFavGroup = LivePreferences.FAVORITES_GROUP_NAME.equals(g.name);
            LinearLayout pill = a.row();
            pill.setTag("drawer-group:" + i);
            pill.setId(View.generateViewId());
            pill.setGravity(Gravity.CENTER_VERTICAL);
            pill.setFocusable(true);
            pill.setFocusableInTouchMode(true);
            pill.setClickable(true);
            UiCompat.setDefaultFocusHighlightEnabled(pill, false);
            pill.setPadding(a.dp(6), a.dp(8), a.dp(10), a.dp(8));

            View accentBar = new View(a);
            LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(a.dp(3), a.dp(18));
            barLp.rightMargin = a.dp(8);
            pill.addView(accentBar, barLp);

            TextView name = a.text(g.name, 13f, Color.WHITE);
            name.setTypeface(null, Typeface.BOLD);
            name.setSingleLine(true);
            name.setEllipsize(TextUtils.TruncateAt.END);
            UiCompat.setShadowLayer(name, a.dp(2.5f), 0, a.dp(1), 0xaa000000);
            pill.addView(name, new LinearLayout.LayoutParams(0, -2, 1f));

            TextView cnt = a.text(String.valueOf(g.channels.size()), 10.5f, 0x9ee2e8f2);
            cnt.setPadding(a.dp(4), 0, 0, 0);
            UiCompat.setShadowLayer(cnt, a.dp(2), 0, a.dp(1), 0x99000000);
            pill.addView(cnt, new LinearLayout.LayoutParams(-2, -2));

            boolean selected = gIdx == activeGroupIdx;
            if (selected) activeGroupButton = pill;
            styleDrawerGroupPill(pill, accentBar, name, cnt, selected, false, isFavGroup);

            pill.setOnClickListener(
                    v -> {
                        if (activeGroupIdx != gIdx) {
                            activeGroupIdx = gIdx;
                            activeGroupName = g.name;
                            reorderMode = false;
                            reorderChannelKey = "";
                            syncReorderUi();
                            refreshDrawerGroupHighlights();
                            renderChannelList(true);
                        } else if (firstChannelFocusView != null) {
                            firstChannelFocusView.requestFocus();
                        }
                    });
            pill.setOnFocusChangeListener(
                    (v, focused) -> {
                        if (focused && activeGroupIdx != gIdx) {
                            activeGroupIdx = gIdx;
                            activeGroupName = g.name;
                            reorderMode = false;
                            reorderChannelKey = "";
                            activeGroupButton = pill;
                            syncReorderUi();
                            refreshDrawerGroupHighlights();
                            renderChannelList(false);
                        } else {
                            styleDrawerGroupPill(
                                    pill,
                                    accentBar,
                                    name,
                                    cnt,
                                    gIdx == activeGroupIdx,
                                    focused,
                                    isFavGroup);
                        }
                    });
            pill.setOnKeyListener(
                    (v, keyCode, event) -> {
                        if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                        if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT
                                && firstChannelFocusView != null) {
                            firstChannelFocusView.requestFocus();
                            return true;
                        }
                        if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) {
                            if (dialog != null && dialog.isShowing()) dialog.dismiss();
                            return true;
                        }
                        return false;
                    });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(38));
            lp.bottomMargin = a.dp(3);
            groupRail.addView(pill, lp);
        }
    }

    private void refreshDrawerGroupHighlights() {
        for (int i = 0; i < groupRail.getChildCount() && i < groups.size(); i++) {
            View child = groupRail.getChildAt(i);
            if (!(child instanceof LinearLayout)) continue;
            LinearLayout pill = (LinearLayout) child;
            if (pill.getChildCount() < 3) continue;
            View accentBar = pill.getChildAt(0);
            TextView name = (TextView) pill.getChildAt(1);
            TextView cnt = (TextView) pill.getChildAt(2);
            boolean isFav = LivePreferences.FAVORITES_GROUP_NAME.equals(groups.get(i).name);
            boolean selected = i == activeGroupIdx;
            if (selected) activeGroupButton = pill;
            styleDrawerGroupPill(pill, accentBar, name, cnt, selected, pill.hasFocus(), isFav);
        }
    }

    private void styleDrawerGroupPill(
            LinearLayout pill,
            View accentBar,
            TextView name,
            TextView cnt,
            boolean selected,
            boolean focused,
            boolean isFavGroup) {
        int accent = isFavGroup ? 0xfffbbf24 : 0xff38bdf8;
        if (focused) {
            pill.setBackground(auroraFocusRibbon(10f, accent));
            accentBar.setBackground(TvV17Surface.rounded(Color.WHITE, a.dp(999), 0, 0));
            accentBar.setAlpha(1f);
            name.setTextColor(Color.WHITE);
            cnt.setTextColor(isFavGroup ? 0xfffef08a : 0xffe0f2fe);
        } else if (selected) {
            GradientDrawable subtle =
                    new GradientDrawable(
                            GradientDrawable.Orientation.LEFT_RIGHT,
                            new int[] {
                                (accent & 0x00ffffff) | 0x20000000,
                                (accent & 0x00ffffff) | 0x06000000
                            });
            subtle.setCornerRadius(a.dp(10));
            pill.setBackground(subtle);
            accentBar.setBackground(TvV17Surface.rounded(accent, a.dp(999), 0, 0));
            accentBar.setAlpha(0.95f);
            name.setTextColor(isFavGroup ? 0xfffde68a : Color.WHITE);
            cnt.setTextColor(0xd0e2e8f0);
        } else {
            pill.setBackground(null);
            accentBar.setBackground(null);
            accentBar.setAlpha(0f);
            name.setTextColor(isFavGroup ? 0xd8fbbf24 : 0xbce2e8f2);
            cnt.setTextColor(0x78cbd5e1);
        }
        pill.animate()
                .translationX(focused ? a.dp(3) : 0f)
                .setDuration(a.reduced ? 0 : 100)
                .start();
    }

    private void renderChannelList() {
        renderChannelList(true);
    }

    private void renderChannelList(boolean moveFocus) {
        final int batchSerial = ++renderBatchSerial;
        channelList.removeAllViews();
        firstChannelFocusView = null;
        lastFocusedChannelView = null;
        if (channelScroll != null) channelScroll.scrollTo(0, 0);
        if (groups.isEmpty()) {
            channelList.addView(a.text("暂无可播放频道", 13f, TvV17Theme.MUTED));
            updateEpgPanel(null, "");
            return;
        }
        final LiveCatalog.Group group = groups.get(activeGroupIdx);
        final List<String> orderKeys = LivePreferences.assignGroupChannelKeys(group.channels);
        final LiveCatalog.Channel playing = currentPlayingChannel();
        final java.util.Set<String> favs = LivePreferences.loadFavorites(a);
        int targetIndex = 0;
        for (int i = 0; i < group.channels.size(); i++) {
            String k = i < orderKeys.size() ? orderKeys.get(i) : "";
            if (!pendingFocusChannelKey.isEmpty() && pendingFocusChannelKey.equals(k)) {
                targetIndex = i;
                break;
            }
            if (group.channels.get(i) == playing) {
                targetIndex = i;
            }
        }
        final int syncLimit =
                Math.min(group.channels.size(), Math.max(64, targetIndex + 24));
        View pendingFocus = null;
        LiveCatalog.Channel pendingCh = null;
        String pendingKey = "";

        for (int i = 0; i < syncLimit; i++) {
            final LiveCatalog.Channel ch = group.channels.get(i);
            final String orderKey = i < orderKeys.size() ? orderKeys.get(i) : "";
            final boolean isPlaying = ch == playing;
            final boolean isFav = LivePreferences.isFavorite(favs, ch);
            final LinearLayout row = buildChannelRow(group, ch, i, orderKey, isPlaying, isFav);
            if (firstChannelFocusView == null) firstChannelFocusView = row;
            if (!pendingFocusChannelKey.isEmpty() && pendingFocusChannelKey.equals(orderKey)) {
                pendingFocus = row;
                pendingCh = ch;
                pendingKey = orderKey;
            } else if (pendingFocus == null && isPlaying) {
                pendingFocus = row;
                pendingCh = ch;
                pendingKey = orderKey;
            }
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(52));
            lp.bottomMargin = a.dp(2);
            channelList.addView(row, lp);
        }

        if (syncLimit < group.channels.size()) {
            scheduleChannelBatchAppend(
                    batchSerial, group, orderKeys, playing, favs, syncLimit);
        }

        if (pendingCh == null && !group.channels.isEmpty()) {
            pendingCh = group.channels.get(0);
            pendingKey = orderKeys.isEmpty() ? "" : orderKeys.get(0);
        }
        updateEpgPanel(pendingCh, pendingKey);
        int rightTargetId =
                firstChannelFocusView != null ? firstChannelFocusView.getId() : View.NO_ID;
        for (int i = 0; i < groupRail.getChildCount(); i++) {
            View child = groupRail.getChildAt(i);
            if (child != null && child.isFocusable()) {
                child.setNextFocusRightId(rightTargetId);
            }
        }
        final View focusTarget = pendingFocus != null ? pendingFocus : firstChannelFocusView;
        pendingFocusChannelKey = "";
        if (focusTarget != null) {
            lastFocusedChannelView = focusTarget;
            if (moveFocus) {
                focusTarget.post(
                        () -> {
                            if (focusTarget.isAttachedToWindow()) {
                                if (channelScroll != null && focusTarget != firstChannelFocusView) {
                                    int viewH = channelScroll.getHeight();
                                    int scrollY =
                                            Math.max(
                                                    0,
                                                    focusTarget.getTop()
                                                            - Math.max(a.dp(72), viewH / 3));
                                    channelScroll.scrollTo(0, scrollY);
                                }
                                focusTarget.requestFocus();
                            }
                        });
            }
        }
    }

    private void scheduleChannelBatchAppend(
            final int batchSerial,
            final LiveCatalog.Group group,
            final List<String> orderKeys,
            final LiveCatalog.Channel playing,
            final java.util.Set<String> favs,
            final int startIndex) {
        if (a == null || a.ui == null) return;
        a.ui.postDelayed(
                () -> {
                    if (batchSerial != renderBatchSerial
                            || dialog == null
                            || !dialog.isShowing()
                            || a.isFinishing()) {
                        return;
                    }
                    int end = Math.min(group.channels.size(), startIndex + 60);
                    for (int i = startIndex; i < end; i++) {
                        LiveCatalog.Channel ch = group.channels.get(i);
                        String orderKey = i < orderKeys.size() ? orderKeys.get(i) : "";
                        boolean isPlaying = ch == playing;
                        boolean isFav = LivePreferences.isFavorite(favs, ch);
                        LinearLayout row =
                                buildChannelRow(group, ch, i, orderKey, isPlaying, isFav);
                        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(52));
                        lp.bottomMargin = a.dp(2);
                        channelList.addView(row, lp);
                    }
                    if (end < group.channels.size()) {
                        scheduleChannelBatchAppend(
                                batchSerial, group, orderKeys, playing, favs, end);
                    }
                },
                24L);
    }

    static int channelMonogramBgColor(String channelName) {
        if (channelName == null || channelName.trim().isEmpty()) return 0x26ffffff;
        String u = channelName.trim().toUpperCase(Locale.ROOT);
        if (u.contains("CCTV") || u.contains("央视") || u.contains("CGTN")) {
            return 0x42b91c1c;
        }
        if (u.contains("卫视")) {
            return 0x3e1d4ed8;
        }
        if (u.contains("电影") || u.contains("影院") || u.contains("剧场") || u.contains("CHC")) {
            return 0x40b45309;
        }
        if (u.contains("体育") || u.contains("NBA") || u.contains("足球") || u.contains("电竞")) {
            return 0x3e047857;
        }
        return 0x28334155;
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

    private LinearLayout buildChannelRow(
            final LiveCatalog.Group group,
            final LiveCatalog.Channel channel,
            final int index,
            final String orderKey,
            final boolean isPlaying,
            final boolean isFav) {
        final boolean isGrabbed =
                reorderMode && !orderKey.isEmpty() && orderKey.equals(reorderChannelKey);
        LinearLayout row = a.row();
        row.setTag("drawer-channel:" + index);
        row.setId(View.generateViewId());
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setFocusable(true);
        row.setFocusableInTouchMode(true);
        row.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(row, false);
        row.setPadding(a.dp(6), a.dp(6), a.dp(10), a.dp(6));
        row.setBackground(
                isGrabbed
                        ? TvV17Surface.rounded(0x4234d399, a.dp(12), 0xff34d399, a.dp(2))
                        : (isPlaying ? playingIdleWash(11f) : null));

        // Glowing left vertical focus accent bar (visible on focus / playing)
        View focusBar = new View(a);
        focusBar.setBackground(
                isPlaying
                        ? TvV17Surface.rounded(0xff34d399, a.dp(999), 0, 0)
                        : null);
        focusBar.setAlpha(isPlaying ? 0.9f : 0f);
        LinearLayout.LayoutParams fbLp = new LinearLayout.LayoutParams(a.dp(3.5f), a.dp(26));
        fbLp.rightMargin = a.dp(6);
        row.addView(focusBar, fbLp);

        Integer numObj = globalChannelNumbers.get(channel);
        String numLabel = isPlaying ? "▶" : (numObj != null ? String.valueOf(numObj) : "");
        TextView numTv =
                a.text(numLabel, 11f, isPlaying ? 0xff34d399 : 0x99cbd5e1);
        numTv.setTypeface(null, Typeface.BOLD);
        numTv.setGravity(Gravity.CENTER);
        UiCompat.setShadowLayer(numTv, a.dp(2), 0, a.dp(1), 0xaa000000);
        LinearLayout.LayoutParams numLp = new LinearLayout.LayoutParams(a.dp(24), -2);
        row.addView(numTv, numLp);

        FrameLayout logoBox = new FrameLayout(a);
        boolean hasRealLogo = channel.logo != null && !channel.logo.trim().isEmpty();
        logoBox.setBackground(
                hasRealLogo
                        ? null
                        : TvV17Surface.rounded(
                                channelMonogramBgColor(channel.name),
                                a.dp(9),
                                0,
                                0));
        TextView mono = a.text(LivePreferences.channelMonogram(channel.name), 11f, 0xffeef4ff);
        mono.setTypeface(null, Typeface.BOLD);
        mono.setGravity(Gravity.CENTER);
        UiCompat.setShadowLayer(mono, a.dp(2), 0, a.dp(1), 0x88000000);
        logoBox.addView(mono, new FrameLayout.LayoutParams(-1, -1));
        if (hasRealLogo) {
            ImageView logo = new ImageView(a);
            logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
            logo.setPadding(a.dp(2), a.dp(2), a.dp(2), a.dp(2));
            logoBox.addView(logo, new FrameLayout.LayoutParams(-1, -1));
            bindChannelLogo(a, logo, mono, channel.logo.trim());
        }
        LinearLayout.LayoutParams lLp = new LinearLayout.LayoutParams(a.dp(34), a.dp(34));
        lLp.rightMargin = a.dp(10);
        row.addView(logoBox, lLp);

        LinearLayout info = a.vertical();
        TextView nameTv =
                a.text(
                        (isFav ? "★ " : "") + channel.name,
                        13.5f,
                        isPlaying ? 0xffd1fae5 : 0xeeffffff);
        nameTv.setTypeface(null, Typeface.BOLD);
        nameTv.setSingleLine(true);
        nameTv.setEllipsize(TextUtils.TruncateAt.END);
        UiCompat.setShadowLayer(nameTv, a.dp(2.5f), 0, a.dp(1), 0xb8000000);
        info.addView(nameTv);

        LiveEpgService.Program liveProg = findLiveProgram(channel);
        LiveEpgService.Program nextProg = liveProg == null ? findUpcomingProgram(channel) : null;
        String recentSlotEpg =
                formatRecentTimeSlotEpg(
                        liveProg,
                        nextProg,
                        channel.options.get("epg"),
                        channel.options.get("epg-next"));
        String epgText =
                isGrabbed
                        ? "↕ 移动中 · 上下键调序"
                        : (!recentSlotEpg.isEmpty()
                                ? recentSlotEpg
                                : (channel.streams.size() > 1
                                        ? channel.streams.size() + " 条线路"
                                        : "实时直播"));
        TextView subTv =
                a.text(
                        epgText,
                        10.5f,
                        isGrabbed
                                ? 0xffa7f3d0
                                : (!recentSlotEpg.isEmpty() ? 0xd0d6e8ff : 0x90cbd5e1));
        subTv.setSingleLine(true);
        subTv.setEllipsize(TextUtils.TruncateAt.END);
        UiCompat.setShadowLayer(subTv, a.dp(2), 0, a.dp(1), 0xaa000000);
        info.addView(subTv);

        float epgPct =
                liveProg != null
                        ? LivePreferences.computeEpgProgress(
                                liveProg.startMs, liveProg.stopMs, System.currentTimeMillis())
                        : -1f;
        View progFill = null;
        if (epgPct >= 0f && !isGrabbed) {
            LinearLayout bar = a.row();
            bar.setWeightSum(1f);
            bar.setBackground(TvV17Surface.rounded(0x28ffffff, a.dp(999), 0, 0));
            progFill = new View(a);
            progFill.setBackground(TvV17Surface.rounded(0xaa93c5fd, a.dp(999), 0, 0));
            float fillWeight = Math.max(0.03f, Math.min(1f, epgPct));
            bar.addView(
                    progFill,
                    new LinearLayout.LayoutParams(
                            0, ViewGroup.LayoutParams.MATCH_PARENT, fillWeight));
            float remainWeight = Math.max(0f, 1f - fillWeight);
            if (remainWeight > 0f) {
                bar.addView(
                        new View(a),
                        new LinearLayout.LayoutParams(
                                0, ViewGroup.LayoutParams.MATCH_PARENT, remainWeight));
            }
            LinearLayout.LayoutParams bLp = new LinearLayout.LayoutParams(-1, a.dp(2.5f));
            bLp.topMargin = a.dp(3);
            info.addView(bar, bLp);
        }
        row.addView(info, new LinearLayout.LayoutParams(0, -2, 1f));

        final int unfocusedSubColor =
                !recentSlotEpg.isEmpty() ? 0xd0d6e8ff : 0x90cbd5e1;
        final View progFillRef = progFill;
        final View focusBarRef = focusBar;
        a.pressFeedback(row);
        row.setOnClickListener(
                v -> {
                    if (isGrabbed) {
                        reorderMode = false;
                        reorderChannelKey = "";
                        pendingFocusChannelKey = orderKey;
                        rebuildAndRender();
                        return;
                    }
                    if (dialog != null && dialog.isShowing()) dialog.dismiss();
                    if (!channel.streams.isEmpty()) {
                        LiveController.playLive(
                                a, a.liveSession.source, channel, channel.streams.get(0));
                    }
                });
        final Runnable menuAction = () -> showDrawerContextMenu(group, channel, index, orderKey);
        final TvMenuAction.Release menuRelease = new TvMenuAction.Release();
        row.setOnLongClickListener(
                v -> {
                    menuAction.run();
                    return true;
                });
        row.setOnFocusChangeListener(
                (v, focused) -> {
                    if (!focused) menuRelease.reset();
                    if (isGrabbed) {
                        row.setBackground(
                                TvV17Surface.rounded(
                                        focused ? 0xff34d399 : 0x4234d399,
                                        a.dp(12),
                                        focused ? 0xffffffff : 0xff34d399,
                                        a.dp(2)));
                        nameTv.setTextColor(focused ? 0xff06231a : 0xffecfdf5);
                        subTv.setTextColor(focused ? 0xff064e3b : 0xffa7f3d0);
                        numTv.setTextColor(focused ? 0xff06231a : 0xffa7f3d0);
                    } else {
                        int focusAccent = isPlaying ? 0xff34d399 : 0xff38bdf8;
                        row.setBackground(
                                focused
                                        ? auroraFocusRibbon(12f, focusAccent)
                                        : (isPlaying ? playingIdleWash(11f) : null));
                        if (focused) {
                            GradientDrawable glowBar =
                                    new GradientDrawable(
                                            GradientDrawable.Orientation.TOP_BOTTOM,
                                            new int[] {Color.WHITE, focusAccent});
                            glowBar.setCornerRadius(a.dp(999));
                            focusBarRef.setBackground(glowBar);
                            focusBarRef.setAlpha(1f);
                        } else if (isPlaying) {
                            focusBarRef.setBackground(
                                    TvV17Surface.rounded(0xff34d399, a.dp(999), 0, 0));
                            focusBarRef.setAlpha(0.9f);
                        } else {
                            focusBarRef.setBackground(null);
                            focusBarRef.setAlpha(0f);
                        }
                        nameTv.setTextColor(
                                focused
                                        ? Color.WHITE
                                        : (isPlaying ? 0xffd1fae5 : 0xeeffffff));
                        subTv.setTextColor(
                                focused
                                        ? (isPlaying ? 0xffa7f3d0 : 0xffe0f2fe)
                                        : unfocusedSubColor);
                        numTv.setTextColor(
                                focused
                                        ? (isPlaying ? 0xff6ee7b7 : Color.WHITE)
                                        : (isPlaying ? 0xff34d399 : 0x99cbd5e1));
                        mono.setTextColor(focused ? Color.WHITE : 0xffeef4ff);
                        if (progFillRef != null) {
                            progFillRef.setBackground(
                                    TvV17Surface.rounded(
                                            focused ? Color.WHITE : 0xaa93c5fd,
                                            a.dp(999),
                                            0,
                                            0));
                        }
                        row.animate()
                                .translationX(focused ? a.dp(4) : 0f)
                                .scaleX(focused ? 1.015f : 1f)
                                .scaleY(focused ? 1.015f : 1f)
                                .setDuration(a.reduced ? 0 : 105)
                                .start();
                    }
                    if (focused) {
                        lastFocusedChannelView = row;
                        updateEpgPanel(channel, orderKey);
                    }
                });
        row.setOnKeyListener(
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
                                rebuildAndRender();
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
                                rebuildAndRender();
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                                    || keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER
                                    || keyCode == KeyEvent.KEYCODE_ENTER) {
                                reorderMode = false;
                                reorderChannelKey = "";
                                pendingFocusChannelKey = orderKey;
                                rebuildAndRender();
                                return true;
                            }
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
                        rebuildAndRender();
                        return true;
                    }
                    if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                            && event.getAction() == KeyEvent.ACTION_DOWN
                            && activeGroupButton != null) {
                        menuRelease.reset();
                        activeGroupButton.requestFocus();
                        return true;
                    }
                    if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT
                            && event.getAction() == KeyEvent.ACTION_DOWN
                            && favActionBtn != null) {
                        menuRelease.reset();
                        favActionBtn.requestFocus();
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
        return row;
    }

    private LiveEpgService.Program findLiveProgram(LiveCatalog.Channel channel) {
        if (channel == null || a.liveSession == null || a.liveSession.epgGuide == null) {
            return null;
        }
        return a.liveSession.epgGuide.currentProgram(
                channel.id,
                channel.options.get("tvg-name"),
                channel.name,
                System.currentTimeMillis());
    }

    private LiveEpgService.Program findUpcomingProgram(LiveCatalog.Channel channel) {
        if (channel == null || a.liveSession == null || a.liveSession.epgGuide == null) {
            return null;
        }
        List<LiveEpgService.Program> list =
                a.liveSession.epgGuide.upcomingPrograms(
                        channel.id,
                        channel.options.get("tvg-name"),
                        channel.name,
                        System.currentTimeMillis(),
                        1);
        return list.isEmpty() ? null : list.get(0);
    }

    private void updateEpgPanel(LiveCatalog.Channel channel, String orderKey) {
        inspectedChannel = channel;
        inspectedChannelOrderKey = orderKey == null ? "" : orderKey;
        if (epgChannelTitleView == null) return;
        if (channel == null) {
            epgMonoView.setText("TV");
            epgMonoView.setVisibility(View.VISIBLE);
            epgLogoView.setImageDrawable(null);
            epgLogoView.setVisibility(View.GONE);
            epgFavBadgeView.setVisibility(View.GONE);
            epgChannelTitleView.setText("选择频道");
            epgNowLabelView.setText("正在播出");
            epgNowTitleView.setText("暂无频道");
            epgProgressTrack.setVisibility(View.GONE);
            epgNextLabelView.setVisibility(View.GONE);
            epgNextTitleView.setVisibility(View.GONE);
            epgStreamsMetaView.setText("");
            streamActionBtn.setVisibility(View.GONE);
            return;
        }
        epgMonoView.setText(LivePreferences.channelMonogram(channel.name));
        bindChannelLogo(a, epgLogoView, epgMonoView, channel.logo);
        boolean fav = LivePreferences.isFavorite(LivePreferences.loadFavorites(a), channel);
        epgFavBadgeView.setVisibility(fav ? View.VISIBLE : View.GONE);
        if (favActionLabel != null) {
            favActionLabel.setText(fav ? "★ 取消收藏" : "☆ 收藏频道");
        }
        epgChannelTitleView.setText(channel.name);

        LiveEpgService.Program prog = findLiveProgram(channel);
        String inlineEpg = channel.options.get("epg");
        if (prog != null && !prog.title.isEmpty()) {
            epgNowLabelView.setText("正在播出 · " + prog.timeRangeLabel());
            epgNowTitleView.setText(prog.title);
            float pct =
                    LivePreferences.computeEpgProgress(
                            prog.startMs, prog.stopMs, System.currentTimeMillis());
            if (pct >= 0f) {
                epgProgressTrack.setVisibility(View.VISIBLE);
                int trackW = a.dp(150);
                ViewGroup.LayoutParams flp = epgProgressFill.getLayoutParams();
                flp.width = Math.max(a.dp(4), Math.round(trackW * pct));
                epgProgressFill.setLayoutParams(flp);
            } else {
                epgProgressTrack.setVisibility(View.GONE);
            }
        } else if (inlineEpg != null && !inlineEpg.trim().isEmpty()) {
            epgNowLabelView.setText("正在播出");
            epgNowTitleView.setText(inlineEpg.trim());
            epgProgressTrack.setVisibility(View.GONE);
        } else {
            epgNowLabelView.setText("节目单");
            epgNowTitleView.setText("暂无实时 EPG");
            epgProgressTrack.setVisibility(View.GONE);
        }

        LiveEpgService.Program upcoming = findUpcomingProgram(channel);
        String nextEpg = channel.options.get("epg-next");
        if (upcoming != null && !upcoming.title.isEmpty()) {
            epgNextLabelView.setVisibility(View.VISIBLE);
            epgNextTitleView.setVisibility(View.VISIBLE);
            String range = upcoming.timeRangeLabel();
            epgNextTitleView.setText(
                    range.isEmpty() ? upcoming.title : (range + " " + upcoming.title));
        } else if (nextEpg != null && !nextEpg.trim().isEmpty()) {
            epgNextLabelView.setVisibility(View.VISIBLE);
            epgNextTitleView.setVisibility(View.VISIBLE);
            epgNextTitleView.setText(nextEpg.trim());
        } else {
            epgNextLabelView.setVisibility(View.GONE);
            epgNextTitleView.setVisibility(View.GONE);
        }

        epgStreamsMetaView.setText(
                channel.streams.size() > 1 ? ("共 " + channel.streams.size() + " 条备选线路") : "单路直连");
        boolean showSwitchStream =
                channel == currentPlayingChannel() && channel.streams.size() > 1;
        streamActionBtn.setVisibility(showSwitchStream ? View.VISIBLE : View.GONE);
    }

    private void showDrawerContextMenu(
            final LiveCatalog.Group group,
            final LiveCatalog.Channel channel,
            final int channelIdx,
            final String orderKey) {
        if (channel == null || group == null) return;
        boolean fav = LivePreferences.isFavorite(LivePreferences.loadFavorites(a), channel);
        final List<String> items = new ArrayList<>();
        final List<Runnable> actions = new ArrayList<>();
        items.add(fav ? "取消收藏此频道" : "★ 收藏到「收藏频道」");
        actions.add(
                () -> {
                    boolean nowFav = LivePreferences.toggleFavorite(a, channel);
                    a.toast(nowFav ? "★ 已收藏：" + channel.name : "已取消收藏：" + channel.name);
                    pendingFocusChannelKey = orderKey;
                    rebuildAndRender();
                });
        items.add(reorderMode ? "完成频道排台" : "↕ 上下键调整频道顺序");
        actions.add(
                () -> {
                    reorderMode = !reorderMode;
                    reorderChannelKey = reorderMode ? orderKey : "";
                    pendingFocusChannelKey = orderKey;
                    rebuildAndRender();
                });
        items.add("⬆ 置顶此频道");
        actions.add(
                () -> {
                    LivePreferences.reorderChannel(
                            a, group.name, group.channels, channelIdx, LivePreferences.ORDER_TOP);
                    pendingFocusChannelKey = orderKey;
                    rebuildAndRender();
                });
        items.add("⬇ 置底此频道");
        actions.add(
                () -> {
                    LivePreferences.reorderChannel(
                            a,
                            group.name,
                            group.channels,
                            channelIdx,
                            LivePreferences.ORDER_BOTTOM);
                    pendingFocusChannelKey = orderKey;
                    rebuildAndRender();
                });
        items.add("📱 手机扫码拖动排台");
        actions.add(
                () ->
                        showOrderQrDialog(
                                a,
                                group.name,
                                group.channels,
                                defaultGroupChannels(
                                        a,
                                        a.liveSession != null ? a.liveSession.catalog : null,
                                        group.name,
                                        true),
                                () -> {
                                    pendingFocusChannelKey = orderKey;
                                    rebuildAndRender();
                                }));
        items.add("↺ 恢复本组默认排序");
        actions.add(
                () -> {
                    LivePreferences.reorderChannel(
                            a,
                            group.name,
                            group.channels,
                            channelIdx,
                            LivePreferences.ORDER_RESET);
                    reorderMode = false;
                    reorderChannelKey = "";
                    pendingFocusChannelKey = orderKey;
                    a.toast("已恢复「" + group.name + "」默认排序");
                    rebuildAndRender();
                });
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

    /** Shared LAN QR channel ordering dialog used by both {@link TvV17LiveScreen} and drawer. */
    static void showOrderQrDialog(
            final MainActivity a,
            final String groupName,
            final List<LiveCatalog.Channel> channels,
            final Runnable onChanged) {
        showOrderQrDialog(
                a,
                groupName,
                channels,
                defaultGroupChannels(
                        a, a != null && a.liveSession != null ? a.liveSession.catalog : null, groupName),
                onChanged);
    }

    static void showOrderQrDialog(
            final MainActivity a,
            final String groupName,
            final List<LiveCatalog.Channel> channels,
            final List<LiveCatalog.Channel> defaultChannels,
            final Runnable onChanged) {
        if (a == null || a.isFinishing() || channels == null || channels.isEmpty()) return;
        LinearLayout root = a.vertical();
        root.setGravity(Gravity.CENTER_HORIZONTAL);
        root.setPadding(a.dp(8), a.dp(6), a.dp(8), a.dp(6));

        TextView sub =
                a.text(
                        "手机与电视连接同一 Wi-Fi 后扫码，即可在手机网页拖动排序「" + groupName + "」并实时同步到电视。",
                        12.5f,
                        TvV17Theme.MUTED);
        sub.setGravity(Gravity.CENTER);
        root.addView(sub, new LinearLayout.LayoutParams(-1, -2));
        a.gap(root, 12);

        ImageView qrImg = new ImageView(a);
        int qrPx = a.dp(172);
        GradientDrawable qrFrame = new GradientDrawable();
        qrFrame.setColor(Color.WHITE);
        qrFrame.setCornerRadius(a.dp(12));
        qrImg.setBackground(qrFrame);
        qrImg.setPadding(a.dp(8), a.dp(8), a.dp(8), a.dp(8));
        root.addView(qrImg, new LinearLayout.LayoutParams(qrPx, qrPx));

        TextView urlTv = a.text("", 11f, 0xff93c5fd);
        urlTv.setGravity(Gravity.CENTER);
        urlTv.setPadding(0, a.dp(8), 0, a.dp(4));
        root.addView(urlTv, new LinearLayout.LayoutParams(-1, -2));

        final TextView statusTv = a.text("等待手机连接…", 12f, 0xff34d399);
        statusTv.setGravity(Gravity.CENTER);
        root.addView(statusTv, new LinearLayout.LayoutParams(-1, -2));

        final LiveOrderServer[] serverRef = new LiveOrderServer[1];
        try {
            String ip = PhoneConfigDialog.lanAddress();
            if (ip != null && !ip.isEmpty()) {
                serverRef[0] =
                        new LiveOrderServer(
                                ip,
                                groupName,
                                channels,
                                defaultChannels != null && !defaultChannels.isEmpty()
                                        ? defaultChannels
                                        : channels,
                                new LiveOrderServer.Listener() {
                                    @Override
                                    public void onOrderSaved(List<String> orderedKeys) {
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()) return;
                                                    LivePreferences.setGroupCustomOrderKeys(
                                                            a, groupName, orderedKeys);
                                                    statusTv.setText("已同步手机排台 ✓");
                                                    if (onChanged != null) onChanged.run();
                                                });
                                    }

                                    @Override
                                    public void onOrderReset() {
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()) return;
                                                    LivePreferences.reorderChannel(
                                                            a,
                                                            groupName,
                                                            channels,
                                                            0,
                                                            LivePreferences.ORDER_RESET);
                                                    statusTv.setText("已恢复本组默认排序 ✓");
                                                    if (onChanged != null) onChanged.run();
                                                });
                                    }
                                });
                String url = serverRef[0].url();
                Bitmap qr = TvQrInputHelper.renderQrBitmap(url, qrPx);
                if (qr != null) qrImg.setImageBitmap(qr);
                urlTv.setText(url);
            } else {
                qrImg.setVisibility(View.GONE);
                urlTv.setText("未检测到局域网连接");
                statusTv.setText("请先连接 Wi-Fi 或网线");
                statusTv.setTextColor(TvV17Theme.MUTED);
            }
        } catch (Exception err) {
            qrImg.setVisibility(View.GONE);
            urlTv.setText("扫码服务启动失败");
            statusTv.setText("请使用遥控器上下键排台");
            statusTv.setTextColor(TvV17Theme.MUTED);
        }

        Dialog qrDlg =
                new AppDialog.Builder(a)
                        .setTitle("手机扫码排台 · " + groupName)
                        .setView(root)
                        .setPositiveButton("完成", null)
                        .create();
        qrDlg.setOnDismissListener(
                d -> {
                    if (serverRef[0] != null) {
                        serverRef[0].close();
                        serverRef[0] = null;
                    }
                });
        qrDlg.show();
    }

    /**
     * Ephemeral LAN HTTP server for phone-based drag-and-drop channel ordering within a single
     * group. Enforces 128-bit hex token, 10-min TTL, LAN-peer restriction, Host/Origin validation,
     * and strict CSP headers.
     */
    static final class LiveOrderServer implements Closeable {
        static final long TTL_MS = 10 * 60 * 1000L;
        private static final int MAX_BODY = 64 * 1024;
        private static final String CSP =
                "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
                        + "connect-src 'self'; frame-ancestors 'none'";

        interface Listener {
            void onOrderSaved(List<String> orderedKeys);

            void onOrderReset();
        }

        private final ServerSocket socket;
        private final String host;
        private final int port;
        private final String token;
        private final long expiresAtNanos;
        private final String groupName;
        private final List<String> defaultKeys;
        private final List<String> defaultNames;
        private final List<String> currentKeys;
        private final List<String> currentNames;
        private final Listener listener;
        private final ExecutorService workers;
        private volatile boolean closed;

        LiveOrderServer(
                String lanHost,
                String groupName,
                List<LiveCatalog.Channel> channels,
                Listener listener)
                throws IOException {
            this(lanHost, groupName, channels, channels, listener);
        }

        LiveOrderServer(
                String lanHost,
                String groupName,
                List<LiveCatalog.Channel> channels,
                List<LiveCatalog.Channel> defaultChannels,
                Listener listener)
                throws IOException {
            this.host =
                    lanHost == null || lanHost.trim().isEmpty() ? "127.0.0.1" : lanHost.trim();
            this.groupName = groupName == null ? "" : groupName;
            this.listener = listener;
            this.currentKeys = new ArrayList<>(LivePreferences.assignGroupChannelKeys(channels));
            this.currentNames = new ArrayList<>(channels == null ? 0 : channels.size());
            if (channels != null) {
                for (LiveCatalog.Channel ch : channels) {
                    this.currentNames.add(ch != null && ch.name != null ? ch.name : "");
                }
            }
            List<LiveCatalog.Channel> defSrc =
                    defaultChannels != null && !defaultChannels.isEmpty()
                            ? defaultChannels
                            : channels;
            this.defaultKeys = new ArrayList<>(LivePreferences.assignGroupChannelKeys(defSrc));
            this.defaultNames = new ArrayList<>(defSrc == null ? 0 : defSrc.size());
            if (defSrc != null) {
                for (LiveCatalog.Channel ch : defSrc) {
                    this.defaultNames.add(ch != null && ch.name != null ? ch.name : "");
                }
            }
            byte[] rawToken = new byte[16];
            new SecureRandom().nextBytes(rawToken);
            StringBuilder tok = new StringBuilder(32);
            for (byte b : rawToken) tok.append(String.format(Locale.US, "%02x", b & 0xff));
            this.token = tok.toString();
            this.expiresAtNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(TTL_MS);
            this.socket = new ServerSocket(0, 8, InetAddress.getByName("0.0.0.0"));
            this.port = this.socket.getLocalPort();
            this.workers =
                    new ThreadPoolExecutor(
                            0,
                            3,
                            10L,
                            TimeUnit.SECONDS,
                            new SynchronousQueue<>(),
                            r -> {
                                Thread t = new Thread(r, "live-order-http");
                                t.setDaemon(true);
                                return t;
                            });
            Thread accept =
                    new Thread(
                            () -> {
                                while (!closed) {
                                    try {
                                        Socket client = socket.accept();
                                        try {
                                            workers.execute(() -> handle(client));
                                        } catch (RejectedExecutionException busy) {
                                            try {
                                                client.close();
                                            } catch (IOException ignored) {
                                            }
                                        }
                                    } catch (IOException ignored) {
                                        break;
                                    }
                                }
                            },
                            "live-order-accept");
            accept.setDaemon(true);
            accept.start();
        }

        String url() {
            return "http://" + host + ":" + port + "/live-order/" + token;
        }

        int port() {
            return port;
        }

        private void handle(Socket client) {
            try (Socket s = client) {
                s.setSoTimeout(8000);
                if (!ConfigTransferServer.isAllowedLanPeer(s.getInetAddress())) {
                    writeJson(s.getOutputStream(), 403, "{\"ok\":false,\"error\":\"lan_only\"}");
                    return;
                }
                InputStream in = s.getInputStream();
                OutputStream out = s.getOutputStream();
                String reqLine = ConfigTransferServer.line(in, 2048);
                if (reqLine == null || reqLine.isEmpty()) return;
                String[] parts = reqLine.split(" ");
                if (parts.length < 2) {
                    writeJson(out, 400, "{\"ok\":false,\"error\":\"bad_request\"}");
                    return;
                }
                String method = parts[0].trim();
                String path = parts[1].trim();
                int q = path.indexOf('?');
                if (q >= 0) path = path.substring(0, q);

                Map<String, String> headers = new java.util.HashMap<>();
                for (int i = 0; i < 48; i++) {
                    String h = ConfigTransferServer.line(in, 4096);
                    if (h == null || h.isEmpty()) break;
                    int colon = h.indexOf(':');
                    if (colon > 0) {
                        headers.put(
                                h.substring(0, colon).trim().toLowerCase(Locale.ROOT),
                                h.substring(colon + 1).trim());
                    }
                }
                if (System.nanoTime() > expiresAtNanos) {
                    writeJson(out, 410, "{\"ok\":false,\"error\":\"expired\"}");
                    return;
                }
                String expectedHost = host + ":" + port;
                String reqHost = headers.get("host");
                if (reqHost != null
                        && !reqHost.equalsIgnoreCase(expectedHost)
                        && !reqHost.equalsIgnoreCase("127.0.0.1:" + port)
                        && !reqHost.equalsIgnoreCase("localhost:" + port)) {
                    writeJson(out, 403, "{\"ok\":false,\"error\":\"host_mismatch\"}");
                    return;
                }

                String base = "/live-order/" + token;
                if ("GET".equals(method) && base.equals(path)) {
                    writeHtml(out, 200, buildEditorHtml(base));
                    return;
                }
                if ("POST".equals(method)
                        && ((base + "/save").equals(path) || (base + "/reset").equals(path))) {
                    String secFetch = headers.get("sec-fetch-site");
                    if (secFetch != null
                            && !"same-origin".equalsIgnoreCase(secFetch)
                            && !"none".equalsIgnoreCase(secFetch)) {
                        writeJson(out, 403, "{\"ok\":false,\"error\":\"cross_site\"}");
                        return;
                    }
                    String origin = headers.get("origin");
                    if (origin != null
                            && !origin.equalsIgnoreCase("http://" + expectedHost)
                            && !origin.equalsIgnoreCase("http://127.0.0.1:" + port)
                            && !origin.equalsIgnoreCase("http://localhost:" + port)) {
                        writeJson(out, 403, "{\"ok\":false,\"error\":\"origin_mismatch\"}");
                        return;
                    }
                    int len = 0;
                    try {
                        String cl = headers.get("content-length");
                        if (cl != null) len = Integer.parseInt(cl.trim());
                    } catch (NumberFormatException ignored) {
                        writeJson(out, 400, "{\"ok\":false,\"error\":\"bad_length\"}");
                        return;
                    }
                    if (len < 0 || len > MAX_BODY) {
                        writeJson(out, 413, "{\"ok\":false,\"error\":\"payload_too_large\"}");
                        return;
                    }
                    String body = readExact(in, len);
                    if ((base + "/reset").equals(path)) {
                        JSONArray resetItems;
                        synchronized (this) {
                            currentKeys.clear();
                            currentKeys.addAll(defaultKeys);
                            currentNames.clear();
                            currentNames.addAll(defaultNames);
                            resetItems = buildItemsArray(currentKeys, currentNames);
                            if (listener != null) listener.onOrderReset();
                        }
                        JSONObject resp = new JSONObject();
                        try {
                            resp.put("ok", true);
                            resp.put("items", resetItems);
                        } catch (Exception ignored) {
                        }
                        writeJson(out, 200, resp.toString());
                        return;
                    }
                    try {
                        JSONObject obj = new JSONObject(body);
                        JSONArray arr = obj.optJSONArray("keys");
                        List<String> keys = new ArrayList<>();
                        if (arr != null) {
                            for (int i = 0; i < arr.length(); i++) {
                                String k = arr.optString(i, "").trim();
                                if (!k.isEmpty()) keys.add(k);
                            }
                        }
                        if (keys.isEmpty()) {
                            writeJson(out, 400, "{\"ok\":false,\"error\":\"empty keys\"}");
                            return;
                        }
                        boolean saved = false;
                        synchronized (this) {
                            Map<String, String> remaining = new java.util.LinkedHashMap<>();
                            for (int i = 0; i < currentKeys.size(); i++) {
                                remaining.put(
                                        currentKeys.get(i),
                                        i < currentNames.size() ? currentNames.get(i) : "");
                            }
                            List<String> nextKeys = new ArrayList<>();
                            List<String> nextNames = new ArrayList<>();
                            boolean matchedAny = false;
                            for (String k : keys) {
                                String nm = remaining.remove(k);
                                if (nm != null) {
                                    matchedAny = true;
                                    nextKeys.add(k);
                                    nextNames.add(nm);
                                }
                            }
                            if (matchedAny) {
                                for (Map.Entry<String, String> e : remaining.entrySet()) {
                                    nextKeys.add(e.getKey());
                                    nextNames.add(e.getValue());
                                }
                                if (!nextKeys.isEmpty()) {
                                    currentKeys.clear();
                                    currentKeys.addAll(nextKeys);
                                    currentNames.clear();
                                    currentNames.addAll(nextNames);
                                    if (listener != null) {
                                        listener.onOrderSaved(new ArrayList<>(nextKeys));
                                    }
                                    saved = true;
                                }
                            }
                        }
                        if (!saved) {
                            writeJson(out, 400, "{\"ok\":false,\"error\":\"invalid_keys\"}");
                            return;
                        }
                        writeJson(out, 200, "{\"ok\":true}");
                    } catch (Exception err) {
                        writeJson(out, 400, "{\"ok\":false,\"error\":\"bad_json\"}");
                    }
                    return;
                }
                writeJson(out, 404, "{\"ok\":false,\"error\":\"not_found\"}");
            } catch (IOException ignored) {
            }
        }

        private static JSONArray buildItemsArray(List<String> keys, List<String> names) {
            JSONArray items = new JSONArray();
            for (int i = 0; i < keys.size(); i++) {
                try {
                    JSONObject o = new JSONObject();
                    o.put("key", keys.get(i));
                    o.put("name", i < names.size() ? names.get(i) : "");
                    items.put(o);
                } catch (Exception ignored) {
                }
            }
            return items;
        }

        private String buildEditorHtml(String basePath) {
            JSONArray items;
            synchronized (this) {
                items = buildItemsArray(currentKeys, currentNames);
            }
            String safeJson = items.toString().replace("</", "<\\/");
            String safeGroup =
                    groupName.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
            return "<!doctype html><html lang='zh-CN'><head><meta charset='utf-8'/>"
                    + "<meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no'/>"
                    + "<title>频道排台 · "
                    + safeGroup
                    + "</title><style>"
                    + "*{box-sizing:border-box}body{margin:0;padding:16px 14px 88px;font-family:-apple-system,sans-serif;background:#0d0f14;color:#f5f5f7}"
                    + ".hdr{font-size:18px;font-weight:700;margin:0 0 6px}.sub{font-size:12px;color:#98a6bd;margin:0 0 14px}"
                    + ".row{display:flex;align-items:center;gap:8px;padding:10px 12px;margin-bottom:8px;border-radius:12px;background:#161c26}"
                    + ".idx{width:24px;font-size:12px;color:#98a6bd;font-weight:700}.nm{flex:1;font-size:14px;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}"
                    + ".btn{padding:6px 10px;border-radius:8px;border:0;background:rgba(255,255,255,.12);color:#f5f5f7;font-size:13px;font-weight:700}"
                    + ".bar{position:fixed;left:0;right:0;bottom:0;padding:12px 14px;background:rgba(13,15,20,.95);display:flex;gap:10px}"
                    + ".pri{flex:1;height:42px;border-radius:10px;border:0;background:#f5f5f7;color:#0d0f14;font-size:15px;font-weight:700}"
                    + ".sec{flex:0 0 104px;height:42px;border-radius:10px;border:0;background:rgba(255,255,255,.14);color:#f5f5f7;font-size:14px;font-weight:700}"
                    + "</style></head><body><div class='hdr'>频道排台 · "
                    + safeGroup
                    + "</div><p class='sub'>点击 ↑ / ↓ / 置顶调整顺序，保存后实时同步到电视。</p>"
                    + "<div id='list'></div>"
                    + "<div class='bar'><button class='sec' id='resetBtn'>恢复默认</button>"
                    + "<button class='pri' id='saveBtn'>保存到电视</button></div>"
                    + "<script>const BASE='"
                    + basePath
                    + "';let items="
                    + safeJson
                    + ";const el=document.getElementById('list');"
                    + "function mv(i,j){if(j<0||j>=items.length||i===j)return;const [x]=items.splice(i,1);items.splice(j,0,x);render();sync();}"
                    + "function render(){el.innerHTML='';items.forEach((it,i)=>{const r=document.createElement('div');r.className='row';"
                    + "const n=document.createElement('div');n.className='idx';n.textContent=i+1;"
                    + "const t=document.createElement('div');t.className='nm';t.textContent=it.name;"
                    + "const top=document.createElement('button');top.className='btn';top.textContent='置顶';top.onclick=()=>mv(i,0);"
                    + "const up=document.createElement('button');up.className='btn';up.textContent='↑';up.onclick=()=>mv(i,i-1);"
                    + "const dn=document.createElement('button');dn.className='btn';dn.textContent='↓';dn.onclick=()=>mv(i,i+1);"
                    + "r.append(n,t,top,up,dn);el.appendChild(r);});}"
                    + "async function sync(){await fetch(BASE+'/save',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({keys:items.map(x=>x.key)})});}"
                    + "document.getElementById('saveBtn').onclick=sync;"
                    + "document.getElementById('resetBtn').onclick=async()=>{const res=await fetch(BASE+'/reset',{method:'POST'});if(res.ok){const data=await res.json();if(data&&Array.isArray(data.items)){items=data.items;render();}}};"
                    + "render();</script></body></html>";
        }

        private static String readExact(InputStream in, int length) throws IOException {
            if (length <= 0) return "";
            ByteArrayOutputStream out = new ByteArrayOutputStream(length);
            byte[] buf = new byte[Math.min(4096, length)];
            int remaining = length;
            while (remaining > 0) {
                int n = in.read(buf, 0, Math.min(buf.length, remaining));
                if (n < 0) break;
                out.write(buf, 0, n);
                remaining -= n;
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }

        private static void writeHtml(OutputStream out, int code, String html) throws IOException {
            byte[] data = html.getBytes(StandardCharsets.UTF_8);
            String head =
                    "HTTP/1.1 "
                            + code
                            + " OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: "
                            + data.length
                            + "\r\nCache-Control: no-store\r\nContent-Security-Policy: "
                            + CSP
                            + "\r\nConnection: close\r\n\r\n";
            out.write(head.getBytes(StandardCharsets.US_ASCII));
            out.write(data);
            out.flush();
        }

        private static void writeJson(OutputStream out, int code, String json) throws IOException {
            byte[] data = json.getBytes(StandardCharsets.UTF_8);
            String status = code == 200 ? "OK" : code == 403 ? "Forbidden" : "Error";
            String head =
                    "HTTP/1.1 "
                            + code
                            + " "
                            + status
                            + "\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: "
                            + data.length
                            + "\r\nCache-Control: no-store\r\nContent-Security-Policy: "
                            + CSP
                            + "\r\nConnection: close\r\n\r\n";
            out.write(head.getBytes(StandardCharsets.US_ASCII));
            out.write(data);
            out.flush();
        }

        @Override
        public void close() {
            closed = true;
            try {
                socket.close();
            } catch (IOException ignored) {
            }
            workers.shutdownNow();
        }
    }
}
