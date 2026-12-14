package com.pilipala.marcomovie;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.SystemClock;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.concurrent.Future;

/**
 * Manages source engine lifecycles, detail loading, phonetic title indexing, and configuration /
 * subtitle / danmaku document imports.
 */
final class SourceController {
    private SourceController() {}

    static String importOrigin(String address) {
        return com.pilipala.emby.CheckedScript.matches(address) ? "" : address;
    }

    static String fetchImport(android.content.Context context, String address) throws Exception {
        if (!com.pilipala.emby.CheckedScript.matches(address)) return Cms.fetchImport(address);
        com.pilipala.emby.CheckedScript script = com.pilipala.emby.CheckedScript.read(address);
        if (com.pilipala.catpaw.CatPawHost.isBundle(script.code))
            return new com.pilipala.catpaw.CatPawHost(context).install(script.code);
        if (!Cms.looksLikeJsSpider(script.code, "")) throw new IOException("已校验的文件没有兼容的来源入口");
        org.json.JSONObject site =
                new org.json.JSONObject()
                        .put("key", "script_" + script.base.hashCode())
                        .put("name", new java.net.URL(script.base).getHost())
                        .put("type", 3)
                        .put("api", script.base)
                        .put("ext", new org.json.JSONObject().put("_mm_entrySource", script.code));
        return new org.json.JSONObject()
                .put("sites", new org.json.JSONArray().put(site))
                .toString();
    }

    static boolean available(MainActivity a, Cms.Site s) {
        return available(a, a != null ? a.config : null, s);
    }

    static boolean isSafeCrossDepotSite(Cms.Config primaryCfg, Cms.Site s) {
        if (s == null) return false;
        if (s.ownerConfig == null || s.ownerConfig == primaryCfg) return true;
        if (!JsEngine.eligible(s) && CspEngine.eligible(s)) {
            String siteJar =
                    s.jar != null && !s.jar.trim().isEmpty()
                            ? s.jar.trim()
                            : (s.ownerConfig.spider == null ? "" : s.ownerConfig.spider.trim());
            String primaryJar =
                    primaryCfg != null && primaryCfg.spider != null ? primaryCfg.spider.trim() : "";
            return !siteJar.isEmpty() && siteJar.equals(primaryJar);
        }
        return true;
    }

    static boolean isConstrainedHeap(android.content.Context context) {
        if (context == null) return false;
        try {
            android.app.ActivityManager am =
                    (android.app.ActivityManager)
                            context.getSystemService(android.content.Context.ACTIVITY_SERVICE);
            return am != null && am.getMemoryClass() <= 384;
        } catch (Throwable ignored) {
            return false;
        }
    }

    static boolean available(MainActivity a, Cms.Config cfg, Cms.Site s) {
        if (s == null || !isSafeCrossDepotSite(cfg, s)) return false;
        Cms.Config effCfg = s.ownerConfig != null ? s.ownerConfig : cfg;
        String api = s.api == null ? "" : s.api;
        return api.startsWith(MobileEmbyLibrary.PREFIX)
                || api.startsWith(AlistEngine.PREFIX)
                || api.startsWith("catpaw://")
                || HttpT4Engine.eligible(s)
                || s.supported()
                || (a.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true)
                        && ((CspEngine.eligible(s)
                                        && ((s.jar != null && !s.jar.isEmpty())
                                                || (effCfg != null && !effCfg.spider.isEmpty())))
                                || ((JsEngine.eligible(s) || DrpyEngine.eligible(s))
                                        && effCfg != null)));
    }

    static SourceEngine engine(MainActivity a, Cms.Site s) throws Exception {
        return engine(a, s, null);
    }

    static SourceEngine engine(MainActivity a, Cms.Site requestedSite, TvSearchContext context)
            throws Exception {
        if (Thread.currentThread().isInterrupted()) throw new InterruptedException();
        final Cms.Config snapshot;
        final int epoch;
        synchronized (a) {
            if (context != null && !context.matches(a.config, a.privateMode, a.engineEpoch))
                throw new IOException("搜索上下文已失效");
            SourceEngine existing = a.engines.get(requestedSite.key);
            if (existing instanceof QueuedSourceEngine
                    && ((QueuedSourceEngine) existing).isWedged()) {
                a.engines.remove(requestedSite.key);
                existing = null;
            }
            if (existing != null) return existing;
            snapshot = a.config;
            epoch = a.engineEpoch;
        }
        return a.engineInitializations.get(
                epoch + ":" + requestedSite.key,
                () -> {
                    synchronized (a) {
                        if (epoch != a.engineEpoch) throw new IOException("配置已更改，请重新选择来源");
                        if (context != null
                                && !context.matches(a.config, a.privateMode, a.engineEpoch))
                            throw new IOException("搜索上下文已失效");
                        SourceEngine existing = a.engines.get(requestedSite.key);
                        if (existing != null) return existing;
                    }
                    if (!isSafeCrossDepotSite(snapshot, requestedSite)) {
                        throw new IOException("跨仓库外置 JAR 插件已隔离，请切换至对应仓库后使用");
                    }
                    final Cms.Config siteCfg =
                            requestedSite.ownerConfig != null
                                    ? requestedSite.ownerConfig
                                    : snapshot;
                    final Cms.Site s = NetdiskCookieSync.siteForRuntime(a, siteCfg, requestedSite);
                    SourceEngine raw;
                    String api = s.api == null ? "" : s.api;
                    if (api.startsWith(MobileEmbyLibrary.PREFIX)) raw = new EmbyEngine(a, s);
                    else if (api.startsWith(AlistEngine.PREFIX)) raw = new AlistEngine(a, s);
                    else if (api.startsWith("catpaw://")) raw = new CatPawEngine(a, s);
                    else if (HttpT4Engine.eligible(s)) raw = new HttpT4Engine(s);
                    else if (s.supported()) raw = new JsonCmsEngine(s);
                    else if (a.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true)
                            && DrpyEngine.eligible(s)
                            && siteCfg != null) raw = new DrpyEngine(a, siteCfg, s);
                    else if (a.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true)
                            && GuardEngine.eligible(s)
                            && siteCfg != null) {
                        raw =
                                GuardEngine.open(
                                        a,
                                        siteCfg,
                                        s,
                                        () -> {
                                            ensureProxy(a, siteCfg);
                                            return new CspEngine(
                                                    a.getApplication(), siteCfg, s, requestedSite);
                                        });
                    } else if (a.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true)
                            && !JsEngine.eligible(s)
                            && CspEngine.eligible(s)
                            && siteCfg != null) {
                        ensureProxy(a, siteCfg);
                        raw = new CspEngine(a.getApplication(), siteCfg, s, requestedSite);
                    } else if (a.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true)
                            && NativePythonEngine.eligible(s)
                            && a.prefs.getBoolean(Prefs.NATIVE_PYTHON_ENABLED, true)
                            && NativePythonEngine.isAvailable()
                            && siteCfg != null) {
                        ensureProxy(a, siteCfg);
                        try {
                            raw = new NativePythonEngine(a.getApplication(), siteCfg, s);
                        } catch (Throwable nativePyError) {
                            AppLog.w(
                                    "SourceController",
                                    "Native CPython failed for "
                                            + s.key
                                            + ", falling back to JsEngine",
                                    nativePyError);
                            raw = new JsEngine(a.getApplication(), siteCfg, s);
                        }
                    } else if (a.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true)
                            && JsEngine.eligible(s)
                            && siteCfg != null) {
                        ensureProxy(a, siteCfg);
                        try {
                            raw = new JsEngine(a.getApplication(), siteCfg, s);
                        } catch (JsEngine.DrpyRuleDetected rule) {
                            raw = new DrpyEngine(a, siteCfg, s, rule.source);
                        } catch (Throwable jsError) {
                            if (a.prefs.getBoolean(Prefs.WEBVIEW_JS_FALLBACK, true)
                                    && WebViewJsEngine.shouldFallbackFromJsError(jsError)) {
                                AppLog.w(
                                        "SourceController",
                                        "QuickJS failed for "
                                                + s.key
                                                + ", trying WebView JS fallback",
                                        jsError);
                                try {
                                    raw = new WebViewJsEngine(a.getApplication(), siteCfg, s);
                                } catch (Throwable wvError) {
                                    if (jsError instanceof Exception) throw (Exception) jsError;
                                    throw new IOException(jsError.getMessage(), jsError);
                                }
                            } else {
                                if (jsError instanceof Exception) throw (Exception) jsError;
                                throw new IOException(jsError.getMessage(), jsError);
                            }
                        }
                    } else throw new IOException("来源需要尚未启用的扩展引擎");
                    SourceEngine created = new QueuedSourceEngine(raw);
                    List<SourceEngine> evicted = java.util.Collections.emptyList();
                    synchronized (a) {
                        if (epoch == a.engineEpoch
                                && (context == null
                                        || context.matches(
                                                a.config, a.privateMode, a.engineEpoch))) {
                            if (raw instanceof JsEngine) ((JsEngine) raw).activate();
                            a.engines.put(s.key, created);
                            int maxRetained = isConstrainedHeap(a) ? 20 : 48;
                            evicted = collectEvictableEnginesLocked(a, maxRetained);
                            if (!evicted.isEmpty()) {
                                final List<SourceEngine> toClose = evicted;
                                Thread t =
                                        new Thread(
                                                () -> {
                                                    for (SourceEngine old : toClose) {
                                                        try {
                                                            old.close();
                                                        } catch (Throwable ignored) {
                                                        }
                                                    }
                                                },
                                                "evict-source-engines");
                                t.setDaemon(true);
                                t.start();
                            }
                            return created;
                        }
                    }
                    created.close();
                    throw new IOException("配置已更改，请重新选择来源");
                });
    }

    private static List<SourceEngine> collectEvictableEnginesLocked(
            MainActivity a, int maxRetained) {
        if (a == null || a.engines.size() <= maxRetained) {
            return java.util.Collections.emptyList();
        }
        String activeKey = a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "";
        int toEvict = a.engines.size() - maxRetained;
        List<SourceEngine> evicted = new ArrayList<>();
        java.util.Iterator<java.util.Map.Entry<String, SourceEngine>> it =
                a.engines.entrySet().iterator();
        while (it.hasNext() && toEvict > 0) {
            java.util.Map.Entry<String, SourceEngine> entry = it.next();
            String key = entry.getKey();
            SourceEngine eng = entry.getValue();
            if (key != null && key.equals(activeKey)) continue;
            SourceEngine inner =
                    eng instanceof QueuedSourceEngine ? ((QueuedSourceEngine) eng).delegate : eng;
            if (inner instanceof CspEngine) continue;
            it.remove();
            toEvict--;
            if (eng != null) evicted.add(eng);
        }
        return evicted;
    }

    static boolean hasWarmEngine(MainActivity a, Cms.Site s) {
        if (a == null || s == null || s.key == null || s.key.isEmpty()) return false;
        synchronized (a) {
            SourceEngine existing = a.engines.get(s.key);
            if (existing == null || existing.isClosed()) return false;
            return !(existing instanceof QueuedSourceEngine)
                    || !((QueuedSourceEngine) existing).isWedged();
        }
    }

    static void trimIdleSearchEngines(MainActivity a) {
        if (a == null) return;
        final List<SourceEngine> evicted;
        synchronized (a) {
            evicted = collectEvictableEnginesLocked(a, 8);
        }
        if (evicted.isEmpty()) return;
        Thread t =
                new Thread(
                        () -> {
                            for (SourceEngine eng : evicted) {
                                try {
                                    eng.close();
                                } catch (Throwable ignored) {
                                }
                            }
                        },
                        "trim-source-engines");
        t.setDaemon(true);
        t.start();
    }

    static void ensureProxy(MainActivity a, Cms.Config snapshot) throws IOException {
        synchronized (a) {
            if (a.localProxy == null || a.localProxy.closed) {
                a.localProxy = new LocalProxy(a.getApplication(), snapshot);
            }
        }
    }

    static int evictIdleVodEnginesForCookieSync(MainActivity a) {
        if (a == null) return 0;
        String playingKey = "";
        try {
            if (a.player != null
                    && a.activeLine != null
                    && a.config != null
                    && a.config.sites != null) {
                String sel = a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "";
                if (sel != null) playingKey = sel;
            }
        } catch (Throwable ignored) {
        }
        final List<SourceEngine> evicted = new ArrayList<>();
        synchronized (a) {
            // An initialization started with the old account must not repopulate the cache.
            a.engineEpoch++;
            a.engineAwaitingAccountRefresh = a.engines.get(playingKey);
            java.util.Iterator<java.util.Map.Entry<String, SourceEngine>> it =
                    a.engines.entrySet().iterator();
            while (it.hasNext()) {
                java.util.Map.Entry<String, SourceEngine> entry = it.next();
                String key = entry.getKey();
                if (!playingKey.isEmpty() && playingKey.equals(key)) continue;
                it.remove();
                if (entry.getValue() != null) evicted.add(entry.getValue());
            }
        }
        try {
            if (a.detailCache != null) a.detailCache.clear();
            if (a.homeData != null) a.homeData.clear();
        } catch (Throwable ignored) {
        }
        if (a.spiderGateway != null) {
            a.spiderGateway.clearCachedEngines();
        }
        if (!evicted.isEmpty()) {
            Thread t =
                    new Thread(
                            () -> {
                                for (SourceEngine eng : evicted) {
                                    try {
                                        eng.close();
                                    } catch (Throwable ignored) {
                                    }
                                }
                            },
                            "cookie-sync-evict");
            t.setDaemon(true);
            t.start();
        }
        return evicted.size();
    }

    static SourceEngine engineForPlayback(MainActivity a, Cms.Site site) throws Exception {
        SourceEngine stale = null;
        synchronized (a) {
            if (a.engineAwaitingAccountRefresh != null
                    && a.engineAwaitingAccountRefresh == a.engines.get(site.key)) {
                stale = a.engines.remove(site.key);
                a.engineAwaitingAccountRefresh = null;
            }
        }
        if (stale != null) stale.close();
        return engine(a, site);
    }

    static void closeEngines(MainActivity a) {
        if (a.markerHost != null) a.markerHost.abort();
        GlobalSearchScreen.invalidateContext(a);
        MobileSearchPage.invalidateSession();
        a.liveSession = null;
        CspEngine.resetActiveProxy();
        if (a.detailPrefetch != null) a.detailPrefetch.cancel(true);
        a.detailCache.clear();
        a.homeData.clear();
        if (a.localProxy != null) {
            a.localProxy.close();
            a.localProxy = null;
        }
        final List<SourceEngine> old;
        synchronized (a) {
            a.engineEpoch++;
            old = new ArrayList<>(a.engines.values());
            a.engines.clear();
            a.engineAwaitingAccountRefresh = null;
        }
        if (!old.isEmpty())
            new Thread(
                            () -> {
                                for (SourceEngine e : old) e.close();
                            },
                            "close-source-engines")
                    .start();
    }

    static volatile long lastConfigActionAt;
    static volatile boolean pendingConfigRefreshOnFocus;

    static boolean isDedicatedConfigSite(Cms.Site site) {
        if (site == null) return false;
        String api = site.api == null ? "" : site.api.toLowerCase(java.util.Locale.ROOT);
        String key = site.key == null ? "" : site.key.toLowerCase(java.util.Locale.ROOT);
        String name = site.name == null ? "" : site.name;
        return api.contains("mydrive")
                || api.contains("config")
                || api.contains("panconfig")
                || api.contains("wexconfig")
                || api.contains("wexokconfig")
                || api.contains("pconfig")
                || api.contains("localconfig")
                || api.contains("csp_pan")
                || api.contains("csp_token")
                || key.contains("mydrive")
                || key.contains("config")
                || key.contains("panconfig")
                || key.contains("wexconfig")
                || key.contains("pconfig")
                || name.contains("配置中心")
                || name.contains("配置┃中心")
                || name.contains("设置中心")
                || name.contains("账号配置")
                || name.contains("玩偶配置")
                || (name.contains("云盘") && (name.contains("配置") || name.contains("设置")))
                || (name.contains("网盘") && (name.contains("配置") || name.contains("设置")));
    }

    static boolean isConfigOrNetdiskSite(Cms.Site site) {
        if (site == null) return false;
        if (isDedicatedConfigSite(site)) return true;
        String api = site.api == null ? "" : site.api.toLowerCase(java.util.Locale.ROOT);
        String key = site.key == null ? "" : site.key.toLowerCase(java.util.Locale.ROOT);
        String name = site.name == null ? "" : site.name;
        return api.contains("mypan")
                || key.contains("mypan")
                || name.contains("我的云盘")
                || name.contains("我的网盘")
                || name.contains("我的┃网盘")
                || name.contains("我的┃云盘");
    }

    static boolean isConfigOrNetdiskActionCard(Cms.Site site, Cms.Video v) {
        if (!isConfigOrNetdiskSite(site) || v == null) return false;
        if ("folder".equalsIgnoreCase(v.tag)) return false;
        if (v.lines != null && !v.lines.isEmpty()) return false;
        String id = v.id == null ? "" : v.id.trim();
        if (id.isEmpty() || id.startsWith("msearch:")) return false;
        String api = site.api == null ? "" : site.api.toLowerCase(java.util.Locale.ROOT);
        String key = site.key == null ? "" : site.key.toLowerCase(java.util.Locale.ROOT);
        if ((api.contains("mydrive") || key.contains("mydrive")) && id.startsWith("{")) {
            return false;
        }
        if (isDedicatedConfigSite(site)
                && !id.contains("/")
                && !id.startsWith("http://")
                && !id.startsWith("https://")) {
            return true;
        }
        String title = v.title == null ? "" : v.title;
        if (title.contains("登入")
                || title.contains("登录")
                || title.contains("清除")
                || title.contains("配置")
                || title.contains("顺序")
                || title.contains("设置")
                || title.contains("扫码")
                || title.contains("Cookie")
                || title.contains("token")
                || title.contains("Token")
                || title.contains("刷新")
                || title.contains("注册")
                || title.contains("输入")
                || title.contains("代理")
                || title.contains("加速")
                || title.contains("适配")
                || title.contains("DNS")
                || title.contains("弹幕")
                || title.contains("日志")
                || title.contains("备份")
                || title.contains("还原")
                || title.contains("突破")) {
            return true;
        }
        String lowerId = id.toLowerCase(java.util.Locale.ROOT);
        return id.startsWith("{")
                || lowerId.startsWith("action")
                || lowerId.contains("cookie")
                || lowerId.contains("token")
                || lowerId.contains("login")
                || lowerId.contains("clear")
                || lowerId.contains("manual")
                || lowerId.contains("register");
    }

    private static final long DETAIL_DISK_TTL_MS = 15L * 60L * 1000L;

    private static java.io.File detailDiskFile(MainActivity a, Cms.Site site, String id) {
        if (a == null || a.privateMode || a.reduced || site == null || id == null || id.isEmpty()) {
            return null;
        }
        if (isConfigOrNetdiskSite(site)) return null;
        if (site.api != null && site.api.contains("fixture.test")) return null;
        java.io.File cacheRoot = a.getCacheDir();
        if (cacheRoot == null) return null;
        java.io.File dir = new java.io.File(cacheRoot, "detail_v1");
        String material = (site.key == null ? "" : site.key) + "\u0000" + id;
        long h1 = 1125899906842597L;
        for (int i = 0; i < material.length(); i++) {
            h1 = h1 * 31L + material.charAt(i);
        }
        String name =
                Long.toHexString(h1) + "_" + Integer.toHexString(material.hashCode()) + ".json";
        return new java.io.File(dir, name);
    }

    private static String readDetailDiskCache(MainActivity a, Cms.Site site, String id) {
        java.io.File f = detailDiskFile(a, site, id);
        if (f == null || !f.isFile() || f.length() < 16 || f.length() > 1024 * 1024) return null;
        long age = System.currentTimeMillis() - f.lastModified();
        if (age < 0 || age > DETAIL_DISK_TTL_MS) return null;
        try (java.io.FileInputStream in = new java.io.FileInputStream(f);
                java.io.ByteArrayOutputStream out =
                        new java.io.ByteArrayOutputStream((int) f.length())) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) != -1) out.write(buf, 0, n);
            return new String(out.toByteArray(), java.nio.charset.StandardCharsets.UTF_8);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static void writeDetailDiskCache(MainActivity a, Cms.Site site, String id, String raw) {
        if (raw == null || raw.length() < 16 || raw.length() > 1024 * 1024) return;
        java.io.File f = detailDiskFile(a, site, id);
        if (f == null) return;
        try {
            java.io.File dir = f.getParentFile();
            if (dir != null && !dir.isDirectory()) dir.mkdirs();
            try (java.io.FileOutputStream fos = new java.io.FileOutputStream(f)) {
                fos.write(raw.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            }
        } catch (Throwable ignored) {
        }
    }

    static void prefetchDetail(MainActivity a, Cms.Site site, Cms.Video video) {
        if (a == null
                || a.reduced
                || site == null
                || video == null
                || video.id == null
                || video.id.isEmpty()) return;
        if (isConfigOrNetdiskSite(site) || isConfigOrNetdiskActionCard(site, video)) return;
        if (ListingRoute.isRedirect(video.tag, video.action, video.id)) return;
        if (SearchCoordinator.isSiteWedged(site.key)) return;
        // Speculation must never initialize a new source, and keeps at most one in-flight request.
        // Already-initialized engines (including TV CSP/JS/CatPaw sites) may safely prefetch while
        // idle so pressing OK opens the detail page immediately.
        final SourceEngine source;
        synchronized (a) {
            source = a.engines.get(site.key);
        }
        if (source == null) return;
        if (a.detailPrefetch != null && !a.detailPrefetch.isDone()) return;
        if (video.lines != null
                && !video.lines.isEmpty()
                && video.description != null
                && !video.description.trim().isEmpty()) return;
        final int epoch = a.engineEpoch;
        final boolean privateAtStart = a.privateMode;
        final String id = video.id;
        final String key = epoch + ":" + site.key.length() + ":" + site.key + id;
        if (a.detailCache.get(key) != null) return;
        a.detailPrefetch =
                RequestScope.submit(
                        a.details,
                        () -> {
                            try {
                                if (a.detailCache.get(key) != null) return;
                                String disk = readDetailDiskCache(a, site, id);
                                if (disk != null
                                        && epoch == a.engineEpoch
                                        && !Cms.listing(disk).videos.isEmpty()) {
                                    a.detailCache.put(key, disk);
                                    return;
                                }
                                String raw =
                                        a.detailFlights.get(
                                                key,
                                                () -> {
                                                    String cached = a.detailCache.get(key);
                                                    if (cached != null) return cached;
                                                    long[] phases = new long[2];
                                                    String fetched =
                                                            SourceGate.measured(
                                                                    phases,
                                                                    () -> source.detail(id));
                                                    if (fetched != null
                                                            && epoch == a.engineEpoch
                                                            && !Cms.listing(fetched)
                                                                    .videos
                                                                    .isEmpty()
                                                            && !site.isNetdiskSite()) {
                                                        a.detailCache.put(key, fetched);
                                                        if (!privateAtStart && !a.privateMode) {
                                                            writeDetailDiskCache(
                                                                    a, site, id, fetched);
                                                        }
                                                    }
                                                    return fetched;
                                                });
                            } catch (Throwable ignored) {
                            }
                        });
    }

    private static boolean hasPlayableDetailLines(Cms.Video video) {
        if (video == null || video.lines == null) return false;
        for (Cms.Line line : video.lines) {
            if (line != null && line.episodes != null && !line.episodes.isEmpty()) return true;
        }
        return false;
    }

    static void loadDetail(
            MainActivity a, Cms.Site site, String id, MainActivity.Done<Cms.Video> done) {
        loadDetail(a, site, id, done, null);
    }

    static void loadDetail(
            MainActivity a,
            Cms.Site site,
            String id,
            MainActivity.Done<Cms.Video> done,
            MainActivity.Done<Throwable> onError) {
        final int ticket = a.generation, epoch = a.engineEpoch;
        final TvSearchContext detailContext =
                new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        final String key = epoch + ":" + site.key.length() + ":" + site.key + id;
        final DetailRequest timing = new DetailRequest();
        Future<?> request =
                RequestScope.submit(
                        a.details,
                        () -> {
                            try {
                                timing.dispatched = SystemClock.elapsedRealtime();
                                String raw = a.detailCache.get(key);
                                Cms.Listing parsedListing = null;
                                if (raw != null) {
                                    Cms.Listing memListing = Cms.listing(raw);
                                    if (!memListing.videos.isEmpty()
                                            && hasPlayableDetailLines(memListing.videos.get(0))) {
                                        parsedListing = memListing;
                                    } else {
                                        raw = null;
                                    }
                                }
                                if (raw == null && !site.isNetdiskSite()) {
                                    String disk = readDetailDiskCache(a, site, id);
                                    if (disk != null) {
                                        Cms.Listing diskListing = Cms.listing(disk);
                                        if (!diskListing.videos.isEmpty()
                                                && hasPlayableDetailLines(
                                                        diskListing.videos.get(0))) {
                                            raw = disk;
                                            parsedListing = diskListing;
                                            if (detailContext.matches(
                                                    a.config, a.privateMode, a.engineEpoch)) {
                                                a.detailCache.put(key, disk);
                                            }
                                        }
                                    }
                                }
                                timing.cached = raw != null;
                                if (raw == null) {
                                    final long[] phases = new long[2];
                                    raw =
                                            a.detailFlights.get(
                                                    key,
                                                    () -> {
                                                        String cached = a.detailCache.get(key);
                                                        if (cached != null) return cached;
                                                        SourceEngine source =
                                                                engine(a, site, detailContext);
                                                        timing.engineReady =
                                                                SystemClock.elapsedRealtime();
                                                        String fetched =
                                                                SourceGate.measured(
                                                                        phases,
                                                                        () -> source.detail(id));
                                                        return fetched;
                                                    });
                                    if (timing.engineReady == 0)
                                        timing.engineReady = SystemClock.elapsedRealtime();
                                    timing.gateWaitNanos = phases[0];
                                    timing.delegateNanos = phases[1];
                                    timing.returned = SystemClock.elapsedRealtime();
                                } else
                                    timing.engineReady =
                                            timing.returned = SystemClock.elapsedRealtime();
                                if (Thread.currentThread().isInterrupted()) return;
                                Cms.Listing listing =
                                        parsedListing != null ? parsedListing : Cms.listing(raw);
                                if (listing.videos.isEmpty()) throw new IOException("来源没有返回影片详情");
                                timing.parsed = SystemClock.elapsedRealtime();
                                Cms.Video video = listing.videos.get(0);
                                String reqId = id == null ? "" : id.trim();
                                if (!Cms.Site.isGenericPlaceholderVodId(reqId)
                                        && (Cms.Site.isGenericPlaceholderVodId(video.id)
                                                || (Cms.Site.looksLikeNetdiskShareId(reqId)
                                                        && !Cms.Site.looksLikeNetdiskShareId(
                                                                video.id)))) {
                                    video.id = reqId;
                                }
                                PlaybackLineRules.applyToVideo(a, site, video);
                                if (!timing.cached
                                        && !site.isNetdiskSite()
                                        && hasPlayableDetailLines(video)
                                        && detailContext.matches(
                                                a.config, a.privateMode, a.engineEpoch)) {
                                    a.detailCache.put(key, raw);
                                    if (!a.privateMode) {
                                        writeDetailDiskCache(a, site, id, raw);
                                    }
                                }
                                a.ui.post(
                                        () -> {
                                            if (a.isFinishing()
                                                    || ticket != a.generation
                                                    || !detailContext.matches(
                                                            a.config, a.privateMode, a.engineEpoch))
                                                return;
                                            try {
                                                done.accept(video);
                                                a.root.postOnAnimation(timing::ready);
                                            } catch (Throwable error) {
                                                a.paragraph("详情数据无法显示，请返回后重试。");
                                            }
                                        });
                            } catch (Throwable error) {
                                if (Thread.currentThread().isInterrupted()) return;
                                a.ui.post(
                                        () -> {
                                            if (a.isFinishing()
                                                    || ticket != a.generation
                                                    || !detailContext.matches(
                                                            a.config, a.privateMode, a.engineEpoch))
                                                return;
                                            if (onError != null) {
                                                try {
                                                    onError.accept(error);
                                                    return;
                                                } catch (Throwable ignored) {
                                                }
                                            }
                                            View state = a.root.findViewWithTag("detail-loading");
                                            if (state instanceof TextView) {
                                                state.setVisibility(View.VISIBLE);
                                                ((TextView) state).setText(a.message(error));
                                            }
                                            LinearLayout target =
                                                    state != null
                                                                    && state.getParent()
                                                                            instanceof LinearLayout
                                                            ? (LinearLayout) state.getParent()
                                                            : a.body;
                                            a.addButton(
                                                    target, a.button("重试", "primary", a::refresh));
                                        });
                            }
                        });
        for (int i = a.pageRequests.size() - 1; i >= 0; i--) {
            if (a.pageRequests.get(i).isDone()) a.pageRequests.remove(i);
        }
        a.pageRequests.add(request);
    }

    static <T> void load(
            MainActivity a, String label, MainActivity.Work<T> task, MainActivity.Done<T> done) {
        final int ticket = a.generation;
        TextView loading = a.text(label, 17, MainActivity.MUTED);
        a.body.addView(loading);
        a.submitPage(
                () -> {
                    try {
                        T value = task.run();
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing() || ticket != a.generation) return;
                                    a.body.removeView(loading);
                                    try {
                                        done.accept(value);
                                    } catch (Throwable e) {
                                        a.notice("数据格式不符合此版本支持的格式。");
                                    }
                                });
                    } catch (Throwable e) {
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing() || ticket != a.generation) return;
                                    a.body.removeView(loading);
                                    a.paragraph(a.message(e));
                                    a.addButton(a.body, a.button("重试", "primary", a::refresh));
                                });
                    }
                });
    }

    static String message(Throwable e) {
        if (e == null) return "连接超时、来源不可达或数据格式不受支持。请检查配置与网络后重试。";
        String s = e.getMessage();
        if (e instanceof CspEngine.EngineException) return s;
        if (e instanceof com.pilipala.catpaw.CatPawHost.DrpySourceException
                && s != null
                && !s.isEmpty()) return s;
        if (e instanceof OutOfMemoryError) return "设备运行内存不足，已保护性中止加载。建议切换轻量片源。";
        if (e instanceof LinkageError) return "此片源扩展与当前系统版本不兼容，请切换其他片源。";
        if (e instanceof SecurityException) {
            if (s != null && !s.trim().isEmpty()) {
                return "当前片源拒绝运行：" + s.trim() + "（请返回或切换其他片源）";
            }
            return "当前片源主动拒绝加载，请返回或切换其他片源。";
        }
        if (e instanceof java.net.UnknownHostException) return "无法解析来源域名，请检查网络或切换其他来源。";
        if (e instanceof javax.net.ssl.SSLException) return "与来源建立安全连接失败，请检查设备时间或切换其他来源。";
        if (e instanceof java.net.SocketTimeoutException) return "来源响应超时，请重试或切换其他来源。";
        if (e instanceof java.net.ConnectException) return "无法连接来源服务，请重试或切换其他来源。";
        if (s != null
                && (s.startsWith("直播列表")
                        || s.startsWith("配置")
                        || s.startsWith("来源返回 HTTP")
                        || s.startsWith("来源没有")
                        || s.startsWith("来源重定向")
                        || s.startsWith("单页超过")
                        || s.startsWith("响应超过")
                        || s.startsWith("剧集返回")
                        || s.startsWith("媒体地址返回")
                        || s.startsWith("此剧集")
                        || s.startsWith("当前片源")
                        || s.startsWith("Emby")
                        || s.startsWith("AList")
                        || s.startsWith("请在本机")
                        || s.startsWith("读取 AList")
                        || s.startsWith("获取 AList")
                        || s.startsWith("未找到对应的 AList")
                        || s.startsWith("MPV "))) return s;
        return "连接超时、来源不可达或数据格式不受支持。请检查配置与网络后重试。";
    }

    static String stageMessage(String stage, Throwable e) {
        String detail = message(e);
        if (stage == null || stage.trim().isEmpty()) return detail;
        if (detail.startsWith(stage)) return detail;
        return stage + "：" + detail;
    }

    static void learnTitles(MainActivity a, List<Cms.Video> videos) {
        if (a.privateMode || a.switchingPrivacy) return;
        if (a.phonetic == null || videos == null || videos.isEmpty()) return;
        for (Cms.Video video : videos)
            if (video.title != null && !video.title.isEmpty()) a.pendingTitles.add(video.title);
        while (a.pendingTitles.size() > 400)
            a.pendingTitles.remove(a.pendingTitles.iterator().next());
        a.ui.removeCallbacks(a.learnPendingTitles);
        a.ui.postDelayed(a.learnPendingTitles, 500);
    }

    static void learnPendingTitles(MainActivity a) {
        List<String> titles = new ArrayList<>(a.pendingTitles);
        a.pendingTitles.clear();
        final PhoneticSearchIndex index = a.phonetic;
        final android.content.SharedPreferences target = a.prefs;
        if (index == null || titles.isEmpty() || a.privateMode || a.switchingPrivacy) return;
        final TvSearchContext context = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        a.phoneticWork.execute(
                () -> {
                    if (!context.matches(a.config, a.privateMode, a.engineEpoch)) return;
                    final PhoneticSearchIndex.PreparedTitles prepared = index.prepareTitles(titles);
                    if (!context.matches(a.config, a.privateMode, a.engineEpoch)) return;
                    // Commit on the UI thread with the space switch, not between worker checks.
                    // A stale worker may finish parsing, but cannot mutate an index or persist it.
                    a.ui.post(
                            () -> {
                                if (a.isDestroyed()
                                        || a.isFinishing()
                                        || a.switchingPrivacy
                                        || a.phonetic != index
                                        || !context.matches(a.config, a.privateMode, a.engineEpoch))
                                    return;
                                // Merge with the latest committed cache here. Multiple workers can
                                // finish
                                // before either UI commit; a worker's earlier snapshot would lose a
                                // batch.
                                LinkedHashSet<String> values = new LinkedHashSet<>();
                                try {
                                    org.json.JSONArray previous =
                                            new org.json.JSONArray(
                                                    target.getString(
                                                            Prefs.PHONETIC_PUBLIC_TITLES_V2, "[]"));
                                    for (int i = 0; i < previous.length(); i++)
                                        values.add(previous.optString(i));
                                } catch (Exception ignored) {
                                }
                                values.addAll(titles);
                                while (values.size() > 400) values.remove(values.iterator().next());
                                index.learnPrepared(prepared);
                                target.edit()
                                        .putString(
                                                Prefs.PHONETIC_PUBLIC_TITLES_V2,
                                                new org.json.JSONArray(values).toString())
                                        .apply();
                            });
                });
    }

    static void onActivityFocusChanged(MainActivity a, boolean focus) {
        if (a == null) return;
        if (!focus) {
            if (SystemClock.elapsedRealtime() - lastConfigActionAt < 15000) {
                pendingConfigRefreshOnFocus = true;
            }
            return;
        }
        if (pendingConfigRefreshOnFocus) {
            pendingConfigRefreshOnFocus = false;
            a.ui.postDelayed(() -> refreshCurrentConfigCategory(a, null), 250);
        }
    }

    static void refreshCurrentConfigCategory(MainActivity a, Cms.Site targetSite) {
        if (a == null
                || a.isFinishing()
                || a.current == null
                || !a.current.home
                || a.config == null) return;
        String selKey = a.prefs.getString(Prefs.SELECTED_SITE, "");
        Cms.Site currentSite = null;
        for (Cms.Site s : a.config.sites) {
            if (s.key.equals(selKey)) {
                currentSite = s;
                break;
            }
        }
        if (currentSite == null || !isConfigOrNetdiskSite(currentSite)) return;
        if (targetSite != null
                && targetSite.key != null
                && !targetSite.key.equals(currentSite.key)) {
            return;
        }
        a.detailCache.clear();
        a.homeData.remove(currentSite.key);
        if (a.current.retainedHome != null) {
            a.current.retainedHome.reloadCurrentCategory();
        } else if (a.current.mobileHome != null && a.current.mobileHome.reloadCategory != null) {
            a.current.mobileHome.reloadCategory.run();
        }
    }

    static boolean isInternalActionCode(String s, String action) {
        if (s == null) return true;
        String trimmed = s.trim();
        if (trimmed.isEmpty()) return true;
        if (action != null && trimmed.equalsIgnoreCase(action.trim())) return true;
        return "LoginShow".equalsIgnoreCase(trimmed)
                || "pushCkShow".equalsIgnoreCase(trimmed)
                || "panSortShow".equalsIgnoreCase(trimmed)
                || "panSourceSortShow".equalsIgnoreCase(trimmed)
                || "null".equalsIgnoreCase(trimmed)
                || "{}".equals(trimmed)
                || "[]".equals(trimmed);
    }

    static void invokeConfigPlayerAction(MainActivity a, Cms.Site site, String flag, String id) {
        lastConfigActionAt = SystemClock.elapsedRealtime();
        pendingConfigRefreshOnFocus = false;
        CspEngine.syncAllPluginActivities(a);
        PluginDialogStyler.watch(a);
        final int ticket = a.generation;
        a.worker.execute(
                () -> {
                    try {
                        CspEngine.syncAllPluginActivities(a);
                        SourceEngine eng = a.engine(site);
                        CspEngine.syncAllPluginActivities(a);
                        final String resp = eng.player(flag, id);
                        a.ui.post(
                                () -> {
                                    if (ticket != a.generation || a.isFinishing()) return;
                                    a.ui.postDelayed(
                                            () -> {
                                                if (a.isFinishing() || ticket != a.generation)
                                                    return;
                                                if (!a.hasWindowFocus()) {
                                                    pendingConfigRefreshOnFocus = true;
                                                } else {
                                                    refreshCurrentConfigCategory(a, site);
                                                }
                                            },
                                            550);
                                    if (resp == null || resp.trim().isEmpty()) return;
                                    try {
                                        org.json.JSONObject obj = new org.json.JSONObject(resp);
                                        String msg =
                                                obj.optString("msg", obj.optString("message", ""));
                                        if (!msg.isEmpty() && !isInternalActionCode(msg, id)) {
                                            a.notice(msg);
                                        }
                                    } catch (Throwable ignored) {
                                    }
                                });
                    } catch (Throwable error) {
                        a.ui.post(
                                () -> {
                                    if (ticket == a.generation) a.notice(a.message(error));
                                });
                    }
                });
    }

    static void sourceAction(MainActivity a, Cms.Site site, String action) {
        sourceAction(a, site, action, false);
    }

    static void sourceAction(MainActivity a, Cms.Site site, String action, boolean preferDetail) {
        a.detailCache.clear();
        lastConfigActionAt = SystemClock.elapsedRealtime();
        pendingConfigRefreshOnFocus = false;
        CspEngine.syncAllPluginActivities(a);
        PluginDialogStyler.watch(a);
        final int ticket = a.generation;
        a.worker.execute(
                () -> {
                    try {
                        CspEngine.syncAllPluginActivities(a);
                        SourceEngine eng = a.engine(site);
                        CspEngine.syncAllPluginActivities(a);
                        String actResp;
                        boolean detailFallback = false;
                        if (eng.supportsCustomAction()) {
                            actResp = eng.action(action);
                        } else {
                            actResp = eng.detailAction(action);
                            detailFallback = true;
                        }
                        final String response = actResp;
                        final boolean usedDetailFallback = detailFallback;
                        a.ui.post(
                                () -> {
                                    if (ticket != a.generation || a.isFinishing()) return;
                                    a.ui.postDelayed(
                                            () -> {
                                                if (a.isFinishing() || ticket != a.generation)
                                                    return;
                                                if (!a.hasWindowFocus()) {
                                                    pendingConfigRefreshOnFocus = true;
                                                } else if (usedDetailFallback) {
                                                    refreshCurrentConfigCategory(a, site);
                                                }
                                            },
                                            550);
                                    if (response == null || response.trim().isEmpty()) return;
                                    try {
                                        org.json.JSONObject result =
                                                new org.json.JSONObject(response);
                                        if (result.has("list")) {
                                            Cms.Listing list = Cms.listing(response);
                                            if (usedDetailFallback) {
                                                if (list.videos.size() == 1) {
                                                    Cms.Video v = list.videos.get(0);
                                                    for (Cms.Line line : v.lines) {
                                                        if ("Config".equalsIgnoreCase(line.name)
                                                                && !line.episodes.isEmpty()) {
                                                            if (line.episodes.size() == 1) {
                                                                invokeConfigPlayerAction(
                                                                        a,
                                                                        site,
                                                                        line.name,
                                                                        line.episodes.get(0).url);
                                                            } else {
                                                                String[] epNames =
                                                                        new String
                                                                                [line.episodes
                                                                                        .size()];
                                                                for (int i = 0;
                                                                        i < line.episodes.size();
                                                                        i++) {
                                                                    epNames[i] =
                                                                            line.episodes.get(i)
                                                                                    .name;
                                                                }
                                                                String actionTitle =
                                                                        v.title != null
                                                                                        && !v.title
                                                                                                .isEmpty()
                                                                                ? v.title
                                                                                : site.name;
                                                                if (!a.isTvDevice()) {
                                                                    MobileBottomSheet.showPicker(
                                                                            a,
                                                                            actionTitle,
                                                                            null,
                                                                            epNames,
                                                                            0,
                                                                            idx ->
                                                                                    invokeConfigPlayerAction(
                                                                                            a,
                                                                                            site,
                                                                                            line.name,
                                                                                            line
                                                                                                    .episodes
                                                                                                    .get(
                                                                                                            idx)
                                                                                                    .url));
                                                                } else {
                                                                    new AppDialog.Builder(a)
                                                                            .setTitle(actionTitle)
                                                                            .setItems(
                                                                                    epNames,
                                                                                    (d, idx) ->
                                                                                            invokeConfigPlayerAction(
                                                                                                    a,
                                                                                                    site,
                                                                                                    line.name,
                                                                                                    line
                                                                                                            .episodes
                                                                                                            .get(
                                                                                                                    idx)
                                                                                                            .url))
                                                                            .setNegativeButton(
                                                                                    "关闭", null)
                                                                            .show();
                                                                }
                                                            }
                                                            return;
                                                        }
                                                    }
                                                }
                                                return;
                                            }
                                            if (list.videos.size() == 1
                                                    && (list.videos.get(0).title.contains("刷新配置中心")
                                                            || "配置中心"
                                                                    .equals(
                                                                            list.videos.get(0)
                                                                                    .remarks))) {
                                                return;
                                            }
                                            String[] titles = new String[list.videos.size()];
                                            for (int i = 0; i < list.videos.size(); i++)
                                                titles[i] = list.videos.get(i).title;
                                            if (!a.isTvDevice()) {
                                                MobileBottomSheet.showPicker(
                                                        a,
                                                        site.name,
                                                        null,
                                                        titles,
                                                        0,
                                                        index ->
                                                                a.openListing(
                                                                        site,
                                                                        list.videos.get(index)));
                                            } else {
                                                new AppDialog.Builder(a)
                                                        .setTitle(site.name)
                                                        .setItems(
                                                                titles,
                                                                (dialog, index) ->
                                                                        a.openListing(
                                                                                site,
                                                                                list.videos.get(
                                                                                        index)))
                                                        .setNegativeButton("关闭", null)
                                                        .show();
                                            }
                                        } else {
                                            String msg =
                                                    result.optString(
                                                            "msg", result.optString("message", ""));
                                            if (!msg.isEmpty()
                                                    && !isInternalActionCode(msg, action)) {
                                                a.notice(msg);
                                            } else if (!usedDetailFallback
                                                    && !isInternalActionCode(response, action)) {
                                                a.notice(response);
                                            }
                                        }
                                    } catch (Throwable ignored) {
                                        if (!usedDetailFallback
                                                && !isInternalActionCode(response, action)) {
                                            a.notice(response);
                                        }
                                    }
                                });
                    } catch (Throwable error) {
                        a.ui.post(
                                () -> {
                                    if (ticket == a.generation) a.notice(a.message(error));
                                });
                    }
                });
    }

    static void pickDocument(MainActivity a, int requestCode, String missingPickerNotice) {
        try {
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType("*/*");
            if (requestCode == 41 || requestCode == 47) {
                intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            }
            a.startActivityForResult(intent, requestCode);
        } catch (Exception error) {
            a.notice(missingPickerNotice);
        }
    }

    static void addressImportDialog(MainActivity a) {
        if (!a.isTvDevice()) {
            UiWidgets.showMobileImportDialog(a);
            return;
        }
        String existingOrigin = a.prefs.getString(Prefs.ORIGIN, "");
        if (SubscriptionManager.isMergedOrigin(existingOrigin)) existingOrigin = "";
        AddressInput input =
                new AddressInput(a, "https://…/config.json（支持每行一个，多源自动分组）", existingOrigin, true);
        LinearLayout container = a.vertical();
        container.addView(input, new LinearLayout.LayoutParams(-1, -2));
        final android.widget.CheckBox appendCheck = new android.widget.CheckBox(a);
        boolean hasExisting = a.config != null && !a.config.sites.isEmpty();
        if (hasExisting) {
            appendCheck.setText("追加到现有片源并按源自动分组（多行地址始终自动分组）");
            appendCheck.setTextColor(MainActivity.WHITE);
            appendCheck.setTextSize(13f);
            appendCheck.setChecked(false);
            LinearLayout.LayoutParams chkLp = new LinearLayout.LayoutParams(-1, -2);
            chkLp.topMargin = a.dp(8);
            container.addView(appendCheck, chkLp);
        }
        AppDialog d =
                new AppDialog.Builder(a)
                        .setTitle("导入配置")
                        .setView(container)
                        .setNegativeButton("取消", null)
                        .setNeutralButton("选择本地文件", (x, y) -> a.pickConfig())
                        .setPositiveButton("导入地址", null)
                        .create();
        d.setOnShowListener(
                x ->
                        d.getButton(-1)
                                .setOnClickListener(
                                        view -> {
                                            String rawAddress = input.value();
                                            final List<SubscriptionManager.ImportSpec> specs;
                                            try {
                                                specs =
                                                        SubscriptionManager.parseImportSpecsStrict(
                                                                rawAddress);
                                            } catch (Exception err) {
                                                input.invalid(
                                                        err.getMessage() != null
                                                                ? err.getMessage()
                                                                : "请输入 HTTP(S) 配置地址");
                                                return;
                                            }
                                            final boolean appendMerge =
                                                    hasExisting && appendCheck.isChecked();
                                            d.dismiss();
                                            if (specs.size() == 1 && !appendMerge) {
                                                final String onlyUrl = specs.get(0).url;
                                                a.open(
                                                        new MainActivity.Screen(
                                                                () -> {
                                                                    a.renderPage(
                                                                            "正在导入",
                                                                            "IMPORT CONFIGURATION");
                                                                    a.load(
                                                                            "连接配置并读取来源…",
                                                                            () -> {
                                                                                String raw =
                                                                                        fetchImport(
                                                                                                a,
                                                                                                onlyUrl);
                                                                                return Cms
                                                                                        .parseConfig(
                                                                                                raw,
                                                                                                importOrigin(
                                                                                                        onlyUrl));
                                                                            },
                                                                            c ->
                                                                                    a.saveConfig(
                                                                                            c,
                                                                                            importOrigin(
                                                                                                    onlyUrl)));
                                                                }),
                                                        true);
                                                return;
                                            }
                                            a.open(
                                                    new MainActivity.Screen(
                                                            () -> {
                                                                a.renderPage(
                                                                        "多源分组导入",
                                                                        "MULTI-SOURCE IMPORT");
                                                                a.load(
                                                                        "正在读取 "
                                                                                + specs.size()
                                                                                + " 个订阅源并自动分组…",
                                                                        () ->
                                                                                fetchAndMergeImportSpecs(
                                                                                        a,
                                                                                        specs,
                                                                                        appendMerge),
                                                                        merged -> {
                                                                            a.saveConfig(
                                                                                    merged.config,
                                                                                    merged.origin);
                                                                            a.toast(
                                                                                    "已导入 "
                                                                                            + merged.sourceCount
                                                                                            + " 个源并自动分组（共 "
                                                                                            + merged
                                                                                                    .config
                                                                                                    .sites
                                                                                                    .size()
                                                                                            + " 条线路）");
                                                                        });
                                                            }),
                                                    true);
                                        }));
        d.show();
    }

    /**
     * Fetches one or more subscription URLs (optionally appending onto the currently active
     * config), persists each individual HTTP subscription in {@link ConfigLibrary}, and merges all
     * bundles into an auto-grouped {@link Cms.Config}.
     */
    static SubscriptionManager.MergedResult fetchAndMergeImportSpecs(
            MainActivity a, List<SubscriptionManager.ImportSpec> specs, boolean appendToExisting)
            throws Exception {
        if (specs == null || specs.isEmpty()) {
            throw new IOException("请至少提供一个有效的订阅地址");
        }
        ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
        long now = System.currentTimeMillis();
        java.util.LinkedHashMap<String, SubscriptionManager.SourceBundle> ordered =
                new java.util.LinkedHashMap<String, SubscriptionManager.SourceBundle>();

        if (appendToExisting
                && a.config != null
                && a.config.raw != null
                && !a.config.raw.trim().isEmpty()) {
            List<SubscriptionManager.MultiSourceMeta> existingMeta =
                    SubscriptionManager.readMultiSourceMeta(a.config.raw);
            if (!existingMeta.isEmpty()) {
                java.util.Map<String, ConfigLibrary.Entry> byOrigin =
                        new java.util.HashMap<String, ConfigLibrary.Entry>();
                try {
                    for (ConfigLibrary.Entry e : library.entries()) {
                        if (e != null && e.origin != null && !e.origin.isEmpty()) {
                            byOrigin.put(e.origin.trim(), e);
                        }
                    }
                } catch (Exception ignored) {
                }
                for (SubscriptionManager.MultiSourceMeta m : existingMeta) {
                    ConfigLibrary.Entry saved = byOrigin.get(m.url);
                    if (saved != null) {
                        try {
                            String raw = library.raw(saved);
                            String mapKey =
                                    m.url.isEmpty() ? ("existing:" + ordered.size()) : m.url;
                            ordered.put(
                                    mapKey,
                                    new SubscriptionManager.SourceBundle(
                                            m.name, m.url, raw, saved.updated));
                        } catch (Exception ignored) {
                        }
                    }
                }
            }
            if (ordered.isEmpty()) {
                String prevOrigin = a.configOrigin == null ? "" : a.configOrigin.trim();
                String prevName = configName(a.config);
                String mapKey = prevOrigin.isEmpty() ? "existing:0" : prevOrigin;
                ordered.put(
                        mapKey,
                        new SubscriptionManager.SourceBundle(
                                prevName, prevOrigin, a.config.raw, now));
            }
        }

        int succeeded = 0;
        Exception lastError = null;
        for (SubscriptionManager.ImportSpec spec : specs) {
            try {
                String origin = importOrigin(spec.url);
                String fetched = fetchImport(a, spec.url);
                Cms.Config parsed = Cms.parseConfig(fetched, origin);
                String effectiveOrigin =
                        !parsed.warehouse.isEmpty()
                                ? parsed.warehouse
                                : (!parsed.origin.isEmpty() ? parsed.origin : origin);
                String savedName = !spec.name.isEmpty() ? spec.name : configName(parsed);
                if (Cms.isHttp(effectiveOrigin)) {
                    try {
                        library.remember(parsed.raw, effectiveOrigin, savedName, "", now);
                    } catch (Exception ignored) {
                    }
                }
                String mapKey =
                        effectiveOrigin.isEmpty() ? ("spec:" + ordered.size()) : effectiveOrigin;
                ordered.put(
                        mapKey,
                        new SubscriptionManager.SourceBundle(
                                spec.name.isEmpty() ? savedName : spec.name,
                                effectiveOrigin,
                                parsed.raw,
                                now));
                succeeded++;
            } catch (Exception err) {
                lastError = err;
                AppLog.w("SourceController", "Batch import source failed: " + spec.url, err);
            }
        }
        if (succeeded == 0) {
            if (lastError != null) throw lastError;
            throw new IOException("未能成功读取任何订阅源，请检查地址与网络");
        }
        return SubscriptionManager.mergeSources(
                new ArrayList<SubscriptionManager.SourceBundle>(ordered.values()));
    }

    static long beginConfigImport(MainActivity a) {
        return a == null ? 0L : a.configImportSeq.incrementAndGet();
    }

    static boolean isCurrentConfigImport(MainActivity a, long seq) {
        return a != null && seq > 0L && a.configImportSeq.get() == seq;
    }

    /** Merges user-selected saved subscriptions from {@link ConfigLibrary} into auto-grouped tabs. */
    static void mergeSavedSubscriptions(
            final MainActivity a, final List<ConfigLibrary.Entry> chosen) {
        if (a == null || chosen == null || chosen.isEmpty()) return;
        final ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
        final long importSeq = beginConfigImport(a);
        final boolean snapshotPrivate = a.privateMode;
        a.toast("正在合并 " + chosen.size() + " 个订阅并自动分组…");
        a.worker.execute(
                () -> {
                    try {
                        List<SubscriptionManager.SourceBundle> bundles =
                                new ArrayList<SubscriptionManager.SourceBundle>();
                        for (ConfigLibrary.Entry entry : chosen) {
                            if (entry == null) continue;
                            String raw = library.raw(entry);
                            bundles.add(
                                    new SubscriptionManager.SourceBundle(
                                            entry.name, entry.origin, raw, entry.updated));
                        }
                        final SubscriptionManager.MergedResult merged =
                                SubscriptionManager.mergeSources(bundles);
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || a.isDestroyed()
                                            || a.switchingPrivacy
                                            || a.privateMode != snapshotPrivate
                                            || !isCurrentConfigImport(a, importSeq)) {
                                        return;
                                    }
                                    try {
                                        saveConfig(a, merged.config, merged.origin);
                                        a.toast(
                                                "已合并 "
                                                        + merged.sourceCount
                                                        + " 个订阅并自动分组（共 "
                                                        + merged.config.sites.size()
                                                        + " 条线路）");
                                        if (a.isTvDevice()) {
                                            SourcePicker.show(a);
                                        }
                                    } catch (Exception err) {
                                        a.notice("合并保存失败：" + a.message(err));
                                    }
                                });
                    } catch (Exception err) {
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing() && isCurrentConfigImport(a, importSeq)) {
                                        a.notice("合并订阅失败：" + a.message(err));
                                    }
                                });
                    }
                });
    }

    private static final java.util.concurrent.atomic.AtomicBoolean AUTO_UPDATE_RUNNING =
            new java.util.concurrent.atomic.AtomicBoolean(false);

    static String subscriptionAutoUpdateSummary(MainActivity a) {
        if (a == null || a.prefs == null) return "每天自动检查并更新导入的 HTTP 订阅源";
        String lastStatus = a.prefs.getString(Prefs.SUBSCRIPTION_LAST_AUTO_STATUS, "");
        if (!lastStatus.isEmpty()) return lastStatus;
        long lastTs = a.prefs.getLong(Prefs.SUBSCRIPTION_LAST_AUTO_UPDATE, 0L);
        if (lastTs > 0L) {
            return "上次检查：" + formatShortTimestamp(lastTs) + " · 点击立即刷新全部订阅";
        }
        return "每天自动更新已导入的订阅源 · 点击立即刷新";
    }

    static String formatShortTimestamp(long epochMs) {
        if (epochMs <= 1L) return "";
        try {
            return new java.text.SimpleDateFormat("MM-dd HH:mm", java.util.Locale.ROOT)
                    .format(new java.util.Date(epochMs));
        } catch (Throwable ignored) {
            return "";
        }
    }

    /**
     * Checks imported HTTP(S) subscriptions daily (every 24h) or on explicit manual request,
     * refreshes stale configs atomically without interrupting active video playback, and preserves
     * user site edits and multi-source groups.
     */
    static void runDailyAutoUpdateIfNeeded(final MainActivity a, final boolean force) {
        if (a == null
                || a.privateMode
                || a.prefs == null
                || a.configStore == null
                || a.isFinishing()
                || a.isDestroyed()) {
            return;
        }
        if (!force && !a.prefs.getBoolean(Prefs.SUBSCRIPTION_AUTO_UPDATE, true)) {
            return;
        }
        final long now = System.currentTimeMillis();
        if (!force) {
            long lastGlobal = a.prefs.getLong(Prefs.SUBSCRIPTION_LAST_AUTO_UPDATE, 0L);
            if (lastGlobal > 0L && !SubscriptionManager.isDueForDailyUpdate(lastGlobal, now)) {
                return;
            }
        }
        if (!AUTO_UPDATE_RUNNING.compareAndSet(false, true)) {
            if (force) a.toast("正在刷新订阅源，请稍候…");
            return;
        }
        if (force) {
            a.toast("正在检查并更新全部订阅源…");
        }
        final String snapshotOrigin = a.configOrigin == null ? "" : a.configOrigin.trim();
        final String snapshotRaw = a.config != null && a.config.raw != null ? a.config.raw : "";
        final Cms.Config snapshotConfig = a.config;
        final boolean snapshotPrivate = a.privateMode;
        final int snapshotEpoch = a.engineEpoch;
        final long snapshotWriteSeq = a.configStore.latestWriteSeq();
        final long snapshotImportSeq = a.configImportSeq.get();
        final ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
        a.worker.execute(
                () -> {
                    try {
                        final SubscriptionManager.RefreshSummary summary =
                                SubscriptionManager.refreshDueSubscriptions(
                                        library,
                                        snapshotOrigin,
                                        snapshotRaw,
                                        now,
                                        force,
                                        url -> fetchImport(a, url));
                        String stamp = formatShortTimestamp(now);
                        String statusText;
                        if (summary.checkedCount == 0) {
                            statusText = stamp + " · 暂无需要更新的在线订阅";
                        } else if (summary.updatedCount > 0) {
                            statusText =
                                    stamp
                                            + " · 已更新 "
                                            + summary.updatedCount
                                            + "/"
                                            + summary.checkedCount
                                            + " 个订阅";
                        } else if (summary.failedCount == summary.checkedCount) {
                            statusText = stamp + " · 检查失败（请检查网络）";
                        } else {
                            statusText = stamp + " · 已检查 " + summary.checkedCount + " 个订阅，均为最新";
                        }
                        final String finalStatusText = statusText;
                        final boolean recordLastUpdate =
                                summary.checkedCount == 0
                                        || summary.failedCount < summary.checkedCount;

                        if (summary.activeChanged && !summary.updatedActiveRaw.isEmpty()) {
                            final String targetOrigin =
                                    summary.updatedActiveOrigin == null
                                            ? ""
                                            : summary.updatedActiveOrigin.trim();
                            final Cms.Config fresh =
                                    Cms.parseConfig(summary.updatedActiveRaw, targetOrigin);
                            final String failStatusText = stamp + " · 保存失败，原配置已保留";
                            a.ui.post(
                                    () -> {
                                        if (a.isFinishing()
                                                || a.isDestroyed()
                                                || a.switchingPrivacy
                                                || a.privateMode != snapshotPrivate) {
                                            return;
                                        }
                                        String liveOrigin =
                                                a.configOrigin == null ? "" : a.configOrigin.trim();
                                        boolean stillSameActive =
                                                a.configStore.latestWriteSeq() == snapshotWriteSeq
                                                        && a.configImportSeq.get()
                                                                == snapshotImportSeq
                                                        && a.config == snapshotConfig
                                                        && a.engineEpoch == snapshotEpoch
                                                        && snapshotOrigin.equals(liveOrigin);
                                        if (!stillSameActive) {
                                            AppLog.i(
                                                    "SourceController",
                                                    "Discarding stale subscription auto-update for "
                                                            + snapshotOrigin);
                                            return;
                                        }
                                        SourcePicker.applyEdits(a, fresh, targetOrigin);
                                        String currentKey =
                                                a.prefs.getString(Prefs.SELECTED_SITE, "");
                                        boolean hasSelected = false;
                                        Cms.Site firstAvailable = null;
                                        for (Cms.Site s : fresh.sites) {
                                            if (available(a, fresh, s)) {
                                                if (firstAvailable == null) firstAvailable = s;
                                                if (s.key.equals(currentKey)) hasSelected = true;
                                            }
                                        }
                                        final String nextSelectedSite =
                                                !hasSelected && firstAvailable != null
                                                        ? firstAvailable.key
                                                        : (hasSelected ? currentKey : null);
                                        ConfigStore.PointerSnapshot nextPointers =
                                                new ConfigStore.PointerSnapshot(
                                                        targetOrigin,
                                                        nextSelectedSite,
                                                        new SavedState(fresh, targetOrigin));
                                        ConfigStore.CommitResult commit =
                                                a.configStore.saveIfExpectedSeq(
                                                        snapshotWriteSeq,
                                                        fresh.raw,
                                                        nextPointers,
                                                        pointerStoreFor(a),
                                                        (seq, committed) ->
                                                                a.ui.post(
                                                                        () -> {
                                                                            if (a.isFinishing()
                                                                                    || a
                                                                                            .isDestroyed()
                                                                                    || a.switchingPrivacy
                                                                                    || a.privateMode
                                                                                            != snapshotPrivate
                                                                                    || a.configStore
                                                                                                    .latestWriteSeq()
                                                                                            != seq) {
                                                                                return;
                                                                            }
                                                                            if (recordLastUpdate) {
                                                                                a.prefs
                                                                                        .edit()
                                                                                        .putLong(
                                                                                                Prefs
                                                                                                        .SUBSCRIPTION_LAST_AUTO_UPDATE,
                                                                                                now)
                                                                                        .putString(
                                                                                                Prefs
                                                                                                        .SUBSCRIPTION_LAST_AUTO_STATUS,
                                                                                                finalStatusText)
                                                                                        .apply();
                                                                            } else {
                                                                                a.prefs
                                                                                        .edit()
                                                                                        .putString(
                                                                                                Prefs
                                                                                                        .SUBSCRIPTION_LAST_AUTO_STATUS,
                                                                                                finalStatusText)
                                                                                        .apply();
                                                                            }
                                                                            boolean playingNow =
                                                                                    a.player != null
                                                                                            || a.inlinePlayer
                                                                                                    != null
                                                                                            || (a.current
                                                                                                            != null
                                                                                                    && a.current
                                                                                                            .player);
                                                                            if (!playingNow) {
                                                                                closeEngines(a);
                                                                                a.config = fresh;
                                                                                a.configOrigin =
                                                                                        targetOrigin;
                                                                                if (a.current
                                                                                                != null
                                                                                        && a.current
                                                                                                .home) {
                                                                                    a.refresh();
                                                                                }
                                                                                a.toast(
                                                                                        "已自动更新 "
                                                                                                + summary.updatedCount
                                                                                                + " 个订阅源");
                                                                            } else {
                                                                                AppLog.i(
                                                                                        "SourceController",
                                                                                        "Daily subscription update saved; deferring live reload during playback");
                                                                            }
                                                                        }),
                                                        (seq, error, rolledBackTo) -> {
                                                            AppLog.w(
                                                                    "SourceController",
                                                                    "Sequenced auto-update write failed",
                                                                    error);
                                                            a.ui.post(
                                                                    () -> {
                                                                        if (a.isFinishing()
                                                                                || a.isDestroyed()
                                                                                || a.switchingPrivacy
                                                                                || a.privateMode
                                                                                        != snapshotPrivate
                                                                                || a.configStore
                                                                                                .latestWriteSeq()
                                                                                        != seq) {
                                                                            return;
                                                                        }
                                                                        a.prefs
                                                                                .edit()
                                                                                .putString(
                                                                                        Prefs
                                                                                                .SUBSCRIPTION_LAST_AUTO_STATUS,
                                                                                        failStatusText)
                                                                                .apply();
                                                                        if (force) {
                                                                            a.toast(
                                                                                    "订阅保存失败，原配置已保留："
                                                                                            + a
                                                                                                    .message(
                                                                                                            error));
                                                                        }
                                                                    });
                                                        });
                                        if (!commit.accepted) {
                                            AppLog.i(
                                                    "SourceController",
                                                    "Skipped stale auto-update commit (writeSeq advanced)");
                                        }
                                    });
                        } else {
                            a.ui.post(
                                    () -> {
                                        if (a.isFinishing()
                                                || a.isDestroyed()
                                                || a.switchingPrivacy
                                                || a.privateMode != snapshotPrivate) {
                                            return;
                                        }
                                        if (recordLastUpdate) {
                                            a.prefs
                                                    .edit()
                                                    .putLong(
                                                            Prefs.SUBSCRIPTION_LAST_AUTO_UPDATE,
                                                            now)
                                                    .putString(
                                                            Prefs.SUBSCRIPTION_LAST_AUTO_STATUS,
                                                            finalStatusText)
                                                    .apply();
                                        } else {
                                            a.prefs
                                                    .edit()
                                                    .putString(
                                                            Prefs.SUBSCRIPTION_LAST_AUTO_STATUS,
                                                            finalStatusText)
                                                    .apply();
                                        }
                                        if (force) {
                                            final String msg =
                                                    summary.checkedCount == 0
                                                            ? "当前没有可在线刷新的 HTTP 订阅源"
                                                            : summary.updatedCount > 0
                                                                    ? ("已更新 "
                                                                            + summary.updatedCount
                                                                            + " 个订阅源")
                                                                    : summary.failedCount
                                                                                    == summary.checkedCount
                                                                            ? "订阅刷新失败，原配置已保留"
                                                                            : "全部订阅源已是最新（共检查 "
                                                                                    + summary.checkedCount
                                                                                    + " 个）";
                                            a.toast(msg);
                                            if (a.current != null && !a.current.player) {
                                                a.refresh();
                                            }
                                        }
                                    });
                        }
                    } catch (Throwable err) {
                        AppLog.w("SourceController", "Subscription auto-update failed", err);
                        if (force) {
                            a.ui.post(
                                    () -> {
                                        if (!a.isFinishing()) {
                                            a.toast("订阅刷新失败：" + a.message(err));
                                        }
                                    });
                        }
                    } finally {
                        AUTO_UPDATE_RUNNING.set(false);
                    }
                });
    }

    static void onActivityResult(MainActivity a, int request, int result, Intent data) {
        if (request == UpdateScreen.INSTALL) {
            UpdateScreen.result(a);
            return;
        }
        if (request >= 44 && request <= 46) {
            if (result == Activity.RESULT_OK && data != null && data.getData() != null)
                SettingsScreen.result(a, request, data.getData());
            return;
        }
        if (request == 43
                && result == Activity.RESULT_OK
                && data != null
                && data.getData() != null) {
            final PlaybackControls controls = a.playbackControls;
            if (controls != null) {
                Uri file = data.getData();
                a.worker.execute(
                        () -> {
                            try (InputStream in = a.getContentResolver().openInputStream(file)) {
                                String text = Cms.read(in, 8 * 1024 * 1024);
                                a.ui.post(
                                        () -> {
                                            if (controls == a.playbackControls) {
                                                controls.loadLocalDanmakuText(text);
                                            }
                                        });
                            } catch (Exception error) {
                                AppLog.w("SourceController", "load danmaku file failed", error);
                                a.ui.post(() -> a.notice("弹幕文件无法读取。"));
                            }
                        });
            }
            return;
        }
        if (request == 42
                && result == Activity.RESULT_OK
                && data != null
                && data.getData() != null) {
            Uri subtitle = data.getData();
            if (a.player != null && a.prepared) {
                String name = "外挂字幕";
                try (android.database.Cursor cursor =
                        a.getContentResolver()
                                .query(
                                        subtitle,
                                        new String[] {
                                            android.provider.OpenableColumns.DISPLAY_NAME
                                        },
                                        null,
                                        null,
                                        null)) {
                    if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
                } catch (Exception ignored) {
                }
                try {
                    a.player.addExternalSubtitle(
                            subtitle, name, MediaOptions.subtitleMime(name, ""));
                    a.toast("已导入字幕");
                } catch (Exception error) {
                    AppLog.w("SourceController", "load subtitle file failed", error);
                    a.notice("字幕无法读取，请选择 SRT、VTT、ASS 或 TTML 文件。");
                }
            }
            return;
        }
        if ((request == 41 || request == 47) && result == Activity.RESULT_OK && data != null) {
            java.util.List<Uri> picked = new java.util.ArrayList<>();
            android.content.ClipData clip = data.getClipData();
            if (clip != null && clip.getItemCount() > 0) {
                for (int i = 0; i < clip.getItemCount(); i++) {
                    Uri u = clip.getItemAt(i).getUri();
                    if (u != null && !picked.contains(u)) picked.add(u);
                }
            } else if (data.getData() != null) {
                picked.add(data.getData());
            }
            if (!picked.isEmpty()) {
                boolean preferLive = request == 47;
                if (!a.isTvDevice()) {
                    showLocalFileNamingSheet(a, picked, preferLive);
                } else if (picked.size() == 1) {
                    importLocalUri(a, picked.get(0), preferLive);
                } else {
                    importLocalUrisWithNames(a, picked, null, preferLive);
                }
            }
        }
    }

    static void pickLiveSource(MainActivity a) {
        pickDocument(a, 47, "这台设备没有文件选择器，请使用网址或剪贴板导入直播源。");
    }

    static void upsertCustomLiveSource(MainActivity a, String name, String url) {
        if (a == null || a.prefs == null || url == null || url.trim().isEmpty()) return;
        java.util.List<LiveQualityPolicy.CustomLiveSource> list =
                LiveQualityPolicy.parseCustomSources(
                        a.prefs.getString(Prefs.LIVE_SOURCES_JSON, ""),
                        a.prefs.getString(Prefs.LIVE_URL, ""),
                        a.prefs.getString(Prefs.LIVE_NAME, ""));
        String cleanUrl = url.trim();
        String cleanName = name == null || name.trim().isEmpty() ? "自定义直播源" : name.trim();
        java.util.List<LiveQualityPolicy.CustomLiveSource> updated = new java.util.ArrayList<>();
        updated.add(new LiveQualityPolicy.CustomLiveSource(cleanName, cleanUrl));
        for (LiveQualityPolicy.CustomLiveSource item : list) {
            if (!item.url.equals(cleanUrl) && updated.size() < 16) {
                updated.add(item);
            }
        }
        a.prefs
                .edit()
                .putString(Prefs.LIVE_SOURCES_JSON, LiveQualityPolicy.encodeCustomSources(updated))
                .putString(Prefs.LIVE_URL, updated.get(0).url)
                .putString(Prefs.LIVE_NAME, updated.get(0).name)
                .apply();
        LiveController.clearCatalogCache();
    }

    static void showUdpxyDialog(MainActivity a) {
        final boolean tv = a.isTvDevice();
        final MobileTheme.Palette p = tv ? null : MobileTheme.of(a);
        LinearLayout panel = a.vertical();
        panel.setPadding(a.dp(tv ? 4 : 2), a.dp(6), a.dp(tv ? 4 : 2), a.dp(4));
        TextView tip =
                a.text(
                        "填写路由器或 NAS 上的 udpxy / rtp2httpd 单播代理根地址后，列表中 rtp:// 与 udp:// 运营商高清组播源将自动转为 HTTP 单播播放：",
                        13,
                        tv ? MainActivity.MUTED : p.textSecondary);
        if (!tv) tip.setLineSpacing(a.dp(3), 1f);
        panel.addView(tip);
        a.gap(panel, 10);
        final android.widget.EditText input = new android.widget.EditText(a);
        input.setSingleLine(true);
        input.setHint("例如 http://…:4022（路由器局域网地址:端口）");
        input.setHintTextColor(tv ? 0xff6b7280 : p.textTertiary);
        input.setTextColor(tv ? MainActivity.WHITE : p.textPrimary);
        input.setTextSize(14);
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        input.setBackground(tv ? a.bg(0xff1e2623, 12) : MobileTheme.subtleBg(a, 12));
        String current = a.prefs.getString(Prefs.LIVE_UDPXY_URL, "");
        if (!current.isEmpty()) {
            input.setText(current);
            input.setSelection(current.length());
        }
        panel.addView(
                tv ? TvQrInputHelper.wrap(a, input, "组播网关地址") : input,
                new LinearLayout.LayoutParams(-1, -2));

        if (!tv) {
            final MobileBottomSheet.SheetHandle[] hRef = new MobileBottomSheet.SheetHandle[1];
            a.gap(panel, 14);
            panel.addView(
                    liveDialogAction(
                            a,
                            0,
                            "保存网关",
                            true,
                            () -> {
                                String raw = input.getText().toString().trim();
                                try {
                                    String norm = LiveQualityPolicy.normalizeUdpxyBase(raw);
                                    a.prefs.edit().putString(Prefs.LIVE_UDPXY_URL, norm).apply();
                                    LiveController.clearCatalogCache();
                                    if (hRef[0] != null) hRef[0].dismiss();
                                    a.toast(norm.isEmpty() ? "已关闭 udpxy 组播重写" : "已保存组播网关：" + norm);
                                    MobileShell.show(a);
                                } catch (Exception ex) {
                                    a.toast(a.message(ex));
                                }
                            }),
                    new LinearLayout.LayoutParams(-1, a.dp(44)));
            if (!current.isEmpty()) {
                a.gap(panel, 8);
                panel.addView(
                        liveDialogAction(
                                a,
                                0,
                                "清除网关",
                                false,
                                () -> {
                                    a.prefs.edit().remove(Prefs.LIVE_UDPXY_URL).apply();
                                    LiveController.clearCatalogCache();
                                    if (hRef[0] != null) hRef[0].dismiss();
                                    a.toast("已清除 udpxy 组播网关");
                                    MobileShell.show(a);
                                }),
                        new LinearLayout.LayoutParams(-1, a.dp(42)));
            }
            hRef[0] =
                    MobileBottomSheet.showHandle(
                            a,
                            "组播转单播网关 (udpxy)",
                            "支持 udpxy / rtp2httpd 单播代理",
                            null,
                            null,
                            panel,
                            true);
            return;
        }

        AppDialog.Builder builder =
                new AppDialog.Builder(a)
                        .setTitle("组播转单播网关 (udpxy)")
                        .setView(panel)
                        .setNegativeButton("取消", null)
                        .setPositiveButton(
                                "保存",
                                (d, w) -> {
                                    String raw = input.getText().toString().trim();
                                    try {
                                        String norm = LiveQualityPolicy.normalizeUdpxyBase(raw);
                                        a.prefs
                                                .edit()
                                                .putString(Prefs.LIVE_UDPXY_URL, norm)
                                                .apply();
                                        LiveController.clearCatalogCache();
                                        a.toast(
                                                norm.isEmpty()
                                                        ? "已关闭 udpxy 组播重写"
                                                        : "已保存组播网关：" + norm);
                                        if (!a.isTvDevice()) MobileShell.show(a);
                                        else a.refresh();
                                    } catch (Exception ex) {
                                        a.toast(a.message(ex));
                                    }
                                });
        if (!current.isEmpty()) {
            builder.setNeutralButton(
                    "清除网关",
                    (d, w) -> {
                        a.prefs.edit().remove(Prefs.LIVE_UDPXY_URL).apply();
                        LiveController.clearCatalogCache();
                        a.toast("已清除 udpxy 组播网关");
                        if (!a.isTvDevice()) MobileShell.show(a);
                        else a.refresh();
                    });
        }
        builder.show();
    }

    static void showEpgDialog(MainActivity a) {
        final boolean tv = a.isTvDevice();
        final MobileTheme.Palette p = tv ? null : MobileTheme.of(a);
        LinearLayout panel = a.vertical();
        panel.setPadding(a.dp(tv ? 4 : 2), a.dp(6), a.dp(tv ? 4 : 2), a.dp(4));
        TextView tip =
                a.text(
                        "填写自定义 XMLTV 节目单地址（支持 .xml 与 .xml.gz，留空则自动读取 M3U 头部声明的 x-tvg-url）：",
                        13,
                        tv ? MainActivity.MUTED : p.textSecondary);
        if (!tv) tip.setLineSpacing(a.dp(3), 1f);
        panel.addView(tip);
        a.gap(panel, 10);
        final android.widget.EditText input = new android.widget.EditText(a);
        input.setSingleLine(true);
        input.setHint("例如 https://…/epg.xml.gz");
        input.setHintTextColor(tv ? 0xff6b7280 : p.textTertiary);
        input.setTextColor(tv ? MainActivity.WHITE : p.textPrimary);
        input.setTextSize(14);
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        input.setBackground(tv ? a.bg(0xff1e2623, 12) : MobileTheme.subtleBg(a, 12));
        String current = a.prefs.getString(Prefs.LIVE_EPG_URL, "");
        if (!current.isEmpty()) {
            input.setText(current);
            input.setSelection(current.length());
        }
        panel.addView(
                tv ? TvQrInputHelper.wrap(a, input, "EPG 节目单地址") : input,
                new LinearLayout.LayoutParams(-1, -2));

        if (!tv) {
            final MobileBottomSheet.SheetHandle[] hRef = new MobileBottomSheet.SheetHandle[1];
            a.gap(panel, 14);
            panel.addView(
                    liveDialogAction(
                            a,
                            0,
                            "保存节目单",
                            true,
                            () -> {
                                String raw = input.getText().toString().trim();
                                if (raw.isEmpty()) {
                                    a.prefs.edit().remove(Prefs.LIVE_EPG_URL).apply();
                                    LiveController.clearCatalogCache();
                                    a.toast("已恢复使用列表自带 EPG");
                                } else if (!Cms.isHttp(raw)) {
                                    a.toast("请输入有效的 HTTP(S) XMLTV 地址");
                                    return;
                                } else {
                                    try {
                                        String norm = Cms.normalizeHttp(raw);
                                        a.prefs.edit().putString(Prefs.LIVE_EPG_URL, norm).apply();
                                        LiveController.clearCatalogCache();
                                        a.toast("已保存 EPG 节目单地址");
                                    } catch (Exception ex) {
                                        a.toast(a.message(ex));
                                        return;
                                    }
                                }
                                if (hRef[0] != null) hRef[0].dismiss();
                                MobileShell.show(a);
                            }),
                    new LinearLayout.LayoutParams(-1, a.dp(44)));
            if (!current.isEmpty()) {
                a.gap(panel, 8);
                panel.addView(
                        liveDialogAction(
                                a,
                                0,
                                "清除自定义 EPG",
                                false,
                                () -> {
                                    a.prefs.edit().remove(Prefs.LIVE_EPG_URL).apply();
                                    LiveController.clearCatalogCache();
                                    if (hRef[0] != null) hRef[0].dismiss();
                                    a.toast("已清除自定义 EPG");
                                    MobileShell.show(a);
                                }),
                        new LinearLayout.LayoutParams(-1, a.dp(42)));
            }
            hRef[0] =
                    MobileBottomSheet.showHandle(
                            a, "自定义 XMLTV 节目单 (EPG)", "支持 .xml 与 .xml.gz", null, null, panel, true);
            return;
        }

        AppDialog.Builder builder =
                new AppDialog.Builder(a)
                        .setTitle("自定义 XMLTV 节目单 (EPG)")
                        .setView(panel)
                        .setNegativeButton("取消", null)
                        .setPositiveButton(
                                "保存",
                                (d, w) -> {
                                    String raw = input.getText().toString().trim();
                                    if (raw.isEmpty()) {
                                        a.prefs.edit().remove(Prefs.LIVE_EPG_URL).apply();
                                        LiveController.clearCatalogCache();
                                        a.toast("已恢复使用列表自带 EPG");
                                    } else if (!Cms.isHttp(raw)) {
                                        a.toast("请输入有效的 HTTP(S) XMLTV 地址");
                                        return;
                                    } else {
                                        try {
                                            String norm = Cms.normalizeHttp(raw);
                                            a.prefs
                                                    .edit()
                                                    .putString(Prefs.LIVE_EPG_URL, norm)
                                                    .apply();
                                            LiveController.clearCatalogCache();
                                            a.toast("已保存 EPG 节目单地址");
                                        } catch (Exception ex) {
                                            a.toast(a.message(ex));
                                            return;
                                        }
                                    }
                                    if (!a.isTvDevice()) MobileShell.show(a);
                                    else a.refresh();
                                });
        if (!current.isEmpty()) {
            builder.setNeutralButton(
                    "清除",
                    (d, w) -> {
                        a.prefs.edit().remove(Prefs.LIVE_EPG_URL).apply();
                        LiveController.clearCatalogCache();
                        a.toast("已清除自定义 EPG");
                        if (!a.isTvDevice()) MobileShell.show(a);
                        else a.refresh();
                    });
        }
        builder.show();
    }

    private static android.view.View liveDialogAction(
            MainActivity a, int iconId, String label, boolean primary, Runnable onClick) {
        if (a.isTvDevice()) {
            android.widget.Button b = a.navButton(label, null, onClick);
            b.setGravity(android.view.Gravity.CENTER);
            return b;
        }
        MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout row = a.row();
        row.setGravity(android.view.Gravity.CENTER);
        row.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
        row.setBackground(primary ? a.bg(p.accent, 14) : MobileTheme.subtleBg(a, 14));
        if (iconId > 0) {
            MobileIcons.IconView ic =
                    MobileIcons.create(a, iconId, 16f, primary ? p.accentOnFill : p.textPrimary);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(a.dp(16), a.dp(16));
            ilp.rightMargin = a.dp(8);
            row.addView(ic, ilp);
        }
        TextView btn = a.text(label, 13.5f, primary ? p.accentOnFill : p.textPrimary);
        btn.setTypeface(null, android.graphics.Typeface.BOLD);
        btn.setSingleLine(true);
        btn.setEllipsize(android.text.TextUtils.TruncateAt.END);
        row.addView(btn, new LinearLayout.LayoutParams(-2, -2));
        MobileMotion.bindPress(row, 0.96f);
        row.setOnClickListener(v -> onClick.run());
        return row;
    }

    static void showLiveImportDialog(MainActivity a) {
        final boolean tv = a.isTvDevice();
        final MobileTheme.Palette p = tv ? null : MobileTheme.of(a);
        LinearLayout panel = a.vertical();
        panel.setPadding(a.dp(tv ? 4 : 2), a.dp(6), a.dp(tv ? 4 : 2), a.dp(4));

        java.util.List<LiveQualityPolicy.CustomLiveSource> savedList =
                LiveQualityPolicy.parseCustomSources(
                        a.prefs.getString(Prefs.LIVE_SOURCES_JSON, ""),
                        a.prefs.getString(Prefs.LIVE_URL, ""),
                        a.prefs.getString(Prefs.LIVE_NAME, ""));
        TextView tip =
                a.text(
                        tv
                                ? "支持叠加导入多份 M3U / TXT (#genre#) / JSON 直播源；点击右侧二维码图标，手机扫码即可输入网址或直接上传文件："
                                : "支持叠加导入多份 M3U / TXT (#genre#) / JSON 高清直播源（如 IPv6 源、组播源），同名频道将自动合并优选：",
                        13,
                        tv ? MainActivity.MUTED : p.textSecondary);
        if (!tv) tip.setLineSpacing(a.dp(3), 1f);
        panel.addView(tip);
        if (!savedList.isEmpty()) {
            a.gap(panel, 6);
            StringBuilder summary =
                    new StringBuilder("已添加自定义源（").append(savedList.size()).append("）：");
            for (int i = 0; i < Math.min(3, savedList.size()); i++) {
                if (i > 0) summary.append(" · ");
                summary.append(savedList.get(i).name);
            }
            if (savedList.size() > 3) summary.append(" …");
            panel.addView(a.text(summary.toString(), 12, tv ? 0xff60a5fa : p.accent));
        }
        a.gap(panel, 10);

        final AppDialog[] holder = new AppDialog[1];
        final MobileBottomSheet.SheetHandle[] sheetHolder = new MobileBottomSheet.SheetHandle[1];
        final Runnable dismissSelf =
                () -> {
                    if (holder[0] != null) holder[0].dismiss();
                    if (sheetHolder[0] != null) sheetHolder[0].dismiss();
                };
        final android.widget.EditText input = new android.widget.EditText(a);
        input.setHint("https://…/ipv6.m3u 或 #EXTM3U…（添加新直播源）");
        input.setHintTextColor(tv ? 0xff6b7280 : p.textTertiary);
        input.setTextColor(tv ? MainActivity.WHITE : p.textPrimary);
        input.setTextSize(14);
        input.setMaxLines(4);
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        input.setBackground(tv ? a.bg(0xff1e2623, 12) : MobileTheme.subtleBg(a, 12));
        panel.addView(
                tv
                        ? TvQrInputHelper.wrapWithFileUpload(
                                a,
                                input,
                                "直播源网址或文件",
                                true,
                                ".txt,.json,.m3u,.m3u8",
                                "支持选择手机本地 TXT / JSON / M3U / M3U8 直播源文件直接导入电视（最大 8MB）",
                                (fileName, data) -> importLiveFileBytesSync(a, fileName, data),
                                dismissSelf)
                        : input,
                new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 12);

        if (!tv) {
            panel.addView(
                    liveDialogAction(
                            a,
                            0,
                            "添加输入内容",
                            true,
                            () -> {
                                String raw = input.getText().toString().trim();
                                if (raw.isEmpty()) {
                                    a.toast("请输入直播源网址或内容");
                                    return;
                                }
                                dismissSelf.run();
                                importLiveTextOrUrl(a, raw);
                            }),
                    new LinearLayout.LayoutParams(-1, a.dp(44)));
            a.gap(panel, 8);
            panel.addView(
                    liveDialogAction(
                            a,
                            MobileIcons.IC_CLIPBOARD,
                            "从剪贴板一键粘贴添加直播源",
                            false,
                            () -> {
                                dismissSelf.run();
                                android.content.ClipboardManager cm =
                                        (android.content.ClipboardManager)
                                                a.getSystemService(
                                                        android.content.Context.CLIPBOARD_SERVICE);
                                String clipText = "";
                                if (cm != null
                                        && cm.hasPrimaryClip()
                                        && cm.getPrimaryClip() != null) {
                                    android.content.ClipData clip = cm.getPrimaryClip();
                                    if (clip.getItemCount() > 0
                                            && clip.getItemAt(0).getText() != null) {
                                        clipText = clip.getItemAt(0).getText().toString().trim();
                                    }
                                }
                                if (clipText.isEmpty()) {
                                    a.toast("剪贴板为空，请先复制直播源网址或内容");
                                    return;
                                }
                                importLiveTextOrUrl(a, clipText);
                            }),
                    new LinearLayout.LayoutParams(-1, a.dp(42)));
            a.gap(panel, 8);
        }

        panel.addView(
                liveDialogAction(
                        a,
                        MobileIcons.IC_FOLDER,
                        "选择本地直播源文件 (TXT / M3U / JSON)",
                        false,
                        () -> {
                            dismissSelf.run();
                            pickLiveSource(a);
                        }),
                new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 8);

        String udpxyCur = a.prefs.getString(Prefs.LIVE_UDPXY_URL, "");
        panel.addView(
                liveDialogAction(
                        a,
                        MobileIcons.IC_LINK,
                        udpxyCur.isEmpty() ? "配置路由器 udpxy 组播转单播网关" : "udpxy 网关：" + udpxyCur,
                        false,
                        () -> {
                            dismissSelf.run();
                            showUdpxyDialog(a);
                        }),
                new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 8);

        String epgCur = a.prefs.getString(Prefs.LIVE_EPG_URL, "");
        panel.addView(
                liveDialogAction(
                        a,
                        MobileIcons.IC_TIMER,
                        epgCur.isEmpty() ? "配置自定义 XMLTV 节目单 (EPG)" : "自定义 EPG：已配置",
                        false,
                        () -> {
                            dismissSelf.run();
                            showEpgDialog(a);
                        }),
                new LinearLayout.LayoutParams(-1, -2));

        if (!tv) {
            if (!savedList.isEmpty()) {
                a.gap(panel, 8);
                panel.addView(
                        liveDialogAction(
                                a,
                                MobileIcons.IC_TRASH,
                                "管理 / 移除已添加源 (" + savedList.size() + ")",
                                false,
                                () -> {
                                    dismissSelf.run();
                                    showManageCustomLiveSourcesDialog(a, savedList);
                                }),
                        new LinearLayout.LayoutParams(-1, a.dp(42)));
            }
            sheetHolder[0] =
                    MobileBottomSheet.showHandle(
                            a, "导入或管理直播源", "支持 M3U / TXT / JSON 叠加导入", null, null, panel, true);
            return;
        }

        AppDialog.Builder builder =
                new AppDialog.Builder(a)
                        .setTitle("导入或管理直播源")
                        .setView(panel)
                        .setNegativeButton("取消", null)
                        .setPositiveButton(
                                "添加输入内容",
                                (d, w) -> {
                                    String raw = input.getText().toString().trim();
                                    if (raw.isEmpty()) {
                                        a.toast("请输入直播源网址或内容");
                                        return;
                                    }
                                    importLiveTextOrUrl(a, raw);
                                });
        if (!savedList.isEmpty()) {
            builder.setNeutralButton(
                    "管理/移除 (" + savedList.size() + ")",
                    (d, w) -> showManageCustomLiveSourcesDialog(a, savedList));
        }
        holder[0] = builder.create();
        holder[0].show();
    }

    private static void showManageCustomLiveSourcesDialog(
            MainActivity a, java.util.List<LiveQualityPolicy.CustomLiveSource> savedList) {
        String[] labels = new String[savedList.size() + 1];
        for (int i = 0; i < savedList.size(); i++) {
            labels[i] = "移除 · " + savedList.get(i).name;
        }
        labels[savedList.size()] = "清空全部自定义直播源";
        PlayerBubble.IntAction onPick =
                idx -> {
                    if (idx == savedList.size()) {
                        a.prefs
                                .edit()
                                .remove(Prefs.LIVE_SOURCES_JSON)
                                .remove(Prefs.LIVE_URL)
                                .remove(Prefs.LIVE_NAME)
                                .apply();
                        LiveController.clearCatalogCache();
                        a.toast("已清空自定义直播源");
                    } else if (idx >= 0 && idx < savedList.size()) {
                        java.util.List<LiveQualityPolicy.CustomLiveSource> next =
                                new java.util.ArrayList<>(savedList);
                        LiveQualityPolicy.CustomLiveSource removed = next.remove(idx);
                        android.content.SharedPreferences.Editor ed = a.prefs.edit();
                        if (next.isEmpty()) {
                            ed.remove(Prefs.LIVE_SOURCES_JSON)
                                    .remove(Prefs.LIVE_URL)
                                    .remove(Prefs.LIVE_NAME);
                        } else {
                            ed.putString(
                                            Prefs.LIVE_SOURCES_JSON,
                                            LiveQualityPolicy.encodeCustomSources(next))
                                    .putString(Prefs.LIVE_URL, next.get(0).url)
                                    .putString(Prefs.LIVE_NAME, next.get(0).name);
                        }
                        ed.apply();
                        LiveController.clearCatalogCache();
                        a.toast("已移除：" + removed.name);
                    }
                    if (!a.isTvDevice()) MobileShell.show(a);
                    else a.refresh();
                };
        if (!a.isTvDevice()) {
            MobileBottomSheet.showPicker(a, "管理已添加的直播源", "点击即可移除对应自定义直播源", labels, -1, onPick);
            return;
        }
        new AppDialog.Builder(a)
                .setTitle("管理已添加的直播源")
                .setItems(labels, (d, idx) -> onPick.accept(idx))
                .setNegativeButton("返回", null)
                .show();
    }

    static String stripFileExtension(String fileName) {
        String safe = RemoteInputServer.sanitizeFileName(fileName);
        int dot = safe.lastIndexOf('.');
        String base = dot > 0 ? safe.substring(0, dot).trim() : safe.trim();
        return base.isEmpty() ? "本地直播" : base;
    }

    /**
     * Parses, validates, persists, and activates a live source file uploaded from a phone (supports
     * M3U / M3U8, TXT {@code #genre#}, JSON channel lists, TVBox {@code lives} JSON manifests, and
     * single-URL TXT files, with automatic UTF-8/GBK decoding).
     */
    static String importLiveFileBytesSync(MainActivity a, String fileName, byte[] rawBytes)
            throws Exception {
        if (rawBytes == null || rawBytes.length == 0) {
            throw new IllegalArgumentException("上传的文件为空");
        }
        if (rawBytes.length > LiveCatalog.MAX_BYTES) {
            throw new IllegalArgumentException("文件超过 8MB 大小限制");
        }
        String safeName = RemoteInputServer.sanitizeFileName(fileName);
        String baseName = stripFileExtension(safeName);
        String text = Cms.document(rawBytes);
        String trimmed = text == null ? "" : text.trim();
        if (trimmed.isEmpty()) {
            throw new IllegalArgumentException("文件内容为空或无法识别编码");
        }

        // 1. Single HTTP(S) live URL stored inside a .txt file
        if (!trimmed.contains("\n") && Cms.isHttp(trimmed)) {
            String norm = Cms.normalizeHttp(trimmed);
            LiveCatalog.Source src = new LiveCatalog.Source();
            src.name = baseName;
            src.url = norm;
            src.origin = norm;
            src.headers.put("User-Agent", Cms.USER_AGENT);
            LiveCatalog.Catalog cat = LiveCatalog.load(src);
            int count = cat.channelCount();
            if (count <= 0) {
                throw new IllegalArgumentException("网址中未解析到有效直播频道");
            }
            final String savedName = baseName + " (" + count + "台)";
            final String savedUrl = norm;
            a.ui.post(
                    () -> {
                        upsertCustomLiveSource(a, savedName, savedUrl);
                        a.toast("已导入 " + safeName + "（共 " + count + " 个频道）");
                        if (!a.isTvDevice()) MobileShell.show(a);
                        else a.refresh();
                    });
            return "已导入 " + safeName + "（共 " + count + " 个频道）";
        }

        // 2. Direct M3U / M3U8 / TXT (#genre#) / channel-list JSON
        Exception parseErr = null;
        try {
            LiveCatalog.Catalog cat = LiveCatalog.parse(trimmed, "", null);
            int count = cat.channelCount();
            if (count > 0) {
                String suffix = LiveQualityPolicy.metricKey(trimmed);
                if (suffix.length() > 8) suffix = suffix.substring(0, 8);
                java.io.File liveFile =
                        new java.io.File(a.getFilesDir(), "custom_live_" + suffix + ".txt");
                try (java.io.OutputStream out = new java.io.FileOutputStream(liveFile)) {
                    out.write(trimmed.getBytes("UTF-8"));
                }
                final String savedUrl = Cms.fileUri(liveFile);
                final String savedName = baseName + " (" + count + "台)";
                a.ui.post(
                        () -> {
                            upsertCustomLiveSource(a, savedName, savedUrl);
                            a.toast("已导入 " + safeName + "（共 " + count + " 个频道）");
                            if (!a.isTvDevice()) MobileShell.show(a);
                            else a.refresh();
                        });
                return "已导入 " + safeName + "（共 " + count + " 个频道）";
            }
        } catch (Exception e) {
            parseErr = e;
        }

        // 3. TVBox-style JSON manifest containing a "lives" array of remote live URLs
        if (trimmed.startsWith("{") || trimmed.startsWith("[")) {
            try {
                java.util.List<LiveCatalog.Source> manifestSources =
                        LiveCatalog.sources(trimmed, "");
                final java.util.List<LiveCatalog.Source> validHttp =
                        new java.util.ArrayList<LiveCatalog.Source>();
                for (LiveCatalog.Source s : manifestSources) {
                    if (s != null && s.url != null && Cms.isHttp(s.url)) {
                        validHttp.add(s);
                    }
                }
                if (!validHttp.isEmpty()) {
                    a.ui.post(
                            () -> {
                                for (int i = validHttp.size() - 1; i >= 0; i--) {
                                    LiveCatalog.Source s = validHttp.get(i);
                                    String label =
                                            s.name == null || s.name.trim().isEmpty()
                                                    ? baseName
                                                    : s.name.trim();
                                    upsertCustomLiveSource(a, label, s.url);
                                }
                                a.toast("已导入 " + safeName + "（共 " + validHttp.size() + " 个直播源）");
                                if (!a.isTvDevice()) MobileShell.show(a);
                                else a.refresh();
                            });
                    return "已导入 " + safeName + "（共 " + validHttp.size() + " 个直播源）";
                }
            } catch (Exception ignored) {
            }
        }

        throw new IllegalArgumentException(
                parseErr != null && parseErr.getMessage() != null
                        ? "未识别到有效直播源：" + parseErr.getMessage()
                        : "未在文件中识别到有效的 M3U / TXT / JSON 直播频道");
    }

    static void importLiveTextOrUrl(MainActivity a, String rawInput) {
        final String text = rawInput == null ? "" : rawInput.trim();
        if (text.isEmpty()) {
            a.toast("请输入直播源网址或内容");
            return;
        }
        a.toast("正在读取并校验直播源…");
        a.worker.execute(
                () -> {
                    try {
                        final String savedUrl;
                        final String savedName;
                        final int count;
                        if (Cms.isHttp(text)) {
                            String norm = Cms.normalizeHttp(text);
                            LiveCatalog.Source src = new LiveCatalog.Source();
                            src.name = "自定义直播源";
                            src.url = norm;
                            src.origin = norm;
                            src.headers.put("User-Agent", Cms.USER_AGENT);
                            LiveCatalog.Catalog cat = LiveCatalog.load(src);
                            count = cat.channelCount();
                            savedUrl = norm;
                            String hostLabel = "";
                            try {
                                hostLabel = new java.net.URI(norm).getHost();
                            } catch (Exception ignored) {
                            }
                            savedName =
                                    (hostLabel != null && !hostLabel.isEmpty()
                                                    ? hostLabel
                                                    : "自定义直播")
                                            + " ("
                                            + count
                                            + "台)";
                        } else {
                            LiveCatalog.Catalog cat = LiveCatalog.parse(text, "", null);
                            count = cat.channelCount();
                            String suffix = LiveQualityPolicy.metricKey(text);
                            if (suffix.length() > 8) suffix = suffix.substring(0, 8);
                            java.io.File liveFile =
                                    new java.io.File(
                                            a.getFilesDir(), "custom_live_" + suffix + ".txt");
                            try (java.io.OutputStream out =
                                    new java.io.FileOutputStream(liveFile)) {
                                out.write(text.getBytes("UTF-8"));
                            }
                            savedUrl = Cms.fileUri(liveFile);
                            savedName = "本地直播 (" + count + "台)";
                        }
                        a.ui.post(
                                () -> {
                                    upsertCustomLiveSource(a, savedName, savedUrl);
                                    a.toast("直播源添加成功（共 " + count + " 个频道）");
                                    if (!a.isTvDevice()) MobileShell.show(a);
                                    else a.refresh();
                                });
                    } catch (Exception e) {
                        a.ui.post(() -> a.toast("直播源导入失败：" + a.message(e)));
                    }
                });
    }

    static void mergeOrSaveConfig(MainActivity a, Cms.Config incoming, String origin, boolean merge)
            throws Exception {
        mergeOrSaveConfig(a, incoming, origin, merge, null);
    }

    static void mergeOrSaveConfig(
            MainActivity a,
            Cms.Config incoming,
            String origin,
            boolean merge,
            String replaceLegacyKey)
            throws Exception {
        if (!merge || a.config == null || a.config.sites.isEmpty()) {
            saveConfig(a, incoming, origin);
            return;
        }
        org.json.JSONObject baseJson;
        try {
            baseJson = new org.json.JSONObject(Cms.withoutComments(a.config.raw));
        } catch (Exception ignored) {
            saveConfig(a, incoming, origin);
            return;
        }
        org.json.JSONArray sitesArr = baseJson.optJSONArray("sites");
        if (sitesArr == null) {
            sitesArr = new org.json.JSONArray();
            baseJson.put("sites", sitesArr);
        }
        String preferredPref = a.prefs != null ? a.prefs.getString(Prefs.PREFERRED_SITE, "") : "";
        String updatedPreferredPref = null;
        String cleanLegacyKey =
                replaceLegacyKey == null || replaceLegacyKey.trim().isEmpty()
                        ? null
                        : replaceLegacyKey.trim();
        for (Cms.Site ns : incoming.sites) {
            boolean isDocScoped =
                    ns.key != null
                            && (ns.key.startsWith("py_doc_") || ns.key.startsWith("js_doc_"));
            for (int i = sitesArr.length() - 1; i >= 0; i--) {
                org.json.JSONObject existing = sitesArr.optJSONObject(i);
                if (existing != null) {
                    String existingKey = existing.optString("key");
                    if (ns.key.equals(existingKey)
                            || (cleanLegacyKey != null && cleanLegacyKey.equals(existingKey))
                            || (!isDocScoped && ns.api.equals(existing.optString("api")))) {
                        sitesArr.remove(i);
                    }
                }
            }
            org.json.JSONObject sObj =
                    new org.json.JSONObject()
                            .put("key", ns.key)
                            .put("name", ns.name)
                            .put("type", ns.type)
                            .put("api", ns.api)
                            .put("searchable", ns.searchable ? 1 : 0);
            if (ns.jar != null && !ns.jar.isEmpty()) sObj.put("jar", ns.jar);
            if (ns.playUrl != null && !ns.playUrl.isEmpty()) sObj.put("playUrl", ns.playUrl);
            if (ns.ext != null) sObj.put("ext", ns.ext);
            sitesArr.put(sObj);
            if (preferredPref != null
                    && (preferredPref.equals(ns.key)
                            || preferredPref.startsWith(ns.key + "\n")
                            || (cleanLegacyKey != null
                                    && (preferredPref.equals(cleanLegacyKey)
                                            || preferredPref.startsWith(cleanLegacyKey + "\n"))))) {
                updatedPreferredPref = SourcePreferences.identity(ns);
            }
        }
        try {
            org.json.JSONObject incJson =
                    incoming.raw != null && !incoming.raw.trim().isEmpty()
                            ? new org.json.JSONObject(Cms.withoutComments(incoming.raw))
                            : null;
            if (incJson != null) {
                for (String field : new String[] {"parses", "rules", "ads", "flags"}) {
                    org.json.JSONArray incArr = incJson.optJSONArray(field);
                    if (incArr == null || incArr.length() == 0) continue;
                    org.json.JSONArray baseArr = baseJson.optJSONArray(field);
                    if (baseArr == null) {
                        baseArr = new org.json.JSONArray();
                        baseJson.put(field, baseArr);
                    }
                    java.util.Set<String> seenItems = new java.util.LinkedHashSet<>();
                    for (int i = 0; i < baseArr.length(); i++) {
                        Object o = baseArr.opt(i);
                        if (o != null) seenItems.add(o.toString());
                    }
                    for (int i = 0; i < incArr.length(); i++) {
                        Object o = incArr.opt(i);
                        if (o != null && seenItems.add(o.toString())) {
                            baseArr.put(o);
                        }
                    }
                }
            }
        } catch (Exception ignored) {
        }
        String mergedRaw = baseJson.toString(2);
        Cms.Config merged = Cms.parseConfig(mergedRaw, a.configOrigin);
        final String explicitSelected =
                !incoming.sites.isEmpty() ? incoming.sites.get(0).key : null;
        final String newPreferred = updatedPreferredPref;
        saveConfig(
                a,
                merged,
                a.configOrigin,
                explicitSelected,
                newPreferred != null && a.prefs != null
                        ? () -> a.prefs.edit().putString(Prefs.PREFERRED_SITE, newPreferred).apply()
                        : null);
    }

    private static final class LegacyScriptCandidate {
        final String key;
        final String name;
        final String api;

        LegacyScriptCandidate(String key, String name, String api) {
            this.key = key;
            this.name = name;
            this.api = api;
        }
    }

    static String sanitizeLocalScriptFileName(String displayName) {
        String safeName =
                (displayName == null ? "imported" : displayName)
                        .replaceAll("[^A-Za-z0-9._\\-\\u4e00-\\u9fa5]", "_");
        if (safeName.isEmpty() || ".".equals(safeName) || "..".equals(safeName)) {
            safeName = "imported";
        }
        return safeName;
    }

    private static boolean isLegacyNonDocScriptKey(String key, String keyPrefix) {
        if (key == null || keyPrefix == null || keyPrefix.isEmpty()) return false;
        return key.startsWith(keyPrefix + "_") && !key.startsWith(keyPrefix + "_doc_");
    }

    private static boolean isLegacyFlatLocalScriptUri(
            String api, java.io.File filesDir, java.io.File spiderDir, String safeName) {
        if (api == null || api.isEmpty() || filesDir == null || safeName == null) return false;
        String legacyDefaultUri =
                Cms.fileUri(
                        new java.io.File(new java.io.File(filesDir, "local_spiders"), safeName));
        if (api.equals(legacyDefaultUri)) return true;
        if (spiderDir != null) {
            String legacySpaceUri = Cms.fileUri(new java.io.File(spiderDir, safeName));
            if (api.equals(legacySpaceUri)) return true;
        }
        return false;
    }

    private static boolean isAmbiguousLegacyHashedScriptUri(
            String api, java.io.File filesDir, java.io.File spiderDir, String safeName) {
        if (api == null || !api.startsWith("file://") || safeName == null) return false;
        try {
            java.io.File apiFile = new java.io.File(java.net.URI.create(api));
            if (!safeName.equals(apiFile.getName())) return false;
            java.io.File parent = apiFile.getParentFile();
            if (parent == null) return false;
            java.io.File grandParent = parent.getParentFile();
            if (grandParent == null) return false;
            java.io.File defaultSpiders = new java.io.File(filesDir, "local_spiders");
            return (spiderDir != null && grandParent.equals(spiderDir))
                    || grandParent.equals(defaultSpiders);
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static boolean canShowInteractiveDialog(MainActivity a) {
        try {
            return a != null && !a.isFinishing() && !a.isDestroyed() && a.getWindow() != null;
        } catch (Throwable ignored) {
            return false;
        }
    }

    /**
     * Merges a newly imported local script while preserving document identity isolation. When an
     * exact document-scoped key ({@code py_doc_*} / {@code js_doc_*}) already exists, updates
     * replace 1 -> 1 automatically. When only legacy non-document-scoped scripts exist (including
     * 0.6.0 flat {@code local_spiders/<file>} entries or hashed entries without a recorded SAF
     * URI), interactive UI prompts the user to explicitly choose between replacing a specific
     * legacy site (migrating its {@link Prefs#PREFERRED_SITE}) or keeping both, and headless
     * fallback preserves the legacy site rather than silently overwriting another document by
     * filename.
     */
    static void mergeOrSaveLocalScriptConfig(
            final MainActivity a,
            final Cms.Config singleCfg,
            java.io.File filesDir,
            java.io.File spiderDir,
            String safeName,
            String keyPrefix,
            final boolean snapshotPrivate,
            final long importSeq)
            throws Exception {
        if (a.config == null || a.config.sites.isEmpty() || singleCfg.sites.isEmpty()) {
            saveConfig(a, singleCfg, "");
            a.toast("已导入扩展片源：" + singleCfg.sites.get(0).name);
            return;
        }
        Cms.Site incomingSite = singleCfg.sites.get(0);
        org.json.JSONArray sitesArr = null;
        try {
            org.json.JSONObject baseJson =
                    new org.json.JSONObject(Cms.withoutComments(a.config.raw));
            sitesArr = baseJson.optJSONArray("sites");
        } catch (Exception ignored) {
        }
        if (sitesArr == null) {
            mergeOrSaveConfig(a, singleCfg, "", true, null);
            a.toast("已导入扩展片源：" + incomingSite.name);
            return;
        }
        boolean exactDocKeyMatch = false;
        final java.util.List<LegacyScriptCandidate> legacyFlatMatches = new java.util.ArrayList<>();
        final java.util.List<LegacyScriptCandidate> ambiguousLegacyMatches =
                new java.util.ArrayList<>();
        for (int i = 0; i < sitesArr.length(); i++) {
            org.json.JSONObject existing = sitesArr.optJSONObject(i);
            if (existing == null) continue;
            String existingKey = existing.optString("key", "");
            String existingApi = existing.optString("api", "");
            String existingName = existing.optString("name", existingKey);
            if (incomingSite.key.equals(existingKey)) {
                exactDocKeyMatch = true;
                break;
            }
            if (isLegacyNonDocScriptKey(existingKey, keyPrefix)) {
                if (isLegacyFlatLocalScriptUri(existingApi, filesDir, spiderDir, safeName)) {
                    legacyFlatMatches.add(
                            new LegacyScriptCandidate(existingKey, existingName, existingApi));
                } else if (isAmbiguousLegacyHashedScriptUri(
                        existingApi, filesDir, spiderDir, safeName)) {
                    ambiguousLegacyMatches.add(
                            new LegacyScriptCandidate(existingKey, existingName, existingApi));
                }
            }
        }
        if (exactDocKeyMatch) {
            mergeOrSaveConfig(a, singleCfg, "", true, null);
            a.toast("已导入扩展片源：" + incomingSite.name);
            return;
        }
        final java.util.List<LegacyScriptCandidate> choices = new java.util.ArrayList<>();
        choices.addAll(legacyFlatMatches);
        choices.addAll(ambiguousLegacyMatches);
        if (!choices.isEmpty() && canShowInteractiveDialog(a)) {
            String[] labels = new String[choices.size() + 1];
            for (int i = 0; i < choices.size(); i++) {
                labels[i] = "替换旧版同名片源：" + choices.get(i).name + " (" + choices.get(i).key + ")";
            }
            labels[choices.size()] = "保留旧片源并新增为独立片源";
            PlayerBubble.IntAction onChoose =
                    index -> {
                        if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                            return;
                        }
                        String targetLegacyKey =
                                index >= 0 && index < choices.size()
                                        ? choices.get(index).key
                                        : null;
                        try {
                            mergeOrSaveConfig(a, singleCfg, "", true, targetLegacyKey);
                            a.toast(
                                    (targetLegacyKey != null ? "已更新扩展片源：" : "已导入扩展片源：")
                                            + incomingSite.name);
                        } catch (Exception ex) {
                            a.toast("保存扩展片源失败：" + a.message(ex));
                        }
                    };
            new AppDialog.Builder(a)
                    .wrapChoices()
                    .setTitle("发现未记录来源路径的同名旧脚本")
                    .setItems(labels, (d, index) -> onChoose.accept(index))
                    .show();
            return;
        }
        // Ambiguous non-interactive fallback or distinct doc-scoped site: never silently merge by
        // filename; preserve existing site(s) and add this document as an independent site.
        mergeOrSaveConfig(a, singleCfg, "", true, null);
        a.toast("已导入扩展片源：" + incomingSite.name);
    }

    static boolean canCommitConfigImport(
            boolean finishing,
            boolean destroyed,
            boolean switchingPrivacy,
            boolean currentPrivateMode,
            boolean snapshotPrivateMode,
            long currentImportSeq,
            long expectedImportSeq) {
        return !finishing
                && !destroyed
                && !switchingPrivacy
                && currentPrivateMode == snapshotPrivateMode
                && currentImportSeq == expectedImportSeq;
    }

    static boolean canCommitConfigImport(
            MainActivity a, boolean snapshotPrivateMode, long expectedImportSeq) {
        return a != null
                && canCommitConfigImport(
                        a.isFinishing(),
                        a.isDestroyed(),
                        a.switchingPrivacy,
                        a.privateMode,
                        snapshotPrivateMode,
                        a.configImportSeq.get(),
                        expectedImportSeq);
    }

    interface LocalImportProvider {
        String displayName();

        byte[] readBytes() throws Exception;

        String scheme();

        String uriString();
    }

    interface LocalImportGuardState {
        long beginImport();

        boolean isPrivateMode();

        boolean canCommit(boolean snapshotPrivateMode, long importSeq);
    }

    interface LocalImportResultHandler {
        void onConfigReady(Cms.Config config, String origin) throws Exception;

        void onError(Exception error);
    }

    /**
     * Pure guarded async file-import coordinator shared with regression tests to guarantee a slow
     * file provider A can never overwrite a newer selection B, nor commit after Activity destroy or
     * private-space transition.
     */
    static void executeGuardedConfigFileImport(
            java.util.concurrent.ExecutorService worker,
            PlaybackController.MainThreadDispatcher ui,
            final LocalImportGuardState guard,
            final LocalImportProvider provider,
            final LocalImportResultHandler handler) {
        final long importSeq = guard.beginImport();
        final boolean snapshotPrivate = guard.isPrivateMode();
        worker.execute(
                () -> {
                    try {
                        byte[] rawBytes = provider.readBytes();
                        if (!guard.canCommit(snapshotPrivate, importSeq)) {
                            return;
                        }
                        String text = Cms.document(rawBytes);
                        final String finalOrigin =
                                Cms.localImportOrigin(provider.scheme(), provider.uriString());
                        final Cms.Config parsed =
                                Cms.parseConfig(text, finalOrigin.isEmpty() ? null : finalOrigin);
                        ui.post(
                                () -> {
                                    if (!guard.canCommit(snapshotPrivate, importSeq)) {
                                        return;
                                    }
                                    try {
                                        handler.onConfigReady(parsed, finalOrigin);
                                    } catch (Exception ex) {
                                        handler.onError(ex);
                                    }
                                });
                    } catch (Exception e) {
                        ui.post(
                                () -> {
                                    if (!guard.canCommit(snapshotPrivate, importSeq)) {
                                        return;
                                    }
                                    handler.onError(e);
                                });
                    }
                });
    }

    /**
     * Writes an imported local script or playlist to an immutable content-addressed directory
     * ({@code <dir>/<sha256-16>/<safeName>}) using a request-exclusive temporary file ({@code
     * fsync} + atomic rename). Preserving the original basename keeps script titles and module
     * names clean while guaranteeing two concurrent imports of same-named files (e.g., {@code
     * source.py} from different directories) with different contents never collide or overwrite
     * each other's backing file.
     */
    static java.io.File writeContentAddressedLocalFile(
            java.io.File dir, String displayName, byte[] utf8Bytes) throws IOException {
        if (dir == null) throw new IOException("本地存储目录不可用");
        if (!dir.exists() && !dir.mkdirs()) throw new IOException("无法创建本地存储目录");
        byte[] data = utf8Bytes == null ? new byte[0] : utf8Bytes;
        String safeName = sanitizeLocalScriptFileName(displayName);
        String digest = sha256HexPrefix(data, 16);
        java.io.File bucket = new java.io.File(dir, digest);
        if (!bucket.exists() && !bucket.mkdirs() && !bucket.isDirectory()) {
            throw new IOException("无法创建本地存储子目录");
        }
        java.io.File target = new java.io.File(bucket, safeName);
        if (target.isFile() && target.length() == data.length) {
            return target;
        }
        java.io.File tmp = java.io.File.createTempFile("import-", ".tmp", bucket);
        try {
            try (java.io.FileOutputStream out = new java.io.FileOutputStream(tmp)) {
                out.write(data);
                out.getFD().sync();
            }
            if (!tmp.renameTo(target)) {
                // Another concurrent import of identical content may have atomically published the
                // exact same immutable hash path first.
                if (!target.isFile() || target.length() != data.length) {
                    throw new IOException("无法保存导入文件");
                }
            }
            return target;
        } finally {
            tmp.delete();
        }
    }

    private static String sha256HexPrefix(byte[] data, int hexChars) {
        try {
            java.security.MessageDigest md = java.security.MessageDigest.getInstance("SHA-256");
            byte[] hash = md.digest(data);
            StringBuilder sb = new StringBuilder(hash.length * 2);
            for (byte b : hash) {
                sb.append(Character.forDigit((b >> 4) & 0xf, 16));
                sb.append(Character.forDigit(b & 0xf, 16));
            }
            return sb.length() > hexChars ? sb.substring(0, hexChars) : sb.toString();
        } catch (Exception e) {
            return Integer.toHexString(java.util.Arrays.hashCode(data));
        }
    }

    /**
     * Derives a stable document-level site key from the imported script's SAF/file URI and space so
     * updating the same local script document replaces the existing entry cleanly (1 -> 1) while
     * distinct documents sharing the same filename (e.g. {@code dirA/source.py} vs {@code
     * dirB/source.py}) or different spaces retain independent identities and immutable backing
     * files.
     */
    static String stableLocalScriptSiteKey(
            String prefix, Uri uri, boolean privateSpace, String fallbackOrigin) {
        String cleanPrefix = prefix == null || prefix.isEmpty() ? "script" : prefix;
        String uriStr = uri == null ? "" : uri.toString().trim();
        if (!uriStr.isEmpty()) {
            String docScope = (privateSpace ? "priv:" : "pub:") + uriStr;
            try {
                return cleanPrefix + "_doc_" + sha256HexPrefix(docScope.getBytes("UTF-8"), 16);
            } catch (Exception ignored) {
                return cleanPrefix + "_doc_" + Math.abs(docScope.hashCode());
            }
        }
        String fb = fallbackOrigin == null ? "" : fallbackOrigin;
        return cleanPrefix + "_" + Math.abs(fb.hashCode());
    }

    /**
     * Rewrites the single synthesized script site's {@code key} inside both the parsed {@link
     * Cms.Config} and its backing {@code raw} JSON so first-time saves and subsequent {@link
     * #mergeOrSaveConfig} merges use the exact same document-scoped site identity.
     */
    static Cms.Config withStableScriptKey(Cms.Config singleCfg, String stableKey, String fileOrigin)
            throws Exception {
        if (singleCfg == null
                || singleCfg.sites.isEmpty()
                || stableKey == null
                || stableKey.trim().isEmpty()) {
            return singleCfg;
        }
        org.json.JSONObject root = new org.json.JSONObject(Cms.withoutComments(singleCfg.raw));
        org.json.JSONArray sites = root.optJSONArray("sites");
        if (sites != null && sites.length() > 0) {
            org.json.JSONObject first = sites.optJSONObject(0);
            if (first != null) {
                first.put("key", stableKey);
                return Cms.parseConfig(root.toString(), fileOrigin);
            }
        }
        return singleCfg;
    }

    static String defaultDisplayNameForUri(MainActivity a, Uri uri, int index) {
        String raw = "";
        if (a != null && uri != null) {
            try (android.database.Cursor cursor =
                    a.getContentResolver()
                            .query(
                                    uri,
                                    new String[] {android.provider.OpenableColumns.DISPLAY_NAME},
                                    null,
                                    null,
                                    null)) {
                if (cursor != null && cursor.moveToFirst()) {
                    String n = cursor.getString(0);
                    if (n != null && !n.trim().isEmpty()) raw = n.trim();
                }
            } catch (Exception ignored) {
            }
            if (raw.isEmpty()) {
                String seg = uri.getLastPathSegment();
                if (seg != null && !seg.trim().isEmpty()) {
                    int slash = seg.lastIndexOf('/');
                    raw = slash >= 0 ? seg.substring(slash + 1) : seg;
                }
            }
        }
        return stripFileExtension(raw, "本地订阅 " + (index + 1));
    }

    static String stripFileExtension(String fileName, String fallback) {
        if (fileName == null) return fallback;
        String clean = fileName.trim();
        if (clean.isEmpty()) return fallback;
        int dot = clean.lastIndexOf('.');
        if (dot > 0 && dot >= clean.length() - 6) {
            clean = clean.substring(0, dot).trim();
        }
        return clean.isEmpty() ? fallback : clean;
    }

    static void showLocalFileNamingSheet(
            final MainActivity a, final java.util.List<Uri> uris, final boolean preferLive) {
        if (a == null || a.isFinishing() || uris == null || uris.isEmpty()) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        LinearLayout panel = a.vertical();
        panel.setPadding(0, a.dp(2), 0, a.dp(8));

        final java.util.List<android.widget.EditText> nameInputs =
                new java.util.ArrayList<>(uris.size());
        for (int i = 0; i < uris.size(); i++) {
            Uri uri = uris.get(i);
            String suggested = defaultDisplayNameForUri(a, uri, i);
            if (uris.size() > 1) {
                TextView idxLbl = a.text("文件 " + (i + 1) + " 名称", 12f, p.textSecondary);
                idxLbl.setPadding(a.dp(2), i > 0 ? a.dp(10) : 0, 0, a.dp(4));
                panel.addView(idxLbl);
            } else {
                TextView idxLbl = a.text("订阅源显示名称（可自由修改）", 12.5f, p.textSecondary);
                idxLbl.setPadding(a.dp(2), 0, 0, a.dp(6));
                panel.addView(idxLbl);
            }
            android.widget.EditText et = new android.widget.EditText(a);
            et.setSingleLine(true);
            et.setHint("输入自定义名称");
            et.setHintTextColor(p.textTertiary);
            et.setTextColor(p.textPrimary);
            et.setTextSize(14f);
            et.setText(suggested);
            et.setSelection(suggested.length());
            et.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
            et.setBackground(MobileTheme.subtleBg(a, 14));
            panel.addView(et, new LinearLayout.LayoutParams(-1, -2));
            nameInputs.add(et);
        }
        a.gap(panel, 14);

        TextView confirmBtn =
                a.text(
                        uris.size() == 1
                                ? "确认导入"
                                : ("确认批量导入 (" + uris.size() + " 个文件)"),
                        14.5f,
                        p.accentOnFill);
        confirmBtn.setTypeface(null, android.graphics.Typeface.BOLD);
        confirmBtn.setGravity(android.view.Gravity.CENTER);
        confirmBtn.setBackground(a.bg(p.accent, 14));
        MobileMotion.bindPress(confirmBtn, 0.96f);
        confirmBtn.setOnClickListener(
                v -> {
                    java.util.List<String> names = new java.util.ArrayList<>(nameInputs.size());
                    for (int i = 0; i < nameInputs.size(); i++) {
                        String val = nameInputs.get(i).getText().toString().trim();
                        names.add(val.isEmpty() ? defaultDisplayNameForUri(a, uris.get(i), i) : val);
                    }
                    if (handleRef[0] != null) handleRef[0].dismiss();
                    if (uris.size() == 1) {
                        importLocalUri(a, uris.get(0), preferLive, names.get(0));
                    } else {
                        importLocalUrisWithNames(a, uris, names, preferLive);
                    }
                });
        panel.addView(confirmBtn, new LinearLayout.LayoutParams(-1, a.dp(46)));

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a,
                        uris.size() == 1 ? "命名并导入本地文件" : ("批量导入 " + uris.size() + " 个文件"),
                        "所有本地文件均可自定义名称并纳入订阅列表统一管理",
                        null,
                        null,
                        panel,
                        true);
    }

    static Cms.Config withCustomScriptName(
            Cms.Config singleCfg, String customName, String fileOrigin) throws Exception {
        if (singleCfg == null
                || singleCfg.sites.isEmpty()
                || customName == null
                || customName.trim().isEmpty()) {
            return singleCfg;
        }
        org.json.JSONObject root = new org.json.JSONObject(Cms.withoutComments(singleCfg.raw));
        org.json.JSONArray sites = root.optJSONArray("sites");
        if (sites != null && sites.length() > 0) {
            org.json.JSONObject first = sites.optJSONObject(0);
            if (first != null) {
                first.put("name", customName.trim());
                return Cms.parseConfig(root.toString(), fileOrigin);
            }
        }
        return singleCfg;
    }

    static void importLocalUri(MainActivity a, Uri uri, boolean preferLive) {
        importLocalUri(a, uri, preferLive, null);
    }

    static void importLocalUri(
            MainActivity a, Uri uri, boolean preferLive, String explicitCustomName) {
        final long importSeq = beginConfigImport(a);
        final boolean snapshotPrivate = a.privateMode;
        final String customName = explicitCustomName == null ? "" : explicitCustomName.trim();
        a.toast("正在读取本地文件…");
        a.worker.execute(
                () -> {
                    try {
                        String displayName = "imported";
                        try (android.database.Cursor cursor =
                                a.getContentResolver()
                                        .query(
                                                uri,
                                                new String[] {
                                                    android.provider.OpenableColumns.DISPLAY_NAME
                                                },
                                                null,
                                                null,
                                                null)) {
                            if (cursor != null && cursor.moveToFirst()) {
                                String n = cursor.getString(0);
                                if (n != null && !n.trim().isEmpty()) displayName = n.trim();
                            }
                        } catch (Exception ignored) {
                        }
                        final String resolvedCustomName =
                                !customName.isEmpty()
                                        ? customName
                                        : stripFileExtension(displayName, "");
                        byte[] rawBytes;
                        try (InputStream in = a.getContentResolver().openInputStream(uri);
                                java.io.ByteArrayOutputStream bos =
                                        new java.io.ByteArrayOutputStream()) {
                            byte[] buf = new byte[8192];
                            int n;
                            while ((n = in.read(buf)) != -1) {
                                if (bos.size() + n > 28 * 1024 * 1024)
                                    throw new IOException("本地文件超过 28 MB 大小限制");
                                bos.write(buf, 0, n);
                            }
                            rawBytes = bos.toByteArray();
                        }
                        if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                            return;
                        }
                        String lowerName = displayName.toLowerCase(java.util.Locale.ROOT);
                        boolean isZip =
                                lowerName.endsWith(".zip")
                                        || (rawBytes.length >= 4
                                                && (rawBytes[0] & 0xff) == 0x50
                                                && (rawBytes[1] & 0xff) == 0x4b
                                                && (rawBytes[2] & 0xff) == 0x03
                                                && (rawBytes[3] & 0xff) == 0x04);
                        if (isZip && !lowerName.endsWith(".jar")) {
                            java.io.File filesDir = a.getFilesDir();
                            if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                return;
                            }
                            LocalSourcePackage pkg = LocalSourcePackage.open(filesDir, rawBytes);
                            a.ui.post(
                                    () -> {
                                        if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                            return;
                                        }
                                        try {
                                            applyLocalPackage(a, pkg, resolvedCustomName);
                                        } catch (Exception ex) {
                                            a.toast("保存本地包配置失败：" + a.message(ex));
                                        }
                                    });
                            return;
                        }
                        String text = Cms.document(rawBytes);
                        if (preferLive
                                || lowerName.endsWith(".m3u")
                                || lowerName.endsWith(".m3u8")
                                || lowerName.endsWith(".txt")) {
                            try {
                                LiveCatalog.Catalog cat = LiveCatalog.parse(text, "", null);
                                java.io.File filesDir = a.getFilesDir();
                                if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                    return;
                                }
                                java.io.File liveDir =
                                        new java.io.File(
                                                filesDir,
                                                snapshotPrivate
                                                        ? "local_live_private"
                                                        : "local_live");
                                java.io.File liveFile =
                                        writeContentAddressedLocalFile(
                                                liveDir, "custom_live.txt", text.getBytes("UTF-8"));
                                final String liveUrl = Cms.fileUri(liveFile);
                                final int count = cat.channelCount();
                                final String baseLiveName =
                                        !resolvedCustomName.isEmpty()
                                                ? resolvedCustomName
                                                : displayName;
                                final String liveName = baseLiveName + " (" + count + "台)";
                                a.ui.post(
                                        () -> {
                                            if (!canCommitConfigImport(
                                                    a, snapshotPrivate, importSeq)) {
                                                return;
                                            }
                                            upsertCustomLiveSource(a, liveName, liveUrl);
                                            a.toast("直播源添加成功（共 " + count + " 个频道）");
                                            if (!a.isTvDevice()) MobileShell.show(a);
                                            else a.refresh();
                                        });
                                return;
                            } catch (Exception liveErr) {
                                if (preferLive) throw liveErr;
                            }
                        }
                        if (lowerName.endsWith(".js")
                                || lowerName.endsWith(".mjs")
                                || lowerName.endsWith(".py")
                                || Cms.looksLikeJsSpider(text, displayName)
                                || Cms.looksLikePySpider(text, displayName)) {
                            java.io.File filesDir = a.getFilesDir();
                            if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                return;
                            }
                            java.io.File spiderDir =
                                    new java.io.File(
                                            filesDir,
                                            snapshotPrivate
                                                    ? "local_spiders_private"
                                                    : "local_spiders");
                            final java.io.File finalFilesDir = filesDir;
                            final java.io.File finalSpiderDir = spiderDir;
                            final String safeScriptName = sanitizeLocalScriptFileName(displayName);
                            java.io.File savedFile =
                                    writeContentAddressedLocalFile(
                                            spiderDir, displayName, text.getBytes("UTF-8"));
                            String fileOrigin = Cms.fileUri(savedFile);
                            Cms.Config parsedSingle = Cms.parseConfig(text, fileOrigin);
                            final String keyPrefix =
                                    (lowerName.endsWith(".py")
                                                    || Cms.looksLikePySpider(text, displayName))
                                            ? "py"
                                            : "js";
                            String stableKey =
                                    stableLocalScriptSiteKey(
                                            keyPrefix, uri, snapshotPrivate, fileOrigin);
                            Cms.Config keyedCfg =
                                    withStableScriptKey(parsedSingle, stableKey, fileOrigin);
                            final Cms.Config singleCfg =
                                    !resolvedCustomName.isEmpty()
                                            ? withCustomScriptName(
                                                    keyedCfg, resolvedCustomName, fileOrigin)
                                            : keyedCfg;
                            a.ui.post(
                                    () -> {
                                        if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                            return;
                                        }
                                        try {
                                            mergeOrSaveLocalScriptConfig(
                                                    a,
                                                    singleCfg,
                                                    finalFilesDir,
                                                    finalSpiderDir,
                                                    safeScriptName,
                                                    keyPrefix,
                                                    snapshotPrivate,
                                                    importSeq);
                                        } catch (Exception ex) {
                                            a.toast("保存扩展片源失败：" + a.message(ex));
                                        }
                                    });
                            return;
                        }
                        final String finalOrigin =
                                uri == null
                                        ? ""
                                        : Cms.localImportOrigin(uri.getScheme(), uri.toString());
                        try {
                            Cms.Config parsed =
                                    Cms.parseConfig(
                                            text, finalOrigin.isEmpty() ? null : finalOrigin);
                            a.ui.post(
                                    () -> {
                                        if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                            return;
                                        }
                                        try {
                                            saveConfig(
                                                    a,
                                                    parsed,
                                                    finalOrigin,
                                                    null,
                                                    resolvedCustomName,
                                                    null);
                                        } catch (Exception ex) {
                                            a.toast("保存配置失败：" + a.message(ex));
                                        }
                                    });
                        } catch (Exception configErr) {
                            try {
                                LiveCatalog.Catalog cat = LiveCatalog.parse(text, "", null);
                                java.io.File filesDir = a.getFilesDir();
                                if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                    return;
                                }
                                java.io.File liveDir =
                                        new java.io.File(
                                                filesDir,
                                                snapshotPrivate
                                                        ? "local_live_private"
                                                        : "local_live");
                                java.io.File liveFile =
                                        writeContentAddressedLocalFile(
                                                liveDir, "custom_live.txt", text.getBytes("UTF-8"));
                                final String liveUrl = Cms.fileUri(liveFile);
                                final int count = cat.channelCount();
                                final String baseLive =
                                        !resolvedCustomName.isEmpty()
                                                ? resolvedCustomName
                                                : "本地直播";
                                a.ui.post(
                                        () -> {
                                            if (!canCommitConfigImport(
                                                    a, snapshotPrivate, importSeq)) {
                                                return;
                                            }
                                            upsertCustomLiveSource(
                                                    a, baseLive + " (" + count + "台)", liveUrl);
                                            a.toast("已识别并添加直播源（共 " + count + " 个频道）");
                                            if (!a.isTvDevice()) MobileShell.show(a);
                                            else a.refresh();
                                        });
                            } catch (Exception ignored) {
                                throw configErr;
                            }
                        }
                    } catch (Exception e) {
                        a.ui.post(
                                () -> {
                                    if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) {
                                        return;
                                    }
                                    a.toast("文件读取失败：" + a.message(e));
                                });
                    }
                });
    }

    /** Batch-imports multiple locally picked subscription/script/live files with custom names. */
    static void importLocalUrisWithNames(
            final MainActivity a,
            final java.util.List<Uri> uris,
            final java.util.List<String> customNames,
            final boolean preferLive) {
        if (a == null || uris == null || uris.isEmpty()) return;
        final long importSeq = beginConfigImport(a);
        final boolean snapshotPrivate = a.privateMode;
        a.toast("正在批量导入 " + uris.size() + " 个本地文件…");
        a.worker.execute(
                () -> {
                    ConfigLibrary library =
                            a.configStore != null
                                    ? new ConfigLibrary(a.configStore.directory)
                                    : null;
                    int vodCount = 0;
                    int liveCount = 0;
                    int failCount = 0;
                    Cms.Config lastVodConfig = null;
                    String lastVodOrigin = "";
                    String lastVodName = "";
                    java.util.List<String[]> liveAdditions = new java.util.ArrayList<>();
                    java.io.File filesDir = a.getFilesDir();

                    for (int i = 0; i < uris.size(); i++) {
                        if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) return;
                        Uri uri = uris.get(i);
                        String displayName = defaultDisplayNameForUri(a, uri, i);
                        String rawFileName = displayName;
                        try (android.database.Cursor cursor =
                                a.getContentResolver()
                                        .query(
                                                uri,
                                                new String[] {
                                                    android.provider.OpenableColumns.DISPLAY_NAME
                                                },
                                                null,
                                                null,
                                                null)) {
                            if (cursor != null && cursor.moveToFirst()) {
                                String n = cursor.getString(0);
                                if (n != null && !n.trim().isEmpty()) rawFileName = n.trim();
                            }
                        } catch (Exception ignored) {
                        }
                        String chosenName =
                                (customNames != null
                                                && i < customNames.size()
                                                && customNames.get(i) != null
                                                && !customNames.get(i).trim().isEmpty())
                                        ? customNames.get(i).trim()
                                        : stripFileExtension(rawFileName, displayName);
                        try {
                            byte[] rawBytes;
                            try (InputStream in = a.getContentResolver().openInputStream(uri);
                                    java.io.ByteArrayOutputStream bos =
                                            new java.io.ByteArrayOutputStream()) {
                                byte[] buf = new byte[8192];
                                int n;
                                while ((n = in.read(buf)) != -1) {
                                    if (bos.size() + n > 28 * 1024 * 1024) {
                                        throw new IOException("超过 28 MB 限制");
                                    }
                                    bos.write(buf, 0, n);
                                }
                                rawBytes = bos.toByteArray();
                            }
                            String lower = rawFileName.toLowerCase(java.util.Locale.ROOT);
                            boolean isZip =
                                    lower.endsWith(".zip")
                                            || (rawBytes.length >= 4
                                                    && (rawBytes[0] & 0xff) == 0x50
                                                    && (rawBytes[1] & 0xff) == 0x4b
                                                    && (rawBytes[2] & 0xff) == 0x03
                                                    && (rawBytes[3] & 0xff) == 0x04);
                            if (isZip && !lower.endsWith(".jar")) {
                                LocalSourcePackage pkg =
                                        LocalSourcePackage.open(filesDir, rawBytes);
                                if (pkg.liveChannels > 0) {
                                    liveAdditions.add(
                                            new String[] {
                                                chosenName + " (" + pkg.liveChannels + "台)",
                                                pkg.origin
                                            });
                                    liveCount++;
                                } else if (pkg.config != null) {
                                    if (library != null) {
                                        library.remember(
                                                pkg.config.raw, pkg.origin, chosenName, "");
                                    }
                                    lastVodConfig = pkg.config;
                                    lastVodOrigin = pkg.origin;
                                    lastVodName = chosenName;
                                    vodCount++;
                                }
                                continue;
                            }
                            String text = Cms.document(rawBytes);
                            boolean tryLiveFirst =
                                    preferLive
                                            || lower.endsWith(".m3u")
                                            || lower.endsWith(".m3u8")
                                            || lower.endsWith(".txt");
                            if (tryLiveFirst) {
                                try {
                                    LiveCatalog.Catalog cat = LiveCatalog.parse(text, "", null);
                                    java.io.File liveDir =
                                            new java.io.File(
                                                    filesDir,
                                                    snapshotPrivate
                                                            ? "local_live_private"
                                                            : "local_live");
                                    java.io.File liveFile =
                                            writeContentAddressedLocalFile(
                                                    liveDir,
                                                    rawFileName.isEmpty()
                                                            ? "custom_live.txt"
                                                            : rawFileName,
                                                    text.getBytes("UTF-8"));
                                    liveAdditions.add(
                                            new String[] {
                                                chosenName + " (" + cat.channelCount() + "台)",
                                                Cms.fileUri(liveFile)
                                            });
                                    liveCount++;
                                    continue;
                                } catch (Exception liveErr) {
                                    if (preferLive) throw liveErr;
                                }
                            }
                            if (lower.endsWith(".js")
                                    || lower.endsWith(".mjs")
                                    || lower.endsWith(".py")
                                    || Cms.looksLikeJsSpider(text, rawFileName)
                                    || Cms.looksLikePySpider(text, rawFileName)) {
                                java.io.File spiderDir =
                                        new java.io.File(
                                                filesDir,
                                                snapshotPrivate
                                                        ? "local_spiders_private"
                                                        : "local_spiders");
                                java.io.File savedFile =
                                        writeContentAddressedLocalFile(
                                                spiderDir, rawFileName, text.getBytes("UTF-8"));
                                String fileOrigin = Cms.fileUri(savedFile);
                                Cms.Config parsedSingle = Cms.parseConfig(text, fileOrigin);
                                String keyPrefix =
                                        (lower.endsWith(".py")
                                                        || Cms.looksLikePySpider(text, rawFileName))
                                                ? "py"
                                                : "js";
                                String stableKey =
                                        stableLocalScriptSiteKey(
                                                keyPrefix, uri, snapshotPrivate, fileOrigin);
                                Cms.Config singleCfg =
                                        withCustomScriptName(
                                                withStableScriptKey(
                                                        parsedSingle, stableKey, fileOrigin),
                                                chosenName,
                                                fileOrigin);
                                if (library != null) {
                                    library.remember(singleCfg.raw, fileOrigin, chosenName, "");
                                }
                                lastVodConfig = singleCfg;
                                lastVodOrigin = fileOrigin;
                                lastVodName = chosenName;
                                vodCount++;
                                continue;
                            }
                            String finalOrigin =
                                    Cms.localImportOrigin(uri.getScheme(), uri.toString());
                            try {
                                Cms.Config parsed =
                                        Cms.parseConfig(
                                                text, finalOrigin.isEmpty() ? null : finalOrigin);
                                if (library != null) {
                                    library.remember(parsed.raw, finalOrigin, chosenName, "");
                                }
                                lastVodConfig = parsed;
                                lastVodOrigin = finalOrigin;
                                lastVodName = chosenName;
                                vodCount++;
                            } catch (Exception cfgErr) {
                                LiveCatalog.Catalog cat = LiveCatalog.parse(text, "", null);
                                java.io.File liveDir =
                                        new java.io.File(
                                                filesDir,
                                                snapshotPrivate
                                                        ? "local_live_private"
                                                        : "local_live");
                                java.io.File liveFile =
                                        writeContentAddressedLocalFile(
                                                liveDir, "custom_live.txt", text.getBytes("UTF-8"));
                                liveAdditions.add(
                                        new String[] {
                                            chosenName + " (" + cat.channelCount() + "台)",
                                            Cms.fileUri(liveFile)
                                        });
                                liveCount++;
                            }
                        } catch (Exception ex) {
                            failCount++;
                            AppLog.w("SourceController", "Batch import failed for " + uri, ex);
                        }
                    }

                    final Cms.Config finalVod = lastVodConfig;
                    final String finalVodOrigin = lastVodOrigin;
                    final String finalVodName = lastVodName;
                    final int fVod = vodCount;
                    final int fLive = liveCount;
                    final int fFail = failCount;
                    a.ui.post(
                            () -> {
                                if (!canCommitConfigImport(a, snapshotPrivate, importSeq)) return;
                                for (String[] pair : liveAdditions) {
                                    upsertCustomLiveSource(a, pair[0], pair[1]);
                                }
                                String summary =
                                        "批量导入完成："
                                                + fVod
                                                + " 个点播源"
                                                + (fLive > 0 ? ("、" + fLive + " 个直播源") : "")
                                                + (fFail > 0 ? ("（" + fFail + " 个失败）") : "");
                                if (finalVod != null) {
                                    try {
                                        saveConfig(
                                                a,
                                                finalVod,
                                                finalVodOrigin,
                                                null,
                                                finalVodName,
                                                () -> a.toast(summary));
                                    } catch (Exception ex) {
                                        a.toast("保存批量配置失败：" + a.message(ex));
                                    }
                                } else {
                                    a.toast(summary);
                                    if (fLive > 0) {
                                        if (!a.isTvDevice()) MobileShell.show(a);
                                        else a.refresh();
                                    }
                                }
                            });
                });
    }

    static void applyLocalPackage(MainActivity a, LocalSourcePackage pkg) throws Exception {
        applyLocalPackage(a, pkg, null);
    }

    static void applyLocalPackage(MainActivity a, LocalSourcePackage pkg, String customName)
            throws Exception {
        String cleanName = customName == null ? "" : customName.trim();
        if (pkg.liveChannels > 0) {
            String title = cleanName.isEmpty() ? "本地包直播" : cleanName;
            upsertCustomLiveSource(a, title + " (" + pkg.liveChannels + "台)", pkg.origin);
            a.toast("本地播放列表导入成功（共 " + pkg.liveChannels + " 个频道）");
            if (!a.isTvDevice()) MobileShell.show(a);
            else a.refresh();
        } else {
            saveConfig(a, pkg.config, pkg.origin, null, cleanName, null);
        }
    }

    static final class SavedState {
        final Cms.Config config;
        final String configOrigin;

        SavedState(Cms.Config config, String configOrigin) {
            this.config = config;
            this.configOrigin = configOrigin;
        }
    }

    static ConfigStore.PointerStore pointerStoreFor(final MainActivity a) {
        return new ConfigStore.PointerStore() {
            @Override
            public ConfigStore.PointerSnapshot readCurrentPointers() {
                String curOrigin =
                        a.prefs.contains(Prefs.ORIGIN)
                                ? a.prefs.getString(Prefs.ORIGIN, null)
                                : null;
                String curSelected =
                        a.prefs.contains(Prefs.SELECTED_SITE)
                                ? a.prefs.getString(Prefs.SELECTED_SITE, null)
                                : null;
                return new ConfigStore.PointerSnapshot(
                        curOrigin, curSelected, new SavedState(a.config, a.configOrigin));
            }

            @Override
            public void applyPointers(ConfigStore.PointerSnapshot snapshot) {
                if (snapshot == null || a.prefs == null) return;
                android.content.SharedPreferences.Editor editor = a.prefs.edit();
                if (snapshot.origin != null) {
                    editor.putString(Prefs.ORIGIN, snapshot.origin);
                } else {
                    editor.remove(Prefs.ORIGIN);
                }
                if (snapshot.selectedSite != null) {
                    editor.putString(Prefs.SELECTED_SITE, snapshot.selectedSite);
                } else {
                    editor.remove(Prefs.SELECTED_SITE);
                }
                editor.remove(Prefs.RECOVERED_SKIP_SITE);
                if (snapshot.stateTag instanceof SavedState) {
                    SavedState saved = (SavedState) snapshot.stateTag;
                    String raw = saved.config != null ? saved.config.raw : null;
                    if (raw != null && !raw.isEmpty()) {
                        editor.putString(
                                Prefs.ACTIVE_SUBSCRIPTION_ID,
                                ConfigStore.subscriptionIdentity(snapshot.origin, raw));
                    } else {
                        editor.remove(Prefs.ACTIVE_SUBSCRIPTION_ID);
                    }
                }
                editor.apply();
            }
        };
    }

    static void saveConfig(MainActivity a, Cms.Config c, String origin) throws Exception {
        saveConfig(a, c, origin, null, null);
    }

    static void saveConfig(
            final MainActivity a, Cms.Config c, String origin, final Runnable onCommitted)
            throws Exception {
        saveConfig(a, c, origin, null, onCommitted);
    }

    static void saveConfig(
            final MainActivity a,
            Cms.Config c,
            String origin,
            String explicitSelectedSite,
            final Runnable onCommitted)
            throws Exception {
        saveConfig(a, c, origin, explicitSelectedSite, null, onCommitted);
    }

    static void saveConfig(
            final MainActivity a,
            Cms.Config c,
            String origin,
            String explicitSelectedSite,
            String explicitCustomName,
            final Runnable onCommitted)
            throws Exception {
        a.configImportSeq.incrementAndGet();
        if (!c.warehouse.isEmpty()) origin = c.warehouse;
        else if (!c.origin.isEmpty()) origin = c.origin;
        if (origin == null) origin = "";
        final ConfigLibrary library =
                a.configStore != null ? new ConfigLibrary(a.configStore.directory) : null;
        String selected = a.prefs.getString(Prefs.SELECTED_SITE, "");
        final boolean isLocalFile = ConfigLibrary.isLocalFileOrigin(origin);
        final boolean recordInLibrary = library != null;
        final Cms.Config previousConfig = a.config;
        final String previousOrigin = a.configOrigin;
        final String previousSelected = selected;
        final boolean snapshotPrivate = a.privateMode;
        String existingLibraryName = "";
        String existingPrevName = "";
        if (recordInLibrary) {
            try {
                String id = ConfigLibrary.identity(origin, c.raw);
                String previousId =
                        a.config == null
                                ? ""
                                : ConfigLibrary.identity(a.configOrigin, a.config.raw);
                if (explicitSelectedSite == null || explicitSelectedSite.isEmpty()) {
                    if (!id.equals(previousId)) {
                        selected = "";
                    }
                }
                for (ConfigLibrary.Entry entry : library.entries()) {
                    if (id.equals(entry.id)) {
                        if (explicitSelectedSite == null
                                || explicitSelectedSite.isEmpty()) {
                            if (!id.equals(previousId)) selected = entry.selected;
                        }
                        if (entry.name != null && !entry.name.trim().isEmpty()) {
                            existingLibraryName = entry.name.trim();
                        }
                    }
                    if (!previousId.isEmpty()
                            && previousId.equals(entry.id)
                            && entry.name != null
                            && !entry.name.trim().isEmpty()) {
                        existingPrevName = entry.name.trim();
                    }
                }
            } catch (Exception e) {
                if (a.isTvDevice()) throw e;
            }
        }
        if (explicitSelectedSite != null && !explicitSelectedSite.isEmpty()) {
            selected = explicitSelectedSite;
        }
        final String rawConfig = c.raw;
        final String targetOrigin = origin;
        String cleanExplicitName = explicitCustomName == null ? "" : explicitCustomName.trim();
        final String rememberedName =
                !cleanExplicitName.isEmpty()
                        ? cleanExplicitName
                        : (!existingLibraryName.isEmpty() ? existingLibraryName : configName(c));
        final String previousRememberedName =
                !existingPrevName.isEmpty() ? existingPrevName : configName(previousConfig);
        final String rememberedSelected = selected;
        EmbyEngine.reattachSavedLibraries(a, c);
        SourcePicker.applyEdits(a, c, targetOrigin);
        String currentKey = selected;
        boolean hasSelected = false;
        Cms.Site firstAvailable = null;
        for (Cms.Site s : c.sites) {
            if (available(a, c, s)) {
                if (firstAvailable == null) firstAvailable = s;
                if (s.key.equals(currentKey)) hasSelected = true;
            }
        }
        final String nextSelectedSite =
                !hasSelected && firstAvailable != null
                        ? firstAvailable.key
                        : (hasSelected ? currentKey : null);
        final ConfigStore store = a.configStore;
        final ConfigStore.PointerStore pointerStore = pointerStoreFor(a);
        final ConfigStore.PointerSnapshot nextPointers =
                new ConfigStore.PointerSnapshot(
                        targetOrigin, nextSelectedSite, new SavedState(c, targetOrigin));
        final Runnable applyCommittedUi =
                () -> {
                    a.closeEngines();
                    a.config = c;
                    a.configOrigin = targetOrigin;
                    if (!isLocalFile) {
                        CloudSyncDialog.onSubscriptionSaved(a, targetOrigin, c.raw);
                    }
                    a.back.clear();
                    a.current = new MainActivity.Screen(a::home);
                    a.current.render.run();
                    a.restore(a.current);
                    a.toast("已导入 " + c.sites.size() + " 个来源");
                    if (onCommitted != null) {
                        onCommitted.run();
                    }
                };
        if (store != null) {
            store.saveAsync(
                    rawConfig,
                    nextPointers,
                    pointerStore,
                    (seq, committed) -> {
                        if (recordInLibrary) {
                            try {
                                if (previousConfig != null
                                        && previousConfig.raw != null
                                        && !previousConfig.raw.isEmpty()) {
                                    library.remember(
                                            previousConfig.raw,
                                            previousOrigin,
                                            previousRememberedName,
                                            previousSelected);
                                }
                                library.remember(
                                        rawConfig,
                                        targetOrigin,
                                        rememberedName,
                                        rememberedSelected);
                            } catch (Exception ignored) {
                            }
                        }
                        a.ui.post(
                                () -> {
                                    if (store.latestWriteSeq() != seq
                                            || a.isFinishing()
                                            || a.isDestroyed()
                                            || a.switchingPrivacy
                                            || a.privateMode != snapshotPrivate) {
                                        return;
                                    }
                                    applyCommittedUi.run();
                                });
                    },
                    (seq, error, rolledBackTo) ->
                            a.ui.post(
                                    () -> {
                                        if (store.latestWriteSeq() != seq
                                                || a.isFinishing()
                                                || a.isDestroyed()) {
                                            return;
                                        }
                                        if (rolledBackTo != null
                                                && rolledBackTo.stateTag instanceof SavedState) {
                                            SavedState prev = (SavedState) rolledBackTo.stateTag;
                                            a.closeEngines();
                                            a.config = prev.config;
                                            a.configOrigin =
                                                    prev.configOrigin == null
                                                            ? ""
                                                            : prev.configOrigin;
                                            if (a.current != null && a.player == null) {
                                                a.refresh();
                                            }
                                        }
                                        a.notice("配置保存失败，已回滚至原配置：" + a.message(error));
                                    }));
        } else {
            pointerStore.applyPointers(nextPointers);
            applyCommittedUi.run();
        }
    }

    static String configName(Cms.Config config) {
        if (config == null || config.sites.isEmpty()) return "我的订阅";
        List<SubscriptionManager.MultiSourceMeta> multi =
                SubscriptionManager.readMultiSourceMeta(config.raw);
        if (multi.size() >= 2) {
            List<String> names = new ArrayList<String>(multi.size());
            for (SubscriptionManager.MultiSourceMeta m : multi) {
                if (!m.name.isEmpty()) names.add(m.name);
            }
            return SubscriptionManager.mergedSubscriptionName(names)
                    + " · "
                    + config.sites.size()
                    + " 个片源";
        }
        return config.sites.get(0).name
                + (config.sites.size() > 1 ? " · " + config.sites.size() + " 个片源" : "");
    }

    static void rememberConfig(MainActivity a, ConfigLibrary library) throws Exception {
        if (a.config != null && a.config.raw != null && !a.config.raw.isEmpty())
            library.remember(
                    a.config.raw,
                    a.configOrigin,
                    configName(a.config),
                    a.prefs.getString(Prefs.SELECTED_SITE, ""));
    }
}
