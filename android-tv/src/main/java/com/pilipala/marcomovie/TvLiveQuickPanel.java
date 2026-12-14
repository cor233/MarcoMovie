package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.Locale;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/** The in-player shortcut sheet. Line labels and checked indexes come from the playback episode. */
final class TvLiveQuickPanel {
    private final MainActivity a;
    private final PlaybackControls owner;
    private final LiveSession session;
    private final int index;
    private final LiveCatalog.Channel channel;
    private final TvLiveModal modal;
    private final LinearLayout panel;
    private final LinearLayout items;
    private View highlightedLine;

    private TvLiveQuickPanel(MainActivity a) {
        this.a = a;
        owner = a.playbackControls;
        session = a.liveSession;
        index = session.index;
        channel = session.channels.get(index);
        modal = new TvLiveModal(a, session, true, true);
        panel = a.vertical();
        panel.setTag("live-quick-panel");
        panel.setPadding(a.dp(16), a.dp(18), a.dp(16), a.dp(16));
        panel.setBackground(TvLiveStyle.panel(a, 0));
        TextView title = text("线路与设置", TvLiveStyle.T_H1, TvLiveStyle.TEXT);
        title.setTypeface(null, Typeface.BOLD);
        panel.addView(title, new LinearLayout.LayoutParams(-1, a.dp(38)));
        panel.addView(text(channel.name, TvLiveStyle.T_SUB, TvLiveStyle.MUTED),
                new LinearLayout.LayoutParams(-1, a.dp(26)));

        TvScrollView scroll = new TvScrollView(a);
        scroll.setFillViewport(true);
        scroll.setVerticalScrollBarEnabled(false);
        items = a.vertical();
        items.setPadding(0, a.dp(4), 0, a.dp(8));
        scroll.addView(items, new ScrollView.LayoutParams(-1, -2));
        panel.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1f));
    }

    static void show(MainActivity a) {
        if (!LiveController.isTvLivePlayback(a) || a.playbackControls.dialogOpen
                || a.liveSession.index < 0 || a.liveSession.index >= a.liveSession.channels.size()) return;
        new TvLiveQuickPanel(a).show();
    }

    private void show() {
        buildLines();
        addHeading("播放设置");
        View epg = action("节目单与回看", "", TvLiveGlyphs.Icon.HISTORY, TvLiveStyle.TEXT,
                "live-quick-epg", () -> modal.finish(() -> LiveController.showEpgAndCatchupDialog(a)));
        String[] aspects = {"自适应", "全屏", "16:9", "4:3", "裁切填充"};
        String[] decoders = {"自动", "硬件", "软件"};
        Runnable reopen = () -> show(a);
        action("画面比例", prefLabel(Prefs.ASPECT, aspects), TvLiveGlyphs.Icon.CHEVRON_RIGHT,
                TvLiveStyle.TEXT, "live-quick-aspect", () -> modal.finish(() -> owner.aspect(reopen)));
        action("解码", prefLabel(Prefs.DECODER_MODE, decoders), TvLiveGlyphs.Icon.CHEVRON_RIGHT,
                TvLiveStyle.TEXT, "live-quick-decoder", () -> modal.finish(() -> owner.decoder(reopen)));
        boolean favorite = LivePreferences.loadFavorites(a).contains(LiveSession.channelFavoriteKey(channel));
        action(favorite ? "取消收藏" : "收藏此频道", "",
                favorite ? TvLiveGlyphs.Icon.STAR : TvLiveGlyphs.Icon.STAR_OUTLINE,
                TvLiveStyle.TEXT, "live-quick-favorite", () -> modal.finish(() -> {
                    boolean added = LivePreferences.toggleFavorite(a, channel);
                    if (a.liveOsd != null) a.liveOsd.status(added ? "已收藏" : "已取消收藏");
                }));
        action("更多播放设置", "", TvLiveGlyphs.Icon.CHEVRON_RIGHT, TvLiveStyle.TEXT,
                "live-quick-more", () -> modal.finish(() -> owner.moreLiveSettings(0, reopen)));
        int width = Math.min(a.dp(360), a.windowWidth());
        modal.present(panel, width, WindowManager.LayoutParams.MATCH_PARENT,
                highlightedLine != null ? highlightedLine : epg);
    }

    private void buildLines() {
        JSONArray choices = LiveController.liveQualityChoices(owner);
        int selected = LiveController.liveQualityIndex(owner, choices.length());
        Map<String, LiveQualityPolicy.Metrics> metrics = LiveQualityPolicy.parseMetrics(
                a.prefs.getString(Prefs.LIVE_STREAM_METRICS, ""));
        addHeading("线路");
        if (choices.length() == 0) {
            addHeading("当前线路");
            return;
        }
        long now = System.currentTimeMillis();
        for (int index = 0; index < choices.length(); index++) {
            JSONObject choice = choices.optJSONObject(index);
            if (choice == null) continue;
            String label = choice.optString("name", "线路 " + (index + 1));
            LiveQualityPolicy.Metrics observed = metrics.get(
                    LiveQualityPolicy.metricKey(choice.optString("url", "")));
            boolean failed = observed != null && observed.failAt > observed.okAt;
            String details = "";
            if (failed) {
                long minutes = Math.max(0L, (now - observed.failAt) / 60000L);
                details = minutes == 0 ? "刚刚失败" : minutes < 60 ? "失败于 " + minutes + " 分钟前"
                        : "失败于 " + minutes / 60 + " 小时前";
            } else if (observed != null && observed.firstFrameMs > 0) {
                details = String.format(Locale.ROOT, "首帧 %.1fs", observed.firstFrameMs / 1000f);
            }
            boolean active = index == selected;
            final int qualityIdx = index;
            View row = action(label, details, active ? TvLiveGlyphs.Icon.CHECK : TvLiveGlyphs.Icon.SIGNAL,
                    failed ? TvLiveStyle.FAINT : TvLiveStyle.TEXT, "live-quick-line-" + index,
                    () -> modal.finish(() -> {
                        if (session.index == this.index && qualityIdx != selected) {
                            LiveController.tuneLive(a, this.index, qualityIdx);
                        }
                    }));
            row.setSelected(active);
            if (active) {
                row.setContentDescription(label + "，当前播放线路");
                highlightedLine = row;
            }
        }
    }

    private String prefLabel(String key, String[] labels) {
        int value = Math.max(0, Math.min(labels.length - 1, a.prefs.getInt(key, 0)));
        return labels[value];
    }

    private void addHeading(String label) {
        TextView heading = text(label, TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
        heading.setPadding(a.dp(8), 0, 0, 0);
        items.addView(heading, new LinearLayout.LayoutParams(-1, a.dp(32)));
    }

    private View action(String title, String details, TvLiveGlyphs.Icon icon, int tone,
            String tag, Runnable action) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(a.dp(8), 0, a.dp(8), 0);
        row.setId(View.generateViewId());
        row.setTag(tag);
        row.setFocusable(true);
        row.setFocusableInTouchMode(true);
        row.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(row, false);
        FocusMotion.prepare(a, row);

        TvLiveGlyphs mark = new TvLiveGlyphs(a, icon, tone);
        row.addView(mark, new LinearLayout.LayoutParams(a.dp(18), a.dp(18)));
        LinearLayout copy = a.vertical();
        LinearLayout.LayoutParams copyParams = new LinearLayout.LayoutParams(0, -2, 1f);
        copyParams.leftMargin = a.dp(10);
        row.addView(copy, copyParams);
        TextView label = text(title, TvLiveStyle.T_BODY, tone);
        copy.addView(label);
        TextView detail = text(details, TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
        if (!details.isEmpty()) {
            copy.addView(detail);
        }
        row.setOnFocusChangeListener((view, focused) -> {
            TvLiveStyle.styleControl(a, row, focused, TvLiveStyle.ROW_SELECTED);
            mark.setTone(focused ? TvLiveStyle.FOCUS_TEXT : tone);
            label.setTextColor(focused ? TvLiveStyle.FOCUS_TEXT : tone);
            detail.setTextColor(focused ? TvLiveStyle.FOCUS_TEXT : TvLiveStyle.MUTED);
        });
        TvLiveStyle.styleControl(a, row, false, TvLiveStyle.ROW_SELECTED);
        row.setOnClickListener(view -> action.run());
        LinearLayout.LayoutParams rowParams = new LinearLayout.LayoutParams(-1, a.dp(46));
        rowParams.bottomMargin = a.dp(4);
        items.addView(row, rowParams);
        return row;
    }

    private TextView text(String value, float sp, int color) {
        TextView result = a.text(value, sp, color);
        result.setSingleLine(true);
        result.setEllipsize(TextUtils.TruncateAt.END);
        result.setGravity(Gravity.CENTER_VERTICAL);
        TvLiveStyle.videoShadow(a, result);
        return result;
    }
}
