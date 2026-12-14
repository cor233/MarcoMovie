package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/** Date tabs and recycled programme rows for the current live session. */
final class TvLiveEpgDialog {
    private static final String[] DAY_LABELS = {"前天", "昨天", "今天", "明天"};
    private final MainActivity a;
    private final LiveSession session;
    private final LiveCatalog.Channel channel;
    private final boolean catchup;
    private final int catchupDays;
    private final TvLiveModal modal;
    private final LinearLayout panel;
    private final RecyclerView list;
    private final LinearLayoutManager layout;
    private final TextView empty;
    private final TvLivePill retry;
    private final TextView warning;
    private final int today;
    private final HorizontalScrollView dateScroll;
    private final TvLivePill[] tabs;
    private final ProgrammeAdapter adapter = new ProgrammeAdapter();
    private final SimpleDateFormat timeFormat = new SimpleDateFormat("HH:mm", Locale.ROOT);
    private List<LiveEpgService.Program> programmes = Collections.emptyList();
    private List<LiveEpgService.Program> rows = Collections.emptyList();
    private int day;
    private int pendingFocus = RecyclerView.NO_POSITION;
    private long now;
    private String emptyMessage = "";

    private TvLiveEpgDialog(MainActivity a, LiveSession session, LiveCatalog.Channel channel, boolean inPlayer) {
        this.a = a;
        this.session = session;
        this.channel = channel;
        catchup = LiveEpgService.supportsCatchup(channel);
        catchupDays = LiveEpgService.catchupDays(channel);
        today = catchup ? Math.max(2, catchupDays) : 2;
        day = today;
        tabs = new TvLivePill[today + 2];
        modal = new TvLiveModal(a, session, inPlayer, false);
        panel = a.vertical();
        panel.setTag("live-epg-dialog");
        panel.setPadding(a.dp(24), a.dp(18), a.dp(24), a.dp(16));
        panel.setBackground(TvLiveStyle.panel(a, TvLiveStyle.PANEL_RADIUS));

        LinearLayout header = a.row();
        header.setGravity(Gravity.CENTER_VERTICAL);
        TextView title = text(channel.name + " · 节目单", TvLiveStyle.T_H1, TvLiveStyle.TEXT);
        title.setTypeface(null, Typeface.BOLD);
        header.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));
        if (catchup) header.addView(text("支持回看 " + catchupDays + " 天", TvLiveStyle.T_SUB, TvLiveStyle.CATCHUP));
        panel.addView(header, new LinearLayout.LayoutParams(-1, a.dp(40)));

        LinearLayout dates = a.row();
        dates.setGravity(Gravity.CENTER_VERTICAL);
        dateScroll = new HorizontalScrollView(a);
        dateScroll.setHorizontalScrollBarEnabled(false);
        dateScroll.setFocusable(false);
        dateScroll.setFillViewport(true);
        LinearLayout dateTabs = a.row();
        dateTabs.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        Calendar date = Calendar.getInstance();
        date.add(Calendar.DAY_OF_YEAR, -today);
        SimpleDateFormat dayLabel = new SimpleDateFormat("MM-dd", Locale.ROOT);
        for (int i = 0; i < tabs.length; i++) {
            final int target = i;
            int labelIndex = i - today + 2;
            String label = labelIndex < 0 ? dayLabel.format(date.getTime()) : DAY_LABELS[labelIndex];
            TvLivePill tab = new TvLivePill(a, label, null, "live-epg-day-offset-" + (i - today),
                    () -> selectDay(target, true));
            date.add(Calendar.DAY_OF_YEAR, 1);
            tabs[i] = tab;
            tab.setOnKeyListener((view, key, event) -> {
                if (key != android.view.KeyEvent.KEYCODE_DPAD_DOWN
                        || event.getAction() != android.view.KeyEvent.ACTION_DOWN) return false;
                selectDay(target, true);
                return true;
            });
            LinearLayout.LayoutParams tabParams = new LinearLayout.LayoutParams(a.dp(86), a.dp(TvLiveStyle.PILL_HEIGHT));
            tabParams.rightMargin = a.dp(TvLiveStyle.GRID);
            dateTabs.addView(tab, tabParams);
        }
        dateScroll.addView(dateTabs, new HorizontalScrollView.LayoutParams(-2, -1));
        dates.addView(dateScroll, new LinearLayout.LayoutParams(0, -1, 1f));
        if (inPlayer && a.playbackControls.resolved != null
                && a.playbackControls.resolved.media.optBoolean("catchupReplay")) {
            dates.addView(new TvLivePill(a, "返回实时直播", TvLiveGlyphs.Icon.PLAY, "live-epg-return",
                    () -> modal.finish(() -> LiveController.tuneLive(a, session.index, LiveController.AUTO_QUALITY))),
                    new LinearLayout.LayoutParams(a.dp(136), a.dp(TvLiveStyle.PILL_HEIGHT)));
        }
        panel.addView(dates, new LinearLayout.LayoutParams(-1, a.dp(54)));
        warning = text("节目单过大，已截断", TvLiveStyle.T_SUB, TvLiveStyle.LIVE);
        warning.setVisibility(View.GONE);
        panel.addView(warning, new LinearLayout.LayoutParams(-1, a.dp(26)));

        empty = text("", TvLiveStyle.T_BODY, TvLiveStyle.MUTED);
        empty.setGravity(Gravity.CENTER);
        panel.addView(empty, new LinearLayout.LayoutParams(-1, 0, 1f));
        retry = new TvLivePill(a, "重试节目单", TvLiveGlyphs.Icon.REFRESH, "live-epg-retry", () -> requestGuide(true));
        retry.setVisibility(View.GONE);
        panel.addView(retry, new LinearLayout.LayoutParams(-1, a.dp(TvLiveStyle.PILL_HEIGHT)));
        list = new RecyclerView(a);
        list.setTag("live-epg-list");
        list.setClipToPadding(false);
        list.setItemAnimator(null);
        list.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        layout = new LinearLayoutManager(a) {
            @Override
            public void onLayoutCompleted(RecyclerView.State state) {
                super.onLayoutCompleted(state);
                if (pendingFocus == RecyclerView.NO_POSITION) return;
                RecyclerView.ViewHolder row = list.findViewHolderForAdapterPosition(pendingFocus);
                if (row != null) {
                    pendingFocus = RecyclerView.NO_POSITION;
                    row.itemView.requestFocus();
                }
            }
        };
        list.setLayoutManager(layout);
        list.setAdapter(adapter);
        panel.addView(list, new LinearLayout.LayoutParams(-1, 0, 1f));
    }

    static void show(MainActivity a, LiveSession session, LiveCatalog.Channel channel, boolean inPlayer) {
        if (a.isFinishing() || a.liveSession != session || (inPlayer && a.playbackControls == null)) return;
        TvLiveEpgDialog dialog = new TvLiveEpgDialog(a, session, channel, inPlayer);
        boolean loading = session.epgGuide == null && !LiveEpgService.firstEpgUrl(session.catalog,
                a.prefs.getString(Prefs.LIVE_EPG_URL, "")).isEmpty();
        dialog.bind(session.epgGuide, loading, session.epgLoadFailed, false);
        dialog.modal.present(dialog.panel, Math.min(a.dp(880), a.windowWidth() - a.dp(64)),
                Math.min(a.dp(470), a.getWindow().getDecorView().getHeight() - a.dp(32)), dialog.tabs[dialog.today]);
        dialog.dateScroll.post(() -> {
            View todayTab = dialog.tabs[dialog.today];
            View tomorrowTab = dialog.tabs[dialog.today + 1];
            dialog.dateScroll.scrollTo(Math.max(todayTab.getLeft() - a.dp(188),
                    tomorrowTab.getRight() - dialog.dateScroll.getWidth()), 0);
        });
        if (loading || session.epgLoading) dialog.requestGuide(false);
    }

    private void requestGuide(boolean force) {
        if (force) {
            tabs[day].requestFocus();
            bind(session.epgGuide, true, false, false);
        }
        LiveController.ensureEpgGuideAsync(a, session, force, (guide, update) -> {
            if (modal.isShowing() && a.liveSession == session) {
                boolean failed = update == LiveSession.EpgUpdate.SUPERSEDED
                        || (update == LiveSession.EpgUpdate.COMPLETE && session.epgLoadFailed);
                boolean loading = update == LiveSession.EpgUpdate.SNAPSHOT && guide == null;
                bind(guide, loading, failed, tabs[day].hasFocus());
            }
        });
    }

    private void bind(LiveEpgService.Guide guide, boolean loading, boolean failed, boolean moveFocus) {
        warning.setVisibility(guide != null && guide.truncated() ? View.VISIBLE : View.GONE);
        programmes = guide == null ? Collections.emptyList()
                : guide.programsFor(channel.id, channel.options.get("tvg-name"), channel.name);
        String inline = channel.options.get("epg");
        retry.setVisibility(failed ? View.VISIBLE : View.GONE);
        emptyMessage = failed ? "节目单加载失败，可重试"
                : loading ? "正在加载节目单…"
                : inline != null && !inline.trim().isEmpty() ? "正在播出 · " + inline.trim() : "该日期暂无节目单";
        selectDay(day, moveFocus || !modal.isShowing());
    }

    private void selectDay(int target, boolean moveFocus) {
        day = target;
        now = System.currentTimeMillis();
        Calendar midnight = Calendar.getInstance();
        midnight.setTimeInMillis(now);
        midnight.set(Calendar.HOUR_OF_DAY, 0);
        midnight.set(Calendar.MINUTE, 0);
        midnight.set(Calendar.SECOND, 0);
        midnight.set(Calendar.MILLISECOND, 0);
        midnight.add(Calendar.DAY_OF_YEAR, day - today);
        long start = midnight.getTimeInMillis();
        midnight.add(Calendar.DAY_OF_YEAR, 1);
        long end = midnight.getTimeInMillis();
        List<LiveEpgService.Program> next = new ArrayList<>();
        int current = -1;
        int first = -1;
        for (LiveEpgService.Program programme : programmes) {
            if (programme.startMs >= end || (programme.startMs < start && programme.stopMs <= start)) continue;
            if (programme.isLiveAt(now)) current = next.size();
            if (first < 0 && (programme.stopMs <= 0 || programme.stopMs > now || canReplay(programme))) {
                first = next.size();
            }
            next.add(programme);
        }
        for (int i = 0; i < tabs.length; i++) {
            tabs[i].setIdle(i == day ? TvLiveStyle.ROW_SELECTED : TvLiveStyle.ROW);
            tabs[i].setSelected(i == day);
        }
        rows = next;
        pendingFocus = moveFocus ? (current >= 0 ? current : first)
                : RecyclerView.NO_POSITION;
        empty.setText(emptyMessage);
        empty.setVisibility(rows.isEmpty() ? View.VISIBLE : View.GONE);
        list.setVisibility(rows.isEmpty() ? View.GONE : View.VISIBLE);
        adapter.notifyDataSetChanged();
        layout.scrollToPositionWithOffset(Math.max(0, current >= 0 ? current : first), 0);
        if (moveFocus && pendingFocus == RecyclerView.NO_POSITION) {
            View fallback = rows.isEmpty() && retry.getVisibility() == View.VISIBLE ? retry : tabs[day];
            fallback.requestFocus();
        }
    }

    private boolean canReplay(LiveEpgService.Program programme) {
        return catchup && programme.stopMs > 0 && programme.stopMs <= now
                && programme.startMs >= now - catchupDays * 24L * 3600L * 1000L;
    }

    private TextView text(String value, float size, int color) {
        TextView text = a.text(value, size, color);
        text.setGravity(Gravity.CENTER_VERTICAL);
        text.setSingleLine(true);
        text.setEllipsize(TextUtils.TruncateAt.END);
        return text;
    }

    private final class ProgrammeAdapter extends RecyclerView.Adapter<ProgrammeRow> {
        @Override public int getItemCount() { return rows.size(); }

        @Override
        public ProgrammeRow onCreateViewHolder(ViewGroup parent, int type) {
            return new ProgrammeRow(a.row());
        }

        @Override
        public void onBindViewHolder(ProgrammeRow holder, int position) {
            LiveEpgService.Program programme = rows.get(position);
            boolean current = programme.isLiveAt(now);
            boolean past = programme.stopMs > 0 && programme.stopMs <= now;
            boolean replay = canReplay(programme);
            boolean available = !past || replay;
            holder.row.setTag(current ? "live-epg-current" : replay ? "live-epg-replay" : "live-epg-programme");
            holder.row.setFocusable(available);
            holder.row.setFocusableInTouchMode(available);
            holder.row.setClickable(replay);
            holder.row.setAlpha(available ? 1f : .5f);
            holder.row.setNextFocusUpId(position == 0 ? tabs[day].getId() : View.NO_ID);
            holder.clock.setText(timeFormat.format(new Date(programme.startMs)));
            holder.title.setText(programme.title);
            long minutes = Math.max(1L, (programme.startMs - now + 59999L) / 60000L);
            holder.badge.setText(current ? "直播中" : replay ? "回看" : past ? "已播"
                    : minutes < 60 ? minutes + " 分钟后" : timeFormat.format(new Date(programme.startMs)) + " 开始");
            holder.row.setOnClickListener(replay ? view -> modal.finish(() -> {
                if (a.liveSession == session) LiveController.playCatchupProgram(a, channel, programme);
            }) : null);
            holder.row.setClickable(replay);
            holder.current = current;
            holder.replay = replay;
            holder.style(holder.row.isFocused());
        }
    }

    private final class ProgrammeRow extends RecyclerView.ViewHolder {
        final LinearLayout row;
        final TextView clock;
        final TextView title;
        final TextView badge;
        boolean current;
        boolean replay;

        ProgrammeRow(LinearLayout row) {
            super(row);
            this.row = row;
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(a.dp(14), 0, a.dp(14), 0);
            row.setLayoutParams(new RecyclerView.LayoutParams(-1, a.dp(48)));
            row.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
            UiCompat.setDefaultFocusHighlightEnabled(row, false);
            FocusMotion.prepare(a, row);
            clock = text("", TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
            clock.setTypeface(Typeface.MONOSPACE);
            row.addView(clock, new LinearLayout.LayoutParams(a.dp(80), -1));
            title = text("", TvLiveStyle.T_BODY, TvLiveStyle.TEXT);
            row.addView(title, new LinearLayout.LayoutParams(0, -1, 1f));
            badge = text("", TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
            row.addView(badge, new LinearLayout.LayoutParams(-2, -1));
            row.setOnFocusChangeListener((view, focused) -> style(focused));
        }

        void style(boolean focused) {
            TvLiveStyle.styleRow(a, row, focused, current);
            clock.setTextColor(focused ? TvLiveStyle.FOCUS_TEXT : TvLiveStyle.MUTED);
            title.setTextColor(focused ? TvLiveStyle.FOCUS_TEXT : TvLiveStyle.TEXT);
            badge.setTextColor(focused ? TvLiveStyle.FOCUS_TEXT
                    : current ? TvLiveStyle.LIVE : replay ? TvLiveStyle.CATCHUP : TvLiveStyle.MUTED);
        }
    }
}
