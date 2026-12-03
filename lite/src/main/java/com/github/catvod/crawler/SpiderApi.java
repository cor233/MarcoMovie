package com.github.catvod.crawler;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.pilipala.marcomovie.lite.LiteCspEngine;
import java.io.InputStream;
import java.net.URLEncoder;
import java.nio.charset.Charset;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;
import okhttp3.Headers;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import okhttp3.ResponseBody;

/** API 14+ compatible SpiderApi host callback ABI for Marco Movie Lite. */
public class SpiderApi {
    private static final int MAX_CONCURRENCY = 12;
    private static final int MAX_BATCH_SIZE = 96;
    private static final int MAX_RESPONSE_BYTES = 6 * 1024 * 1024;
    private static final long BATCH_TIMEOUT_MS = 40000L;
    private static final Pattern CHARSET_PATTERN =
            Pattern.compile("charset\\s*=\\s*[\"']?([^;\"'\\s]+)", Pattern.CASE_INSENSITIVE);

    private static final AtomicInteger WORKER_ID = new AtomicInteger(1);
    private static final ExecutorService MULTI_REQ_EXECUTOR =
            Executors.newFixedThreadPool(
                    MAX_CONCURRENCY,
                    new ThreadFactory() {
                        @Override
                        public Thread newThread(Runnable r) {
                            Thread t =
                                    new Thread(
                                            r,
                                            "lite-spider-multireq-"
                                                    + WORKER_ID.getAndIncrement());
                            t.setDaemon(true);
                            return t;
                        }
                    });

    public SpiderApi() {}

    public void log(String message) {}

    public String getAddress(boolean local) {
        return "http://127.0.0.1:" + LiteCspEngine.proxyPort() + "/";
    }

    public String getPort() {
        return String.valueOf(LiteCspEngine.proxyPort());
    }

    public String multiReq(JsonArray requests) {
        if (requests == null || requests.size() == 0) {
            return "[]";
        }
        final int count = Math.min(requests.size(), MAX_BATCH_SIZE);
        List<Future<JsonObject>> futures = new ArrayList<Future<JsonObject>>(count);
        for (int i = 0; i < count; i++) {
            final JsonElement spec = requests.get(i);
            futures.add(
                    MULTI_REQ_EXECUTOR.submit(
                            new Callable<JsonObject>() {
                                @Override
                                public JsonObject call() {
                                    return executeSingleRequest(spec);
                                }
                            }));
        }
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(BATCH_TIMEOUT_MS);
        JsonArray results = new JsonArray();
        for (int i = 0; i < count; i++) {
            Future<JsonObject> future = futures.get(i);
            long remainingMs =
                    Math.max(1L, TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime()));
            try {
                results.add(future.get(remainingMs, TimeUnit.MILLISECONDS));
            } catch (TimeoutException te) {
                future.cancel(true);
                results.add(failureResult(extractUrl(requests.get(i)), "TimeoutException"));
            } catch (InterruptedException ie) {
                for (int j = i; j < count; j++) futures.get(j).cancel(true);
                Thread.currentThread().interrupt();
                results.add(failureResult(extractUrl(requests.get(i)), "InterruptedException"));
            } catch (Exception ex) {
                Throwable cause = ex.getCause() != null ? ex.getCause() : ex;
                results.add(
                        failureResult(
                                extractUrl(requests.get(i)),
                                cause.getClass().getSimpleName()
                                        + (cause.getMessage() != null
                                                ? ": " + cause.getMessage()
                                                : "")));
            }
        }
        return results.toString();
    }

    public String webParse(String url, String extra) {
        return "";
    }

    private static String extractUrl(JsonElement element) {
        if (element == null || element.isJsonNull()) return "";
        if (element.isJsonPrimitive()) return element.getAsString();
        if (element.isJsonObject()) {
            JsonObject obj = element.getAsJsonObject();
            String url = optString(obj, "url", "");
            if (url.isEmpty()) url = optString(obj, "address", "");
            return url;
        }
        return "";
    }

    private static JsonObject executeSingleRequest(JsonElement element) {
        String rawUrl = extractUrl(element).trim();
        if (rawUrl.isEmpty()
                || !(rawUrl.regionMatches(true, 0, "http://", 0, 7)
                        || rawUrl.regionMatches(true, 0, "https://", 0, 8))) {
            return failureResult(rawUrl, "Invalid HTTP(S) URL");
        }
        JsonObject root = element.isJsonObject() ? element.getAsJsonObject() : new JsonObject();
        JsonObject opts =
                root.has("options") && root.get("options").isJsonObject()
                        ? root.getAsJsonObject("options")
                        : root;
        try {
            String targetUrl = appendQueryParams(rawUrl, getObject(opts, root, "params"));
            String method =
                    optString(opts, "method", optString(root, "method", "GET"))
                            .trim()
                            .toUpperCase(Locale.ROOT);
            if (method.isEmpty()) method = "GET";
            if ("HEADER".equals(method)) method = "HEAD";

            JsonObject hdrObj = getObject(opts, root, "headers");
            if (hdrObj == null) hdrObj = getObject(opts, root, "header");

            Request.Builder reqBuilder = new Request.Builder().url(targetUrl);
            boolean hasUa = false;
            String contentTypeHeader = null;
            if (hdrObj != null) {
                for (Map.Entry<String, JsonElement> entry : hdrObj.entrySet()) {
                    String k = entry.getKey();
                    JsonElement vEl = entry.getValue();
                    if (k == null || vEl == null || vEl.isJsonNull() || !vEl.isJsonPrimitive()) {
                        continue;
                    }
                    String v = vEl.getAsString();
                    if (k.indexOf('\r') >= 0
                            || k.indexOf('\n') >= 0
                            || v.indexOf('\r') >= 0
                            || v.indexOf('\n') >= 0) {
                        continue;
                    }
                    if ("user-agent".equalsIgnoreCase(k)) hasUa = true;
                    if ("content-type".equalsIgnoreCase(k)) contentTypeHeader = v;
                    reqBuilder.header(k, v);
                }
            }
            if (!hasUa) {
                reqBuilder.header("User-Agent", "okhttp/3.12.13");
            }
            if ("POST".equals(method) || "PUT".equals(method) || "PATCH".equals(method)) {
                String bodyStr = extractBody(opts, root);
                MediaType mt =
                        MediaType.parse(
                                contentTypeHeader != null
                                        ? contentTypeHeader
                                        : "application/x-www-form-urlencoded; charset=utf-8");
                reqBuilder.method(method, RequestBody.create(mt, bodyStr));
            } else if ("HEAD".equals(method)) {
                reqBuilder.head();
            } else if ("DELETE".equals(method)) {
                reqBuilder.delete();
            } else {
                reqBuilder.get();
            }

            long timeoutMs = optLong(opts, "timeout", optLong(root, "timeout", 15000L));
            if (timeoutMs < 1000L) timeoutMs = 1000L;
            if (timeoutMs > 30000L) timeoutMs = 30000L;
            boolean followRedirects =
                    optBoolean(opts, "redirect", optBoolean(root, "redirect", true));
            OkHttpClient client =
                    Spider.client()
                            .newBuilder()
                            .connectTimeout(timeoutMs, TimeUnit.MILLISECONDS)
                            .readTimeout(timeoutMs, TimeUnit.MILLISECONDS)
                            .followRedirects(followRedirects)
                            .followSslRedirects(followRedirects)
                            .build();

            Response resp = client.newCall(reqBuilder.build()).execute();
            try {
                JsonObject out = new JsonObject();
                out.addProperty("url", resp.request().url().toString());
                out.addProperty("code", resp.code());
                JsonObject outHeaders = new JsonObject();
                Headers rh = resp.headers();
                for (int i = 0; i < rh.size(); i++) {
                    outHeaders.addProperty(rh.name(i).toLowerCase(Locale.ROOT), rh.value(i));
                }
                out.add("headers", outHeaders);
                ResponseBody rb = resp.body();
                String text = "";
                if (rb != null && !"HEAD".equals(method)) {
                    InputStream raw = rb.byteStream();
                    String enc = resp.header("Content-Encoding", "");
                    if (enc != null && enc.toLowerCase(Locale.ROOT).contains("gzip")) {
                        raw = new GZIPInputStream(raw);
                    }
                    byte[] bytes = Spider.readBoundedBytes(raw, MAX_RESPONSE_BYTES);
                    Charset cs = resolveCharset(resp.header("Content-Type", ""));
                    text = new String(bytes, cs);
                }
                out.addProperty("content", text);
                return out;
            } finally {
                resp.close();
            }
        } catch (Throwable err) {
            return failureResult(
                    rawUrl,
                    err.getClass().getSimpleName()
                            + (err.getMessage() != null ? ": " + err.getMessage() : ""));
        }
    }

    private static String extractBody(JsonObject opts, JsonObject root) {
        JsonElement el = opts.has("data") ? opts.get("data") : root.get("data");
        if (el == null || el.isJsonNull()) {
            el = opts.has("body") ? opts.get("body") : root.get("body");
        }
        if (el == null || el.isJsonNull()) return "";
        if (el.isJsonPrimitive()) return el.getAsString();
        return el.toString();
    }

    private static Charset resolveCharset(String contentType) {
        if (contentType != null && !contentType.isEmpty()) {
            Matcher m = CHARSET_PATTERN.matcher(contentType);
            if (m.find()) {
                try {
                    return Charset.forName(m.group(1).trim());
                } catch (Throwable ignored) {
                }
            }
        }
        return Charset.forName("UTF-8");
    }

    private static String appendQueryParams(String url, JsonObject params) {
        if (params == null || params.size() == 0) return url;
        StringBuilder sb = new StringBuilder(url);
        char sep = url.indexOf('?') >= 0 ? '&' : '?';
        for (Map.Entry<String, JsonElement> e : params.entrySet()) {
            if (e.getKey() == null || e.getValue() == null || e.getValue().isJsonNull()) continue;
            try {
                sb.append(sep)
                        .append(URLEncoder.encode(e.getKey(), "UTF-8"))
                        .append('=')
                        .append(
                                URLEncoder.encode(
                                        e.getValue().isJsonPrimitive()
                                                ? e.getValue().getAsString()
                                                : e.getValue().toString(),
                                        "UTF-8"));
                sep = '&';
            } catch (Exception ignored) {
            }
        }
        return sb.toString();
    }

    private static JsonObject failureResult(String url, String error) {
        JsonObject out = new JsonObject();
        out.addProperty("url", url == null ? "" : url);
        out.addProperty("code", 0);
        out.add("headers", new JsonObject());
        out.addProperty("content", "");
        out.addProperty("error", error == null ? "Request failed" : error);
        return out;
    }

    private static JsonObject getObject(JsonObject a, JsonObject b, String key) {
        if (a != null && a.has(key) && a.get(key).isJsonObject()) return a.getAsJsonObject(key);
        if (b != null && b.has(key) && b.get(key).isJsonObject()) return b.getAsJsonObject(key);
        return null;
    }

    private static String optString(JsonObject o, String key, String def) {
        if (o != null && o.has(key) && o.get(key).isJsonPrimitive()) {
            return o.get(key).getAsString();
        }
        return def;
    }

    private static long optLong(JsonObject o, String key, long def) {
        if (o != null && o.has(key) && o.get(key).isJsonPrimitive()) {
            try {
                return o.get(key).getAsLong();
            } catch (Exception ignored) {
            }
        }
        return def;
    }

    private static boolean optBoolean(JsonObject o, String key, boolean def) {
        if (o != null && o.has(key) && o.get(key).isJsonPrimitive()) {
            try {
                return o.get(key).getAsBoolean();
            } catch (Exception ignored) {
            }
        }
        return def;
    }
}
