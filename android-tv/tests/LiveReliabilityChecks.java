package com.pilipala.marcomovie;

import com.sun.net.httpserver.HttpServer;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.time.Instant;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.zip.GZIPOutputStream;
import org.json.JSONArray;
import org.json.JSONObject;

public final class LiveReliabilityChecks {
    public static void main(String[] args) throws Exception {
        lineMemoryAndWrapping();
        pauseAndStablePlayback();
        sharedGuideRequests();
        guideFailureAndReplacement();
        epgDiskAndTruncation();
        System.out.println("PASS live retry order, startup timeouts, preferences and XMLTV disk cache");
    }

    private static void lineMemoryAndWrapping() throws Exception {
        LiveCatalog.Stream web = new LiveCatalog.Stream();
        web.url = "webview://http://127.0.0.1/page";
        LiveCatalog.Stream direct = new LiveCatalog.Stream();
        direct.url = "http://127.0.0.1/stream.m3u8";
        LiveCatalog.Stream multicast = new LiveCatalog.Stream();
        multicast.url = "udp://239.1.2.3:4000";
        java.util.List<LiveQualityPolicy.QualityLine> playable = LiveQualityPolicy.qualityLines(
                java.util.Arrays.asList(web, multicast, direct), "", url -> url);
        check(playable.size() == 1 && playable.get(0).stream == direct,
                "direct line indexes stay independent of WebView and unsupported multicast");
        java.util.List<LiveQualityPolicy.QualityLine> webOnly = LiveQualityPolicy.qualityLines(
                java.util.Arrays.asList(web, multicast), "", url -> url);
        check(webOnly.size() == 1 && webOnly.get(0).stream == web,
                "WebView lines participate in retries when a channel has no direct lines");
        JSONObject media = new JSONObject();
        JSONArray lines = new JSONArray();
        for (int i = 0; i < 3; i++) {
            lines.put(new JSONObject().put("url", "http://127.0.0.1/line" + i));
        }
        media.put("qualities", lines).put("_qualityIdx", 2);
        JSONArray tried = new JSONArray().put(2);
        check(LiveQualityPolicy.nextUntriedQuality(lines, 2, tried) == 0, "last line wraps to first");
        tried.put(0);
        check(LiveQualityPolicy.nextUntriedQuality(lines, 0, tried) == 1, "second failure takes only untried line");
        check(LiveQualityPolicy.liveStartupTimeout(media) == 7500L, "startup window when a fallback remains");
        media.put("_liveTried", tried).put("_qualityIdx", 1);
        check(LiveQualityPolicy.liveStartupTimeout(media) == 15000L, "last untried line gets a full startup window");
        JSONObject preferred = new JSONObject().put("qualities", lines).put("_qualityIdx", 1)
                .put("_livePreferredStart", true);
        check(LiveQualityPolicy.nextLiveQuality(preferred) == 0, "restored line falls back to the top-ranked alternative");
        tried.put(1);
        check(LiveQualityPolicy.nextUntriedQuality(lines, 1, tried) == -1, "exhaustion terminates without another wrap");
        JSONObject unknown = new JSONObject().put("qualities", lines).put("_qualityIdx", -1);
        check(LiveQualityPolicy.nextLiveQuality(unknown) == 0, "unknown line starts at the first candidate");
        unknown.put("_liveTried", new JSONArray().put(0).put(1));
        check(LiveQualityPolicy.nextLiveQuality(unknown) == 2, "unknown line can reach the final candidate");
        check(LiveQualityPolicy.nextLiveQuality(new JSONObject().put("qualities", new JSONArray().put(lines.get(0))))
                        == 0 && "—".equals(LiveQualityPolicy.lineNumberLabel(-1))
                        && "1".equals(LiveQualityPolicy.lineNumberLabel(0)),
                "a single candidate can be tried and the unknown label never reports line one");

        Map<String, String> preferences = new HashMap<>();
        LiveLineMemory.Store store = new LiveLineMemory.Store() {
            @Override public String read(String key) { return preferences.getOrDefault(key, ""); }
            @Override public void write(String key, String value) { preferences.put(key, value); }
        };
        LiveLineMemory memory = new LiveLineMemory(store);
        check(!memory.autoPlayLastChannel() && !memory.reverseSteps(), "live settings have safe defaults");
        memory.rememberChannel("subscription-a", "channel-a");
        memory.rememberChannel("subscription-b", "channel-b");
        memory.rememberStream("channel-a", "preferred-a");
        memory.reverseSteps(true);
        memory.autoPlayLastChannel(true);
        LiveLineMemory reopened = new LiveLineMemory(store);
        check("channel-a".equals(reopened.lastChannel("subscription-a"))
                && "channel-b".equals(reopened.lastChannel("subscription-b")), "last channel is scoped to each source");
        check("preferred-a".equals(reopened.preferredStream("channel-a"))
                && reopened.preferredStream("channel-b").isEmpty(), "manual stream memory is scoped by channel");
        check(reopened.reverseSteps() && reopened.autoPlayLastChannel(), "live settings survive reopening");
    }

    private static void pauseAndStablePlayback() {
        LiveRecoveryClock clock = new LiveRecoveryClock();
        clock.start(1_000L, 7_500L);
        clock.playIntent(false, 2_000L);
        check(clock.startupDelay(22_000L) < 0, "startup cannot expire during intentional pause");
        clock.playIntent(true, 22_000L);
        check(clock.startupDelay(22_000L) == 6_500L, "resume keeps the unused startup budget");
        clock.ready(23_000L);
        check(clock.startupDelay(23_000L) < 0 && clock.stableDelay(52_999L) == 1L
                && clock.stableDelay(53_000L) == 0L, "a rendered line earns a reset only after 30 stable seconds");
        clock.buffering(true, 30_000L);
        check(clock.stableDelay(32_000L) < 0 && clock.bufferDelay(32_000L) == 10_000L,
                "buffering cancels stable time and arms recovery");
        clock.playIntent(false, 35_000L);
        check(clock.bufferDelay(55_000L) < 0, "a stalled but paused line cannot reconnect by itself");
        clock.playIntent(true, 55_000L);
        check(clock.bufferDelay(55_000L) == 12_000L && clock.bufferDelay(67_000L) == 0L,
                "resume requires a new 12-second continuous stall");
        clock.buffering(false, 67_000L);
        check(clock.stableDelay(96_000L) == 1_000L && clock.bufferDelay(96_000L) < 0,
                "recovering starts a fresh stability window");
    }

    private static void sharedGuideRequests() {
        LiveEpgService.Flights requests = new LiveEpgService.Flights();
        String url = "http://127.0.0.1/guide.xml";
        LiveEpgService.Request first = new LiveEpgService.Request(url, java.util.Collections.emptyMap(), null);
        LiveEpgService.Request same = new LiveEpgService.Request(url, java.util.Collections.emptyMap(), null);
        LiveEpgService.Request other = new LiveEpgService.Request(url,
                java.util.Collections.singletonMap("Referer", "http://127.0.0.1/source"), null);
        AtomicInteger disk = new AtomicInteger();
        AtomicInteger finished = new AtomicInteger();
        LiveEpgService.Flights.Subscriber subscriber = (guide, complete) -> {
            if (complete) finished.incrementAndGet();
            else disk.incrementAndGet();
        };
        check(requests.join(first, subscriber) && !requests.join(same, subscriber)
                && requests.join(other, subscriber), "identical XMLTV requests coalesce, source headers isolate others");
        requests.publish(first, new LiveEpgService.Guide(), false);
        check(!requests.join(same, subscriber) && disk.get() == 3,
                "a session joining late can immediately use the shared disk snapshot");
        requests.publish(first, null, true);
        check(finished.get() == 3, "failure publishes once to each waiting session");
        check(requests.join(same, subscriber), "failure releases the flight so it can be retried");
    }

    private static void guideFailureAndReplacement() {
        Map<String, String> headers = java.util.Collections.emptyMap();
        LiveEpgService.Request first = new LiveEpgService.Request("http://127.0.0.1/a", headers, null);
        LiveEpgService.Request next = new LiveEpgService.Request("http://127.0.0.1/b", headers, null);
        LiveEpgService.Flights flights = new LiveEpgService.Flights();
        AtomicInteger terminal = new AtomicInteger();
        flights.join(first, (guide, complete) -> {
            if (complete && guide == null) terminal.incrementAndGet();
        });
        AtomicInteger refreshes = new AtomicInteger();
        LiveEpgService.loadGuide(() -> { throw new IllegalStateException("disk"); }, () -> {
            refreshes.incrementAndGet();
            throw new IllegalArgumentException("parser");
        }, (guide, complete) -> flights.publish(first, guide, complete));
        check(refreshes.get() == 1 && terminal.get() == 1 && flights.join(first, (guide, complete) -> {}),
                "exceptions leave exactly one terminal result and release the flight for retry");

        LiveSession session = new LiveSession(null, new LiveCatalog.Catalog());
        AtomicInteger superseded = new AtomicInteger();
        session.beginEpgRequest(first, (guide, update) -> {
            if (guide == null && update == LiveSession.EpgUpdate.SUPERSEDED) superseded.incrementAndGet();
        });
        session.addEpgListener((guide, update) -> {
            if (guide == null && update == LiveSession.EpgUpdate.SUPERSEDED) superseded.incrementAndGet();
        });
        AtomicInteger completed = new AtomicInteger();
        session.beginEpgRequest(next, (guide, update) -> {
            if (guide == null && update == LiveSession.EpgUpdate.COMPLETE) completed.incrementAndGet();
        });
        check(superseded.get() == 2 && session.epgLoading, "both old listeners receive terminal null on replacement");
        session.completeEpgRequest(null, 1L);
        check(completed.get() == 1 && !session.epgLoading && session.epgLoadFailed,
                "network failure without a usable schedule exposes retry");
        session.beginEpgRequest(next, null);
        LiveEpgService.Guide cached = new LiveEpgService.Guide();
        cached.addProgram("news", new LiveEpgService.Program("News", "", 1L, 2L));
        session.epgGuide = cached;
        session.completeEpgRequest(null, 2L);
        check(!session.epgLoadFailed && session.epgGuide == cached && session.epgCheckedAt == 2L,
                "network failure leaves a usable disk or older guide visible without entering retry");
        session.beginEpgRequest(next, null);
        session.epgGuide = new LiveEpgService.Guide();
        session.completeEpgRequest(null, 3L);
        check(session.epgLoadFailed, "an empty cached guide does not suppress retry");
    }

    private static void epgDiskAndTruncation() throws Exception {
        File cache = Files.createTempDirectory("live-epg-check").toFile();
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        AtomicInteger requests = new AtomicInteger();
        byte[] plain = ("<tv><channel id=\"test\"><display-name>测试台</display-name></channel>"
                + "<programme channel=\"test\" start=\"20261211100000 +0000\" "
                + "stop=\"20261211120000 +0000\"><title>新闻</title></programme></tv>").getBytes(StandardCharsets.UTF_8);
        byte[] compressed = gzip(plain);
        server.createContext("/epg.xml", request -> {
            requests.incrementAndGet();
            if (!"Fixture-UA".equals(request.getRequestHeaders().getFirst("User-Agent"))
                    || !"http://127.0.0.1/source".equals(request.getRequestHeaders().getFirst("Referer"))) {
                request.sendResponseHeaders(403, -1);
            } else {
                request.getResponseHeaders().add("Content-Encoding", "gzip");
                request.sendResponseHeaders(200, compressed.length);
                request.getResponseBody().write(compressed);
            }
            request.close();
        });
        server.start();
        try {
            String url = "http://127.0.0.1:" + server.getAddress().getPort() + "/epg.xml";
            long now = Instant.parse("2026-12-11T11:00:00Z").toEpochMilli();
            Map<String, String> headers = new HashMap<>();
            headers.put("User-Agent", "Fixture-UA");
            headers.put("Referer", "http://127.0.0.1/source");
            check(LiveEpgService.readCached(url, cache, now) == null, "new cache misses");
            check(!LiveEpgService.refresh(url, headers, cache, now).isEmpty(), "network guide loads with source headers");
            File[] files = new File(cache, "live-epg").listFiles();
            check(files != null && files.length == 1 && files[0].getName().matches("[a-f0-9]{40}\\.gz"), "SHA-1 names a gzip disk cache entry");
            LiveEpgService.Guide hit = LiveEpgService.readCached(url, cache, now + 60_000L);
            check(hit != null && "新闻".equals(hit.currentProgram("test", "", "", now).title)
                    && requests.get() == 1, "reading the disk hit does not issue another HTTP request");
            check(LiveEpgService.readCached(url, cache, now + 30 * 60_000L) == null, "disk guide expires after 30 minutes");
            for (int i = 1; i <= 5; i++) {
                LiveEpgService.refresh(url + "?copy=" + i, headers, cache, now + i * 1_000L);
            }
            File[] retained = new File(cache, "live-epg").listFiles();
            check(retained != null && retained.length == 4 && LiveEpgService.readCached(url, cache, now) == null,
                    "the four newest cache entries remain after adding more sources");
            File newest = java.util.Collections.max(java.util.Arrays.asList(retained),
                    java.util.Comparator.comparingLong(File::lastModified));
            Files.write(newest.toPath(), new byte[] {1, 2, 3});
            check(LiveEpgService.readCached(url + "?copy=5", cache, now + 6_000L) == null && !newest.exists(),
                    "a corrupt cache entry is removed on read");
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            try (GZIPOutputStream gzip = new GZIPOutputStream(out)) {
                gzip.write(plain);
                byte[] chunk = new byte[1024 * 1024];
                java.util.Arrays.fill(chunk, (byte) ' ');
                for (int i = 0; i < 21; i++) gzip.write(chunk);
            }
            LiveEpgService.Guide truncated = LiveEpgService.parseXmltv(out.toByteArray(), now);
            check(truncated.truncated() && !truncated.isEmpty(), "oversized XMLTV keeps the usable prefix and raises a warning");
        } finally {
            server.stop(0);
            File[] files = new File(cache, "live-epg").listFiles();
            if (files != null) for (File file : files) Files.deleteIfExists(file.toPath());
            Files.deleteIfExists(new File(cache, "live-epg").toPath());
            Files.deleteIfExists(cache.toPath());
        }
    }

    private static byte[] gzip(byte[] plain) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (GZIPOutputStream zipped = new GZIPOutputStream(out)) {
            zipped.write(plain);
        }
        return out.toByteArray();
    }

    private static void check(boolean result, String label) {
        if (!result) throw new AssertionError(label);
    }
}
