package com.pilipala.marcomovie;

import java.net.*;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;

public final class TvInputChecks {
    static int checks;

    static void check(boolean value, String label) {
        if (!value) throw new AssertionError(label);
        checks++;
        System.out.println("PASS " + label);
    }

    static int call(String url, String method, String value, String origin) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(3000);
        c.setReadTimeout(5000);
        c.setRequestMethod(method);
        if (origin != null) c.setRequestProperty("Origin", origin);
        if (value != null) {
            c.setDoOutput(true);
            c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
            byte[] b = ("address=" + URLEncoder.encode(value, "UTF-8")).getBytes("UTF-8");
            c.setFixedLengthStreamingMode(b.length);
            try (OutputStream out = c.getOutputStream()) {
                out.write(b);
            }
        }
        try {
            return c.getResponseCode();
        } finally {
            c.disconnect();
        }
    }

    private static int upload(String address, String body) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(address).openConnection();
        try {
            c.setDoOutput(true);
            c.setRequestMethod("POST");
            c.setRequestProperty("Content-Type", "application/json");
            try (OutputStream out = c.getOutputStream()) {
                out.write(body.getBytes("UTF-8"));
            }
            return c.getResponseCode();
        } finally {
            c.disconnect();
        }
    }

    private static int postFiles(String address, byte[] payload, String expected) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(address + "/files").openConnection();
        try {
            c.setDoOutput(true);
            c.setRequestProperty("Content-Type", "application/octet-stream");
            c.setFixedLengthStreamingMode(payload.length);
            try (OutputStream out = c.getOutputStream()) {
                out.write(payload);
            }
            int status = c.getResponseCode();
            try (InputStream in = status >= 400 ? c.getErrorStream() : c.getInputStream();
                    Scanner scanner = new Scanner(in, "UTF-8").useDelimiter("\\A")) {
                check(
                        scanner.next().contains(expected),
                        "batch response names outcome: " + expected);
            }
            return status;
        } finally {
            c.disconnect();
        }
    }

    private static void documentBatch() throws Exception {
        List<String> seen = new ArrayList<>();
        AtomicInteger finished = new AtomicInteger();
        try (ConfigTransferServer server =
                new ConfigTransferServer(a -> {})
                        .withDocuments(
                                new ConfigTransferServer.DocumentImporter() {
                                    public void add(String name, byte[] bytes) throws Exception {
                                        if (bytes[0] == 0) throw new IOException("bad fixture");
                                        seen.add(name + ":" + Arrays.toString(bytes));
                                    }

                                    public void finish() {
                                        finished.incrementAndGet();
                                    }
                                })) {
            String address = server.address("127.0.0.1");
            HttpURLConnection page = (HttpURLConnection) new URL(address).openConnection();
            check(
                    page.getHeaderField("Content-Security-Policy").contains("connect-src 'self'")
                            && page.getHeaderField("Content-Security-Policy")
                                    .contains("script-src 'self'"),
                    "QR page allows the same-origin upload script and transfer");
            page.disconnect();
            check(
                    call(address + "/upload.js", "GET", null, null) == 200,
                    "batch upload script reachable");
            byte[] invalid = "4 ..%2Fbad.py\nxxxx".getBytes("UTF-8");
            check(
                    postFiles(address, invalid, "传输未完成") == 400 && !server.applied.get(),
                    "invalid filename rejected, session retryable");
            ByteArrayOutputStream body = new ByteArrayOutputStream();
            body.write("2 first.py\nAB1 bad.zip\n".getBytes("UTF-8"));
            body.write(0);
            body.write(("4 " + URLEncoder.encode("本地包.zip", "UTF-8") + "\n").getBytes("UTF-8"));
            body.write(new byte[] {80, 75, 0, -1});
            check(
                    postFiles(address, body.toByteArray(), "已导入 2/3 个文件") == 200
                            && finished.get() == 1
                            && seen.equals(
                                    Arrays.asList("first.py:[65, 66]", "本地包.zip:[80, 75, 0, -1]")),
                    "mixed batch preserves Unicode filenames and binary bytes, skips failed file");
            check(
                    postFiles(address, body.toByteArray(), "已导入") == 409 && seen.size() == 2,
                    "successful batch cannot replay");
        }
    }

    public static void main(String[] args) throws Exception {
        documentBatch();
        java.util.concurrent.atomic.AtomicReference<String> file =
                new java.util.concurrent.atomic.AtomicReference<>();
        try (ConfigTransferServer server =
                new ConfigTransferServer(
                                a -> {
                                    throw new AssertionError();
                                })
                        .withFileImporter(
                                body -> {
                                    if (!body.startsWith("{")) throw new java.io.IOException();
                                    file.set(body);
                                })) {
            String address = server.address("127.0.0.1");
            String body = "{\"sites\":[]}";
            check(upload(address + "wrong", body) == 404, "file upload requires exact QR URL");
            check(
                    upload(address, "invalid") >= 400 && file.get() == null,
                    "invalid file leaves session retryable");
            check(
                    upload(address, body) == 200 && body.equals(file.get()),
                    "phone file preserves JSON body");
            check(upload(address, body) == 409, "successful upload cannot replay");
        }
        AtomicInteger imported = new AtomicInteger();
        try (ConfigTransferServer server =
                new ConfigTransferServer(a -> imported.incrementAndGet())) {
            String url = server.address("127.0.0.1");
            HttpURLConnection page = (HttpURLConnection) new URL(url).openConnection();
            check(
                    "same-origin".equals(page.getHeaderField("Referrer-Policy")),
                    "browser form keeps same-origin Origin");
            page.disconnect();
            check(
                    call(url, "POST", "https://fixture.test/config", "null") == 403,
                    "opaque foreign browser origin rejected");
            check(server.path.matches("/configure/[a-f0-9]{32}"), "unpredictable session path");
            check(call(url, "GET", null, null) == 200, "phone page available");
            check(call(url + "wrong", "GET", null, null) == 404, "wrong token rejected");
            check(call(url, "PUT", null, null) == 405, "unsupported method rejected");
            check(
                    call(url, "POST", "file:///private/config", null) == 400,
                    "non HTTP configuration rejected");
            check(imported.get() == 0, "invalid input does not import");
            check(
                    call(url, "POST", "https://fixture.test/config", "http://other.test") == 403,
                    "foreign browser origin rejected");
            try (Socket client = new Socket("127.0.0.1", server.socket.getLocalPort())) {
                client.setSoTimeout(3000);
                client.getOutputStream()
                        .write(
                                ("GET " + server.path + " HTTP/1.1\r\nHost: other.test\r\n\r\n")
                                        .getBytes("US-ASCII"));
                check(
                        ConfigTransferServer.line(client.getInputStream(), 4096).contains("403"),
                        "foreign Host rejected");
            }
            check(
                    call(
                                    url,
                                    "POST",
                                    "https://fixture.test/config",
                                    new URL(url).getProtocol()
                                            + "://"
                                            + new URL(url).getAuthority())
                            == 200,
                    "valid same-origin browser submission applied");
            check(imported.get() == 1, "one import callback");
            check(
                    call(url, "POST", "https://fixture.test/config", null) == 409,
                    "duplicate successful submission rejected");
        }
        try (ConfigTransferServer expired =
                new ConfigTransferServer(
                        a -> {
                            throw new AssertionError();
                        },
                        20,
                        new InetSocketAddress("127.0.0.1", 0))) {
            Thread.sleep(50);
            check(
                    call(expired.address("127.0.0.1"), "GET", null, null) == 410,
                    "expired session rejected");
        }
        ConfigTransferServer stopped = new ConfigTransferServer(a -> {});
        String old = stopped.address("127.0.0.1");
        stopped.close();
        boolean refused = false;
        try {
            call(old, "GET", null, null);
        } catch (IOException expected) {
            refused = true;
        }
        check(refused, "closed session stops listening");
        try (ConfigTransferServer retry =
                new ConfigTransferServer(
                        a -> {
                            throw new IOException();
                        })) {
            String url = retry.address("127.0.0.1");
            check(
                    call(url, "POST", "https://fixture.test/config", null) == 400
                            && !retry.applied.get(),
                    "failed import remains retryable");
        }
        LiveCatalog.Source source = new LiveCatalog.Source();
        LiveCatalog.Catalog catalog = new LiveCatalog.Catalog();
        for (int g = 0; g < 2; g++) {
            LiveCatalog.Group group = new LiveCatalog.Group();
            for (int n = 0; n < 6; n++) {
                LiveCatalog.Channel ch = new LiveCatalog.Channel();
                ch.name = "样本 " + (g * 6 + n + 1);
                LiveCatalog.Stream stream = new LiveCatalog.Stream();
                stream.url = "https://fixture.test/live";
                ch.streams.add(stream);
                group.channels.add(ch);
            }
            catalog.groups.add(group);
        }
        LiveSession live = new LiveSession(source, catalog);
        check(live.channels.size() == 12, "all groups share channel numbering");
        check(live.step(1) == 0, "no selection starts at first channel");
        live.index = 5;
        check(live.step(1) == 6, "step crosses group boundary");
        live.index = 0;
        check(live.step(-1) == 11, "previous wraps to last");
        live.index = 11;
        check(live.step(1) == 0, "next wraps to first");
        check(live.queueStep(1) && live.queueStep(1), "rapid channel steps accumulate");
        check(live.index == 11, "queued steps do not change the currently playing channel");
        check(live.peekQueuedTarget() == 1 && live.peekQueuedTarget() == 1,
                "banner can read the pending target without taking it");
        check(live.takeQueuedStep() == 1 && live.takeQueuedStep() == -1,
                "only the last channel in a burst is handed to the player once");
        check(live.peekQueuedTarget() == -1, "no preview remains after the player takes the target");
        check(live.queueStep(-1) && live.queueStep(1) && live.takeQueuedStep() == 11,
                "reversing direction during a burst returns to the current channel");
        live.queueStep(1);
        Collections.swap(live.channels, 0, 3);
        check(live.peekQueuedTarget() == 3, "banner follows the same target across reordering");
        check(live.takeQueuedStep() == 3, "queued target retains channel identity across reordering");
        Collections.swap(live.channels, 0, 3);

        live.digit(1);
        live.digit(2);
        check(live.selectedNumber() == 11, "multi digit number selects channel 12");
        live.clear();
        check(live.digits.isEmpty(), "number input clears");
        live.digit(0);
        check(live.selectedNumber() == -1, "zero is not a channel");
        live.clear();
        live.digit(9);
        live.digit(9);
        check(live.selectedNumber() == -1, "out of range channel rejected");
        live.digit(1);
        check(live.selectedNumber() == 0, "fresh number after maximum digits");
        check(!live.digit(10), "non digit rejected");
        testTvPlaybackInput();
        testLiveOrderMoves();
        System.out.println("OK " + checks + " phone configuration and live input checks");
    }

    private static void testLiveOrderMoves() {
        java.util.List<String> order = new java.util.ArrayList<>(java.util.Arrays.asList("a", "b", "c", "d"));
        int position = LiveOrderPolicy.moveAdjacent(order, 2, -1);
        position = LiveOrderPolicy.moveAdjacent(order, position, -1);
        check(position == 0 && order.equals(java.util.Arrays.asList("c", "a", "b", "d")),
                "two repeat events move one selected channel without rebuilding the order");
        check(LiveOrderPolicy.moveAdjacent(order, position, -1) == -1 && "c".equals(order.get(0)),
                "repeated moves stop cleanly at the boundary");
        long favorite = LiveOrderPolicy.groupId("收藏");
        long news = LiveOrderPolicy.groupId("新闻");
        check(favorite != news && news != LiveOrderPolicy.MANAGE_ID
                && news == LiveOrderPolicy.groupId(new String("新闻")),
                "group ids survive replacement and the manage row has its own id");
    }

    private static void testTvPlaybackInput() {
        TvLiveInputPolicy.Digits osd = new TvLiveInputPolicy.Digits();
        TvLiveInputPolicy.Digits drawer = new TvLiveInputPolicy.Digits();
        osd.append(1, 120);
        drawer.append(2, 120);
        check(drawer.index(120) == 1 && osd.index(120) == 0, "drawer and OSD do not share digits");
        osd.clear();
        check(osd.index(120) == -1 && drawer.index(120) == 1, "clearing OSD leaves drawer digits alone");
        check(TvLiveInputPolicy.acceptsNumber(true, true, false, false), "active playback can tune a number");
        check(!TvLiveInputPolicy.acceptsNumber(true, true, true, false)
                && !TvLiveInputPolicy.acceptsNumber(true, true, false, true)
                && !TvLiveInputPolicy.acceptsNumber(false, true, false, false),
                "late number commit cannot tune through a modal, drawer or changed session");
        check(!TvLiveInputPolicy.modalOwnsPress(1050, 500)
                && TvLiveInputPolicy.modalOwnsPress(1050, 1100),
                "releasing the opening press stays in the panel but a fresh press can dismiss");

        TvLiveInputPolicy.Step step = new TvLiveInputPolicy.Step();
        check(step.press(20, false, 1000) == 1500, "a press schedules fallback even without an up event");
        check(step.press(20, true, 1119) == 0 && step.press(20, true, 1120) == 1500,
                "filtered repeats preserve the fallback and accepted repeats renew it");
        check(!step.release(19) && step.release(20) && TvLiveInputPolicy.STEP_SETTLE_MS == 400,
                "matching release replaces the fallback with regular settling");
        step.press(20, false, 3000);
        step.reset();
        check(!step.release(20) && step.press(20, true, 4600) == 0, "timeout ignores a late repeat or release");
        check(TvLiveInputPolicy.hidesBannerOnBack(true, false, false)
                && !TvLiveInputPolicy.hidesBannerOnBack(true, true, false)
                && !TvLiveInputPolicy.hidesBannerOnBack(true, false, true),
                "BACK during connecting or buffering can exit instead of dismissing the banner");

        TvLiveInputPolicy.Buffering buffering = new TvLiveInputPolicy.Buffering();
        check(buffering.update(true, true, 0L) == TvLiveInputPolicy.Buffering.Notice.NONE,
                "initial connecting is not a buffering incident");
        buffering.update(false, false, 1L);
        check(buffering.update(true, false, 100L) == TvLiveInputPolicy.Buffering.Notice.CHIP
                && buffering.update(true, false, 500L) == TvLiveInputPolicy.Buffering.Notice.NONE,
                "first buffering incident only shows its chip and duplicate notifications are ignored");
        buffering.update(false, false, 600L);
        check(buffering.update(true, false, 60_100L) == TvLiveInputPolicy.Buffering.Notice.BANNER,
                "a second separate buffering incident within sixty seconds opens the banner");
        buffering.update(false, false, 61_000L);
        check(buffering.update(true, false, 120_101L) == TvLiveInputPolicy.Buffering.Notice.CHIP,
                "incidents more than sixty seconds apart show only a chip");
        buffering.reset();
        check(buffering.update(true, false, 120_102L) == TvLiveInputPolicy.Buffering.Notice.CHIP,
                "tuning resets buffering incidents");
    }
}
