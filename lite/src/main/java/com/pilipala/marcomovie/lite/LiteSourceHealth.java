// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Concurrent 4-thread source health probe & one-click dead-source cleanup helper (API 14+).
 */
public final class LiteSourceHealth {
    public static final class ProbeResult {
        public final LiteCatalog.Site site;
        public final boolean alive;
        public final long latencyMs;
        public final String summary;

        public ProbeResult(LiteCatalog.Site site, boolean alive, long latencyMs, String summary) {
            this.site = site;
            this.alive = alive;
            this.latencyMs = latencyMs;
            this.summary = summary == null ? "" : summary;
        }
    }

    public interface ProgressListener {
        void onProgress(int checked, int total, ProbeResult latest);
    }

    private LiteSourceHealth() {}

    public static ProbeResult probeSingle(Context context, LiteCatalog.Site site) {
        if (site == null) return new ProbeResult(null, false, 0L, "无效片源");
        long t0 = System.currentTimeMillis();
        if (!site.supported) {
            return new ProbeResult(site, false, 0L, site.limitation());
        }
        int kind = LiteSourceEngine.engineKind(site);
        if (kind == LiteSourceEngine.ENGINE_EMBY) {
            return new ProbeResult(site, true, 1L, "Emby");
        }
        try {
            if (kind == LiteSourceEngine.ENGINE_CMS) {
                String url = LiteCatalog.cmsCategoriesUrl(site);
                String raw = LiteCatalog.fetch(url, site.headers);
                JSONObject obj = LiteCatalog.parseCmsResponse(raw);
                JSONArray cls = obj.optJSONArray("class");
                JSONArray list = obj.optJSONArray("list");
                long ms = Math.max(1L, System.currentTimeMillis() - t0);
                boolean hasData =
                        (cls != null && cls.length() > 0) || (list != null && list.length() > 0);
                return new ProbeResult(
                        site,
                        hasData,
                        ms,
                        hasData ? (ms + "ms") : "返回空列表");
            }
            if (kind == LiteSourceEngine.ENGINE_T4) {
                JSONObject obj = LiteT4Engine.home(site);
                long ms = Math.max(1L, System.currentTimeMillis() - t0);
                boolean ok =
                        (obj.optJSONArray("class") != null && obj.optJSONArray("class").length() > 0)
                                || (obj.optJSONArray("list") != null
                                        && obj.optJSONArray("list").length() > 0);
                return new ProbeResult(site, ok, ms, ok ? (ms + "ms") : "T4 无数据");
            }
            if (kind == LiteSourceEngine.ENGINE_DECLARATIVE) {
                JSONObject obj = LiteDeclarativeEngine.home(site);
                long ms = Math.max(1L, System.currentTimeMillis() - t0);
                boolean ok =
                        (obj.optJSONArray("class") != null && obj.optJSONArray("class").length() > 0)
                                || (obj.optJSONArray("list") != null
                                        && obj.optJSONArray("list").length() > 0);
                return new ProbeResult(site, ok, ms, ok ? (ms + "ms") : "规则无数据");
            }
            if (kind == LiteSourceEngine.ENGINE_CSP) {
                // Fast check: verify JAR reachability first, then run home() if context present
                String jar = site.effectiveJar();
                int md5Idx = jar.indexOf(";md5;");
                String jarUrl = md5Idx >= 0 ? jar.substring(0, md5Idx).trim() : jar;
                if (context != null) {
                    JSONObject obj = LiteCspEngine.home(context, site);
                    long ms = Math.max(1L, System.currentTimeMillis() - t0);
                    boolean ok =
                            (obj.optJSONArray("class") != null
                                            && obj.optJSONArray("class").length() > 0)
                                    || (obj.optJSONArray("list") != null
                                            && obj.optJSONArray("list").length() > 0);
                    return new ProbeResult(site, ok, ms, ok ? (ms + "ms") : "插件无数据");
                }
                boolean reachable = headReachable(jarUrl);
                long ms = Math.max(1L, System.currentTimeMillis() - t0);
                return new ProbeResult(
                        site, reachable, ms, reachable ? (ms + "ms") : "JAR 不可达");
            }
        } catch (Throwable err) {
            long ms = Math.max(1L, System.currentTimeMillis() - t0);
            String msg = err.getMessage();
            if (msg == null || msg.trim().length() == 0) msg = err.getClass().getSimpleName();
            return new ProbeResult(site, false, ms, msg);
        }
        return new ProbeResult(site, false, Math.max(1L, System.currentTimeMillis() - t0), "不支持");
    }

    private static boolean headReachable(String rawUrl) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(LiteCatalog.http(rawUrl)).openConnection();
            if (c instanceof javax.net.ssl.HttpsURLConnection) {
                NetworkTls.configure((javax.net.ssl.HttpsURLConnection) c);
            }
            c.setRequestMethod("HEAD");
            c.setConnectTimeout(5000);
            c.setReadTimeout(5000);
            c.setRequestProperty("User-Agent", LiteCatalog.USER_AGENT);
            int code = c.getResponseCode();
            return code >= 200 && code < 400;
        } catch (Exception ignored) {
            return false;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    public static Map<String, ProbeResult> probeBatch(
            final Context context,
            final List<LiteCatalog.Site> sites,
            final ProgressListener listener) {
        final Map<String, ProbeResult> results = new ConcurrentHashMap<String, ProbeResult>();
        if (sites == null || sites.isEmpty()) return results;
        final int total = sites.size();
        final AtomicInteger done = new AtomicInteger(0);
        ExecutorService exec = Executors.newFixedThreadPool(4);
        List<Future<ProbeResult>> futures = new ArrayList<Future<ProbeResult>>(total);
        try {
            for (int i = 0; i < total; i++) {
                final LiteCatalog.Site s = sites.get(i);
                futures.add(
                        exec.submit(
                                new Callable<ProbeResult>() {
                                    @Override
                                    public ProbeResult call() {
                                        ProbeResult r = probeSingle(context, s);
                                        if (s != null) results.put(s.siteId(), r);
                                        int c = done.incrementAndGet();
                                        if (listener != null) listener.onProgress(c, total, r);
                                        return r;
                                    }
                                }));
            }
            for (int i = 0; i < futures.size(); i++) {
                if (Thread.currentThread().isInterrupted()) break;
                try {
                    futures.get(i).get();
                } catch (Exception ignored) {
                }
            }
        } finally {
            exec.shutdownNow();
        }
        return Collections.unmodifiableMap(results);
    }
}
