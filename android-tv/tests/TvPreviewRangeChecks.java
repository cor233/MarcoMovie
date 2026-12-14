// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.URL;
import java.util.Arrays;
import java.util.Collections;
import java.util.concurrent.atomic.AtomicInteger;

public final class TvPreviewRangeChecks {
    interface Checked {
        void run() throws Exception;
    }

    static void expectFailure(Checked action) throws Exception {
        try {
            action.run();
        } catch (IOException expected) {
            return;
        }
        throw new AssertionError("Expected unsupported range");
    }

    static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    public static void main(String[] args) throws Exception {
        TvPreviewRangeFile.Budget interrupted = new TvPreviewRangeFile.Budget(null, true);
        java.util.concurrent.CountDownLatch disconnected =
                new java.util.concurrent.CountDownLatch(1);
        java.net.HttpURLConnection inFlight =
                new java.net.HttpURLConnection(new java.net.URL("http://example.invalid/")) {
                    public void disconnect() {
                        disconnected.countDown();
                    }

                    public boolean usingProxy() {
                        return false;
                    }

                    public void connect() {}
                };
        interrupted.attach(inFlight);
        interrupted.cancel();
        check(
                disconnected.await(1, java.util.concurrent.TimeUnit.SECONDS)
                        && !interrupted.active());
        try {
            interrupted.attach(inFlight);
            throw new AssertionError("Cancelled budget restarted a connection");
        } catch (java.io.IOException expected) {
        }
        System.out.println(
                "PASS cancelling a preview closes in-flight HTTP and prevents a replacement request");
        checkHlsVod();
        for (int scale : new int[] {1, 2, 4}) {
            int safeLeft = 24 * scale, safeRight = 936 * scale, nodeTop = 440 * scale;
            int gap = 6 * scale, label = 18 * scale, safeTop = 16 * scale;
            int width =
                    TvSeekPreviewGeometry.width(
                            192 * scale, safeRight - safeLeft, safeTop, nodeTop, gap, label);
            check(width == 192 * scale);
            check(TvSeekPreviewGeometry.left(42 * scale, width, safeLeft, safeRight) == safeLeft);
            check(
                    TvSeekPreviewGeometry.left(910 * scale, width, safeLeft, safeRight)
                            == safeRight - width);
            for (int center : new int[] {270 * scale, 510 * scale, 660 * scale}) {
                check(
                        TvSeekPreviewGeometry.left(center, width, safeLeft, safeRight) + width / 2
                                == center);
            }
            int highNode = 95 * scale;
            int compact =
                    TvSeekPreviewGeometry.width(
                            width, safeRight - safeLeft, safeTop, highNode, gap, label);
            check(compact < width && compact > 0);
            check(highNode - gap - label - compact * 9 / 16 >= safeTop);
            check(
                    TvSeekPreviewGeometry.width(width, 100 * scale, safeTop, nodeTop, gap, label)
                            == 100 * scale);
            check(
                    TvSeekPreviewGeometry.width(
                                    width, safeRight - safeLeft, safeTop, 20 * scale, gap, label)
                            == 0);
        }
        check(
                TvPreviewRangeFile.isPlaybackFile(
                        "https://media.example/stream/film.mp4?signature=x"));
        check(TvPreviewRangeFile.isPlaybackFile("https://media.example/film.mkv"));
        check(!TvPreviewRangeFile.isPlaybackFile("file:///clip.mp4"));
        check(!TvPreviewRangeFile.isPlaybackFile("https://media.example/index.m3u8"));
        check(TvPreviewRangeFile.isPublicFile("https://media.example/movie.MP4", null));
        for (String url :
                new String[] {
                    "https://media.example/a.mp4?k=token",
                    new java.net.URI(
                                    "https",
                                    "test-user:test-password",
                                    "media.example",
                                    -1,
                                    "/a.mp4",
                                    null,
                                    null)
                            .toString(),
                    "https://media.example/proxy/a.mp4",
                    "http://media.example/v.m3u8",
                    "content://media/a.mp4"
                }) {
            check(!TvPreviewRangeFile.isPublicFile(url, null));
        }
        check(
                !TvPreviewRangeFile.isPublicFile(
                        "https://media.example/v.mp4",
                        Collections.singletonMap("Cookie", "private")));
        TvSeekStoryboard storyboard =
                TvSeekStoryboard.from(
                        "https://media.example/videos/item.m3u8", "../preview/index.vtt");
        check(
                storyboard != null
                        && storyboard
                                .index
                                .toString()
                                .equals("https://media.example/preview/index.vtt"));
        for (String bad :
                new String[] {
                    "//other.example/index.vtt",
                    "http://media.example/index.vtt",
                    "https://media.example:8443/index.vtt",
                    "/index.vtt?token=abc",
                    "file:///preview.vtt"
                }) {
            check(TvSeekStoryboard.from("https://media.example/a.m3u8", bad) == null);
        }
        String doc =
                "WEBVTT\r\n\r\nfirst\r\n00:00.000 --> 00:02.500\r\nframes.jpg#xywh=0,0,160,90\r\n\r\n"
                        + "00:02.500 --> 00:05.000\ntile.jpg#xywh=pixel:160,0,160,90\n\n"
                        + "00:05.000 --> 00:08.000\nhttps://elsewhere.example/sheet.jpg\n\n"
                        + "00:00:10.000 --> 00:00:12.000\nshot.png\n";
        storyboard.install(TvSeekStoryboard.parse(storyboard.index, doc));
        check(storyboard.find(0) == 0 && storyboard.find(2499) == 0 && storyboard.find(2500) == 1);
        check(
                storyboard.find(5000) == -1
                        && storyboard.find(9999) == -1
                        && storyboard.find(10000) == 2
                        && storyboard.find(12000) == -1);
        check(storyboard.cue(1).x == 160 && storyboard.cue(1).h == 90);
        check(storyboard.cue(1).image.toString().equals("https://media.example/preview/tile.jpg"));
        expectFailure(
                () ->
                        TvSeekStoryboard.parse(
                                storyboard.index, doc + "\n00:11.000 --> 00:13.000\ns.png\n"));
        expectFailure(
                () ->
                        TvSeekStoryboard.parse(
                                storyboard.index,
                                "WEBVTT\n\n00:00.000 --> 00:02.000\ncaption text\n"));
        TvPreviewRangeFile.Budget capped = new TvPreviewRangeFile.Budget();
        capped.charge(4 * 1024 * 1024);
        check(!capped.active());
        expectFailure(() -> capped.charge(1));
        expectFailure(
                () ->
                        TvSeekStoryboard.parse(
                                storyboard.index,
                                "WEBVTT\n\n00:00.000 --> 00:02.000\ntile.jpg#xywh=8190,0,160,90\n"));
        byte[] fixture = new byte[2 * 1024 * 1024];
        for (int i = 0; i < fixture.length; i++) fixture[i] = (byte) (i ^ (i >>> 8));
        AtomicInteger requests = new AtomicInteger(), redirected = new AtomicInteger();
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        byte[] index =
                "WEBVTT\n\n00:00.000 --> 00:04.000\nimg.jpg\n\n00:04.000 --> 00:10.000\nimg.jpg#xywh=0,0,80,45\n"
                        .getBytes(java.nio.charset.StandardCharsets.UTF_8);
        server.createContext(
                "/track",
                ex -> {
                    try {
                        boolean isIndex = ex.getRequestURI().getPath().endsWith(".vtt");
                        byte[] resource = isIndex ? index : Arrays.copyOf(fixture, 300);
                        if (!isIndex) requests.incrementAndGet();
                        ex.sendResponseHeaders(200, resource.length);
                        ex.getResponseBody().write(resource);
                    } finally {
                        ex.close();
                    }
                });
        server.createContext(
                "/",
                ex -> {
                    try {
                        String path = ex.getRequestURI().getPath();
                        String range = ex.getRequestHeaders().getFirst("Range");
                        if ("/unsupported.mp4".equals(path)) {
                            ex.sendResponseHeaders(200, -1);
                            return;
                        }
                        if ("/redirect.mp4".equals(path)) {
                            ex.getResponseHeaders().add("Location", "/forbidden.mp4");
                            ex.sendResponseHeaders(302, -1);
                            return;
                        }
                        if ("/forbidden.mp4".equals(path)) {
                            redirected.incrementAndGet();
                            ex.sendResponseHeaders(403, -1);
                            return;
                        }
                        if (range == null || !range.startsWith("bytes=")) {
                            ex.sendResponseHeaders(400, -1);
                            return;
                        }
                        String[] bounds = range.substring(6).split("-");
                        int start = Integer.parseInt(bounds[0]);
                        int last = Math.min(fixture.length - 1, Integer.parseInt(bounds[1]));
                        requests.incrementAndGet();
                        String tag = "/mutating.mp4".equals(path) ? "v" + start : "v1";
                        if (!"/unversioned.mp4".equals(path))
                            ex.getResponseHeaders().add("ETag", "\"" + tag + "\"");
                        ex.getResponseHeaders()
                                .add(
                                        "Content-Range",
                                        "bytes "
                                                + ("/bad.mp4".equals(path) ? start + 1 : start)
                                                + "-"
                                                + last
                                                + "/"
                                                + fixture.length);
                        ex.sendResponseHeaders(206, last - start + 1);
                        ex.getResponseBody().write(fixture, start, last - start + 1);
                    } finally {
                        ex.close();
                    }
                });
        server.start();
        try {
            String base = "http://127.0.0.1:" + server.getAddress().getPort();
            TvPreviewRangeFile.Budget budget = new TvPreviewRangeFile.Budget();
            try (TvPreviewRangeFile file =
                    new TvPreviewRangeFile(new URL(base + "/movie.mp4"), budget)) {
                check(file.size() == fixture.length && requests.get() == 1);
                byte[] dest = new byte[100];
                check(file.read(50, dest, 0, dest.length) == dest.length && requests.get() == 1);
                check(Arrays.equals(dest, Arrays.copyOfRange(fixture, 50, 150)));
                check(file.read(fixture.length - 4, dest, 30, 8) == 4);
                check(file.read(fixture.length, dest, 0, 1) == -1);
                budget.cancel();
                expectFailure(() -> file.read(250000, dest, 0, 8));
            }
            for (String path : new String[] {"/unsupported.mp4", "/bad.mp4", "/redirect.mp4"}) {
                try (TvPreviewRangeFile file =
                        new TvPreviewRangeFile(
                                new URL(base + path), new TvPreviewRangeFile.Budget())) {
                    expectFailure(file::size);
                }
            }
            for (boolean versioned : new boolean[] {true, false}) {
                URL url = new URL(base + (versioned ? "/movie.mp4" : "/unversioned.mp4"));
                TvPreviewRangeFile.Budget hold = new TvPreviewRangeFile.Budget();
                int reads = requests.get();
                int block = 96 * 1024;
                for (int frame = 1; frame <= 10; frame++) {
                    try (TvPreviewRangeFile file = new TvPreviewRangeFile(url, hold)) {
                        byte[] data = new byte[4];
                        check(file.size() == fixture.length);
                        check(file.read(32, data, 0, 4) == 4);
                        check(file.read(frame * block + 17, data, 0, 4) == 4);
                        check(data[0] == fixture[frame * block + 17]);
                        check(file.read(51016, data, 0, 4) == 4);
                    }
                }
                // One global header plus ten seek pages, or ten isolated headers without an ETag.
                check(requests.get() - reads == (versioned ? 11 : 20));
                int after = requests.get();
                try (TvPreviewRangeFile file = new TvPreviewRangeFile(url, hold)) {
                    check(file.read(10 * block + 32, new byte[1], 0, 1) == 1);
                    check(requests.get() == after + (versioned ? 0 : 1));
                    hold.cancel();
                    expectFailure(file::size);
                    expectFailure(() -> file.read(0, new byte[1], 0, 1));
                }
            }
            TvSeekStoryboard redirectTrack =
                    TvSeekStoryboard.from(base + "/f.m3u8", "/redirect.mp4");
            expectFailure(() -> redirectTrack.load(new TvPreviewRangeFile.Budget()));
            check(redirected.get() == 0);
            try (TvPreviewRangeFile file =
                    new TvPreviewRangeFile(
                            new URL(base + "/mutating.mp4"), new TvPreviewRangeFile.Budget())) {
                file.size();
                expectFailure(() -> file.read(200000, new byte[1], 0, 1));
            }
            try (TvPreviewRangeFile file =
                    new TvPreviewRangeFile(
                            new URL(base + "/movie.mp4"), new TvPreviewRangeFile.Budget())) {
                for (int i = 0; i < 12; i++) check(file.read(i * 100000, new byte[1], 0, 1) == 1);
                expectFailure(() -> file.read(1200000, new byte[1], 0, 1));
            }
            TvSeekStoryboard track = TvSeekStoryboard.from(base + "/film.m3u8", "/track/index.vtt");
            TvPreviewRangeFile.Budget trackBudget = new TvPreviewRangeFile.Budget();
            track.install(track.load(trackBudget));
            int before = requests.get();
            byte[] firstSheet = track.sheet(track.cue(track.find(3000)), trackBudget);
            check(
                    firstSheet.length == 300
                            && track.sheet(track.cue(track.find(4000)), trackBudget) == firstSheet);
            check(requests.get() == before + 1);
            trackBudget.cancel();
            expectFailure(() -> track.load(trackBudget));
            System.out.println(
                    "TV frame-preview range, fallback, validation and budget checks passed");
        } finally {
            server.stop(0);
        }
    }

    private static void checkHlsVod() throws Exception {
        String media =
                "#EXTM3U\n#EXTINF:3.25,\nfirst.ts\n#EXT-X-DISCONTINUITY\n"
                        + "#EXTINF:2.50,\nsecond.ts\n#EXT-X-GAP\n#EXTINF:4,\nmissing.ts\n"
                        + "#EXTINF:4,\nhttps://other.example/foreign.ts\n#EXT-X-ENDLIST\n";
        String master =
                "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=60000,CODECS=\"mp4a.40.2\"\naudio.m3u8\n"
                        + "#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080\nhigh.m3u8\n"
                        + "#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360\nlow.m3u8\n";
        java.net.URI base = java.net.URI.create("https://example.test/show/index.m3u8");
        check(
                TvPreviewHlsIndex.publicIndex(
                                base.toString(), Collections.singletonMap("User-Agent", "Android"))
                        != null);
        check(
                TvPreviewHlsIndex.publicIndex(
                                base.toString(), Collections.singletonMap("Cookie", "session"))
                        == null);
        check(TvPreviewHlsIndex.publicIndex(base + "?token=bound", null) == null);
        TvPreviewHlsIndex p = TvPreviewHlsIndex.parse(base, media);
        check(p.matchesPlaybackDuration(13750) && !p.matchesPlaybackDuration(9750));
        check(p.at(3249).uri.equals(base.resolve("first.ts")) && p.at(3250).start == 3250);
        check(p.at(5749).uri.equals(base.resolve("second.ts")) && p.at(5750) == null);
        check(p.at(9749) == null && p.at(9750) == null && p.at(-1) == null);
        expectFailure(() -> TvPreviewHlsIndex.parse(base, media.replace("#EXT-X-ENDLIST", "")));
        for (String tag :
                new String[] {
                    "#EXT-X-KEY:METHOD=AES-128,URI=\"secret\"",
                    "#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES",
                    "#EXT-X-BYTERANGE:1024@0",
                    "#EXT-X-MAP:URI=\"init.mp4\""
                }) {
            expectFailure(
                    () ->
                            TvPreviewHlsIndex.parse(
                                    base, media.replace("#EXTINF:3.25,", tag + "\n#EXTINF:3.25,")));
        }
        AtomicInteger count = new AtomicInteger();
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext(
                "/",
                ex -> {
                    try {
                        String path = ex.getRequestURI().getPath();
                        byte[] body;
                        if (path.equals("/master.m3u8")) body = master.getBytes("UTF-8");
                        else if (path.equals("/low.m3u8")) body = media.getBytes("UTF-8");
                        else if (path.equals("/second.ts")
                                && "bytes=0-1023".equals(ex.getRequestHeaders().getFirst("Range")))
                            body = new byte[65536]; // Server ignores Range; the client still
                        // enforces its prefix cap.
                        else throw new AssertionError("Unexpected HLS request " + path);
                        count.incrementAndGet();
                        ex.sendResponseHeaders(200, body.length);
                        ex.getResponseBody().write(body);
                    } finally {
                        ex.close();
                    }
                });
        server.start();
        try {
            java.net.URI root =
                    java.net.URI.create(
                            "http://127.0.0.1:" + server.getAddress().getPort() + "/master.m3u8");
            TvPreviewRangeFile.Budget budget = new TvPreviewRangeFile.Budget();
            TvPreviewHlsIndex loaded = TvPreviewHlsIndex.load(root, budget);
            check(count.get() == 2);
            check(
                    TvSeekStoryboard.download(loaded.at(3500).uri, 1024, budget, true).length
                            == 1024);
            budget.cancel();
            expectFailure(() -> TvSeekStoryboard.download(loaded.at(3500).uri, 1024, budget, true));
            check(count.get() == 3);
            System.out.println(
                    "PASS HLS VOD real-time bounds, same-origin lowest video rendition, gaps, encrypted/live rejection, byte cap and cancellation");
        } finally {
            server.stop(0);
        }
    }
}
