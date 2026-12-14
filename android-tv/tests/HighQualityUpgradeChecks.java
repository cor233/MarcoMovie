package com.pilipala.marcomovie;

import com.sun.net.httpserver.HttpServer;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Automated JVM verification for high-quality playback & source-adaptation upgrades:
 * HlsStreamProxy, MediaDiskCache, MoviePlayer heuristics, MpvPlayer direct-guard, WebResolver
 * rules/ad blocking, Cms config parsing, Prefs validation, and NativePython/WebViewJS eligibility.
 */
public final class HighQualityUpgradeChecks {
    private static int passed = 0;

    private static void check(boolean condition, String name) {
        if (!condition) {
            throw new AssertionError("FAILED: " + name);
        }
        passed++;
    }

    public static void main(String[] args) throws Exception {
        testPrefsAndPlayerHeuristics();
        testDemandingMovieBuffer();
        testMeasuredUhdStartup();
        testPlatformCodecListHeadroom();
        testWebResolverAndCmsRules();
        testHlsSyncAndPlaylistRewrite();
        testHlsLoopbackIntegration();
        testMediaDiskCacheIntegration();
        testColdRangeFallbacks();
        testCappedRemuxRanges();
        testSourceEngineEligibility();
        testPrivateLibraryPicker();
        System.out.println("PASS HighQualityUpgradeChecks (" + passed + " checks)");
    }

    private static void testPlatformCodecListHeadroom() {
        long minHeap = 32L * 1024 * 1024;
        check(
                TvPlatformCodecList.hasMemoryHeadroom(false, 200L, 100L, minHeap),
                "Android 9 codec table can be queried with sufficient system and heap memory");
        check(
                !TvPlatformCodecList.hasMemoryHeadroom(true, 200L, 100L, minHeap),
                "system memory pressure suppresses optional codec work");
        check(
                !TvPlatformCodecList.hasMemoryHeadroom(false, 100L, 100L, minHeap),
                "the memory pressure threshold suppresses optional codec work");
        check(
                !TvPlatformCodecList.hasMemoryHeadroom(false, 200L, 100L, minHeap - 1),
                "a nearly exhausted heap suppresses optional codec work");
    }

    private static void testDemandingMovieBuffer() {
        int mib = 1024 * 1024;
        check(
                TvExoLoadControl.isDemandingVideo(3840, 1608, -1)
                        && TvExoLoadControl.isDemandingVideo(1920, 1080, 65_000_000)
                        && !TvExoLoadControl.isDemandingVideo(1920, 1080, -1),
                "UHD crops and measured high bitrate trigger movie read-ahead");
        check(
                TvExoLoadControl.targetBytes(32 * mib, true, 256, false, 210L * mib) == 64 * mib
                        && TvExoLoadControl.targetBytes(64 * mib, true, 512, false, 350L * mib)
                                == 96 * mib,
                "demanding VOD receives a bounded increase when heap headroom permits");
        check(
                TvExoLoadControl.targetBytes(16 * mib, true, 128, false, 128L * mib) == 16 * mib
                        && TvExoLoadControl.targetBytes(16 * mib, true, 256, true, 256L * mib)
                                == 16 * mib
                        && TvExoLoadControl.targetBytes(32 * mib, true, 256, false, 30L * mib)
                                == 32 * mib
                        && TvExoLoadControl.targetBytes(32 * mib, false, 256, false, 210L * mib)
                                == 32 * mib,
                "small heaps, low headroom and ordinary playbacks retain their limits");
        check(
                !TvExoLoadControl.hasMovieReserve(false, false, 500_000L, 4 * mib, 64 * mib)
                        && TvExoLoadControl.hasMovieReserve(
                                false, false, 2_000_000L, 12 * mib, 64 * mib)
                        && !TvExoLoadControl.hasMovieReserve(
                                false, true, 2_500_000L, 31 * mib, 64 * mib)
                        && TvExoLoadControl.hasMovieReserve(
                                false, true, 5_000_000L, 31 * mib, 64 * mib)
                        && TvExoLoadControl.hasMovieReserve(
                                false, true, 900_000L, 16 * mib, 16 * mib)
                        && !TvExoLoadControl.hasMovieReserve(false, true, 0L, 0, 0),
                "demanding VOD starts with a reserve and waits longer after an underrun within its heap limit");
        check(
                TvExoLoadControl.hasMovieReserve(true, false, 300_000L, mib, 64 * mib)
                        && !TvExoLoadControl.hasMovieReserve(true, true, 300_000L, mib, 64 * mib)
                        && TvExoLoadControl.hasMovieReserve(true, true, 5_000_000L, mib, 64 * mib),
                "local files may start as soon as Media3 is ready and keep the recovery reserve after an actual stall");
    }

    private static void sendRate(
            StartupTransferRate rate, Object source, int fromMs, int toMs, int bps) {
        for (int ms = fromMs; ms <= toMs; ms += 10) rate.bytes(source, ms, bps / 800);
    }

    private static void testMeasuredUhdStartup() {
        final long length = 312_500_000, durationUs = 100_000_000, videoBps = 25_000_000;
        final long reserve = 1_000_000;
        Object stream = new Object();
        StartupTransferRate rate = new StartupTransferRate();
        rate.open(stream, true, length);
        sendRate(rate, stream, 0, 600, 40_000_000);
        check(
                rate.sustained(600, reserve, durationUs, videoBps)
                        && rate.sustained(600, reserve, durationUs, -1)
                        && !rate.sustained(600, reserve - 1, durationUs, videoBps),
                "fast full transfer keeps an initial playable reserve with measured or derived bitrate");
        check(
                !rate.sustained(600, reserve, durationUs, 65_000_000)
                        && !rate.sustained(600, reserve, 40_000_000, videoBps),
                "higher declared or full-file rate protects a stream too slow to sustain the movie");
        check(
                !rate.sustained(800, reserve, durationUs, videoBps),
                "a recently stopped fast link cannot start from a stale sample");
        sendRate(rate, stream, 610, 760, 15_000_000);
        check(
                !rate.sustained(760, reserve, durationUs, videoBps),
                "a slowing incomplete window overrides earlier fast windows");
        rate.end(stream);
        rate.open(stream, true, length);
        check(!rate.observing(stream), "a second GET or retry cannot reuse the initial estimate");

        rate = new StartupTransferRate();
        rate.open(stream, true, length);
        sendRate(rate, stream, 0, 300, 95_000_000);
        sendRate(rate, stream, 310, 600, 15_000_000);
        check(
                !rate.sustained(600, reserve, durationUs, videoBps),
                "an initial burst cannot hide a slow second window");
        sendRate(rate, stream, 610, 1200, 15_000_000);
        check(
                !rate.sustained(1200, reserve, durationUs, videoBps),
                "a persistently slow link retains the original network threshold");
        rate = new StartupTransferRate();
        rate.open(stream, true, length);
        sendRate(rate, stream, 0, 600, 20_000_000);
        check(
                rate.sustained(600, reserve, durationUs, videoBps)
                        && !rate.sustained(600, reserve - 1, durationUs, videoBps),
                "steady extractor consumption below the title average can start with one playable second");
        sendRate(rate, stream, 610, 760, 6_000_000);
        check(
                !rate.sustained(760, reserve, durationUs, videoBps),
                "an interrupted or sharply slowing transfer still needs the normal reserve");
        rate = new StartupTransferRate();
        rate.open(stream, true, -1);
        sendRate(rate, stream, 0, 600, 40_000_000);
        check(
                !rate.sustained(600, reserve, -1, -1) && rate.sustained(600, reserve, -1, videoBps),
                "unknown file length needs a trustworthy selected bitrate");
        rate.abandon();
        check(
                !rate.sustained(600, reserve, durationUs, videoBps),
                "an explicit seek invalidates live transfer evidence");
        rate = new StartupTransferRate();
        rate.open(stream, false, length);
        sendRate(rate, stream, 0, 750, 40_000_000);
        check(
                !rate.sustained(750, reserve, durationUs, videoBps),
                "short or nonzero range reads cannot show sustained full-stream throughput");
        rate = new StartupTransferRate();
        rate.open(stream, true, length);
        rate.bytes(stream, 0, 8 * 1024 * 1024);
        rate.bytes(stream, 350, 8 * 1024 * 1024);
        rate.bytes(stream, 700, 8 * 1024 * 1024);
        check(
                !rate.sustained(700, reserve, durationUs, videoBps),
                "disjoint cached bursts cannot appear as consecutive fast windows");
        check(
                StartupTransferRate.fullLength(
                                        Collections.singletonMap(
                                                "Content-Range",
                                                Collections.singletonList("bytes 0-199/200")))
                                == 200
                        && StartupTransferRate.fullLength(
                                        Collections.singletonMap(
                                                "Content-Range",
                                                Collections.singletonList("bytes 0-99/200")))
                                == -2
                        && StartupTransferRate.fullLength(
                                        Collections.singletonMap(
                                                "Content-Encoding",
                                                Collections.singletonList("gzip")))
                                == -2,
                "only full-length identity HTTP responses qualify");
        check(
                !new StartupTransferRate().sustained(600, reserve, durationUs, videoBps),
                "a new title starts with no previous-title samples");
        check(
                StartupTransferRate.fullLength(Collections.emptyMap()) == -1,
                "headerless full responses report unknown total length");
        check(
                StartupTransferRate.fullLength(
                                Collections.singletonMap(
                                        "Content-Range",
                                        Collections.singletonList("bytes 1-199/200")))
                        == -2,
                "offset partial response rejected even with a valid declared total");
        check(
                StartupTransferRate.fullLength(
                                Collections.singletonMap(
                                        "Content-Range",
                                        Collections.singletonList("bytes 0-199/*")))
                        == -2,
                "unknown partial response total rejected");
        check(
                StartupTransferRate.fullLength(
                                Collections.singletonMap(
                                        "Content-Range",
                                        Collections.singletonList("bytes 0-invalid")))
                        == -2,
                "malformed response range rejected");
        Map<String, List<String>> headers = new LinkedHashMap<>();
        headers.put("Content-Range", Collections.singletonList("bytes 0-199/200"));
        headers.put("Content-Length", Collections.singletonList("150"));
        check(
                StartupTransferRate.fullLength(headers) == -2,
                "contradictory length and range rejected");
        rate = new StartupTransferRate();
        rate.open(stream, true, length);
        Object sidecar = new Object();
        sendRate(rate, sidecar, 0, 700, 45_000_000);
        check(
                !rate.sustained(700, reserve, durationUs, videoBps),
                "sidecar and auxiliary transfer bytes are excluded");
        rate.end(sidecar);
        sendRate(rate, stream, 0, 600, 40_000_000);
        check(
                rate.sustained(600, reserve, durationUs, videoBps),
                "other resource completion cannot invalidate the main network sample");
        sendRate(rate, stream, 910, 1000, 40_000_000);
        check(
                !rate.sustained(1000, reserve, durationUs, videoBps),
                "after a gap the stream must prove its recent speed again");
    }

    private static void testPrivateLibraryPicker() {
        Cms.Site saved = new Cms.Site();
        saved.api = "emby://account/first";
        saved.name = "家里的 Emby";
        Cms.Site needsLogin = new Cms.Site();
        needsLogin.api = "emby://account/second";
        Cms.Site subscribed = new Cms.Site();
        subscribed.api = "csp_Subscription";
        java.util.Set<String> keys =
                new java.util.HashSet<>(
                        Arrays.asList(
                                "device", saved.api, "emby://account/third", "emby://account/"));
        List<Cms.Site> libraries =
                TvMediaLibraryPicker.embySites(
                        Arrays.asList(subscribed, saved, saved, needsLogin), keys);
        check(
                libraries.size() == 3
                        && libraries.get(0) == saved
                        && libraries.get(1) == needsLogin,
                "media view deduplicates Emby accounts and retains known labels and login references");
        check(
                "emby://account/third".equals(libraries.get(2).api)
                        && !libraries.get(2).name.contains("third"),
                "locally connected Emby account remains visible outside its subscription");
        check(
                TvMediaLibraryPicker.embySites(Collections.emptyList(), keys).size() == 2,
                "media view works without a subscription and ignores non-account preference keys");
    }

    private static void testPrefsAndPlayerHeuristics() {
        check(
                Integer.valueOf(3).equals(Prefs.sanitizeSetting(Prefs.PLAYER_ENGINE, 3)),
                "PLAYER_ENGINE allows MPV (3)");
        check(
                Prefs.sanitizeSetting(Prefs.PLAYER_ENGINE, 4) == null,
                "PLAYER_ENGINE rejects out-of-range 4");
        check(
                Integer.valueOf(1024).equals(Prefs.sanitizeSetting(Prefs.MEDIA_CACHE_MB, 1024)),
                "MEDIA_CACHE_MB max 1024");
        check(
                Integer.valueOf(15).equals(Prefs.sanitizeSetting(Prefs.LOUDNESS_BOOST, 15)),
                "LOUDNESS_BOOST max 15");
        check(
                Boolean.TRUE.equals(Prefs.sanitizeSetting(Prefs.ANIME4K_ENABLED, true)),
                "ANIME4K_ENABLED in backup");
        check(
                Boolean.TRUE.equals(Prefs.sanitizeSetting(Prefs.HDR_TONE_MAPPING, true)),
                "HDR_TONE_MAPPING in backup");
        check(
                Boolean.TRUE.equals(Prefs.sanitizeSetting(Prefs.HLS_PROXY_ENABLED, true)),
                "HLS_PROXY_ENABLED in backup");
        check(
                Boolean.TRUE.equals(Prefs.sanitizeSetting(Prefs.HLS_AD_STRIP, true)),
                "HLS_AD_STRIP in backup");
        check(
                Boolean.TRUE.equals(Prefs.sanitizeSetting(Prefs.WEBVIEW_JS_FALLBACK, true)),
                "WEBVIEW_JS_FALLBACK in backup");
        check(
                Boolean.TRUE.equals(Prefs.sanitizeSetting(Prefs.NATIVE_PYTHON_ENABLED, true)),
                "NATIVE_PYTHON_ENABLED in backup");

        check(
                MoviePlayer.safeBufferBytes(64L * 1024 * 1024) == 48 * 1024 * 1024,
                "safeBufferBytes floor 48 MiB");
        check(
                MoviePlayer.safeBufferBytes(2048L * 1024 * 1024) == 256 * 1024 * 1024,
                "safeBufferBytes cap 256 MiB");
        check(
                MoviePlayer.safeBufferBytes(256L * 1024 * 1024)
                        == (int) ((256L * 1024 * 1024 * 45L) / 100L),
                "safeBufferBytes scales 45%");

        check(
                MoviePlayer.isPlatformSoftwareDecoder("c2.android.hevc.decoder"),
                "c2.android detected as software");
        check(
                MoviePlayer.isPlatformSoftwareDecoder("OMX.google.h264.decoder"),
                "OMX.google detected as software");
        check(
                !MoviePlayer.isPlatformSoftwareDecoder("c2.qti.hevc.decoder"),
                "hardware decoder not treated as software");

        check(
                "mediacodec,mediacodec-copy"
                        .equals(MpvPlayer.selectHwdecMode(0, false, true, true, "", "hevc")),
                "MPV direct hwdec on HDR display");
        check(
                "mediacodec-copy"
                        .equals(MpvPlayer.selectHwdecMode(0, false, true, false, "", "hevc")),
                "MPV copy hwdec when tone-mapping HDR on SDR display");
        check(
                "mediacodec-copy"
                        .equals(MpvPlayer.selectHwdecMode(0, true, false, true, "", "hevc")),
                "MPV copy hwdec when Anime4K enabled");
        check(
                "mediacodec-copy"
                        .equals(
                                MpvPlayer.selectHwdecMode(
                                        0, false, false, true, "hevc,av1", "HEVC")),
                "MPV copy hwdec when codec in direct-guard blacklist");
        check(
                "no".equals(MpvPlayer.selectHwdecMode(2, false, false, true, "", "hevc")),
                "MPV SW mode uses hwdec=no");
        check("gpu-next".equals(MpvPlayer.selectVo(true, false)), "gpu-next for HDR tone-mapping");
        check("gpu-next".equals(MpvPlayer.selectVo(false, true)), "gpu-next for Anime4K");
        check("gpu".equals(MpvPlayer.selectVo(false, false)), "gpu fallback when plain SDR");
        check(
                "hevc,av1".equals(MpvPlayer.addUnsafeCodec("hevc", "AV1")),
                "direct-guard codec blacklist dedup/append");
    }

    private static void testWebResolverAndCmsRules() throws Exception {
        check(WebResolver.isMedia("https://cdn.example/video/index.m3u8?token=1"), "m3u8 detected");
        check(WebResolver.isMedia("https://cdn.example/video/tos/12345"), "video/tos detected");
        check(WebResolver.isMedia("rtmp://live.example/app/stream"), "rtmp detected");
        check(
                !WebResolver.isMedia("https://play.example/embed.php?url=https://a.example/x.m3u8"),
                "rejects query-embedded wrapper URL");
        check(!WebResolver.isMedia("https://cdn.example/page/index.html"), "rejects html");
        check(!WebResolver.isMedia("https://cdn.example/assets/cover.png"), "rejects png");

        Cms.SniffRule rule = new Cms.SniffRule();
        rule.hosts.add("*.vod.example");
        rule.regex.add("/stream/play\\?id=\\d+");
        rule.exclude.add("preview=1");
        List<Cms.SniffRule> rules = Collections.singletonList(rule);
        check(
                WebResolver.isMedia(
                        "https://s1.vod.example/stream/play?id=42",
                        "https://www.vod.example/watch/1",
                        rules),
                "custom SniffRule regex matches");
        check(
                !WebResolver.isMedia(
                        "https://s1.vod.example/stream/play?id=42&preview=1",
                        "https://www.vod.example/watch/1",
                        rules),
                "custom SniffRule exclude blocks");

        List<String> ads = Arrays.asList("ad.tracker.example", "*.popup.example");
        check(
                WebResolver.isBlockedAdUrl("https://sub.ad.tracker.example/js.js", ads),
                "ad host subdomain blocked");
        check(
                WebResolver.isBlockedAdUrl("https://x.popup.example/p.png", ads),
                "wildcard ad host blocked");
        check(
                !WebResolver.isBlockedAdUrl("https://cdn.vod.example/v.m3u8", ads),
                "normal CDN not blocked");

        String cfgJson =
                "{"
                        + "\"sites\":[{\"key\":\"s1\",\"name\":\"Demo\",\"type\":1,\"api\":\"https://api.example/vod\"}],"
                        + "\"rules\":[{\"name\":\"r1\",\"hosts\":[\"vod.example\"],\"regex\":[\"/v/\\\\d+\"],\"exclude\":[\"ad\"],\"script\":\"document.querySelector('.play').click()\"}],"
                        + "\"ads\":[\"ads.example\",\"track.example\"]"
                        + "}";
        Cms.Config parsed = Cms.parseConfig(cfgJson, "https://cfg.example/config.json");
        check(parsed.rules.size() == 1, "Cms.parseConfig parses rules");
        check(
                "document.querySelector('.play').click()".equals(parsed.rules.get(0).script),
                "Cms.parseConfig parses rule script");
        check(parsed.ads.size() == 2, "Cms.parseConfig parses ads");
    }

    private static void testHlsSyncAndPlaylistRewrite() {
        // Build fake PNG header (123 bytes) + 3 valid 188-byte MPEG-TS packets
        int fakeHeaderLen = 123;
        byte[] disguised = new byte[fakeHeaderLen + 188 * 3 + 40];
        disguised[0] = (byte) 0x89;
        disguised[1] = 'P';
        disguised[2] = 'N';
        disguised[3] = 'G';
        disguised[fakeHeaderLen] = 0x47;
        disguised[fakeHeaderLen + 188] = 0x47;
        disguised[fakeHeaderLen + 376] = 0x47;
        check(
                HlsStreamProxy.findTsSyncOffset(disguised, disguised.length) == fakeHeaderLen,
                "findTsSyncOffset strips fake PNG header");

        byte[] cleanTs = new byte[188 * 3];
        cleanTs[0] = 0x47;
        cleanTs[188] = 0x47;
        cleanTs[376] = 0x47;
        check(HlsStreamProxy.findTsSyncOffset(cleanTs, cleanTs.length) == 0, "clean TS offset 0");

        byte[] mp4Init = "....ftypisom....moov....".getBytes(StandardCharsets.US_ASCII);
        check(HlsStreamProxy.findTsSyncOffset(mp4Init, mp4Init.length) == 0, "fMP4 untouched");

        // Playlist with discontinuity ad injection
        String m3u8 =
                "#EXTM3U\n"
                        + "#EXT-X-VERSION:3\n"
                        + "#EXT-X-KEY:METHOD=AES-128,URI=\"keys/k.key\"\n"
                        + "#EXTINF:10.0,\n"
                        + "seg0.png\n"
                        + "#EXTINF:10.0,\n"
                        + "seg1.png\n"
                        + "#EXTINF:10.0,\n"
                        + "seg2.png\n"
                        + "#EXTINF:10.0,\n"
                        + "seg3.png\n"
                        + "#EXTINF:10.0,\n"
                        + "seg4.png\n"
                        + "#EXT-X-DISCONTINUITY\n"
                        + "#EXTINF:5.0,\n"
                        + "https://ads.other.example/ad/promo1.ts\n"
                        + "#EXTINF:5.0,\n"
                        + "https://ads.other.example/ad/promo2.ts\n"
                        + "#EXT-X-DISCONTINUITY\n"
                        + "#EXTINF:10.0,\n"
                        + "seg5.png\n"
                        + "#EXT-X-ENDLIST\n";
        String rewritten =
                HlsStreamProxy.rewritePlaylist(
                        m3u8,
                        "https://cdn.example/movie/index.m3u8",
                        true,
                        (url, isPl, raw) ->
                                (isPl ? "/hls?" : "/seg?") + (raw ? "raw=1&u=" : "u=") + url);
        check(
                rewritten.contains("URI=\"/seg?raw=1&u=https://cdn.example/movie/keys/k.key\""),
                "EXT-X-KEY rewritten as raw");
        check(
                rewritten.contains("/seg?u=https://cdn.example/movie/seg0.png"),
                "relative segment resolved and rewritten");
        check(
                !rewritten.contains("promo1.ts") && !rewritten.contains("promo2.ts"),
                "discontinuity ad block stripped");
        check(rewritten.contains("seg5.png"), "post-ad content preserved");
    }

    private static void testHlsLoopbackIntegration() throws Exception {
        byte[] disguisedSegment = new byte[87 + 188 * 4];
        disguisedSegment[0] = (byte) 0x89;
        disguisedSegment[1] = 'P';
        disguisedSegment[2] = 'N';
        disguisedSegment[3] = 'G';
        for (int p = 0; p < 4; p++) {
            disguisedSegment[87 + p * 188] = 0x47;
            disguisedSegment[87 + p * 188 + 1] = (byte) (p + 1);
        }

        HttpServer upstream =
                HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        int upPort = upstream.getAddress().getPort();
        upstream.createContext(
                "/live/index.m3u8",
                ex -> {
                    byte[] body =
                            ("#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4.0,\nchunk.png\n#EXT-X-ENDLIST\n")
                                    .getBytes(StandardCharsets.UTF_8);
                    ex.getResponseHeaders().add("Content-Type", "application/vnd.apple.mpegurl");
                    ex.sendResponseHeaders(200, body.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(body);
                    }
                });
        upstream.createContext(
                "/live/chunk.png",
                ex -> {
                    ex.getResponseHeaders().add("Content-Type", "image/png");
                    ex.sendResponseHeaders(200, disguisedSegment.length);
                    try (OutputStream os = ex.getResponseBody()) {
                        os.write(disguisedSegment);
                    }
                });
        upstream.start();

        LocalProxy proxy = new LocalProxy(null, new Cms.Config());
        try {
            String proxiedM3u8 =
                    HlsStreamProxy.register(
                            "http://127.0.0.1:" + upPort + "/live/index.m3u8",
                            Collections.singletonMap("User-Agent", "TestAgent"),
                            false);
            // Missing token must return 403
            String noTokenUrl = proxiedM3u8.replaceAll("&_mm_token=[^&]+", "");
            HttpURLConnection bad = (HttpURLConnection) new URL(noTokenUrl).openConnection();
            check(bad.getResponseCode() == 403, "HLS proxy rejects missing _mm_token with 403");
            bad.disconnect();

            // Valid request returns rewritten m3u8 with /seg URL
            String body = new String(httpGet(proxiedM3u8), StandardCharsets.UTF_8);
            String segUrl = null;
            for (String line : body.split("\n")) {
                if (line.startsWith("http://127.0.0.1:")) {
                    segUrl = line.trim();
                    break;
                }
            }
            check(segUrl != null && segUrl.contains("/seg?"), "m3u8 rewrote segment to /seg");
            byte[] stripped = httpGet(segUrl);
            check(
                    stripped.length == 188 * 4 && (stripped[0] & 0xFF) == 0x47 && stripped[1] == 1,
                    "HLS /seg stripped 87-byte fake PNG header cleanly");
        } finally {
            proxy.close();
            upstream.stop(0);
        }
    }

    private static void testMediaDiskCacheIntegration() throws Exception {
        int payloadLen = 600 * 1024; // > 2 x 256 KiB blocks
        byte[] payload = new byte[payloadLen];
        for (int i = 0; i < payloadLen; i++) payload[i] = (byte) ((i * 31 + 7) & 0xFF);
        AtomicInteger upstreamHits = new AtomicInteger(0);
        AtomicInteger force416 = new AtomicInteger(0);

        HttpServer upstream =
                HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        int upPort = upstream.getAddress().getPort();
        upstream.createContext(
                "/video.mp4",
                ex -> {
                    upstreamHits.incrementAndGet();
                    String range = ex.getRequestHeaders().getFirst("Range");
                    if (force416.get() > 0 && range != null) {
                        ex.sendResponseHeaders(416, -1);
                        ex.close();
                        return;
                    }
                    if (range != null && range.startsWith("bytes=")) {
                        long[] r = MediaDiskCache.parseRangeHeader(range, payloadLen);
                        int start = (int) r[0];
                        int end = (int) r[1];
                        int len = end - start + 1;
                        ex.getResponseHeaders().add("Content-Type", "video/mp4");
                        ex.getResponseHeaders().add("Accept-Ranges", "bytes");
                        ex.getResponseHeaders()
                                .add(
                                        "Content-Range",
                                        "bytes " + start + "-" + end + "/" + payloadLen);
                        ex.sendResponseHeaders(206, len);
                        try (OutputStream os = ex.getResponseBody()) {
                            os.write(payload, start, len);
                        }
                    } else {
                        ex.getResponseHeaders().add("Content-Type", "video/mp4");
                        ex.sendResponseHeaders(200, payloadLen);
                        try (OutputStream os = ex.getResponseBody()) {
                            os.write(payload);
                        }
                    }
                });
        upstream.start();

        File tempRoot = Files.createTempDirectory("mm-disk-cache-test").toFile();
        try {
            MediaDiskCache cache = new MediaDiskCache(tempRoot, 2L * 1024 * 1024);
            MediaDiskCache.Session session =
                    new MediaDiskCache.Session(
                            "s1",
                            "http://127.0.0.1:" + upPort + "/video.mp4",
                            Collections.emptyMap(),
                            "entry1");

            // First Range read spanning blocks 0 and 1 (0..300000)
            ByteArrayOutputStream resp1 = new ByteArrayOutputStream();
            cache.serveSession(session, "GET", "bytes=0-300000", resp1);
            byte[] raw1 = resp1.toByteArray();
            int bodyOffset1 = findHttpBodyOffset(raw1);
            String head1 = new String(raw1, 0, bodyOffset1, StandardCharsets.ISO_8859_1);
            check(head1.startsWith("HTTP/1.1 206"), "MediaDiskCache returns 206 Partial Content");
            check(raw1.length - bodyOffset1 == 300001, "MediaDiskCache exact 206 length");
            for (int i = 0; i <= 300000; i += 997) {
                if (raw1[bodyOffset1 + i] != payload[i]) {
                    throw new AssertionError("Byte mismatch at " + i);
                }
            }
            int hitsAfterFirst = upstreamHits.get();
            check(
                    hitsAfterFirst == 1,
                    "Cold 300KB read uses data from the initial Range across two cache blocks");

            // Second Range read inside cached blocks 0..1 must hit 0 upstream requests
            ByteArrayOutputStream resp2 = new ByteArrayOutputStream();
            cache.serveSession(session, "GET", "bytes=1024-270000", resp2);
            check(upstreamHits.get() == hitsAfterFirst, "Second read served 100% from disk cache");

            // Block 2 with upstream returning 416 must fallback cleanly without Range
            force416.set(1);
            ByteArrayOutputStream resp3 = new ByteArrayOutputStream();
            cache.serveSession(session, "GET", "bytes=530000-535000", resp3);
            byte[] raw3 = resp3.toByteArray();
            int bodyOffset3 = findHttpBodyOffset(raw3);
            check(raw3.length - bodyOffset3 == 5001, "416 fallback returns exact slice length");
            check(raw3[bodyOffset3] == payload[530000], "416 fallback byte matches upstream");

            final long virtualSize = 81L * 1024 * 1024 * 1024;
            final long nearEnd = virtualSize - 96L * 1024 * 1024;
            final java.util.concurrent.atomic.AtomicLong maxRequested =
                    new java.util.concurrent.atomic.AtomicLong();
            upstream.createContext(
                    "/sparse.mp4",
                    ex -> {
                        try {
                            long[] slice =
                                    MediaDiskCache.parseRangeHeader(
                                            ex.getRequestHeaders().getFirst("Range"), virtualSize);
                            long from = slice[0], to = slice[1], length = to - from + 1;
                            maxRequested.accumulateAndGet(length, Math::max);
                            ex.getResponseHeaders().add("Accept-Ranges", "bytes");
                            ex.getResponseHeaders()
                                    .add(
                                            "Content-Range",
                                            "bytes " + from + "-" + to + "/" + virtualSize);
                            ex.getResponseHeaders().add("Content-Type", "video/mp4");
                            ex.sendResponseHeaders(206, length);
                            byte[] block = new byte[16384];
                            for (long left = length; left > 0; left -= block.length)
                                ex.getResponseBody()
                                        .write(block, 0, (int) Math.min(block.length, left));
                        } finally {
                            ex.close();
                        }
                    });
            long wanted = 17L * 1024 * 1024;
            ByteArrayOutputStream sparseSlice = new ByteArrayOutputStream();
            cache.serveSession(
                    new MediaDiskCache.Session(
                            "large",
                            "http://127.0.0.1:" + upPort + "/sparse.mp4",
                            Collections.emptyMap(),
                            "sparse-file"),
                    "GET",
                    "bytes=" + nearEnd + "-" + (nearEnd + wanted - 1),
                    sparseSlice);
            byte[] sparseResponse = sparseSlice.toByteArray();
            check(
                    sparseResponse.length - findHttpBodyOffset(sparseResponse) == wanted,
                    "81 GiB virtual source returns complete 17 MiB slice above 32-bit offsets");
            check(
                    maxRequested.get() <= 64L * MediaDiskCache.BLOCK_SIZE,
                    "large-file miss probes and transfers remain bounded to 16 MiB");

            // LRU trim test
            cache.setMaxBytes(1024L);
            cache.trimIfNeeded();
            check(cache.totalCachedBytes() <= 1024L, "LRU trim enforces cache size cap");

            // The player must receive the first bytes while the rest of the initial block
            // is still in transit, and the remaining bytes must arrive on the same request.
            int largeLen = 4 * 1024 * 1024;
            byte[] largePayload = new byte[largeLen];
            for (int i = 0; i < largeLen; i++) largePayload[i] = (byte) ((i * 17 + 3) & 0xFF);
            CountDownLatch playerReceivedData = new CountDownLatch(1);
            AtomicBoolean firstChunkForwarded = new AtomicBoolean();
            AtomicInteger largeUpstreamHits = new AtomicInteger(0);
            HttpServer largeUpstream =
                    HttpServer.create(
                            new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
            int largePort = largeUpstream.getAddress().getPort();
            largeUpstream.createContext(
                    "/big.mp4",
                    ex -> {
                        largeUpstreamHits.incrementAndGet();
                        String range = ex.getRequestHeaders().getFirst("Range");
                        if (range != null && range.startsWith("bytes=")) {
                            long[] r = MediaDiskCache.parseRangeHeader(range, largeLen);
                            int s = (int) r[0];
                            int e = (int) r[1];
                            int len = e - s + 1;
                            ex.getResponseHeaders().add("Content-Type", "video/mp4");
                            ex.getResponseHeaders().add("Accept-Ranges", "bytes");
                            ex.getResponseHeaders()
                                    .add("Content-Range", "bytes " + s + "-" + e + "/" + largeLen);
                            ex.sendResponseHeaders(206, len);
                            try (OutputStream os = ex.getResponseBody()) {
                                int prefix = Math.min(4096, len);
                                os.write(largePayload, s, prefix);
                                os.flush();
                                if (s == 0) {
                                    try {
                                        firstChunkForwarded.set(
                                                playerReceivedData.await(3, TimeUnit.SECONDS));
                                    } catch (InterruptedException interrupted) {
                                        Thread.currentThread().interrupt();
                                    }
                                }
                                os.write(largePayload, s + prefix, len - prefix);
                            }
                        } else {
                            ex.getResponseHeaders().add("Content-Type", "video/mp4");
                            ex.sendResponseHeaders(200, largeLen);
                            try (OutputStream os = ex.getResponseBody()) {
                                os.write(largePayload);
                            }
                        }
                    });
            largeUpstream.start();
            File largeRoot = Files.createTempDirectory("mm-tv-cache-4mb-test").toFile();
            try {
                MediaDiskCache streamCache = new MediaDiskCache(largeRoot, 16L * 1024 * 1024);
                MediaDiskCache.Session bigSession =
                        new MediaDiskCache.Session(
                                "s4m",
                                "http://127.0.0.1:" + largePort + "/big.mp4",
                                Collections.emptyMap(),
                                "entry4m");
                ByteArrayOutputStream bigResp =
                        new ByteArrayOutputStream(largeLen + 512) {
                            @Override
                            public synchronized void write(byte[] bytes, int offset, int count) {
                                boolean afterHeaders = size() > 0;
                                super.write(bytes, offset, count);
                                if (afterHeaders && count > 0) playerReceivedData.countDown();
                            }
                        };
                streamCache.serveSession(bigSession, "GET", "bytes=0-", bigResp);
                byte[] bigRaw = bigResp.toByteArray();
                int bigBodyOff = findHttpBodyOffset(bigRaw);
                check(
                        bigRaw.length - bigBodyOff == largeLen,
                        "TV 4 MiB continuous MediaDiskCache stream returns exact payload length");
                for (int i = 0; i < largeLen; i += 4093) {
                    if (bigRaw[bigBodyOff + i] != largePayload[i]) {
                        throw new AssertionError("TV 4 MiB stream byte mismatch at " + i);
                    }
                }
                check(
                        largeUpstreamHits.get() == 1,
                        "TV cold 4 MiB stream reuses the initial request for playback");
                check(
                        firstChunkForwarded.get(),
                        "TV receives first payload before the origin sends the rest of the block");
                int hitsAfterStream = largeUpstreamHits.get();
                ByteArrayOutputStream bigCachedResp = new ByteArrayOutputStream();
                streamCache.serveSession(bigSession, "GET", "bytes=524288-1048575", bigCachedResp);
                check(
                        largeUpstreamHits.get() == hitsAfterStream,
                        "TV immediate re-read inside streamed 4 MiB range hits memory/disk cache (0 upstream requests)");
            } finally {
                largeUpstream.stop(0);
                deleteRecursive(largeRoot);
            }
        } finally {
            upstream.stop(0);
            deleteRecursive(tempRoot);
        }
    }

    private static void testColdRangeFallbacks() throws Exception {
        int block = MediaDiskCache.BLOCK_SIZE;
        byte[] movie = new byte[block * 2];
        for (int i = 0; i < movie.length; i++) movie[i] = (byte) (i % 173);
        File root = Files.createTempDirectory("mm-cold-range").toFile();
        List<String> ranges = Collections.synchronizedList(new java.util.ArrayList<>());
        AtomicBoolean badReply = new AtomicBoolean();
        CountDownLatch simultaneous = new CountDownLatch(2);
        java.util.concurrent.ExecutorService pool =
                java.util.concurrent.Executors.newCachedThreadPool();
        HttpServer origin =
                HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        origin.setExecutor(pool);
        origin.createContext(
                "/",
                ex -> {
                    String mode = ex.getRequestURI().getPath().substring(1);
                    String range = ex.getRequestHeaders().getFirst("Range");
                    ranges.add(range);
                    try {
                        if (mode.equals("concurrent")) {
                            simultaneous.countDown();
                            if (!simultaneous.await(4, TimeUnit.SECONDS))
                                throw new java.io.IOException("concurrent readers missing");
                        }
                        if (mode.equals("429") || (mode.equals("416") && ranges.size() == 1)) {
                            ex.sendResponseHeaders(Integer.parseInt(mode), -1);
                            return;
                        }
                        long[] slice = MediaDiskCache.parseRangeHeader(range, movie.length);
                        int start = (int) slice[0], end = (int) slice[1];
                        int declaredEnd = badReply.getAndSet(false) ? end - 1 : end;
                        ex.getResponseHeaders()
                                .add(
                                        "Content-Range",
                                        "bytes " + start + "-" + declaredEnd + "/" + movie.length);
                        ex.sendResponseHeaders(206, end - start + 1);
                        ex.getResponseBody().write(movie, start, end - start + 1);
                    } catch (InterruptedException interrupted) {
                        Thread.currentThread().interrupt();
                    } finally {
                        ex.close();
                    }
                });
        origin.start();
        try {
            MediaDiskCache cache = new MediaDiskCache(root, 8L * 1024 * 1024);
            String url = "http://127.0.0.1:" + origin.getAddress().getPort() + "/";
            for (String mode : new String[] {"416", "429", "invalid", "concurrent"}) {
                ranges.clear();
                MediaDiskCache.Session session =
                        new MediaDiskCache.Session(mode, url + mode, Collections.emptyMap(), mode);
                if (mode.equals("invalid")) {
                    badReply.set(true);
                    try {
                        cache.serveSession(session, "GET", "bytes=0-", new ByteArrayOutputStream());
                        throw new AssertionError("invalid range length accepted");
                    } catch (java.io.IOException expected) {
                        check(
                                !new File(new File(root, mode), "meta.json").exists(),
                                "invalid response cannot publish metadata");
                    }
                }
                java.util.concurrent.Callable<byte[]> get =
                        () -> {
                            ByteArrayOutputStream response = new ByteArrayOutputStream();
                            cache.serveSession(session, "GET", "bytes=0-", response);
                            return response.toByteArray();
                        };
                if (mode.equals("concurrent")) {
                    java.util.concurrent.Future<byte[]> first = pool.submit(get);
                    byte[] second = get.call();
                    check(
                            Arrays.equals(first.get(8, TimeUnit.SECONDS), second),
                            "simultaneous cold reads return identical headers and bytes");
                }
                byte[] raw = get.call();
                if (mode.equals("429")) {
                    check(
                            !ranges.contains("bytes=0-" + (block - 1)) && ranges.size() == 2,
                            "rate-limit response preserves original passthrough without a smaller probe");
                    check(
                            new String(raw, StandardCharsets.US_ASCII).startsWith("HTTP/1.1 429"),
                            "upstream rate limit preserved");
                } else {
                    if (mode.equals("416"))
                        check(
                                ranges.size() == 3
                                        && ranges.get(1).equals("bytes=0-" + (block - 1)),
                                "range rejection retries one small bootstrap request");
                    check(
                            Arrays.equals(
                                    Arrays.copyOfRange(raw, findHttpBodyOffset(raw), raw.length),
                                    movie),
                            mode + " response recovers with complete original media");
                }
            }
        } finally {
            origin.stop(0);
            pool.shutdownNow();
            deleteRecursive(root);
        }
    }

    /** Represents a 71.6 GB origin without storing the entire file. */
    private static void testCappedRemuxRanges() throws Exception {
        long total = 71_600_000_000L;
        int cap = 96 * 1024;
        List<Long> starts = Collections.synchronizedList(new java.util.ArrayList<>());
        AtomicInteger active = new AtomicInteger(), peak = new AtomicInteger();
        java.util.concurrent.ExecutorService workers =
                java.util.concurrent.Executors.newFixedThreadPool(3);
        HttpServer origin =
                HttpServer.create(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 0);
        origin.setExecutor(workers);
        origin.createContext(
                "/capped.mkv",
                exchange -> {
                    boolean quark =
                            "https://pan.quark.cn/"
                                    .equals(exchange.getRequestHeaders().getFirst("Referer"));
                    try {
                        if (quark) {
                            peak.accumulateAndGet(active.incrementAndGet(), Math::max);
                            try {
                                Thread.sleep(40);
                            } catch (InterruptedException e) {
                                Thread.currentThread().interrupt();
                            }
                        }
                        long[] range =
                                MediaDiskCache.parseRangeHeader(
                                        exchange.getRequestHeaders().getFirst("Range"), total);
                        long from = range[0];
                        long to = Math.min(range[1], from + cap - 1);
                        starts.add(from);
                        byte[] body = new byte[(int) (to - from + 1)];
                        for (int i = 0; i < body.length; i++) body[i] = (byte) ((from + i) % 251);
                        exchange.getResponseHeaders()
                                .add("Content-Range", "bytes " + from + "-" + to + "/" + total);
                        exchange.sendResponseHeaders(206, body.length);
                        exchange.getResponseBody().write(body);
                    } finally {
                        if (quark) active.decrementAndGet();
                        exchange.close();
                    }
                });
        origin.start();
        File cacheRoot = Files.createTempDirectory("mm-capped-remux").toFile();
        try {
            MediaDiskCache cache = new MediaDiskCache(cacheRoot, 32L * 1024 * 1024);
            MediaDiskCache.Session session =
                    new MediaDiskCache.Session(
                            "capped",
                            "http://127.0.0.1:" + origin.getAddress().getPort() + "/capped.mkv",
                            Collections.emptyMap(),
                            "entry");
            verifyRemuxSlice(cache, session, 0, 570_123);
            verifyRemuxSlice(cache, session, total - 600_001, 570_123);
            check(starts.size() <= 13, "limited HTTP ranges advance without retrying old offsets");

            // Existing installs may have both an incomplete 256 KiB cache block and a legacy
            // meta.json which declares range support but says nothing about the origin cap.
            File entry = new File(cacheRoot, session.cacheKey);
            Files.write(new File(entry, "b_0.bin").toPath(), new byte[cap]);
            String legacyMeta = "{\"contentLength\":" + total + ",\"rangeSupported\":true}";
            Files.write(
                    new File(entry, "meta.json").toPath(),
                    legacyMeta.getBytes(StandardCharsets.UTF_8));
            int previousRequests = starts.size();
            verifyRemuxSlice(cache, session, 200_000, 1024);
            check(
                    starts.subList(previousRequests, starts.size())
                            .equals(Arrays.asList(0L, 200_000L)),
                    "legacy metadata and short cache block retry once at the exact offset");
            MediaDiskCache.Session quark =
                    new MediaDiskCache.Session(
                            "quark",
                            session.url,
                            Collections.singletonMap("Referer", "https://pan.quark.cn/"),
                            "quark");
            verifyRemuxSlice(cache, quark, 33_000_000_123L, 2 * 1024 * 1024 + 123);
            check(
                    peak.get() == 2,
                    "disk cache overlaps two confirmed Quark CDN slices, preserving provider headers");
        } finally {
            origin.stop(0);
            workers.shutdownNow();
            deleteRecursive(cacheRoot);
        }
    }

    private static void verifyRemuxSlice(
            MediaDiskCache cache, MediaDiskCache.Session session, long offset, int length)
            throws Exception {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        long started = System.nanoTime();
        cache.serveSession(session, "GET", "bytes=" + offset + "-" + (offset + length - 1), output);
        byte[] response = output.toByteArray();
        int body = findHttpBodyOffset(response);
        int received = response.length - body;
        System.out.println(
                "Capped remux Range offset="
                        + offset
                        + " expected="
                        + length
                        + " received="
                        + received
                        + " elapsedMs="
                        + (System.nanoTime() - started) / 1_000_000);
        check(received == length, "all bytes arrive from the capped 71.6 GB origin");
        for (int i = 0; i < length; i++) {
            if (response[body + i] != (byte) ((offset + i) % 251)) {
                throw new AssertionError("Unexpected remux byte at " + (offset + i));
            }
        }
    }

    private static void testSourceEngineEligibility() {
        Cms.Site pySite = new Cms.Site();
        pySite.type = 3;
        pySite.api = "https://repo.example/spider.py";
        check(NativePythonEngine.eligible(pySite), "NativePythonEngine accepts remote .py");

        Cms.Site localPy = new Cms.Site();
        localPy.type = 3;
        localPy.api = "csp_LocalPython";
        localPy.ext = "/tmp/test.py";
        check(NativePythonEngine.eligible(localPy), "NativePythonEngine accepts csp_LocalPython");

        Cms.Site jsSite = new Cms.Site();
        jsSite.type = 3;
        jsSite.api = "https://repo.example/spider.js";
        check(!NativePythonEngine.eligible(jsSite), "NativePythonEngine ignores .js");

        check(
                WebViewJsEngine.shouldFallbackFromJsError(
                        new RuntimeException("ReferenceError: DOMParser is not defined")),
                "WebViewJsEngine fallback triggers on DOMParser ReferenceError");
        check(
                !WebViewJsEngine.shouldFallbackFromJsError(
                        new java.net.SocketTimeoutException("timeout")),
                "WebViewJsEngine fallback does not trigger on network timeout");
        check(
                !WebViewJsEngine.shouldFallbackFromJsError(new JsEngine.DrpyRuleDetected("rule")),
                "WebViewJsEngine fallback does not swallow DrpyRuleDetected");
    }

    private static byte[] httpGet(String url) throws Exception {
        HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
        try {
            int code = conn.getResponseCode();
            if (code != 200) throw new AssertionError("Expected HTTP 200, got " + code);
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            try (InputStream in = conn.getInputStream()) {
                byte[] buf = new byte[8192];
                int n;
                while ((n = in.read(buf)) != -1) out.write(buf, 0, n);
            }
            return out.toByteArray();
        } finally {
            conn.disconnect();
        }
    }

    private static int findHttpBodyOffset(byte[] raw) {
        for (int i = 0; i < raw.length - 3; i++) {
            if (raw[i] == '\r' && raw[i + 1] == '\n' && raw[i + 2] == '\r' && raw[i + 3] == '\n') {
                return i + 4;
            }
        }
        throw new AssertionError("Missing HTTP header terminator");
    }

    private static void deleteRecursive(File f) {
        if (f == null || !f.exists()) return;
        if (f.isDirectory()) {
            File[] list = f.listFiles();
            if (list != null) {
                for (File child : list) deleteRecursive(child);
            }
        }
        f.delete();
    }
}
