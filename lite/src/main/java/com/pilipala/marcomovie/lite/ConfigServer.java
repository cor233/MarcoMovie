// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.URLDecoder;
import java.util.Locale;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Short-lived phone configuration and LAN peer sync endpoint; never logs or echoes credentials.
 */
public final class ConfigServer {
    public static final int MAX_SYNC_BYTES = 8 * 1024 * 1024;
    public static final long SESSION_LIFETIME_MS = 5 * 60 * 1000L;
    public static final long REQUEST_TIMEOUT_MS = 20000L;
    private final long createdAtMs;

    public boolean isExpired() {
        return closed || (System.currentTimeMillis() - createdAtMs >= SESSION_LIFETIME_MS);
    }

    public interface Importer {
        void apply(String address) throws Exception;
    }

    public interface SyncHandler {
        String sync(String remotePayloadJson) throws Exception;
    }

    public interface SearchHandler {
        void onKeyword(String keyword, boolean submitNow) throws Exception;
    }

    public interface BindHandler {
        String handleBind(String method, byte[] bindKey, String requestBody) throws Exception;
    }

    public interface AdminHandler {
        String renderSummaryHtml();

        String handleAdminAction(String action, java.util.Map<String, String> params)
                throws Exception;
    }

    private final ServerSocket server;
    private final Importer importer;
    private final SyncHandler syncHandler;
    private final SearchHandler searchHandler;
    private volatile BindHandler bindHandler;
    private volatile AdminHandler adminHandler;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private volatile boolean closed;
    private volatile Socket active;
    public final String token = UUID.randomUUID().toString();
    public final byte[] bindKey = com.pilipala.source.WebdavBindCrypto.generateKey();

    public ConfigServer withBindHandler(BindHandler handler) {
        this.bindHandler = handler;
        return this;
    }

    public ConfigServer withAdminHandler(AdminHandler handler) {
        this.adminHandler = handler;
        return this;
    }

    public String bindQrUrl(String host) {
        return com.pilipala.source.WebdavBindCrypto.buildBindQrUrl(
                "http://" + host + ":" + port() + "/" + token, bindKey);
    }

    public ConfigServer(Importer sink) throws IOException {
        this(sink, null, null, System.currentTimeMillis());
    }

    public ConfigServer(Importer sink, SyncHandler sync) throws IOException {
        this(sink, sync, null, System.currentTimeMillis());
    }

    public ConfigServer(Importer sink, SyncHandler sync, SearchHandler search) throws IOException {
        this(sink, sync, search, System.currentTimeMillis());
    }

    ConfigServer(Importer sink, SyncHandler sync, long createdAtMs) throws IOException {
        this(sink, sync, null, createdAtMs);
    }

    ConfigServer(Importer sink, SyncHandler sync, SearchHandler search, long createdAtMs)
            throws IOException {
        importer = sink;
        syncHandler = sync;
        searchHandler = search;
        this.createdAtMs = createdAtMs;
        server = new ServerSocket(0, 4);
        worker.execute(
                new Runnable() {
                    public void run() {
                        serve();
                    }
                });
    }

    public int port() {
        return server.getLocalPort();
    }

    public void close() {
        closed = true;
        try {
            server.close();
        } catch (Exception ignored) {
        }
        try {
            if (active != null) active.close();
        } catch (Exception ignored) {
        }
        worker.shutdownNow();
    }

    private static String line(InputStream in) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) != -1) {
            if (c == '\n') return new String(b.toByteArray(), "US-ASCII").trim();
            if (b.size() >= 4096) throw new IOException("header limit");
            b.write(c);
        }
        throw new EOFException();
    }

    private void serve() {
        while (!closed) {
            long remainingLifetime =
                    (createdAtMs + SESSION_LIFETIME_MS) - System.currentTimeMillis();
            if (remainingLifetime <= 0) {
                close();
                break;
            }
            Socket s = null;
            try {
                server.setSoTimeout((int) Math.min(remainingLifetime, 5000));
                s = server.accept();
                active = s;
                handle(s);
            } catch (SocketTimeoutException te) {
                // Timeout on accept, recheck lifetime
            } catch (Exception ignored) {
            } finally {
                try {
                    if (s != null) s.close();
                } catch (Exception ignored) {
                }
                active = null;
            }
        }
    }

    private void reply(Socket s, int code, String contentType, String body) throws IOException {
        byte[] b = body.getBytes("UTF-8");
        OutputStream o = s.getOutputStream();
        o.write(
                ("HTTP/1.1 "
                                + code
                                + " Response\r\nContent-Type: "
                                + contentType
                                + "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'\r\nConnection: close\r\nContent-Length: "
                                + b.length
                                + "\r\n\r\n")
                        .getBytes("US-ASCII"));
        o.write(b);
        o.flush();
    }

    static boolean isAllowedLanPeer(InetAddress peer) {
        if (peer == null) return false;
        if (peer.isLoopbackAddress() || peer.isSiteLocalAddress() || peer.isLinkLocalAddress()) {
            return true;
        }
        if (peer instanceof Inet4Address) {
            byte[] raw = peer.getAddress();
            int b0 = raw[0] & 0xff;
            int b1 = raw[1] & 0xff;
            // RFC 6598 Carrier-Grade NAT / Tailscale / ZeroTier 100.64.0.0/10
            if (b0 == 100 && b1 >= 64 && b1 <= 127) return true;
        }
        byte[] raw = peer.getAddress();
        // IPv6 Unique Local fc00::/7
        return raw != null && raw.length == 16 && (raw[0] & 0xfe) == 0xfc;
    }

    private static byte[] readExact(InputStream in, int length) throws IOException {
        byte[] b = new byte[length];
        int p = 0, n;
        while (p < length && (n = in.read(b, p, length - p)) > 0) p += n;
        if (p != length) throw new EOFException();
        return b;
    }

    private void handle(Socket s) throws Exception {
        if (!isAllowedLanPeer(s.getInetAddress())) {
            reply(s, 403, "text/plain; charset=utf-8", "Forbidden: LAN access only");
            return;
        }
        if (isExpired()) {
            reply(s, 410, "text/html; charset=utf-8", "配对已过期，请重新扫码");
            close();
            return;
        }
        final long deadline = System.currentTimeMillis() + REQUEST_TIMEOUT_MS;
        s.setSoTimeout((int) REQUEST_TIMEOUT_MS);

        InputStream in = s.getInputStream();
        String[] request = line(in).split(" ");
        int length = 0;
        String transfer = "", content = "", origin = "", referer = "", host = "";
        for (int i = 0; i < 40; i++) {
            int rem = (int) Math.max(1, deadline - System.currentTimeMillis());
            s.setSoTimeout(rem);
            String h = line(in);
            if (h.length() == 0) break;
            int colon = h.indexOf(':');
            if (colon < 0) throw new IOException();
            String k = h.substring(0, colon).toLowerCase(Locale.US),
                    v = h.substring(colon + 1).trim();
            if (k.equals("content-length")) length = Integer.parseInt(v);
            if (k.equals("transfer-encoding")) transfer = v;
            if (k.equals("content-type")) content = v;
            if (k.equals("origin")) origin = v;
            if (k.equals("referer")) referer = v;
            if (k.equals("host")) host = v;
            if (i == 39) throw new IOException();
        }
        if (request.length != 3) {
            reply(s, 400, "text/html; charset=utf-8", "请求无效");
            return;
        }
        String pathOnly = request[1];
        int qIdx = pathOnly.indexOf('?');
        if (qIdx >= 0) pathOnly = pathOnly.substring(0, qIdx);

        String syncPath = "/" + token + "/sync";
        if (pathOnly.equals(syncPath)) {
            handleSync(s, in, request[0], length, transfer, content, origin);
            return;
        }

        String bindPath = "/" + token + "/bind";
        if (pathOnly.equals(bindPath)) {
            handleBind(s, in, request[0], length, transfer, content, origin);
            return;
        }

        String searchPath = "/" + token + "/search";
        if (pathOnly.equals(searchPath)) {
            handleSearch(s, in, request[0], length, transfer, content, origin, referer, host);
            return;
        }

        String adminPath = "/" + token + "/admin";
        if (pathOnly.equals(adminPath)) {
            handleAdmin(s, in, request[0], length, transfer, content, origin, referer, host);
            return;
        }

        if (!pathOnly.equals("/" + token)) {
            reply(s, 403, "text/html; charset=utf-8", "配对已失效，请重新扫码");
            return;
        }
        if (request[0].equals("GET")) {
            if (adminHandler != null) {
                replySearchHtml(s, 200, renderAllInOnePage(""));
            } else {
                reply(
                        s,
                        200,
                        "text/html; charset=utf-8",
                        "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><title>Marco Movie Lite</title><h1>配置电视</h1><p>请输入你自行获取的配置地址。软件不提供影视资源。</p><form method=post><input name=url type=url required placeholder='https://…' size=35><button>提交到电视</button></form><p>也可在手机或电脑端 Marco Movie「多端网络同步」中扫描此二维码双向同步观看进度、收藏与公开订阅源。</p>");
            }
            return;
        }
        if (!request[0].equals("POST")) {
            reply(s, 405, "text/html; charset=utf-8", "不支持的操作");
            return;
        }
        if (origin.length() > 0 && (host.length() == 0 || !origin.equalsIgnoreCase("http://" + host))) {
            reply(s, 403, "text/html; charset=utf-8", "禁止跨站提交");
            return;
        }
        if (origin.length() == 0
                && referer.length() > 0
                && host.length() > 0
                && !referer.toLowerCase(Locale.US)
                        .startsWith("http://" + host.toLowerCase(Locale.US) + "/")) {
            reply(s, 403, "text/html; charset=utf-8", "禁止跨站提交");
            return;
        }
        if (length < 1
                || length > 8192
                || transfer.length() > 0
                || !content.toLowerCase(Locale.US).startsWith("application/x-www-form-urlencoded")) {
            reply(s, 400, "text/html; charset=utf-8", "提交格式不正确");
            return;
        }
        int rem = (int) Math.max(1, deadline - System.currentTimeMillis());
        s.setSoTimeout(rem);
        byte[] b = readExact(in, length);
        String address = null;
        for (String field : new String(b, "UTF-8").split("&")) {
            String[] kv = field.split("=", 2);
            if (kv.length == 2 && kv[0].equals("url"))
                address = URLDecoder.decode(kv[1], "UTF-8");
        }
        try {
            if (address == null || importer == null) throw new IOException();
            if (System.currentTimeMillis() >= deadline) {
                throw new SocketTimeoutException("Request budget exceeded");
            }
            importer.apply(LiteCatalog.http(address));
            reply(s, 200, "text/html; charset=utf-8", "<meta charset=utf-8><h2>配置已保存到电视</h2><p>请返回电视选择片源。</p>");
        } catch (Exception failure) {
            reply(
                    s,
                    422,
                    "text/html; charset=utf-8",
                    "<meta charset=utf-8><h2>导入失败，原配置已保留</h2><p>请检查配置地址、网络及旧系统 HTTPS 兼容性，然后重试。</p>");
        }
    }

    private void handleSync(
            Socket s,
            InputStream in,
            String method,
            int length,
            String transfer,
            String content,
            String origin)
            throws Exception {
        if (!isAllowedLanPeer(s.getInetAddress())) {
            reply(s, 403, "application/json; charset=utf-8", "{\"error\":\"lan_only\"}");
            return;
        }
        if (isExpired()) {
            reply(s, 410, "application/json; charset=utf-8", "{\"error\":\"session_expired\"}");
            close();
            return;
        }
        if (syncHandler == null) {
            reply(s, 404, "application/json; charset=utf-8", "{\"error\":\"sync_unavailable\"}");
            return;
        }
        if (origin.length() > 0) {
            reply(s, 403, "application/json; charset=utf-8", "{\"error\":\"browser_origin_blocked\"}");
            return;
        }
        if ("GET".equals(method)) {
            try {
                String out = syncHandler.sync(null);
                reply(s, 200, "application/json; charset=utf-8", out == null ? "{}" : out);
            } catch (Exception e) {
                reply(s, 500, "application/json; charset=utf-8", "{\"error\":\"export_failed\"}");
            }
            return;
        }
        if (!"POST".equals(method)) {
            reply(s, 405, "application/json; charset=utf-8", "{\"error\":\"method_not_allowed\"}");
            return;
        }
        if (transfer.length() > 0 || length < 2 || length > MAX_SYNC_BYTES) {
            reply(s, 400, "application/json; charset=utf-8", "{\"error\":\"invalid_length\"}");
            return;
        }
        if (!content.toLowerCase(Locale.US).startsWith("application/json")) {
            reply(s, 415, "application/json; charset=utf-8", "{\"error\":\"json_required\"}");
            return;
        }
        byte[] b = readExact(in, length);
        String remoteJson = new String(b, "UTF-8");
        try {
            String mergedJson = syncHandler.sync(remoteJson);
            reply(s, 200, "application/json; charset=utf-8", mergedJson == null ? "{}" : mergedJson);
        } catch (Exception e) {
            reply(s, 422, "application/json; charset=utf-8", "{\"error\":\"merge_failed\"}");
        }
    }

    private void handleBind(
            Socket s,
            InputStream in,
            String method,
            int length,
            String transfer,
            String content,
            String origin)
            throws Exception {
        if (!isAllowedLanPeer(s.getInetAddress())) {
            reply(s, 403, "application/json; charset=utf-8", "{\"error\":\"lan_only\"}");
            return;
        }
        if (isExpired()) {
            reply(s, 410, "application/json; charset=utf-8", "{\"error\":\"session_expired\"}");
            close();
            return;
        }
        BindHandler handler = bindHandler;
        if (handler == null) {
            reply(s, 404, "application/json; charset=utf-8", "{\"error\":\"bind_unavailable\"}");
            return;
        }
        if (origin.length() > 0) {
            reply(s, 403, "application/json; charset=utf-8", "{\"error\":\"browser_origin_blocked\"}");
            return;
        }
        String reqBody = "";
        if ("POST".equals(method)) {
            if (transfer.length() > 0 || length < 2 || length > 65536) {
                reply(s, 413, "application/json; charset=utf-8", "{\"error\":\"payload_limit\"}");
                return;
            }
            if (!content.toLowerCase(Locale.US).startsWith("application/json")) {
                reply(s, 415, "application/json; charset=utf-8", "{\"error\":\"json_required\"}");
                return;
            }
            byte[] b = readExact(in, length);
            reqBody = new String(b, "UTF-8");
        } else if (!"GET".equals(method)) {
            reply(s, 405, "application/json; charset=utf-8", "{\"error\":\"method_not_allowed\"}");
            return;
        }
        try {
            String resp = handler.handleBind(method, bindKey, reqBody);
            reply(s, 200, "application/json; charset=utf-8", resp == null ? "{}" : resp);
        } catch (Exception e) {
            reply(s, 400, "application/json; charset=utf-8", "{\"error\":\"bind_failed\"}");
        }
    }

    private void replySearchHtml(Socket s, int code, String body) throws IOException {
        byte[] b = body.getBytes("UTF-8");
        OutputStream o = s.getOutputStream();
        o.write(
                ("HTTP/1.1 "
                                + code
                                + " Response\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'\r\nConnection: close\r\nContent-Length: "
                                + b.length
                                + "\r\n\r\n")
                        .getBytes("US-ASCII"));
        o.write(b);
        o.flush();
    }

    private static String escapeHtml(String s) {
        if (s == null) return "";
        StringBuilder out = new StringBuilder(s.length() + 16);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '&') out.append("&amp;");
            else if (c == '<') out.append("&lt;");
            else if (c == '>') out.append("&gt;");
            else if (c == '"') out.append("&quot;");
            else if (c == '\'') out.append("&#39;");
            else out.append(c);
        }
        return out.toString();
    }

    static String sanitizeKeyword(String raw) {
        if (raw == null) return "";
        StringBuilder sb = new StringBuilder(raw.length());
        for (int i = 0; i < raw.length(); i++) {
            char c = raw.charAt(i);
            if (c == '\r' || c == '\n' || c == '\t') sb.append(' ');
            else if (c >= 0x20 && c != 0x7f) sb.append(c);
        }
        String trimmed = sb.toString().trim();
        if (trimmed.length() > 80) trimmed = trimmed.substring(0, 80).trim();
        return trimmed;
    }

    private String renderSearchPage(String notice, String val) {
        String escVal = escapeHtml(val);
        String escNotice = escapeHtml(notice);
        return "<!doctype html><html lang='zh-CN'><meta charset='utf-8'>"
                + "<meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=1'>"
                + "<title>Marco Movie Lite · 电视扫码搜片</title>"
                + "<style>body{margin:0;background:#101013;color:#f5f5f7;font:16px/1.5 -apple-system,sans-serif;padding:20px}"
                + "main{max-width:460px;margin:2vh auto;background:#1c1d24;border:1px solid #343644;border-radius:16px;padding:20px}"
                + "h1{margin:0 0 8px;font-size:21px}p{margin:0 0 14px;color:#9e9ea8;font-size:14px}"
                + "input{width:100%;box-sizing:border-box;padding:12px 14px;font-size:16px;background:#262832;color:#fff;border:1px solid #44475a;border-radius:12px}"
                + ".btns{display:flex;flex-wrap:wrap;gap:10px;margin-top:12px}"
                + "button{flex:1;min-width:120px;padding:12px;font-size:15px;font-weight:600;border-radius:12px;border:0;background:#2b2e3b;color:#fff}"
                + "button.pri{flex-basis:100%;background:#f5f5f7;color:#101013}"
                + ".msg{margin-top:12px;padding:10px 12px;border-radius:10px;background:#1e3547;color:#bfe6ff;font-size:14px}</style>"
                + "<main><h1>手机输入 · 电视搜片</h1><p>输入中文片名、演员或拼音，提交后自动在电视端搜索。</p>"
                + "<form method='post'>"
                + "<input name='keyword' type='text' maxlength='80' autocomplete='off' placeholder='输入片名，例如：三体…' value=\""
                + escVal
                + "\" autofocus>"
                + "<div class='btns'>"
                + "<button class='pri' name='mode' value='search' type='submit'>立即在电视上搜索</button>"
                + "<button name='mode' value='sync' type='submit'>仅同步文字</button>"
                + "<button name='mode' value='clear' type='submit'>清空输入</button>"
                + "</div></form>"
                + (escNotice.length() > 0 ? "<div class='msg'>" + escNotice + "</div>" : "")
                + "</main></html>";
    }

    private void handleSearch(
            Socket s,
            InputStream in,
            String method,
            int length,
            String transfer,
            String content,
            String origin,
            String referer,
            String host)
            throws Exception {
        if (searchHandler == null) {
            reply(s, 404, "text/plain; charset=utf-8", "Search input unavailable");
            return;
        }
        String expectedHost = s.getLocalAddress().getHostAddress() + ":" + server.getLocalPort();
        if (host.length() == 0 || !host.equalsIgnoreCase(expectedHost)) {
            reply(s, 403, "text/plain; charset=utf-8", "Forbidden host");
            return;
        }
        if ("GET".equals(method)) {
            replySearchHtml(s, 200, renderSearchPage("", ""));
            return;
        }
        if (!"POST".equals(method)) {
            reply(s, 405, "text/plain; charset=utf-8", "Method Not Allowed");
            return;
        }
        if (origin.length() > 0 && !origin.equalsIgnoreCase("http://" + host)) {
            reply(s, 403, "text/plain; charset=utf-8", "Cross-origin blocked");
            return;
        }
        if (origin.length() == 0
                && referer.length() > 0
                && !referer.toLowerCase(Locale.US)
                        .startsWith("http://" + host.toLowerCase(Locale.US) + "/")) {
            reply(s, 403, "text/plain; charset=utf-8", "Cross-site referer blocked");
            return;
        }
        if (length < 1
                || length > 4096
                || transfer.length() > 0
                || !content.toLowerCase(Locale.US)
                        .startsWith("application/x-www-form-urlencoded")) {
            replySearchHtml(s, 400, renderSearchPage("提交格式无效，请重试", ""));
            return;
        }
        byte[] b = readExact(in, length);
        String kw = "";
        String mode = "search";
        for (String field : new String(b, "UTF-8").split("&")) {
            String[] kv = field.split("=", 2);
            if (kv.length == 2) {
                String k = URLDecoder.decode(kv[0], "UTF-8");
                String v = URLDecoder.decode(kv[1], "UTF-8");
                if ("keyword".equals(k)) kw = sanitizeKeyword(v);
                else if ("mode".equals(k)) mode = v.trim();
            }
        }
        boolean clear = "clear".equalsIgnoreCase(mode);
        if (clear) kw = "";
        boolean submitNow = !clear && !"sync".equalsIgnoreCase(mode);
        if (!clear && submitNow && kw.length() == 0) {
            replySearchHtml(s, 400, renderSearchPage("请输入片名关键词后再点击搜索", ""));
            return;
        }
        searchHandler.onKeyword(kw, submitNow);
        String msg =
                clear
                        ? "已清空电视输入框"
                        : (submitNow ? "已在电视发起搜索：「" + kw + "」" : "已同步文字：「" + kw + "」");
        replySearchHtml(s, 200, renderSearchPage(msg, kw));
    }

    private String renderAllInOnePage(String notice) {
        String escNotice = escapeHtml(notice);
        String summary = adminHandler != null ? adminHandler.renderSummaryHtml() : "";
        return "<!doctype html><html lang='zh-CN'><meta charset='utf-8'>"
                + "<meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=1'>"
                + "<title>Marco Movie Lite · 手机控制台</title>"
                + "<style>body{margin:0;background:#0d1017;color:#f1f5f9;font:15px/1.5 -apple-system,sans-serif;padding:16px}"
                + "main{max-width:540px;margin:0 auto}section{background:#171c26;border:1px solid #283042;border-radius:14px;padding:16px;margin-bottom:14px}"
                + "h1{margin:0 0 6px;font-size:20px}h2{margin:0 0 10px;font-size:16px;color:#7dd3fc}"
                + "p{margin:0 0 10px;color:#94a3b8;font-size:13px}"
                + "input,select{width:100%;box-sizing:border-box;padding:10px 12px;margin-bottom:8px;font-size:15px;background:#0f141e;color:#fff;border:1px solid #334155;border-radius:10px}"
                + "button{width:100%;padding:11px;font-size:15px;font-weight:600;border:0;border-radius:10px;background:#38bdf8;color:#06121f;margin-top:4px}"
                + "button.sec{background:#263245;color:#e2e8f0}"
                + ".msg{padding:10px 12px;border-radius:10px;background:#16334a;color:#bae6fd;margin-bottom:12px;font-size:14px}"
                + ".row{display:flex;gap:8px;align-items:center;margin-top:6px}</style>"
                + "<main><h1>Marco Movie Lite 手机控制台</h1>"
                + "<p>同一局域网内管理电视端多订阅源、个人 AList/WebDAV 网盘与基础设置。软件本身不提供影视资源。</p>"
                + (escNotice.length() > 0 ? "<div class='msg'>" + escNotice + "</div>" : "")
                + "<section><h2>1. 导入或新增配置订阅</h2>"
                + "<form method='post' action='/" + token + "/admin'>"
                + "<input type='hidden' name='action' value='import_sub'>"
                + "<input name='name' type='text' maxlength='40' placeholder='备注名称（可选，例如：主力源）'>"
                + "<input name='url' type='url' required placeholder='https://… 配置地址 / TVBox 订阅 / CMS 地址'>"
                + "<button type='submit'>保存并导入到电视</button></form></section>"
                + "<section><h2>2. 挂载个人 AList / WebDAV 网盘</h2>"
                + "<form method='post' action='/" + token + "/admin'>"
                + "<input type='hidden' name='action' value='add_drive'>"
                + "<select name='kind'><option value='alist'>AList 网盘 (v2/v3)</option><option value='webdav'>WebDAV 媒体目录</option></select>"
                + "<input name='name' type='text' maxlength='40' placeholder='网盘名称（例如：家庭 NAS）'>"
                + "<input name='url' type='url' required placeholder='https://…/dav 或你的网盘地址'>"
                + "<input name='user' type='text' maxlength='64' placeholder='用户名（公开盘可留空）'>"
                + "<input name='pass' type='password' maxlength='128' placeholder='密码（公开盘可留空）'>"
                + "<button type='submit'>添加网盘到电视片源列表</button></form></section>"
                + "<section><h2>3. 快捷操作与状态</h2>"
                + summary
                + "<form method='post' action='/" + token + "/admin'>"
                + "<input type='hidden' name='action' value='clear_cache'>"
                + "<button class='sec' type='submit'>立即清理电视端图片与插件缓存</button></form></section>"
                + "</main></html>";
    }

    private void handleAdmin(
            Socket s,
            InputStream in,
            String method,
            int length,
            String transfer,
            String content,
            String origin,
            String referer,
            String host)
            throws Exception {
        AdminHandler handler = adminHandler;
        if (handler == null) {
            reply(s, 404, "text/plain; charset=utf-8", "Admin console unavailable");
            return;
        }
        if ("GET".equals(method)) {
            replySearchHtml(s, 200, renderAllInOnePage(""));
            return;
        }
        if (!"POST".equals(method)) {
            reply(s, 405, "text/plain; charset=utf-8", "Method Not Allowed");
            return;
        }
        if (origin.length() > 0 && (host.length() == 0 || !origin.equalsIgnoreCase("http://" + host))) {
            reply(s, 403, "text/html; charset=utf-8", "禁止跨站提交");
            return;
        }
        if (origin.length() == 0
                && referer.length() > 0
                && host.length() > 0
                && !referer.toLowerCase(Locale.US)
                        .startsWith("http://" + host.toLowerCase(Locale.US) + "/")) {
            reply(s, 403, "text/html; charset=utf-8", "禁止跨站提交");
            return;
        }
        if (length < 1
                || length > 16384
                || transfer.length() > 0
                || !content.toLowerCase(Locale.US)
                        .startsWith("application/x-www-form-urlencoded")) {
            replySearchHtml(s, 400, renderAllInOnePage("提交格式无效，请重试"));
            return;
        }
        byte[] b = readExact(in, length);
        java.util.Map<String, String> params = new java.util.LinkedHashMap<String, String>();
        for (String field : new String(b, "UTF-8").split("&")) {
            String[] kv = field.split("=", 2);
            if (kv.length == 2) {
                params.put(
                        URLDecoder.decode(kv[0], "UTF-8"),
                        URLDecoder.decode(kv[1], "UTF-8"));
            }
        }
        String action = params.get("action");
        if (action == null) action = "";
        try {
            String msg = handler.handleAdminAction(action, params);
            replySearchHtml(s, 200, renderAllInOnePage(msg != null ? msg : "操作已完成"));
        } catch (Exception err) {
            String m = err.getMessage();
            replySearchHtml(
                    s, 422, renderAllInOnePage("操作失败：" + (m != null && m.length() > 0 ? m : "请检查输入")));
        }
    }
}
