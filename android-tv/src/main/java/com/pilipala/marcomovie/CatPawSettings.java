package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.pilipala.catpaw.CatPawHost;
import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

/** Explicit local settings entry; the source owns its login and configuration UI. */
final class CatPawSettings {
    private static final String TV_FOCUS_ASSIST_JS =
            "(function(){try{"
                    + "if(!document.getElementById('marco-tv-focus-css')){"
                    + "var s=document.createElement('style');s.id='marco-tv-focus-css';"
                    + "s.textContent='*:focus{outline:3px solid #ffffff !important;outline-offset:2px !important;box-shadow:0 0 0 5px rgba(10,132,255,0.72) !important;}';"
                    + "document.head&&document.head.appendChild(s);}"
                    + "document.addEventListener('focusin',function(e){"
                    + "if(e&&e.target&&e.target.scrollIntoView){"
                    + "e.target.scrollIntoView({block:'center',inline:'nearest'});}},true);"
                    + "}catch(_e){}})();";

    static boolean available(MainActivity a) {
        if (a.config == null) return false;
        for (Cms.Site site : a.config.sites) if (site.api.startsWith("catpaw://")) return true;
        return false;
    }

    static void choose(MainActivity a) {
        java.util.LinkedHashMap<String, Cms.Site> bundles = new java.util.LinkedHashMap<>();
        if (a.config == null) return;
        for (Cms.Site site : a.config.sites)
            if (site.api.startsWith("catpaw://"))
                bundles.put(android.net.Uri.parse(site.api).getHost(), site);
        java.util.ArrayList<Cms.Site> sites = new java.util.ArrayList<>(bundles.values());
        if (sites.isEmpty()) return;
        if (sites.size() == 1) {
            open(a, sites.get(0));
            return;
        }
        String[] names = new String[sites.size()];
        for (int i = 0; i < names.length; i++) names[i] = sites.get(i).name;
        new AppDialog.Builder(a)
                .setTitle("选择 CatPaw 订阅")
                .wrapChoices()
                .setItems(names, (dialog, index) -> open(a, sites.get(index)))
                .setNegativeButton("取消", null)
                .show();
    }

    static void open(MainActivity a, Cms.Site site) {
        a.notice("正在打开 CatPaw 本机配置");
        a.worker.execute(
                () -> {
                    try {
                        final String address = new CatPawHost(a).settings(site.api);
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing() || a.isDestroyed()) return;
                                    final Dialog dialog = new TvRemoteDialog(a);
                                    dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
                                    if (dialog.getWindow() != null) {
                                        dialog.getWindow()
                                                .setBackgroundDrawable(
                                                        new ColorDrawable(Color.TRANSPARENT));
                                        dialog.getWindow().getDecorView().setTag("app-dialog");
                                        if (a.isTvDevice()) {
                                            dialog.getWindow()
                                                    .getDecorView()
                                                    .setSystemUiVisibility(5894);
                                        }
                                    }

                                    LinearLayout page = a.vertical();
                                    page.setBackgroundColor(TvV17Theme.BACKGROUND);

                                    final WebView web;
                                    try {
                                        web = new WebView(a);
                                        web.getSettings().setJavaScriptEnabled(true);
                                        web.getSettings().setDomStorageEnabled(true);
                                        web.getSettings().setAllowFileAccess(false);
                                        web.getSettings().setAllowContentAccess(false);
                                        web.getSettings().setLoadWithOverviewMode(true);
                                        web.getSettings().setUseWideViewPort(true);
                                        web.setFocusable(true);
                                        web.setFocusableInTouchMode(true);
                                        web.setWebViewClient(
                                                new WebViewClient() {
                                                    @Override
                                                    public boolean shouldOverrideUrlLoading(
                                                            WebView view, String url) {
                                                        String scheme = Uri.parse(url).getScheme();
                                                        return !"https".equals(scheme)
                                                                && !"http".equals(scheme);
                                                    }

                                                    @Override
                                                    public void onPageFinished(
                                                            WebView view, String url) {
                                                        super.onPageFinished(view, url);
                                                        if (a.isTvDevice()) {
                                                            view.evaluateJavascript(
                                                                    TV_FOCUS_ASSIST_JS, null);
                                                        }
                                                    }
                                                });
                                    } catch (Throwable unavailable) {
                                        AppLog.w(
                                                "CatPawSettings",
                                                "System WebView unavailable",
                                                unavailable);
                                        a.notice("当前系统缺少 WebView 组件，无法打开本机网页配置");
                                        return;
                                    }

                                    final LanCatPawRelay[] activeRelay = {null};

                                    LinearLayout topBar = a.vertical();
                                    topBar.setClipChildren(false);
                                    topBar.setClipToPadding(false);
                                    topBar.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(8));
                                    topBar.setBackground(
                                            TvV17Surface.panel(
                                                    new TvV17Theme(1f, 1f, a.reduced, false), 0f));

                                    HorizontalScrollView toolbarScroll =
                                            new HorizontalScrollView(a);
                                    toolbarScroll.setHorizontalScrollBarEnabled(false);
                                    toolbarScroll.setClipChildren(false);
                                    toolbarScroll.setClipToPadding(false);
                                    LinearLayout btnRow = a.row();
                                    btnRow.setClipChildren(false);
                                    btnRow.setClipToPadding(false);
                                    btnRow.setGravity(Gravity.CENTER_VERTICAL);

                                    final Button backBtn =
                                            a.navButton(
                                                    "‹ 返回",
                                                    "catpaw-settings-back",
                                                    dialog::dismiss);
                                    Button webBackBtn =
                                            a.navButton(
                                                    "网页后退",
                                                    "catpaw-web-back",
                                                    () -> {
                                                        if (web.canGoBack()) web.goBack();
                                                        else a.toast("当前已是配置首页");
                                                    });
                                    Button reloadBtn =
                                            a.navButton(
                                                    "刷新",
                                                    "catpaw-web-reload",
                                                    web::reload);
                                    Button focusWebBtn =
                                            a.navButton(
                                                    "聚焦网页",
                                                    "catpaw-web-focus",
                                                    web::requestFocus);
                                    Button phoneAssistBtn =
                                            a.navButton(
                                                    "手机扫码代配",
                                                    "catpaw-phone-assist",
                                                    () ->
                                                            openLanPhoneAssist(
                                                                    a, site, activeRelay));

                                    Button[] barBtns = {
                                        backBtn, webBackBtn, reloadBtn, focusWebBtn, phoneAssistBtn
                                    };
                                    for (int i = 0; i < barBtns.length; i++) {
                                        Button b = barBtns[i];
                                        b.setTextSize(12.5f);
                                        b.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
                                        LinearLayout.LayoutParams blp =
                                                new LinearLayout.LayoutParams(-2, a.dp(36));
                                        if (i + 1 < barBtns.length) blp.rightMargin = a.dp(8);
                                        btnRow.addView(b, blp);
                                    }
                                    toolbarScroll.addView(btnRow);
                                    topBar.addView(
                                            toolbarScroll, new LinearLayout.LayoutParams(-1, -2));

                                    if (a.isTvDevice()) {
                                        TextView guide =
                                                a.text(
                                                        "遥控提示：按「聚焦网页」后用方向键切换网页控件，按「菜单键」跳回顶栏，复杂表单推荐点击「手机扫码代配」。",
                                                        11.5f,
                                                        TvV17Theme.MUTED);
                                        guide.setPadding(a.dp(2), a.dp(6), a.dp(2), 0);
                                        topBar.addView(guide, new LinearLayout.LayoutParams(-1, -2));
                                    }
                                    page.addView(topBar, new LinearLayout.LayoutParams(-1, -2));
                                    page.addView(web, new LinearLayout.LayoutParams(-1, 0, 1));

                                    dialog.setOnKeyListener(
                                            (d, keyCode, event) -> {
                                                if (event.getAction() != KeyEvent.ACTION_UP) {
                                                    return false;
                                                }
                                                if (keyCode == KeyEvent.KEYCODE_BACK
                                                        && web.canGoBack()) {
                                                    web.goBack();
                                                    return true;
                                                }
                                                if (keyCode == KeyEvent.KEYCODE_MENU) {
                                                    backBtn.requestFocus();
                                                    return true;
                                                }
                                                return false;
                                            });
                                    final TvDialogFocusCoordinator.Token focusToken =
                                            TvDialogFocusCoordinator.captureAndRegister(
                                                    a, dialog, null, null);
                                    dialog.setContentView(page);
                                    dialog.setOnDismissListener(
                                            d -> {
                                                if (activeRelay[0] != null) {
                                                    activeRelay[0].close();
                                                    activeRelay[0] = null;
                                                }
                                                web.stopLoading();
                                                web.destroy();
                                                TvDialogFocusCoordinator.onDismiss(
                                                        a, dialog, focusToken, false);
                                            });
                                    dialog.show();
                                    if (dialog.getWindow() != null)
                                        dialog.getWindow().setLayout(-1, -1);
                                    web.loadUrl(address);
                                    if (a.isTvDevice()) {
                                        backBtn.post(backBtn::requestFocus);
                                    }
                                });
                    } catch (Exception failure) {
                        a.ui.post(() -> a.notice("无法打开本机配置，请确认 CatPaw 订阅已成功导入"));
                    }
                });
    }

    private static void openLanPhoneAssist(
            final MainActivity a,
            final Cms.Site site,
            final LanCatPawRelay[] activeRelayHolder) {
        a.toast("正在准备手机局域网代配通道…");
        a.worker.execute(
                () -> {
                    try {
                        String lanIp = PhoneConfigDialog.lanAddress();
                        String localAuthUrl = new CatPawHost(a).settings(site.api);
                        Uri uri = Uri.parse(localAuthUrl);
                        int targetPort = uri.getPort();
                        String path = uri.getEncodedPath();
                        if (targetPort <= 0 || path == null || path.isEmpty()) {
                            throw new IOException("Invalid CatPaw local URL");
                        }
                        String query = uri.getEncodedQuery();
                        String targetPath =
                                query != null && !query.isEmpty() ? (path + "?" + query) : path;
                        if (activeRelayHolder[0] != null) {
                            activeRelayHolder[0].close();
                        }
                        final LanCatPawRelay relay = new LanCatPawRelay(lanIp, targetPort);
                        activeRelayHolder[0] = relay;
                        final String lanUrl = "http://" + lanIp + ":" + relay.port + targetPath;
                        a.ui.post(() -> showLanAssistDialog(a, lanUrl, relay, activeRelayHolder));
                    } catch (Throwable err) {
                        a.ui.post(() -> showOfflineAssistGuide(a));
                    }
                });
    }

    private static void showLanAssistDialog(
            final MainActivity a,
            final String lanUrl,
            final LanCatPawRelay relay,
            final LanCatPawRelay[] activeRelayHolder) {
        if (a.isFinishing() || a.isDestroyed()) {
            relay.close();
            return;
        }
        LinearLayout box = a.vertical();
        box.setGravity(Gravity.CENTER_HORIZONTAL);
        TextView tip =
                a.text(
                        "1. 确保手机与电视连接同一 Wi-Fi / 局域网\n2. 手机浏览器扫码或访问下方地址完成 CatPaw 配置\n3. 提交后电视端关闭本窗口即可生效：",
                        13f,
                        0xffd8e0ea);
        tip.setLineSpacing(a.dp(3), 1f);
        tip.setPadding(0, 0, 0, a.dp(10));
        box.addView(tip, new LinearLayout.LayoutParams(-1, -2));

        int sz = a.dp(156);
        ImageView iv = new ImageView(a);
        iv.setScaleType(ImageView.ScaleType.FIT_CENTER);
        GradientDrawable frame = new GradientDrawable();
        frame.setColor(Color.WHITE);
        frame.setCornerRadius(a.dp(12));
        iv.setBackground(frame);
        int pad = a.dp(8);
        iv.setPadding(pad, pad, pad, pad);
        try {
            Bitmap bmp = TvQrInputHelper.renderQrBitmap(lanUrl, sz);
            if (bmp != null) iv.setImageBitmap(bmp);
        } catch (Exception ignored) {
        }
        box.addView(iv, new LinearLayout.LayoutParams(sz + pad * 2, sz + pad * 2));

        TextView urlView = a.text(lanUrl, 12f, 0xff5ac8fa);
        urlView.setGravity(Gravity.CENTER);
        urlView.setPadding(0, a.dp(8), 0, 0);
        box.addView(urlView, new LinearLayout.LayoutParams(-1, -2));

        AppDialog dlg =
                new AppDialog.Builder(a)
                        .setTitle("CatPaw 手机扫码代配")
                        .setView(box)
                        .setNegativeButton("关闭代配", null)
                        .create();
        dlg.setOnDismissListener(
                d -> {
                    relay.close();
                    if (activeRelayHolder[0] == relay) activeRelayHolder[0] = null;
                });
        dlg.show();
    }

    private static void showOfflineAssistGuide(MainActivity a) {
        if (a.isFinishing() || a.isDestroyed()) return;
        new AppDialog.Builder(a)
                .setTitle("局域网手机代配指引")
                .setMessage(
                        "暂未检测到可用局域网 IP。\n\n"
                                + "1. 请先确认电视已连接家庭 Wi-Fi 或有线局域网。\n"
                                + "2. 您仍可点击顶栏「聚焦网页」直接用电视遥控器方向键操作 CatPaw 页面。\n"
                                + "3. 若需批量填写复杂表单，连网后点击「手机扫码代配」即可在手机浏览器中完成。")
                .setNegativeButton("知道了", null)
                .show();
    }

    /**
     * Bounded site-local HTTP relay forwarding LAN phone requests to CatPawHost's 127.0.0.1 server
     * while rewriting Host/Origin headers to satisfy host.cjs local-only checks.
     */
    static final class LanCatPawRelay implements Closeable {
        private static final int MAX_REQUEST_BYTES = 32 * 1024;
        private static final int SOCKET_TIMEOUT_MS = 10000;

        final String lanIp;
        final int targetPort;
        final int port;
        private final ServerSocket serverSocket;
        private volatile boolean closed;

        LanCatPawRelay(String lanIp, int targetPort) throws IOException {
            this.lanIp = lanIp;
            this.targetPort = targetPort;
            this.serverSocket = new ServerSocket(0, 16, InetAddress.getByName(lanIp));
            this.port = this.serverSocket.getLocalPort();
            Thread acceptThread =
                    new Thread(this::acceptLoop, "catpaw-lan-relay-" + this.port);
            acceptThread.setDaemon(true);
            acceptThread.start();
        }

        private void acceptLoop() {
            while (!closed) {
                try {
                    final Socket client = serverSocket.accept();
                    InetAddress remote = client.getInetAddress();
                    if (remote == null
                            || (!remote.isSiteLocalAddress() && !remote.isLoopbackAddress())) {
                        safeClose(client);
                        continue;
                    }
                    Thread worker =
                            new Thread(() -> handleClient(client), "catpaw-lan-req");
                    worker.setDaemon(true);
                    worker.start();
                } catch (IOException ignored) {
                    if (closed) break;
                }
            }
        }

        private void handleClient(Socket client) {
            Socket upstream = null;
            try {
                client.setSoTimeout(SOCKET_TIMEOUT_MS);
                InputStream in = new BufferedInputStream(client.getInputStream());
                byte[] reqBytes = readHttpRequest(in);
                if (reqBytes == null || reqBytes.length == 0) {
                    return;
                }
                if (!isAllowedRelayHost(reqBytes, lanIp, port)) {
                    OutputStream cliOut = client.getOutputStream();
                    cliOut.write(
                            ("HTTP/1.1 403 Forbidden\r\n"
                                            + "Content-Type: text/plain; charset=utf-8\r\n"
                                            + "Content-Length: 9\r\n"
                                            + "Connection: close\r\n\r\n"
                                            + "Forbidden")
                                    .getBytes(StandardCharsets.ISO_8859_1));
                    cliOut.flush();
                    return;
                }
                byte[] rewrittenReq =
                        rewriteRequestHeaders(
                                reqBytes,
                                "127.0.0.1:" + targetPort,
                                "http://127.0.0.1:" + targetPort);

                upstream = new Socket("127.0.0.1", targetPort);
                upstream.setSoTimeout(SOCKET_TIMEOUT_MS);
                OutputStream upOut = upstream.getOutputStream();
                upOut.write(rewrittenReq);
                upOut.flush();

                byte[] rawResp = readAllBounded(upstream.getInputStream(), 512 * 1024);
                byte[] finalResp =
                        rewriteResponseHost(
                                rawResp,
                                "127.0.0.1:" + targetPort,
                                lanIp + ":" + port);
                OutputStream cliOut = client.getOutputStream();
                cliOut.write(finalResp);
                cliOut.flush();
            } catch (Throwable ignored) {
            } finally {
                safeClose(upstream);
                safeClose(client);
            }
        }

        private static byte[] readHttpRequest(InputStream in) throws IOException {
            ByteArrayOutputStream buf = new ByteArrayOutputStream();
            int headerEnd = -1;
            int contentLength = 0;
            byte[] chunk = new byte[1024];
            while (buf.size() < MAX_REQUEST_BYTES) {
                int read = in.read(chunk);
                if (read < 0) break;
                buf.write(chunk, 0, read);
                byte[] cur = buf.toByteArray();
                if (headerEnd < 0) {
                    headerEnd = findHeaderEnd(cur);
                    if (headerEnd >= 0) {
                        String hdrs =
                                new String(cur, 0, headerEnd, StandardCharsets.ISO_8859_1);
                        contentLength = parseContentLength(hdrs);
                        if (contentLength < 0 || headerEnd + contentLength > MAX_REQUEST_BYTES) {
                            return null;
                        }
                    }
                }
                if (headerEnd >= 0 && cur.length >= headerEnd + contentLength) {
                    return cur;
                }
            }
            return buf.size() > 0 && buf.size() <= MAX_REQUEST_BYTES ? buf.toByteArray() : null;
        }

        static boolean isAllowedRelayHost(byte[] rawReq, String lanIp, int relayPort) {
            if (rawReq == null || lanIp == null) return false;
            int headerEnd = findHeaderEnd(rawReq);
            if (headerEnd < 0) return false;
            String hdrStr = new String(rawReq, 0, headerEnd, StandardCharsets.ISO_8859_1);
            String hostVal = null;
            String[] lines = hdrStr.split("\r\n");
            for (int i = 1; i < lines.length; i++) {
                String line = lines[i];
                if (line.toLowerCase(Locale.ROOT).startsWith("host:")) {
                    hostVal = line.substring("host:".length()).trim();
                    break;
                }
            }
            if (hostVal == null || hostVal.isEmpty()) return false;
            return hostVal.equalsIgnoreCase(lanIp + ":" + relayPort)
                    || hostVal.equalsIgnoreCase(lanIp)
                    || hostVal.equalsIgnoreCase("127.0.0.1:" + relayPort)
                    || hostVal.equalsIgnoreCase("localhost:" + relayPort);
        }

        static byte[] rewriteRequestHeaders(
                byte[] raw, String targetHost, String targetOrigin) {
            int headerEnd = findHeaderEnd(raw);
            if (headerEnd < 0) return raw;
            String hdrStr = new String(raw, 0, headerEnd, StandardCharsets.ISO_8859_1);
            String[] lines = hdrStr.split("\r\n");
            StringBuilder out = new StringBuilder();
            boolean hasHost = false;
            boolean hasOrigin = false;
            boolean hasConnection = false;
            for (int i = 0; i < lines.length; i++) {
                String line = lines[i];
                if (line.isEmpty()) continue;
                String lower = line.toLowerCase(Locale.ROOT);
                if (i > 0 && lower.startsWith("host:")) {
                    out.append("Host: ").append(targetHost).append("\r\n");
                    hasHost = true;
                } else if (i > 0 && lower.startsWith("origin:")) {
                    out.append("Origin: ").append(targetOrigin).append("\r\n");
                    hasOrigin = true;
                } else if (i > 0 && lower.startsWith("connection:")) {
                    out.append("Connection: close\r\n");
                    hasConnection = true;
                } else {
                    out.append(line).append("\r\n");
                }
            }
            if (!hasHost) out.append("Host: ").append(targetHost).append("\r\n");
            if (!hasOrigin) out.append("Origin: ").append(targetOrigin).append("\r\n");
            if (!hasConnection) out.append("Connection: close\r\n");
            out.append("\r\n");
            byte[] newHdr = out.toString().getBytes(StandardCharsets.ISO_8859_1);
            int bodyLen = raw.length - headerEnd;
            byte[] result = new byte[newHdr.length + bodyLen];
            System.arraycopy(newHdr, 0, result, 0, newHdr.length);
            if (bodyLen > 0) {
                System.arraycopy(raw, headerEnd, result, newHdr.length, bodyLen);
            }
            return result;
        }

        static byte[] rewriteResponseHost(
                byte[] rawResp, String localHostPort, String lanHostPort) {
            int headerEnd = findHeaderEnd(rawResp);
            if (headerEnd < 0) return rawResp;
            String hdrStr = new String(rawResp, 0, headerEnd, StandardCharsets.ISO_8859_1);
            String rewrittenHdr = hdrStr.replace(localHostPort, lanHostPort);
            String lowerHdr = rewrittenHdr.toLowerCase(Locale.ROOT);
            boolean isText =
                    lowerHdr.contains("content-type: text/")
                            || lowerHdr.contains("application/json")
                            || lowerHdr.contains("application/javascript");
            boolean chunked = isChunkedTransferEncoding(lowerHdr);
            byte[] bodyBytes = new byte[rawResp.length - headerEnd];
            System.arraycopy(rawResp, headerEnd, bodyBytes, 0, bodyBytes.length);
            if (isText && bodyBytes.length > 0 && !lowerHdr.contains("content-encoding:")) {
                if (chunked) {
                    byte[] decoded = decodeChunkedBody(bodyBytes);
                    if (decoded != null) {
                        String bodyStr = new String(decoded, StandardCharsets.UTF_8);
                        if (bodyStr.contains(localHostPort)) {
                            byte[] updated =
                                    bodyStr.replace(localHostPort, lanHostPort)
                                            .getBytes(StandardCharsets.UTF_8);
                            bodyBytes = encodeChunkedBody(updated);
                        }
                    }
                } else {
                    String bodyStr = new String(bodyBytes, StandardCharsets.UTF_8);
                    if (bodyStr.contains(localHostPort)) {
                        bodyBytes =
                                bodyStr.replace(localHostPort, lanHostPort)
                                        .getBytes(StandardCharsets.UTF_8);
                        rewrittenHdr = replaceContentLength(rewrittenHdr, bodyBytes.length);
                    }
                }
            }
            byte[] hdrBytes = rewrittenHdr.getBytes(StandardCharsets.ISO_8859_1);
            byte[] out = new byte[hdrBytes.length + bodyBytes.length];
            System.arraycopy(hdrBytes, 0, out, 0, hdrBytes.length);
            System.arraycopy(bodyBytes, 0, out, hdrBytes.length, bodyBytes.length);
            return out;
        }

        private static boolean isChunkedTransferEncoding(String lowerHdr) {
            for (String line : lowerHdr.split("\r\n")) {
                if (line.startsWith("transfer-encoding:") && line.contains("chunked")) {
                    return true;
                }
            }
            return false;
        }

        private static byte[] decodeChunkedBody(byte[] raw) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            int pos = 0;
            while (pos < raw.length) {
                int lineEnd = -1;
                for (int i = pos; i + 1 < raw.length; i++) {
                    if (raw[i] == '\r' && raw[i + 1] == '\n') {
                        lineEnd = i;
                        break;
                    }
                }
                if (lineEnd < 0) return null;
                String sizeLine =
                        new String(raw, pos, lineEnd - pos, StandardCharsets.ISO_8859_1).trim();
                int semi = sizeLine.indexOf(';');
                if (semi >= 0) sizeLine = sizeLine.substring(0, semi).trim();
                if (sizeLine.isEmpty()) return null;
                int chunkSize;
                try {
                    chunkSize = Integer.parseInt(sizeLine, 16);
                } catch (NumberFormatException e) {
                    return null;
                }
                pos = lineEnd + 2;
                if (chunkSize < 0) return null;
                if (chunkSize == 0) {
                    return out.toByteArray();
                }
                if (pos + chunkSize + 2 > raw.length) return null;
                out.write(raw, pos, chunkSize);
                pos += chunkSize;
                if (raw[pos] != '\r' || raw[pos + 1] != '\n') return null;
                pos += 2;
            }
            return null;
        }

        private static byte[] encodeChunkedBody(byte[] body) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            try {
                if (body.length > 0) {
                    out.write(
                            (Integer.toHexString(body.length) + "\r\n")
                                    .getBytes(StandardCharsets.ISO_8859_1));
                    out.write(body);
                    out.write("\r\n".getBytes(StandardCharsets.ISO_8859_1));
                }
                out.write("0\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
            } catch (IOException ignored) {
            }
            return out.toByteArray();
        }

        private static String replaceContentLength(String headers, int newLen) {
            String[] lines = headers.split("\r\n", -1);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < lines.length; i++) {
                String line = lines[i];
                if (line.toLowerCase(Locale.ROOT).startsWith("content-length:")) {
                    sb.append("Content-Length: ").append(newLen);
                } else {
                    sb.append(line);
                }
                if (i + 1 < lines.length) sb.append("\r\n");
            }
            return sb.toString();
        }

        private static int findHeaderEnd(byte[] data) {
            for (int i = 0; i <= data.length - 4; i++) {
                if (data[i] == '\r'
                        && data[i + 1] == '\n'
                        && data[i + 2] == '\r'
                        && data[i + 3] == '\n') {
                    return i + 4;
                }
            }
            return -1;
        }

        private static int parseContentLength(String hdrs) {
            for (String line : hdrs.split("\r\n")) {
                if (line.toLowerCase(Locale.ROOT).startsWith("content-length:")) {
                    try {
                        return Integer.parseInt(line.substring("content-length:".length()).trim());
                    } catch (NumberFormatException ignored) {
                        return -1;
                    }
                }
            }
            return 0;
        }

        private static byte[] readAllBounded(InputStream in, int maxBytes) throws IOException {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while (out.size() < maxBytes && (n = in.read(buf)) >= 0) {
                out.write(buf, 0, Math.min(n, maxBytes - out.size()));
            }
            return out.toByteArray();
        }

        private static void safeClose(Closeable c) {
            if (c == null) return;
            try {
                c.close();
            } catch (Throwable ignored) {
            }
        }

        @Override
        public void close() {
            closed = true;
            safeClose(serverSocket);
        }
    }
}
