// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Ephemeral LAN HTTP server for phone-based drag-and-drop channel ordering within a single
 * group. Enforces 128-bit hex token, 10-min TTL, LAN-peer restriction, Host/Origin validation,
 * and strict CSP headers.
 */
class LiveOrderServer implements Closeable {
    static final long TTL_MS = 10 * 60 * 1000L;
    private static final int MAX_BODY = 64 * 1024;
    private static final String CSP =
            "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
                    + "connect-src 'self'; frame-ancestors 'none'";

    interface Listener {
        void onOrderSaved(List<String> orderedKeys);

        void onOrderReset();
    }

    private final ServerSocket socket;
    private final String host;
    private final int port;
    private final String token;
    private final long expiresAtNanos;
    private final String groupName;
    private final List<String> defaultKeys;
    private final List<String> defaultNames;
    private final List<String> currentKeys;
    private final List<String> currentNames;
    private final Listener listener;
    private final ExecutorService workers;
    private volatile boolean closed;

    LiveOrderServer(
            String lanHost,
            String groupName,
            List<LiveCatalog.Channel> channels,
            Listener listener)
            throws IOException {
        this(lanHost, groupName, channels, channels, listener);
    }

    LiveOrderServer(
            String lanHost,
            String groupName,
            List<LiveCatalog.Channel> channels,
            List<LiveCatalog.Channel> defaultChannels,
            Listener listener)
            throws IOException {
        this.host = lanHost == null || lanHost.trim().isEmpty() ? "127.0.0.1" : lanHost.trim();
        this.groupName = groupName == null ? "" : groupName;
        this.listener = listener;
        this.currentKeys = new ArrayList<>(LivePreferences.assignGroupChannelKeys(channels));
        this.currentNames = new ArrayList<>(channels == null ? 0 : channels.size());
        if (channels != null) {
            for (LiveCatalog.Channel ch : channels) {
                this.currentNames.add(ch != null && ch.name != null ? ch.name : "");
            }
        }
        List<LiveCatalog.Channel> defSrc =
                defaultChannels != null && !defaultChannels.isEmpty()
                        ? defaultChannels
                        : channels;
        this.defaultKeys = new ArrayList<>(LivePreferences.assignGroupChannelKeys(defSrc));
        this.defaultNames = new ArrayList<>(defSrc == null ? 0 : defSrc.size());
        if (defSrc != null) {
            for (LiveCatalog.Channel ch : defSrc) {
                this.defaultNames.add(ch != null && ch.name != null ? ch.name : "");
            }
        }
        byte[] rawToken = new byte[16];
        new SecureRandom().nextBytes(rawToken);
        StringBuilder tok = new StringBuilder(32);
        for (byte b : rawToken) tok.append(String.format(Locale.US, "%02x", b & 0xff));
        this.token = tok.toString();
        this.expiresAtNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(TTL_MS);
        this.socket = new ServerSocket(0, 8, InetAddress.getByName("0.0.0.0"));
        this.port = this.socket.getLocalPort();
        this.workers =
                new ThreadPoolExecutor(
                        0,
                        3,
                        10L,
                        TimeUnit.SECONDS,
                        new SynchronousQueue<>(),
                        r -> {
                            Thread t = new Thread(r, "live-order-http");
                            t.setDaemon(true);
                            return t;
                        });
        Thread accept =
                new Thread(
                        () -> {
                            while (!closed) {
                                try {
                                    Socket client = socket.accept();
                                    try {
                                        workers.execute(() -> handle(client));
                                    } catch (RejectedExecutionException busy) {
                                        try {
                                            client.close();
                                        } catch (IOException ignored) {
                                        }
                                    }
                                } catch (IOException ignored) {
                                    break;
                                }
                            }
                        },
                        "live-order-accept");
        accept.setDaemon(true);
        accept.start();
    }

    String url() {
        return "http://" + host + ":" + port + "/live-order/" + token;
    }

    int port() {
        return port;
    }

    private void handle(Socket client) {
        try (Socket s = client) {
            s.setSoTimeout(8000);
            if (!ConfigTransferServer.isAllowedLanPeer(s.getInetAddress())) {
                writeJson(s.getOutputStream(), 403, "{\"ok\":false,\"error\":\"lan_only\"}");
                return;
            }
            InputStream in = s.getInputStream();
            OutputStream out = s.getOutputStream();
            String reqLine = ConfigTransferServer.line(in, 2048);
            if (reqLine == null || reqLine.isEmpty()) return;
            String[] parts = reqLine.split(" ");
            if (parts.length < 2) {
                writeJson(out, 400, "{\"ok\":false,\"error\":\"bad_request\"}");
                return;
            }
            String method = parts[0].trim();
            String path = parts[1].trim();
            int q = path.indexOf('?');
            if (q >= 0) path = path.substring(0, q);

            Map<String, String> headers = new java.util.HashMap<>();
            for (int i = 0; i < 48; i++) {
                String h = ConfigTransferServer.line(in, 4096);
                if (h == null || h.isEmpty()) break;
                int colon = h.indexOf(':');
                if (colon > 0) {
                    headers.put(
                            h.substring(0, colon).trim().toLowerCase(Locale.ROOT),
                            h.substring(colon + 1).trim());
                }
            }
            if (System.nanoTime() > expiresAtNanos) {
                writeJson(out, 410, "{\"ok\":false,\"error\":\"expired\"}");
                return;
            }
            String expectedHost = host + ":" + port;
            String reqHost = headers.get("host");
            if (reqHost != null
                    && !reqHost.equalsIgnoreCase(expectedHost)
                    && !reqHost.equalsIgnoreCase("127.0.0.1:" + port)
                    && !reqHost.equalsIgnoreCase("localhost:" + port)) {
                writeJson(out, 403, "{\"ok\":false,\"error\":\"host_mismatch\"}");
                return;
            }

            String base = "/live-order/" + token;
            if ("GET".equals(method) && base.equals(path)) {
                writeHtml(out, 200, buildEditorHtml(base));
                return;
            }
            if ("POST".equals(method)
                    && ((base + "/save").equals(path) || (base + "/reset").equals(path))) {
                String secFetch = headers.get("sec-fetch-site");
                if (secFetch != null
                        && !"same-origin".equalsIgnoreCase(secFetch)
                        && !"none".equalsIgnoreCase(secFetch)) {
                    writeJson(out, 403, "{\"ok\":false,\"error\":\"cross_site\"}");
                    return;
                }
                String origin = headers.get("origin");
                if (origin != null
                        && !origin.equalsIgnoreCase("http://" + expectedHost)
                        && !origin.equalsIgnoreCase("http://127.0.0.1:" + port)
                        && !origin.equalsIgnoreCase("http://localhost:" + port)) {
                    writeJson(out, 403, "{\"ok\":false,\"error\":\"origin_mismatch\"}");
                    return;
                }
                int len = 0;
                try {
                    String cl = headers.get("content-length");
                    if (cl != null) len = Integer.parseInt(cl.trim());
                } catch (NumberFormatException ignored) {
                    writeJson(out, 400, "{\"ok\":false,\"error\":\"bad_length\"}");
                    return;
                }
                if (len < 0 || len > MAX_BODY) {
                    writeJson(out, 413, "{\"ok\":false,\"error\":\"payload_too_large\"}");
                    return;
                }
                String body = readExact(in, len);
                if ((base + "/reset").equals(path)) {
                    JSONArray resetItems;
                    synchronized (this) {
                        currentKeys.clear();
                        currentKeys.addAll(defaultKeys);
                        currentNames.clear();
                        currentNames.addAll(defaultNames);
                        resetItems = buildItemsArray(currentKeys, currentNames);
                        if (listener != null) listener.onOrderReset();
                    }
                    JSONObject resp = new JSONObject();
                    try {
                        resp.put("ok", true);
                        resp.put("items", resetItems);
                    } catch (Exception ignored) {
                    }
                    writeJson(out, 200, resp.toString());
                    return;
                }
                try {
                    JSONObject obj = new JSONObject(body);
                    JSONArray arr = obj.optJSONArray("keys");
                    List<String> keys = new ArrayList<>();
                    if (arr != null) {
                        for (int i = 0; i < arr.length(); i++) {
                            String k = arr.optString(i, "").trim();
                            if (!k.isEmpty()) keys.add(k);
                        }
                    }
                    if (keys.isEmpty()) {
                        writeJson(out, 400, "{\"ok\":false,\"error\":\"empty keys\"}");
                        return;
                    }
                    boolean saved = false;
                    synchronized (this) {
                        Map<String, String> remaining = new java.util.LinkedHashMap<>();
                        for (int i = 0; i < currentKeys.size(); i++) {
                            remaining.put(
                                    currentKeys.get(i),
                                    i < currentNames.size() ? currentNames.get(i) : "");
                        }
                        List<String> nextKeys = new ArrayList<>();
                        List<String> nextNames = new ArrayList<>();
                        boolean matchedAny = false;
                        for (String k : keys) {
                            String nm = remaining.remove(k);
                            if (nm != null) {
                                matchedAny = true;
                                nextKeys.add(k);
                                nextNames.add(nm);
                            }
                        }
                        if (matchedAny) {
                            for (Map.Entry<String, String> e : remaining.entrySet()) {
                                nextKeys.add(e.getKey());
                                nextNames.add(e.getValue());
                            }
                            if (!nextKeys.isEmpty()) {
                                currentKeys.clear();
                                currentKeys.addAll(nextKeys);
                                currentNames.clear();
                                currentNames.addAll(nextNames);
                                if (listener != null) {
                                    listener.onOrderSaved(new ArrayList<>(nextKeys));
                                }
                                saved = true;
                            }
                        }
                    }
                    if (!saved) {
                        writeJson(out, 400, "{\"ok\":false,\"error\":\"invalid_keys\"}");
                        return;
                    }
                    writeJson(out, 200, "{\"ok\":true}");
                } catch (Exception err) {
                    writeJson(out, 400, "{\"ok\":false,\"error\":\"bad_json\"}");
                }
                return;
            }
            writeJson(out, 404, "{\"ok\":false,\"error\":\"not_found\"}");
        } catch (IOException ignored) {
        }
    }

    private static JSONArray buildItemsArray(List<String> keys, List<String> names) {
        JSONArray items = new JSONArray();
        for (int i = 0; i < keys.size(); i++) {
            try {
                JSONObject o = new JSONObject();
                o.put("key", keys.get(i));
                o.put("name", i < names.size() ? names.get(i) : "");
                items.put(o);
            } catch (Exception ignored) {
            }
        }
        return items;
    }

    private String buildEditorHtml(String basePath) {
        JSONArray items;
        synchronized (this) {
            items = buildItemsArray(currentKeys, currentNames);
        }
        String safeJson = items.toString().replace("</", "<\\/");
        String safeGroup =
                groupName.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
        return "<!doctype html><html lang='zh-CN'><head><meta charset='utf-8'/>"
                + "<meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no'/>"
                + "<title>频道排台 · "
                + safeGroup
                + "</title><style>"
                + "*{box-sizing:border-box}body{margin:0;padding:16px 14px 88px;font-family:-apple-system,sans-serif;background:#0d0f14;color:#f5f5f7}"
                + ".hdr{font-size:18px;font-weight:700;margin:0 0 6px}.sub{font-size:12px;color:#98a6bd;margin:0 0 14px}"
                + ".row{display:flex;align-items:center;gap:8px;padding:10px 12px;margin-bottom:8px;border-radius:12px;background:#161c26}"
                + ".idx{width:24px;font-size:12px;color:#98a6bd;font-weight:700}.nm{flex:1;font-size:14px;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}"
                + ".btn{padding:6px 10px;border-radius:8px;border:0;background:rgba(255,255,255,.12);color:#f5f5f7;font-size:13px;font-weight:700}"
                + ".bar{position:fixed;left:0;right:0;bottom:0;padding:12px 14px;background:rgba(13,15,20,.95);display:flex;gap:10px}"
                + ".pri{flex:1;height:42px;border-radius:10px;border:0;background:#f5f5f7;color:#0d0f14;font-size:15px;font-weight:700}"
                + ".sec{flex:0 0 104px;height:42px;border-radius:10px;border:0;background:rgba(255,255,255,.14);color:#f5f5f7;font-size:14px;font-weight:700}"
                + "</style></head><body><div class='hdr'>频道排台 · "
                + safeGroup
                + "</div><p class='sub'>点击 ↑ / ↓ / 置顶调整顺序，保存后实时同步到电视。</p>"
                + "<div id='list'></div>"
                + "<div class='bar'><button class='sec' id='resetBtn'>恢复默认</button>"
                + "<button class='pri' id='saveBtn'>保存到电视</button></div>"
                + "<script>const BASE='"
                + basePath
                + "';let items="
                + safeJson
                + ";const el=document.getElementById('list');"
                + "function mv(i,j){if(j<0||j>=items.length||i===j)return;const [x]=items.splice(i,1);items.splice(j,0,x);render();sync();}"
                + "function render(){el.innerHTML='';items.forEach((it,i)=>{const r=document.createElement('div');r.className='row';"
                + "const n=document.createElement('div');n.className='idx';n.textContent=i+1;"
                + "const t=document.createElement('div');t.className='nm';t.textContent=it.name;"
                + "const top=document.createElement('button');top.className='btn';top.textContent='置顶';top.onclick=()=>mv(i,0);"
                + "const up=document.createElement('button');up.className='btn';up.textContent='↑';up.onclick=()=>mv(i,i-1);"
                + "const dn=document.createElement('button');dn.className='btn';dn.textContent='↓';dn.onclick=()=>mv(i,i+1);"
                + "r.append(n,t,top,up,dn);el.appendChild(r);});}"
                + "async function sync(){await fetch(BASE+'/save',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({keys:items.map(x=>x.key)})});}"
                + "document.getElementById('saveBtn').onclick=sync;"
                + "document.getElementById('resetBtn').onclick=async()=>{const res=await fetch(BASE+'/reset',{method:'POST'});if(res.ok){const data=await res.json();if(data&&Array.isArray(data.items)){items=data.items;render();}}};"
                + "render();</script></body></html>";
    }

    private static String readExact(InputStream in, int length) throws IOException {
        if (length <= 0) return "";
        ByteArrayOutputStream out = new ByteArrayOutputStream(length);
        byte[] buf = new byte[Math.min(4096, length)];
        int remaining = length;
        while (remaining > 0) {
            int n = in.read(buf, 0, Math.min(buf.length, remaining));
            if (n < 0) break;
            out.write(buf, 0, n);
            remaining -= n;
        }
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }

    private static void writeHtml(OutputStream out, int code, String html) throws IOException {
        byte[] data = html.getBytes(StandardCharsets.UTF_8);
        String head =
                "HTTP/1.1 "
                        + code
                        + " OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: "
                        + data.length
                        + "\r\nCache-Control: no-store\r\nContent-Security-Policy: "
                        + CSP
                        + "\r\nConnection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.US_ASCII));
        out.write(data);
        out.flush();
    }

    private static void writeJson(OutputStream out, int code, String json) throws IOException {
        byte[] data = json.getBytes(StandardCharsets.UTF_8);
        String status = code == 200 ? "OK" : code == 403 ? "Forbidden" : "Error";
        String head =
                "HTTP/1.1 "
                        + code
                        + " "
                        + status
                        + "\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: "
                        + data.length
                        + "\r\nCache-Control: no-store\r\nContent-Security-Policy: "
                        + CSP
                        + "\r\nConnection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.US_ASCII));
        out.write(data);
        out.flush();
    }

    @Override
    public void close() {
        closed = true;
        try {
            socket.close();
        } catch (IOException ignored) {
        }
        workers.shutdownNow();
    }
}
