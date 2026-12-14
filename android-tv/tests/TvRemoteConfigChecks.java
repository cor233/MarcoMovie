// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Pure-JVM loopback HTTP + domain checks for {@link TvRemoteConfigServer} and {@link TvNavConfig}
 * module visibility toggling.
 */
public final class TvRemoteConfigChecks {
    private static int passed = 0;

    private static void check(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("FAILED: " + label);
        }
        passed++;
        System.out.println("PASS: " + label);
    }

    private static String rawHttp(int port, String request) throws Exception {
        try (Socket s = new Socket("127.0.0.1", port)) {
            s.setSoTimeout(4000);
            OutputStream out = s.getOutputStream();
            out.write(request.getBytes(StandardCharsets.UTF_8));
            out.flush();
            InputStream in = s.getInputStream();
            ByteArrayOutputStream buf = new ByteArrayOutputStream();
            byte[] tmp = new byte[4096];
            int n;
            while ((n = in.read(tmp)) != -1) {
                buf.write(tmp, 0, n);
            }
            return new String(buf.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static String httpGet(int port, String path) throws Exception {
        return rawHttp(
                port,
                "GET "
                        + path
                        + " HTTP/1.1\r\nHost: 127.0.0.1:"
                        + port
                        + "\r\nConnection: close\r\n\r\n");
    }

    private static String httpPost(
            int port, String path, String jsonBody, String origin, String secFetch)
            throws Exception {
        byte[] bytes = jsonBody.getBytes(StandardCharsets.UTF_8);
        StringBuilder sb = new StringBuilder();
        sb.append("POST ").append(path).append(" HTTP/1.1\r\n");
        sb.append("Host: 127.0.0.1:").append(port).append("\r\n");
        sb.append("Content-Type: application/json\r\n");
        if (origin != null) sb.append("Origin: ").append(origin).append("\r\n");
        if (secFetch != null) sb.append("Sec-Fetch-Site: ").append(secFetch).append("\r\n");
        sb.append("Content-Length: ").append(bytes.length).append("\r\n");
        sb.append("Connection: close\r\n\r\n");
        sb.append(jsonBody);
        return rawHttp(port, sb.toString());
    }

    private static String bodyOf(String rawResponse) {
        int sep = rawResponse.indexOf("\r\n\r\n");
        return sep < 0 ? rawResponse : rawResponse.substring(sep + 4);
    }

    private static void testNavVisibilityConfig() {
        List<TvNavConfig.Module> defs = TvNavConfig.defaultModules();
        check(
                defs.size() == 9 && TvNavConfig.visibleModules(defs).size() == 9,
                "TvNavConfig defaults have all 9 modules visible");

        // Hide cast & live, attempt to hide locked nav-home & nav-settings
        List<TvNavConfig.Module> mod = TvNavConfig.setVisible(defs, "nav-cast", false);
        mod = TvNavConfig.setVisible(mod, "nav-live", false);
        mod = TvNavConfig.setVisible(mod, "nav-home", false);
        mod = TvNavConfig.setVisible(mod, "nav-settings", false);

        List<TvNavConfig.Module> visible = TvNavConfig.visibleModules(mod);
        check(
                visible.size() == 7 && !TvNavConfig.isDefault(mod),
                "TvNavConfig hides optional modules while keeping nav-home & nav-settings locked visible");

        String json = TvNavConfig.toJson(mod);
        List<TvNavConfig.Module> roundtrip = TvNavConfig.parseJson(json);
        List<TvNavConfig.Module> rtVisible = TvNavConfig.visibleModules(roundtrip);
        boolean castHidden = false;
        boolean homeVisible = false;
        boolean settingsVisible = false;
        for (TvNavConfig.Module m : roundtrip) {
            if ("nav-cast".equals(m.key)) castHidden = !m.visible;
            if ("nav-home".equals(m.key)) homeVisible = m.visible;
            if ("nav-settings".equals(m.key)) settingsVisible = m.visible;
        }
        check(
                roundtrip.size() == 9
                        && rtVisible.size() == 7
                        && castHidden
                        && homeVisible
                        && settingsVisible,
                "TvNavConfig JSON roundtrips visibility flags and enforces home/settings lock");
    }

    private static void testRemoteAdminServerLoopback() throws Exception {
        final AtomicReference<List<TvNavConfig.Module>> navState =
                new AtomicReference<>(TvNavConfig.defaultModules());
        final AtomicInteger navMode = new AtomicInteger(0);
        final AtomicReference<JSONObject> savedSettings = new AtomicReference<>(new JSONObject());
        final AtomicInteger verifyCalls = new AtomicInteger(0);
        final AtomicInteger cleanCalls = new AtomicInteger(0);
        final AtomicInteger subsCalls = new AtomicInteger(0);
        final AtomicInteger sitesCalls = new AtomicInteger(0);

        TvRemoteConfigServer.AdminDelegate delegate =
                new TvRemoteConfigServer.AdminDelegate() {
                    @Override
                    public JSONObject buildStateJson() throws Exception {
                        JSONObject root = new JSONObject();
                        root.put("version", "0.6.9");
                        root.put(
                                "nav",
                                new JSONObject()
                                        .put("mode", navMode.get())
                                        .put(
                                                "items",
                                                new JSONObject(TvNavConfig.toJson(navState.get()))
                                                        .getJSONArray("items")));
                        root.put("subs", new JSONArray());
                        root.put("sites", new JSONArray());
                        root.put("settings", savedSettings.get());
                        return root;
                    }

                    @Override
                    public JSONObject handleNavAction(JSONObject body) throws Exception {
                        if (body.optBoolean("reset", false)) {
                            navState.set(TvNavConfig.defaultModules());
                            navMode.set(0);
                        } else {
                            navMode.set(body.optInt("mode", 0));
                            navState.set(TvNavConfig.parseJson(body.toString()));
                        }
                        return new JSONObject().put("ok", true).put("message", "nav_saved");
                    }

                    @Override
                    public JSONObject handleSubsAction(JSONObject body) throws Exception {
                        subsCalls.incrementAndGet();
                        return new JSONObject()
                                .put("ok", true)
                                .put("action", body.optString("action"));
                    }

                    @Override
                    public JSONObject handleSitesAction(JSONObject body) throws Exception {
                        sitesCalls.incrementAndGet();
                        return new JSONObject()
                                .put("ok", true)
                                .put("action", body.optString("action"));
                    }

                    @Override
                    public JSONObject handleVerifyAction(JSONObject body) throws Exception {
                        verifyCalls.incrementAndGet();
                        return new JSONObject()
                                .put("ok", true)
                                .put("data", new JSONObject().put("running", true).put("total", 5));
                    }

                    @Override
                    public JSONObject getVerifyStatusJson() throws Exception {
                        return new JSONObject()
                                .put("running", false)
                                .put("checked", 5)
                                .put("okCount", 4);
                    }

                    @Override
                    public JSONObject handleCleanAction(JSONObject body) throws Exception {
                        cleanCalls.incrementAndGet();
                        return new JSONObject()
                                .put("ok", true)
                                .put("message", "cleaned:" + body.optString("action"));
                    }

                    @Override
                    public JSONObject handleSettingsSave(JSONObject body) throws Exception {
                        savedSettings.set(body);
                        return new JSONObject().put("ok", true).put("message", "settings_saved");
                    }

                    @Override
                    public JSONObject handleTmdbTest(JSONObject body) throws Exception {
                        boolean ok = !body.optString("apiKey", "").trim().isEmpty();
                        return new JSONObject().put("ok", true).put("connected", ok);
                    }
                };

        try (TvRemoteConfigServer server = new TvRemoteConfigServer("127.0.0.1", delegate)) {
            int port = server.port();
            String base = server.basePath();
            String okOrigin = "http://127.0.0.1:" + port;

            // 1. Mobile SPA HTML contains all 5 tabs & zero external http CDN links
            String htmlResp = httpGet(port, base);
            String html = bodyOf(htmlResp);
            check(
                    htmlResp.startsWith("HTTP/1.1 200 OK")
                            && html.contains("Marco Movie 电视控制台")
                            && html.contains("导航栏")
                            && html.contains("多仓管理")
                            && html.contains("源管理")
                            && html.contains("一键核验与清理")
                            && html.contains("全部设置")
                            && html.contains("自动清理策略")
                            && html.contains("缓存空间上限")
                            && !html.contains("https://")
                            && !html.contains("http://"),
                    "TvRemoteConfigServer serves self-contained 5-tab mobile SPA with cache policy controls and zero external links");

            // 2. GET /api/state
            String stateResp = httpGet(port, base + "/api/state");
            JSONObject stObj = new JSONObject(bodyOf(stateResp));
            check(
                    stObj.optBoolean("ok")
                            && "0.6.9".equals(stObj.getJSONObject("data").optString("version")),
                    "GET /api/state returns live TV state JSON");

            // 3. POST /api/nav with visibility toggle & mode change
            String navBody =
                    "{\"mode\":1,\"items\":[{\"key\":\"nav-home\",\"label\":\"影院\",\"visible\":true},"
                            + "{\"key\":\"nav-cast\",\"label\":\"投屏\",\"visible\":false}]}";
            String navResp = httpPost(port, base + "/api/nav", navBody, okOrigin, "same-origin");
            check(
                    new JSONObject(bodyOf(navResp)).optBoolean("ok")
                            && navMode.get() == 1
                            && TvNavConfig.visibleModules(navState.get()).size() == 8,
                    "POST /api/nav updates nav mode, rename, and module visibility");

            // 4. POST /api/subs, /api/sites, /api/verify, GET /api/verify/status, POST /api/clean
            String subsResp =
                    httpPost(
                            port,
                            base + "/api/subs",
                            "{\"action\":\"import\",\"urls\":\"https://sub.test/a.json\",\"append\":true}",
                            okOrigin,
                            "same-origin");
            String sitesResp =
                    httpPost(
                            port,
                            base + "/api/sites",
                            "{\"action\":\"move\",\"key\":\"s1\",\"direction\":\"top\"}",
                            okOrigin,
                            "same-origin");
            String verifyResp =
                    httpPost(
                            port,
                            base + "/api/verify",
                            "{\"action\":\"start\"}",
                            okOrigin,
                            "same-origin");
            String verifyStatusResp = httpGet(port, base + "/api/verify/status");
            String cleanResp =
                    httpPost(
                            port,
                            base + "/api/clean",
                            "{\"action\":\"caches\"}",
                            okOrigin,
                            "same-origin");
            check(
                    subsCalls.get() == 1
                            && sitesCalls.get() == 1
                            && verifyCalls.get() == 1
                            && cleanCalls.get() == 1
                            && new JSONObject(bodyOf(subsResp)).optBoolean("ok")
                            && new JSONObject(bodyOf(sitesResp)).optBoolean("ok")
                            && new JSONObject(bodyOf(verifyResp)).optBoolean("ok")
                            && new JSONObject(bodyOf(verifyStatusResp))
                                            .getJSONObject("data")
                                            .optInt("okCount")
                                    == 4
                            && new JSONObject(bodyOf(cleanResp)).optBoolean("ok"),
                    "POST /api/subs, /api/sites, /api/verify, GET /api/verify/status, and POST /api/clean all succeed");

            // 5. POST /api/settings & /api/tmdb/test
            String setResp =
                    httpPost(
                            port,
                            base + "/api/settings",
                            "{\"player_engine\":3,\"tmdb_api_key\":\"k123\",\"home_columns\":6}",
                            okOrigin,
                            "same-origin");
            String tmdbResp =
                    httpPost(
                            port,
                            base + "/api/tmdb/test",
                            "{\"apiKey\":\"k123\"}",
                            okOrigin,
                            "same-origin");
            check(
                    new JSONObject(bodyOf(setResp)).optBoolean("ok")
                            && savedSettings.get().optInt("player_engine") == 3
                            && "k123".equals(savedSettings.get().optString("tmdb_api_key"))
                            && new JSONObject(bodyOf(tmdbResp)).optBoolean("connected"),
                    "POST /api/settings & /api/tmdb/test persist full settings and test TMDB");

            // 6. Security guards: CSRF cross-site, bad Origin, wrong token
            String badOriginResp =
                    httpPost(
                            port,
                            base + "/api/settings",
                            "{}",
                            "http://evil.invalid",
                            "same-origin");
            String crossSiteResp =
                    httpPost(port, base + "/api/settings", "{}", okOrigin, "cross-site");
            String badTokenResp =
                    httpGet(port, "/admin/00000000000000000000000000000000/api/state");
            check(
                    badOriginResp.startsWith("HTTP/1.1 403")
                            && crossSiteResp.startsWith("HTTP/1.1 403")
                            && badTokenResp.startsWith("HTTP/1.1 404"),
                    "TvRemoteConfigServer blocks foreign Origin (403), cross-site Sec-Fetch (403), and wrong token (404)");
        }
    }

    private static void testBuiltInCacheManager() throws Exception {
        // 1. Policy normalization & Prefs.KEYS contract unchanged
        check(
                Prefs.KEYS.length == 46
                        && TvCacheManager.normalizeAutoMode(TvCacheManager.AUTO_ON_LIMIT)
                                == TvCacheManager.AUTO_ON_LIMIT
                        && TvCacheManager.normalizeAutoMode(99) == TvCacheManager.DEFAULT_AUTO_MODE
                        && TvCacheManager.normalizeLimitMb(0) == 0
                        && TvCacheManager.normalizeLimitMb(10) == 64
                        && TvCacheManager.normalizeLimitMb(256) == 256,
                "TvCacheManager normalizes policy bounds cleanly without modifying 46-key Prefs.KEYS");

        // 2. Scheduled auto-clean evaluation
        long now = 1_750_000_000_000L;
        long twoDaysAgo = now - 2L * 86_400_000L;
        long fourDaysAgo = now - 4L * 86_400_000L;
        long eightDaysAgo = now - 8L * 86_400_000L;
        check(
                !TvCacheManager.shouldRunScheduledAutoClean(TvCacheManager.AUTO_OFF, 0L, now)
                        && !TvCacheManager.shouldRunScheduledAutoClean(
                                TvCacheManager.AUTO_ON_LIMIT, 0L, now)
                        && TvCacheManager.shouldRunScheduledAutoClean(
                                TvCacheManager.AUTO_ON_START, now, now)
                        && !TvCacheManager.shouldRunScheduledAutoClean(
                                TvCacheManager.AUTO_EVERY_3_DAYS, twoDaysAgo, now)
                        && TvCacheManager.shouldRunScheduledAutoClean(
                                TvCacheManager.AUTO_EVERY_3_DAYS, fourDaysAgo, now)
                        && !TvCacheManager.shouldRunScheduledAutoClean(
                                TvCacheManager.AUTO_EVERY_7_DAYS, fourDaysAgo, now)
                        && TvCacheManager.shouldRunScheduledAutoClean(
                                TvCacheManager.AUTO_EVERY_7_DAYS, eightDaysAgo, now),
                "TvCacheManager evaluates AUTO_OFF / ON_LIMIT / ON_START / 3-day / 7-day auto-clean schedules accurately");

        // 3. Measurement + LRU cap eviction preserving newest files & protected boot guard
        java.io.File root = java.nio.file.Files.createTempDirectory("tv_cache_mgr_test_").toFile();
        try {
            java.io.File posters = new java.io.File(root, "posters_v2");
            java.io.File snaps = new java.io.File(root, "home_snap_v1");
            java.io.File media = new java.io.File(root, "media_cache");
            posters.mkdirs();
            snaps.mkdirs();
            media.mkdirs();

            java.io.File pOld = new java.io.File(posters, "old.jpg");
            java.io.File pNew = new java.io.File(posters, "new.jpg");
            java.io.File wide = new java.io.File(root, "tv_wide_v5_abc.img");
            java.io.File snap = new java.io.File(snaps, "s1.json");
            java.io.File mediaF = new java.io.File(media, "seg.ts");
            java.io.File guard = new java.io.File(root, "startup_boot_guard_v1.flag");

            writeSizedFile(pOld, 4000, now - 50_000L);
            writeSizedFile(wide, 4000, now - 40_000L);
            writeSizedFile(snap, 4000, now - 30_000L);
            writeSizedFile(mediaF, 4000, now - 20_000L);
            writeSizedFile(pNew, 4000, now - 10_000L);
            writeSizedFile(guard, 128, now - 90_000L);

            TvCacheManager.CacheReport rep = TvCacheManager.measureCacheDirectories(root, null);
            check(
                    rep.totalBytes == 20_000L
                            && rep.fileCount == 5
                            && rep.posterBytes == 8_000L
                            && rep.artworkBytes == 4_000L
                            && rep.snapshotBytes == 4_000L
                            && rep.mediaTempBytes == 4_000L,
                    "TvCacheManager measures poster, artwork, snapshot, and media caches while skipping startup_boot_guard");

            // Cap at 12,000 bytes -> LRU trims oldest files down to <= 9,000 bytes (75%)
            TvCacheManager.CleanOutcome trim =
                    TvCacheManager.trimDirectoriesToLimit(root, null, 12_000L);
            check(
                    trim.deletedFiles == 3
                            && trim.freedBytes == 12_000L
                            && trim.remainingBytes == 8_000L
                            && !pOld.exists()
                            && !wide.exists()
                            && !snap.exists()
                            && mediaF.exists()
                            && pNew.exists()
                            && guard.exists(),
                    "TvCacheManager LRU cap eviction removes oldest files first down to 75% target and preserves newest files + boot guard");
        } finally {
            deleteTree(root);
        }
    }

    private static void writeSizedFile(java.io.File f, int size, long mtime) throws Exception {
        try (java.io.FileOutputStream fos = new java.io.FileOutputStream(f)) {
            fos.write(new byte[size]);
        }
        f.setLastModified(mtime);
    }

    private static void deleteTree(java.io.File f) {
        if (f == null || !f.exists()) return;
        if (f.isDirectory()) {
            java.io.File[] children = f.listFiles();
            if (children != null) {
                for (java.io.File c : children) deleteTree(c);
            }
        }
        f.delete();
    }

    public static void main(String[] args) throws Exception {
        testNavVisibilityConfig();
        testRemoteAdminServerLoopback();
        testBuiltInCacheManager();
        System.out.println("{\"ok\":true,\"checks\":" + passed + "}");
    }
}
