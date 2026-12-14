package com.pilipala.marcomovie;

import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Set;

/** Read-only display snapshot for a channel. Building it does not run on the focus path. */
final class ChannelVm {
    private static final int MAX_UPCOMING = 3;

    final LiveCatalog.Channel channel;
    final String channelOrderKey;
    final int number;
    final String numberLabel;
    final String name;
    final String logo;
    final String nowTitle;
    final String nowRange;
    final String rowProgram;
    final List<String> upcoming;
    final int progress;
    final boolean hasProgress;
    final boolean favorite;
    final boolean catchup;
    final int lineCount;
    final String lineTag;
    private final long snapshotMinute;

    private ChannelVm(
            LiveCatalog.Channel channel, String orderKey, int number, boolean favorite,
            LiveEpgService.Guide guide, long nowMs) {
        this.channel = channel;
        channelOrderKey = orderKey;
        this.number = number;
        numberLabel = formatNumber(number);
        name = clean(channel.name);
        logo = clean(channel.logo);
        this.favorite = favorite;
        snapshotMinute = nowMs / 60_000L;
        catchup = LiveEpgService.supportsCatchup(channel);
        lineCount = channel.streams.size();
        lineTag = lineCount > 1 ? lineCount + " 线" : "";

        LiveEpgService.Program current = null;
        List<String> next = new ArrayList<>(MAX_UPCOMING);
        String nextRow = "";
        if (guide != null) {
            for (LiveEpgService.Program program :
                    guide.programsFor(channel.id, channel.options.get("tvg-name"), name)) {
                if (current == null && program.isLiveAt(nowMs)) current = program;
                if (program.startMs > nowMs && next.size() < MAX_UPCOMING) {
                    String label = withRange(program.timeRangeLabel(), program.title);
                    if (next.isEmpty()) nextRow = "即将 " + label;
                    next.add(label);
                }
                if (current != null && next.size() == MAX_UPCOMING) break;
            }
        }
        String inlineNow = clean(channel.options.get("epg"));
        String inlineNext = clean(channel.options.get("epg-next"));
        if (next.isEmpty() && !inlineNext.isEmpty()) next.add(inlineNext);
        upcoming = Collections.unmodifiableList(next);
        nowTitle = current == null ? inlineNow : current.title;
        nowRange = current == null ? "" : current.timeRangeLabel();
        hasProgress = current != null && current.startMs > 0L && current.stopMs > current.startMs;
        progress = hasProgress ? computeProgress(current.startMs, current.stopMs, nowMs) : 0;
        rowProgram = current != null ? withRange(nowRange, nowTitle)
                : !nextRow.isEmpty() ? nextRow
                : !inlineNow.isEmpty() ? inlineNow
                : !inlineNext.isEmpty() ? "即将 " + inlineNext : "";
    }

    static ChannelVm of(
            LiveCatalog.Channel channel, String orderKey, int number, Set<String> favorites,
            LiveEpgService.Guide guide, long nowMs) {
        boolean favorite = favorites != null
                && !favorites.isEmpty()
                && favorites.contains(LiveSession.channelFavoriteKey(channel));
        return new ChannelVm(channel, orderKey, number, favorite, guide, nowMs);
    }

    static List<ChannelVm> build(
            List<LiveCatalog.Channel> group, List<LiveCatalog.Channel> tuneOrder,
            Set<String> favorites, LiveEpgService.Guide guide, long nowMs) {
        List<String> keys = LiveSession.assignGroupChannelKeys(group);
        IdentityHashMap<LiveCatalog.Channel, Integer> numbers = new IdentityHashMap<>();
        for (int i = 0; i < tuneOrder.size(); i++) {
            LiveCatalog.Channel channel = tuneOrder.get(i);
            if (!numbers.containsKey(channel)) numbers.put(channel, i + 1);
        }
        List<ChannelVm> rows = new ArrayList<>(group.size());
        for (int i = 0; i < group.size(); i++) {
            LiveCatalog.Channel channel = group.get(i);
            if (channel == null) continue;
            Integer number = numbers.get(channel);
            rows.add(of(channel, keys.get(i), number == null ? 0 : number, favorites, guide, nowMs));
        }
        return Collections.unmodifiableList(rows);
    }

    private ChannelVm(ChannelVm row, int number) {
        channel = row.channel;
        channelOrderKey = row.channelOrderKey;
        this.number = number;
        numberLabel = formatNumber(number);
        name = row.name;
        logo = row.logo;
        nowTitle = row.nowTitle;
        nowRange = row.nowRange;
        rowProgram = row.rowProgram;
        upcoming = row.upcoming;
        progress = row.progress;
        hasProgress = row.hasProgress;
        favorite = row.favorite;
        catchup = row.catchup;
        lineCount = row.lineCount;
        lineTag = row.lineTag;
        snapshotMinute = row.snapshotMinute;
    }

    static void renumberMovedRows(List<ChannelVm> rows, int from, int to, Set<LiveCatalog.Channel> fixed) {
        ChannelVm first = rows.get(from);
        ChannelVm second = rows.get(to);
        // A channel numbered in the favorites group keeps that number in every other group.
        if (first.number > 0 && second.number > 0
                && !fixed.contains(first.channel) && !fixed.contains(second.channel)) {
            rows.set(from, new ChannelVm(first, second.number));
            rows.set(to, new ChannelVm(second, first.number));
        }
    }

    static int computeProgress(long startMs, long stopMs, long nowMs) {
        if (startMs <= 0 || stopMs <= startMs || nowMs <= startMs) return 0;
        if (nowMs >= stopMs) return 1000;
        return (int) Math.round(1000d * (nowMs - startMs) / (stopMs - startMs));
    }

    ChannelVm refreshProgrammes(LiveEpgService.Guide guide, long nowMs) {
        if (guide == null || snapshotMinute == nowMs / 60_000L) return this;
        return new ChannelVm(channel, channelOrderKey, number, favorite, guide, nowMs);
    }

    static long nextMinuteDelay(long nowMs) {
        return 60_000L - nowMs % 60_000L;
    }

    String liveMeta(java.util.Map<String, LiveQualityPolicy.Metrics> metrics, String udpxy) {
        LiveQualityPolicy.Metrics best = null;
        for (LiveCatalog.Stream stream : channel.streams) {
            String url = LiveQualityPolicy.rewriteMulticastUrl(stream.url, udpxy);
            LiveQualityPolicy.Metrics measurement = metrics.get(LiveQualityPolicy.metricKey(url));
            if (measurement != null && measurement.minEdge() > 0
                    && (best == null || measurement.maxEdge() > best.maxEdge())) {
                best = measurement;
            }
        }
        return "直播 · " + (best == null ? "" : best.resolutionBadge().substring(2) + " · ")
                + lineCount + " 线路";
    }

    static String formatNumber(int number) {
        if (number <= 0) return "";
        if (number < 10) return "00" + number;
        if (number < 100) return "0" + number;
        return Integer.toString(number);
    }

    private static String clean(String value) {
        return value == null ? "" : value.trim();
    }

    private static String withRange(String range, String title) {
        return range.isEmpty() ? title : title + "  " + range;
    }
}
