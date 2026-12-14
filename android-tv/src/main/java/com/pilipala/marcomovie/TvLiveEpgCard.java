package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Shared read-only current and upcoming programme content. Actions belong to the host. */
final class TvLiveEpgCard extends LinearLayout {
    enum Mode { GUIDE, DRAWER, BANNER }

    private final MainActivity a;
    private final Mode mode;
    private final ImageView logo;
    private final TextView monogram;
    private final TextView header;
    private final TextView number;
    private final TextView meta;
    private final View metaRow;
    private final LiveQualityPolicy.MetricsSnapshot metrics = new LiveQualityPolicy.MetricsSnapshot();
    private final TextView nowHeading;
    private final TextView nowTitle;
    private final TvLiveProgressView progress;
    private final TextView nextHeading;
    private final TextView[] next;
    private String boundLogo;

    TvLiveEpgCard(MainActivity a, Mode mode) {
        super(a);
        this.a = a;
        this.mode = mode;
        setOrientation(VERTICAL);
        setGravity(Gravity.TOP);
        boolean overVideo = mode != Mode.GUIDE;

        FrameLayout logoBox = new FrameLayout(a);
        int logoWidth = mode == Mode.GUIDE ? 72 : 48;
        monogram = label(TvLiveStyle.T_SUB, TvLiveStyle.TEXT, overVideo);
        monogram.setGravity(Gravity.CENTER);
        monogram.setTypeface(null, Typeface.BOLD);
        monogram.setBackground(TvLiveStyle.badge(a, TvLiveStyle.RAIL));
        logoBox.addView(monogram, new FrameLayout.LayoutParams(-1, -1));
        logo = new ImageView(a);
        logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
        logo.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        logoBox.addView(logo, new FrameLayout.LayoutParams(-1, -1));
        if (mode != Mode.BANNER) {
            LayoutParams lp = new LayoutParams(a.dp(logoWidth), a.dp(logoWidth * 3 / 4));
            lp.bottomMargin = a.dp(TvLiveStyle.GRID);
            addView(logoBox, lp);
        }

        LinearLayout channelHeader = a.row();
        channelHeader.setGravity(Gravity.CENTER_VERTICAL);
        number = label(TvLiveStyle.T_BODY, TvLiveStyle.MUTED, overVideo);
        number.setTypeface(Typeface.MONOSPACE);
        LayoutParams numberParams = new LayoutParams(-2, -2);
        numberParams.rightMargin = a.dp(8);
        channelHeader.addView(number, numberParams);
        header = label(TvLiveStyle.T_H1, TvLiveStyle.TEXT, overVideo);
        header.setTypeface(null, Typeface.BOLD);
        channelHeader.addView(header, new LayoutParams(0, -2, 1f));
        if (mode != Mode.BANNER) addView(channelHeader, new LayoutParams(-1, -2));

        LinearLayout live = a.row();
        live.setGravity(Gravity.CENTER_VERTICAL);
        View dot = new View(a);
        dot.setBackground(TvLiveStyle.rounded(a, TvLiveStyle.LIVE, 4));
        LayoutParams dotParams = new LayoutParams(a.dp(8), a.dp(8));
        dotParams.rightMargin = a.dp(TvLiveStyle.GRID);
        live.addView(dot, dotParams);
        meta = label(TvLiveStyle.T_CAP, TvLiveStyle.MUTED, overVideo);
        live.addView(meta, new LayoutParams(0, -2, 1f));
        metaRow = live;
        if (mode != Mode.BANNER) addView(metaRow, rowParams(4));
        nowHeading = label(TvLiveStyle.T_CAP, TvLiveStyle.MUTED, overVideo);
        addView(nowHeading, rowParams(mode == Mode.BANNER ? 0 : 12));
        nowTitle = label(TvLiveStyle.T_H2, TvLiveStyle.TEXT, overVideo);
        addView(nowTitle, rowParams(2));
        progress = new TvLiveProgressView(a);
        LayoutParams progressParams = new LayoutParams(-1, a.dp(2));
        progressParams.topMargin = a.dp(4);
        addView(progress, progressParams);

        nextHeading = label(TvLiveStyle.T_CAP, TvLiveStyle.MUTED, overVideo);
        nextHeading.setText("接下来");
        addView(nextHeading, rowParams(mode == Mode.BANNER ? 4 : 12));
        next = new TextView[mode == Mode.BANNER ? 1 : 3];
        for (int i = 0; i < next.length; i++) {
            next[i] = label(TvLiveStyle.T_SUB, TvLiveStyle.TEXT, overVideo);
            addView(next[i], rowParams(3));
        }
        bind(null);
    }

    private TextView label(float size, int color, boolean overVideo) {
        TextView text = a.text("", size, color);
        text.setSingleLine(true);
        text.setEllipsize(TextUtils.TruncateAt.END);
        if (overVideo) TvLiveStyle.videoShadow(a, text);
        return text;
    }

    private LayoutParams rowParams(int top) {
        LayoutParams lp = new LayoutParams(-1, -2);
        lp.topMargin = a.dp(top);
        return lp;
    }

    void bind(ChannelVm vm) {
        boolean empty = vm == null;
        if (mode != Mode.BANNER) {
            number.setText(empty ? "" : vm.numberLabel);
            number.setVisibility(empty || vm.numberLabel.isEmpty() ? GONE : VISIBLE);
            header.setText(empty ? "选择频道" : vm.name);
            String rawMetrics = a.prefs == null ? "" : a.prefs.getString(Prefs.LIVE_STREAM_METRICS, "");
            String udpxy = a.prefs == null ? "" : a.prefs.getString(Prefs.LIVE_UDPXY_URL, "");
            meta.setText(empty ? "" : vm.liveMeta(metrics.read(rawMetrics), udpxy));
            metaRow.setVisibility(empty || vm.lineCount == 0 ? GONE : VISIBLE);
            TvLiveStyle.bindMonogram(monogram, empty ? "" : vm.name);
            String image = empty ? "" : vm.logo;
            if (!image.equals(boundLogo)) {
                boundLogo = image;
                TvLiveChannelDrawer.bindChannelLogo(a, logo, monogram, image);
            }
        }
        String range = empty ? "" : vm.nowRange;
        nowHeading.setText(range.isEmpty() ? "正在播出" : "正在播出 · " + range);
        nowTitle.setText(empty || vm.nowTitle.isEmpty() ? "暂无节目单" : vm.nowTitle);
        progress.bind(empty ? 0 : vm.progress, !empty && vm.hasProgress);
        int count = empty ? 0 : Math.min(next.length, vm.upcoming.size());
        nextHeading.setVisibility(count == 0 ? GONE : VISIBLE);
        for (int i = 0; i < next.length; i++) {
            next[i].setText(i < count ? vm.upcoming.get(i) : "");
            next[i].setVisibility(i < count ? VISIBLE : GONE);
        }
    }

    void releaseLogo() {
        ImageLoader.unbindBitmapTarget(a, logo);
        logo.setImageDrawable(null);
        boundLogo = null;
    }
}
