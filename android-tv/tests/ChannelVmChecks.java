package com.pilipala.marcomovie;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Set;

public final class ChannelVmChecks {
    public static void main(String[] args) throws Exception {
        filteredQualityIndex();
        measuredLiveMetadata();
        programmesAdvanceAtMinuteBoundary();
        numbersFollowMovedRows();
        LiveCatalog.Channel first = channel("新闻台", "news", 3);
        LiveCatalog.Channel second = channel("新闻台", "news-hd", 1);
        first.logo = " http://127.0.0.1/logo.png ";
        first.options.put("catchup", "default");
        second.options.put("epg-next", "天气");

        long base = 1_800_000_000_000L;
        LiveEpgService.Guide guide = new LiveEpgService.Guide();
        guide.addProgram("news", new LiveEpgService.Program("新闻联播", "", base, base + 4000));
        guide.addProgram("news", new LiveEpgService.Program("节目一", "", base + 4000, base + 6000));
        guide.addProgram("news", new LiveEpgService.Program("节目二", "", base + 6000, base + 8000));
        guide.addProgram("news", new LiveEpgService.Program("节目三", "", base + 8000, base + 10000));
        guide.addProgram("news", new LiveEpgService.Program("节目四", "", base + 10000, base + 12000));

        Set<String> favorites = Collections.singleton(LiveSession.channelFavoriteKey(first));
        List<ChannelVm> rows = ChannelVm.build(
                Arrays.asList(first, second), Arrays.asList(second, first), favorites, guide, base + 1000);
        ChannelVm row = rows.get(0);
        check(rows.size() == 2 && row.channel == first, "snapshot preserves the group's display order and identity");
        check(row.number == 2 && row.numberLabel.equals("002") && rows.get(1).number == 1,
                "row numbers follow playback order rather than the display group");
        check(!row.channelOrderKey.equals(rows.get(1).channelOrderKey),
                "same-name channels retain disambiguated order keys");
        check(row.name.equals("新闻台") && row.logo.equals("http://127.0.0.1/logo.png"),
                "channel name and normalized logo are copied into the snapshot");
        check(row.favorite && row.catchup && row.lineCount == 3 && row.lineTag.equals("3 线"),
                "the row builds favorite, catchup and multi-line labels");
        check(rows.get(1).lineTag.isEmpty() && !rows.get(1).catchup,
                "a single-line channel with no catchup suppresses both tags");
        check(row.nowTitle.equals("新闻联播") && !row.nowRange.isEmpty() && row.rowProgram.contains(row.nowRange),
                "the current XMLTV programme supplies title and range");
        check(row.hasProgress && row.progress == 250 && row.upcoming.size() == 3
                        && row.upcoming.get(2).startsWith("节目三"),
                "progress uses a 1000-point scale and upcoming entries are capped at three");
        ChannelVm inline = ChannelVm.of(second, "other", 0, Collections.emptySet(), null, base);
        check(!inline.hasProgress && inline.numberLabel.isEmpty() && !inline.favorite
                        && inline.rowProgram.equals("即将 天气") && inline.upcoming.get(0).equals("天气"),
                "an unnumbered channel falls back to inline upcoming metadata without fake progress");
        second.options.put("epg", " 当前节目 ");
        ChannelVm inlineNow = ChannelVm.of(second, "other", 1050, Collections.emptySet(), null, base);
        check(inlineNow.rowProgram.equals("当前节目") && inlineNow.numberLabel.equals("1050"),
                "inline current metadata takes precedence and four-digit numbers are kept");
        ChannelVm future = ChannelVm.of(first, "news", 12, favorites, guide, base - 1);
        check(future.numberLabel.equals("012") && future.rowProgram.startsWith("即将 ") && !future.hasProgress,
                "future XMLTV programmes retain the upcoming prefix");
        check(ChannelVm.computeProgress(base, base + 100, base - 1) == 0
                        && ChannelVm.computeProgress(base, base + 100, base + 100) == 1000
                        && ChannelVm.computeProgress(base, base + 100, base + 500) == 1000
                        && ChannelVm.computeProgress(base, base, base + 100) == 0,
                "progress clamps both ends and handles invalid durations");
        System.out.println("PASS 12 ChannelVm snapshot checks and 4 live line selection checks");
    }

    private static void programmesAdvanceAtMinuteBoundary() {
        long start = java.time.Instant.parse("2026-12-11T11:00:00Z").toEpochMilli();
        LiveCatalog.Channel fixture = channel("节目时钟", "tick", 0);
        fixture.options.put("epg", "订阅附带信息");
        LiveEpgService.Guide guide = LiveEpgService.parseXmltvString(
                "<tv><channel id=\"tick\"><display-name>节目时钟</display-name></channel>"
                + "<programme channel=\"tick\" start=\"20261211110000 +0000\" stop=\"20261211110200 +0000\">"
                + "<title>新闻</title></programme>"
                + "<programme channel=\"tick\" start=\"20261211110200 +0000\" stop=\"20261211110500 +0000\">"
                + "<title>天气</title></programme></tv>", start);
        ChannelVm first = ChannelVm.of(fixture, "tick", 7, null, guide, start);
        check(first.refreshProgrammes(guide, start + 20_000L) == first
                && ChannelVm.nextMinuteDelay(start + 20_000L) == 40_000L,
                "the snapshot is reused until the next wall-clock minute");
        ChannelVm progressed = first.refreshProgrammes(guide, start + 60_000L);
        ChannelVm next = progressed.refreshProgrammes(guide, start + 120_000L);
        check(progressed.progress == 500 && "天气".equals(next.nowTitle) && next.number == 7,
                "minute refresh starts the next programme and advances the progress of the current one");
        check("订阅附带信息".equals(fixture.options.get("epg")),
                "publishing XMLTV snapshots leaves original catalogue metadata intact");
    }

    private static void numbersFollowMovedRows() {
        LiveCatalog.Channel news = channel("新闻台", "news", 1);
        LiveCatalog.Channel weather = channel("天气台", "weather", 1);
        news.options.put("epg", "新闻");
        List<ChannelVm> rows = new java.util.ArrayList<>(ChannelVm.build(
                Arrays.asList(news, weather), Arrays.asList(news, weather), null, null, 0L));
        Collections.swap(rows, 0, 1);
        ChannelVm.renumberMovedRows(rows, 0, 1, Collections.emptySet());
        check(rows.get(0).channel == weather && "001".equals(rows.get(0).numberLabel)
                        && rows.get(1).channel == news && "002".equals(rows.get(1).numberLabel)
                        && "新闻".equals(rows.get(1).rowProgram),
                "only the number changes on both moved rows, with channel identity and guide metadata intact");
        Collections.swap(rows, 0, 1);
        ChannelVm.renumberMovedRows(rows, 0, 1, Collections.singleton(news));
        check(rows.get(0).number == 2 && rows.get(1).number == 1,
                "moving across a channel numbered in favorites preserves its global number");
    }

    private static void measuredLiveMetadata() {
        LiveCatalog.Channel fixture = channel("测试台", "meta", 2);
        fixture.streams.get(0).url = "http://127.0.0.1/sd.m3u8";
        fixture.streams.get(1).url = "http://127.0.0.1/hd.m3u8?token=fresh";
        ChannelVm vm = ChannelVm.of(fixture, "meta", 1, null, null, 1L);
        java.util.Map<String, LiveQualityPolicy.Metrics> metrics = new java.util.HashMap<>();
        check("直播 · 2 线路".equals(vm.liveMeta(metrics, "")), "unmeasured lines do not invent a resolution");
        LiveQualityPolicy.Metrics measured = new LiveQualityPolicy.Metrics();
        measured.width = 1920;
        measured.height = 1080;
        metrics.put(LiveQualityPolicy.metricKey("http://127.0.0.1/hd.m3u8?token=old"), measured);
        check("直播 · 1080P · 2 线路".equals(vm.liveMeta(metrics, "")),
                "details show the measured resolution across refreshed stream tokens");
        LiveQualityPolicy.MetricsSnapshot snapshot = new LiveQualityPolicy.MetricsSnapshot();
        check("直播 · 2 线路".equals(vm.liveMeta(snapshot.read(""), "")), "first bind has no measured resolution");
        String persisted = LiveQualityPolicy.recordStreamSuccess("", fixture.streams.get(1).url, 1920, 1080, 0, 10L);
        check("直播 · 1080P · 2 线路".equals(vm.liveMeta(snapshot.read(persisted), ""))
                        && "直播 · 2 线路".equals(vm.liveMeta(snapshot.read(""), "")),
                "the same card sees newly measured and cleared resolutions on subsequent binds");
    }

    private static void filteredQualityIndex() throws Exception {
        LiveCatalog.Channel channel = channel("测试台", "test", 4);
        channel.streams.get(0).url = "rtp://239.0.0.1:1234";
        channel.streams.get(1).url = "http://127.0.0.1/one.m3u8";
        channel.streams.get(2).url = "webview://http://127.0.0.1/watch";
        channel.streams.get(3).url = "http://127.0.0.1/two.m3u8";
        List<LiveQualityPolicy.QualityLine> qualities =
                LiveQualityPolicy.qualityLines(channel.streams, "", url -> url);
        check(qualities.size() == 2, "only direct lines participate in the checked quality list");
        check(LiveQualityPolicy.qualityIndex(qualities, -1, channel.streams.get(0)) == -1
                && LiveQualityPolicy.checkedQualityIndex(new org.json.JSONObject(), qualities.size()) == -1,
                "a missing stream or persisted selection cannot check the first playable line");
        int requested = LiveQualityPolicy.qualityIndex(qualities, 1, channel.streams.get(0));
        check(qualities.get(requested).stream == channel.streams.get(3),
                "choosing filtered index one plays raw line three");
        int active = LiveQualityPolicy.qualityIndex(qualities, -1, qualities.get(requested).stream);
        org.json.JSONObject media = new org.json.JSONObject().put("_qualityIdx", active);
        check(media.getInt("_qualityIdx") == 1
                        && LiveQualityPolicy.checkedQualityIndex(media, qualities.size()) == requested,
                "the persisted quality index and checked item use the same filtered position");
        check(LiveQualityPolicy.qualityLines(channel.streams, "http://127.0.0.1:4022", url -> url).size() == 3,
                "configured udpxy makes multicast a selectable direct line");
    }

    private static LiveCatalog.Channel channel(String name, String id, int lines) {
        LiveCatalog.Channel channel = new LiveCatalog.Channel();
        channel.name = name;
        channel.id = id;
        for (int i = 0; i < lines; i++) channel.streams.add(new LiveCatalog.Stream());
        return channel;
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
}
