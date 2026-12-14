package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import okhttp3.Call;
import okhttp3.ConnectionPool;
import okhttp3.Dispatcher;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;

/**
 * Shared HTTP/2 connection-pooled OkHttp3 transport for Android TV curated charts, backdrop stills,
 * ClearLogo assets, and poster thumbnails. Eliminates repeated TCP+TLS handshakes across Douban,
 * Bilibili, Bing, and CDN artwork requests.
 */
final class TvArtworkHttp {
    private static volatile OkHttpClient sharedClient;

    private TvArtworkHttp() {}

    static OkHttpClient client() {
        OkHttpClient existing = sharedClient;
        if (existing != null) return existing;
        synchronized (TvArtworkHttp.class) {
            if (sharedClient != null) return sharedClient;
            ThreadPoolExecutor exec =
                    new ThreadPoolExecutor(
                            8,
                            32,
                            45L,
                            TimeUnit.SECONDS,
                            new LinkedBlockingQueue<Runnable>(),
                            r -> {
                                Thread t = new Thread(r, "tv-art-http");
                                t.setDaemon(true);
                                return t;
                            });
            exec.allowCoreThreadTimeOut(true);
            Dispatcher dispatcher = new Dispatcher(exec);
            dispatcher.setMaxRequests(48);
            dispatcher.setMaxRequestsPerHost(12);
            sharedClient =
                    new OkHttpClient.Builder()
                            .connectionPool(new ConnectionPool(24, 5, TimeUnit.MINUTES))
                            .dispatcher(dispatcher)
                            .connectTimeout(2200, TimeUnit.MILLISECONDS)
                            .readTimeout(2800, TimeUnit.MILLISECONDS)
                            .callTimeout(4000, TimeUnit.MILLISECONDS)
                            .followRedirects(true)
                            .followSslRedirects(true)
                            .retryOnConnectionFailure(true)
                            .build();
            return sharedClient;
        }
    }

    static OkHttpClient withTimeouts(int connectMs, int readMs, int callMs) {
        return client().newBuilder()
                .connectTimeout(Math.max(400, connectMs), TimeUnit.MILLISECONDS)
                .readTimeout(Math.max(500, readMs), TimeUnit.MILLISECONDS)
                .callTimeout(Math.max(800, callMs), TimeUnit.MILLISECONDS)
                .build();
    }

    static final class HttpResult {
        final int code;
        final byte[] bytes;

        HttpResult(int code, byte[] bytes) {
            this.code = code;
            this.bytes = bytes;
        }
    }

    static boolean canUsePooledClient(String url) {
        if (url == null) return false;
        String trimmed = url.trim();
        if (trimmed.isEmpty()) return false;
        String lower = trimmed.toLowerCase(java.util.Locale.ROOT);
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) return false;
        if (ProxyAddress.isSourceProxy(trimmed) || ProxyAddress.isInProcessMediaProxy(trimmed)) {
            return false;
        }
        try {
            java.net.URL u = new java.net.URL(trimmed);
            String host = u.getHost();
            if (host == null || host.isEmpty()) return false;
            String lh = host.toLowerCase(java.util.Locale.ROOT);
            if ("127.0.0.1".equals(lh) || "localhost".equals(lh) || "::1".equals(lh)) {
                return false;
            }
            if (TvTmdbArtworkClient.shouldUseDohForHost(host)) {
                return false;
            }
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    static HttpResult getBytesWithStatus(
            String url, Map<String, String> headers, int connectMs, int readMs, int maxBytes) {
        if (url == null || url.trim().isEmpty()) return new HttpResult(0, null);
        if (Thread.currentThread().isInterrupted()) return new HttpResult(0, null);
        Call call = null;
        try {
            Request.Builder rb = new Request.Builder().url(url.trim());
            if (headers != null) {
                for (Map.Entry<String, String> e : headers.entrySet()) {
                    String k = e.getKey();
                    String v = e.getValue();
                    if (k != null && !k.isEmpty() && v != null) {
                        rb.header(k, v);
                    }
                }
            }
            int callMs = Math.max(connectMs + readMs + 400, Math.max(connectMs, readMs) + 600);
            call = withTimeouts(connectMs, readMs, callMs).newCall(rb.build());
            try (Response resp = call.execute()) {
                int code = resp.code();
                if (!resp.isSuccessful()) return new HttpResult(code, null);
                ResponseBody body = resp.body();
                if (body == null) return new HttpResult(code, null);
                long contentLen = body.contentLength();
                if (maxBytes > 0 && contentLen > maxBytes) return new HttpResult(code, null);
                try (InputStream in = body.byteStream();
                        ByteArrayOutputStream out =
                                new ByteArrayOutputStream(
                                        contentLen > 0 && contentLen < 512 * 1024
                                                ? (int) contentLen
                                                : 16384)) {
                    byte[] buf = new byte[16384];
                    int n;
                    int total = 0;
                    while ((n = in.read(buf)) != -1) {
                        if (Thread.currentThread().isInterrupted()) return new HttpResult(0, null);
                        total += n;
                        if (maxBytes > 0 && total > maxBytes) return new HttpResult(code, null);
                        out.write(buf, 0, n);
                    }
                    return new HttpResult(code, out.toByteArray());
                }
            }
        } catch (Throwable ignored) {
            if (call != null) {
                try {
                    call.cancel();
                } catch (Throwable ignored2) {
                }
            }
            return new HttpResult(-1, null);
        }
    }

    static byte[] getBytes(
            String url, Map<String, String> headers, int connectMs, int readMs, int maxBytes) {
        HttpResult res = getBytesWithStatus(url, headers, connectMs, readMs, maxBytes);
        return res != null && res.code >= 200 && res.code < 300 ? res.bytes : null;
    }

    static String getText(
            String url, Map<String, String> headers, int connectMs, int readMs, int maxBytes) {
        byte[] bytes = getBytes(url, headers, connectMs, readMs, maxBytes);
        if (bytes == null || bytes.length == 0) return null;
        return new String(bytes, StandardCharsets.UTF_8);
    }
}
