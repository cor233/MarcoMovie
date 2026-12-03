// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import java.io.BufferedInputStream;
import java.io.ByteArrayInputStream;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URLDecoder;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Lightweight API 14+ loopback HTTP proxy for CatVod/TVBox CSP spider {@code /proxy} and {@code
 * /action} callbacks (defaulting to {@code 127.0.0.1:9978} with ephemeral fallback).
 */
public final class LiteLocalProxy implements Closeable {
    private static volatile LiteLocalProxy INSTANCE;
    private static final Object LOCK = new Object();

    private final Context appContext;
    private final ServerSocket server;
    private final int port;
    private final ExecutorService workers;
    private volatile boolean closed;

    private LiteLocalProxy(Context context) throws IOException {
        this.appContext = context != null ? context.getApplicationContext() : null;
        this.server = bindLoopback();
        this.port = server.getLocalPort();
        final AtomicInteger tid = new AtomicInteger(1);
        this.workers =
                Executors.newFixedThreadPool(
                        12,
                        new ThreadFactory() {
                            @Override
                            public Thread newThread(Runnable r) {
                                Thread t = new Thread(r, "lite-csp-proxy-" + tid.getAndIncrement());
                                t.setDaemon(true);
                                return t;
                            }
                        });
        try {
            com.github.catvod.Proxy.set(port);
        } catch (Throwable ignored) {
        }
        Thread acceptThread =
                new Thread(
                        new Runnable() {
                            @Override
                            public void run() {
                                acceptLoop();
                            }
                        },
                        "lite-csp-proxy-accept");
        acceptThread.setDaemon(true);
        acceptThread.start();
    }

    private static ServerSocket bindLoopback() throws IOException {
        InetAddress lo = InetAddress.getByName("127.0.0.1");
        try {
            ServerSocket ss = new ServerSocket(9978, 32, lo);
            ss.setReuseAddress(true);
            return ss;
        } catch (IOException busy) {
            ServerSocket ss = new ServerSocket(0, 32, lo);
            ss.setReuseAddress(true);
            return ss;
        }
    }

    public static LiteLocalProxy ensureStarted(Context context) {
        LiteLocalProxy cur = INSTANCE;
        if (cur != null && !cur.closed) return cur;
        synchronized (LOCK) {
            if (INSTANCE == null || INSTANCE.closed) {
                try {
                    INSTANCE = new LiteLocalProxy(context);
                } catch (IOException ignored) {
                }
            }
            return INSTANCE;
        }
    }

    public static int currentPort() {
        LiteLocalProxy cur = INSTANCE;
        return cur != null && !cur.closed ? cur.port : 9978;
    }

    public int getPort() {
        return port;
    }

    private void acceptLoop() {
        while (!closed) {
            try {
                final Socket socket = server.accept();
                if (closed) {
                    closeQuiet(socket);
                    break;
                }
                try {
                    socket.setSoTimeout(30000);
                    socket.setTcpNoDelay(true);
                } catch (Throwable ignored) {
                }
                workers.execute(
                        new Runnable() {
                            @Override
                            public void run() {
                                handleSocket(socket);
                            }
                        });
            } catch (Throwable err) {
                if (closed) break;
            }
        }
    }

    private void handleSocket(Socket socket) {
        try {
            InputStream in = new BufferedInputStream(socket.getInputStream(), 8192);
            OutputStream out = socket.getOutputStream();
            String requestLine = readLine(in);
            if (requestLine == null || requestLine.trim().isEmpty()) return;
            String[] parts = requestLine.trim().split("\\s+");
            if (parts.length < 2) return;
            String method = parts[0].toUpperCase(Locale.ROOT);
            String rawTarget = parts[1];

            Map<String, String> reqHeaders = new LinkedHashMap<String, String>();
            String line;
            int headerCount = 0;
            while ((line = readLine(in)) != null && line.length() > 0 && headerCount < 80) {
                headerCount++;
                int colon = line.indexOf(':');
                if (colon > 0) {
                    String k = line.substring(0, colon).trim().toLowerCase(Locale.ROOT);
                    String v = line.substring(colon + 1).trim();
                    reqHeaders.put(k, v);
                }
            }

            String path = rawTarget;
            String query = "";
            int q = rawTarget.indexOf('?');
            if (q >= 0) {
                path = rawTarget.substring(0, q);
                query = rawTarget.substring(q + 1);
            }
            Map<String, String> params = parseQuery(query);
            for (Map.Entry<String, String> h : reqHeaders.entrySet()) {
                if (!params.containsKey(h.getKey())) {
                    params.put(h.getKey(), h.getValue());
                }
            }

            if ("/action".equals(path)) {
                String doParam = params.get("do");
                if ("refresh".equalsIgnoreCase(doParam)) {
                    String dmPath = params.get("path");
                    if (dmPath != null && dmPath.length() > 0) {
                        LiteCspEngine.onPluginDanmaku(dmPath);
                    }
                }
                writeSimple(out, 200, "text/plain; charset=utf-8", "ok".getBytes("UTF-8"));
                return;
            }

            if ("/proxy".equals(path) || path.startsWith("/proxy/")) {
                Object[] res = LiteCspEngine.invokeProxy(appContext, params);
                if (res == null || res.length < 3) {
                    writeSimple(out, 404, "text/plain; charset=utf-8", "Not Found".getBytes("UTF-8"));
                    return;
                }
                int code = res[0] instanceof Number ? ((Number) res[0]).intValue() : 200;
                String mime = res[1] != null ? String.valueOf(res[1]) : "application/octet-stream";
                Object bodyObj = res[2];
                Map<?, ?> extraHeaders =
                        res.length >= 4 && res[3] instanceof Map ? (Map<?, ?>) res[3] : null;
                writeProxyResponse(out, method, code, mime, bodyObj, extraHeaders);
                return;
            }

            writeSimple(out, 200, "text/plain; charset=utf-8", "Marco Movie Lite Proxy".getBytes("UTF-8"));
        } catch (Throwable ignored) {
        } finally {
            closeQuiet(socket);
        }
    }

    private static void writeProxyResponse(
            OutputStream out,
            String method,
            int code,
            String mime,
            Object bodyObj,
            Map<?, ?> extraHeaders)
            throws IOException {
        byte[] directBytes = null;
        InputStream stream = null;
        if (bodyObj instanceof InputStream) {
            stream = (InputStream) bodyObj;
        } else if (bodyObj instanceof byte[]) {
            directBytes = (byte[]) bodyObj;
        } else if (bodyObj != null) {
            directBytes = String.valueOf(bodyObj).getBytes("UTF-8");
        } else {
            directBytes = new byte[0];
        }

        StringBuilder hdr = new StringBuilder();
        hdr.append("HTTP/1.1 ").append(code).append(' ').append(statusText(code)).append("\r\n");
        boolean hasContentType = false;
        boolean hasContentLength = false;
        if (extraHeaders != null) {
            for (Map.Entry<?, ?> e : extraHeaders.entrySet()) {
                if (e.getKey() == null || e.getValue() == null) continue;
                String k = String.valueOf(e.getKey()).trim();
                String v = String.valueOf(e.getValue()).trim();
                if (k.isEmpty() || k.indexOf('\r') >= 0 || k.indexOf('\n') >= 0) continue;
                if ("transfer-encoding".equalsIgnoreCase(k) || "connection".equalsIgnoreCase(k)) {
                    continue;
                }
                if ("content-type".equalsIgnoreCase(k)) hasContentType = true;
                if ("content-length".equalsIgnoreCase(k)) hasContentLength = true;
                hdr.append(k).append(": ").append(v).append("\r\n");
            }
        }
        if (!hasContentType && mime != null && !mime.trim().isEmpty()) {
            hdr.append("Content-Type: ").append(mime.trim()).append("\r\n");
        }
        if (directBytes != null && !hasContentLength) {
            hdr.append("Content-Length: ").append(directBytes.length).append("\r\n");
        }
        hdr.append("Connection: close\r\n\r\n");
        out.write(hdr.toString().getBytes("ISO-8859-1"));

        if ("HEAD".equals(method)) {
            out.flush();
            if (stream != null) closeQuiet(stream);
            return;
        }

        if (directBytes != null) {
            out.write(directBytes);
            out.flush();
        } else if (stream != null) {
            try {
                byte[] buf = new byte[16384];
                int n;
                while ((n = stream.read(buf)) != -1) {
                    out.write(buf, 0, n);
                }
                out.flush();
            } finally {
                closeQuiet(stream);
            }
        }
    }

    private static void writeSimple(OutputStream out, int code, String mime, byte[] body)
            throws IOException {
        String hdr =
                "HTTP/1.1 "
                        + code
                        + " "
                        + statusText(code)
                        + "\r\nContent-Type: "
                        + mime
                        + "\r\nContent-Length: "
                        + body.length
                        + "\r\nConnection: close\r\n\r\n";
        out.write(hdr.getBytes("ISO-8859-1"));
        out.write(body);
        out.flush();
    }

    private static String statusText(int code) {
        if (code == 200) return "OK";
        if (code == 206) return "Partial Content";
        if (code == 301) return "Moved Permanently";
        if (code == 302) return "Found";
        if (code == 400) return "Bad Request";
        if (code == 403) return "Forbidden";
        if (code == 404) return "Not Found";
        if (code == 502) return "Bad Gateway";
        return code >= 500 ? "Internal Server Error" : "OK";
    }

    private static String readLine(InputStream in) throws IOException {
        StringBuilder sb = new StringBuilder(128);
        int b;
        while ((b = in.read()) != -1) {
            if (b == '\n') break;
            if (b != '\r') sb.append((char) b);
            if (sb.length() > 16384) break;
        }
        return b == -1 && sb.length() == 0 ? null : sb.toString();
    }

    public static Map<String, String> parseQuery(String query) {
        Map<String, String> out = new LinkedHashMap<String, String>();
        if (query == null || query.isEmpty()) return out;
        String[] pairs = query.split("&");
        for (int i = 0; i < pairs.length; i++) {
            String p = pairs[i];
            if (p.isEmpty()) continue;
            int eq = p.indexOf('=');
            String k = eq >= 0 ? p.substring(0, eq) : p;
            String v = eq >= 0 ? p.substring(eq + 1) : "";
            try {
                k = URLDecoder.decode(k, "UTF-8");
                v = URLDecoder.decode(v, "UTF-8");
            } catch (Exception ignored) {
            }
            out.put(k, v);
        }
        return out;
    }

    private static void closeQuiet(Closeable c) {
        if (c == null) return;
        try {
            c.close();
        } catch (Throwable ignored) {
        }
    }

    private static void closeQuiet(Socket s) {
        if (s == null) return;
        try {
            s.close();
        } catch (Throwable ignored) {
        }
    }

    @Override
    public void close() {
        closed = true;
        try {
            server.close();
        } catch (Throwable ignored) {
        }
        workers.shutdownNow();
    }
}
