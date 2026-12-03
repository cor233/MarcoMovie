// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.app.Activity;
import android.content.Context;
import android.net.Uri;
import android.os.Build;
import com.github.catvod.crawler.Spider;
import com.github.catvod.crawler.SpiderApi;
import dalvik.system.DexClassLoader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.lang.ref.WeakReference;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URLDecoder;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Lean API 14+ CatVod / TVBox CSP JAR spider host for Marco Movie Lite.
 *
 * <p>Supports {@code type=3} {@code csp_*} spider JARs, plugin {@code /proxy} loopback callbacks,
 * dead external Go-proxy detection/unwrapping ({@code 127.0.0.1:10078} / {@code 10172}), and
 * graceful error reporting when third-party JARs require newer Android APIs on Android 4.x boxes.
 */
public final class LiteCspEngine {
    private static final int MAX_JAR_BYTES = 48 * 1024 * 1024;
    private static final Map<String, DexClassLoader> LOADERS =
            new ConcurrentHashMap<String, DexClassLoader>();
    private static final Map<String, Spider> SPIDERS =
            new ConcurrentHashMap<String, Spider>();
    private static final Set<ClassLoader> ALL_LOADERS =
            Collections.synchronizedSet(new LinkedHashSet<ClassLoader>());
    private static final Object LOAD_LOCK = new Object();
    private static volatile DexClassLoader activeProxyLoader;
    private static volatile WeakReference<Activity> foregroundActivity =
            new WeakReference<Activity>(null);

    public interface PluginMediaCallback {
        void onDanmaku(String urlOrPath);

        void onSubtitle(String urlOrPath);
    }

    private static volatile PluginMediaCallback mediaCallback;

    // Dead external loopback proxy cache (e.g. 127.0.0.1:10078 aliproxy on 32-bit TVs)
    private static final long LOOPBACK_PROBE_TTL_MS = 8000L;
    private static final Map<Integer, long[]> LOOPBACK_PORT_CACHE =
            new ConcurrentHashMap<Integer, long[]>();

    private LiteCspEngine() {}

    public static void setMediaCallback(PluginMediaCallback cb) {
        mediaCallback = cb;
    }

    public static void attachActivity(Activity activity) {
        foregroundActivity = new WeakReference<Activity>(activity);
        if (activity != null) {
            LiteLocalProxy.ensureStarted(activity.getApplicationContext());
            synchronized (ALL_LOADERS) {
                for (ClassLoader cl : ALL_LOADERS) {
                    syncActivityToLoader(cl, activity);
                }
            }
        }
    }

    public static int proxyPort() {
        return LiteLocalProxy.currentPort();
    }

    public static void onPluginDanmaku(String path) {
        PluginMediaCallback cb = mediaCallback;
        if (cb != null && path != null && path.trim().length() > 0) {
            cb.onDanmaku(path.trim());
        }
    }

    public static void onPluginSubtitle(String path) {
        PluginMediaCallback cb = mediaCallback;
        if (cb != null && path != null && path.trim().length() > 0) {
            cb.onSubtitle(path.trim());
        }
    }

    public static boolean isEligible(LiteCatalog.Site site) {
        if (site == null || site.type != 3) return false;
        String api = site.api == null ? "" : site.api.trim();
        if (!api.startsWith("csp_") || api.length() <= 4) return false;
        String jarSpec = site.effectiveJar();
        return jarSpec != null
                && (jarSpec.startsWith("http://")
                        || jarSpec.startsWith("https://")
                        || jarSpec.startsWith("file://"));
    }

    public static void clearCache() {
        for (Spider s : SPIDERS.values()) {
            try {
                s.destroy();
            } catch (Throwable ignored) {
            }
        }
        SPIDERS.clear();
        LOADERS.clear();
        ALL_LOADERS.clear();
        activeProxyLoader = null;
    }

    public static JSONObject home(Context context, LiteCatalog.Site site) throws Exception {
        Spider spider = getOrCreateSpider(context, site);
        String raw = spider.homeContent(true);
        JSONObject out = parseSpiderJson(raw);
        if ((out.optJSONArray("list") == null || out.optJSONArray("list").length() == 0)) {
            try {
                String hv = spider.homeVideoContent();
                if (hv != null && hv.trim().startsWith("{")) {
                    JSONObject hvObj = new JSONObject(hv.trim());
                    JSONArray list = hvObj.optJSONArray("list");
                    if (list != null && list.length() > 0) {
                        out.put("list", list);
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        return out;
    }

    public static JSONObject category(
            Context context,
            LiteCatalog.Site site,
            String tid,
            int page,
            Map<String, String> filters)
            throws Exception {
        Spider spider = getOrCreateSpider(context, site);
        HashMap<String, String> extMap = new HashMap<String, String>();
        if (filters != null) extMap.putAll(filters);
        String raw =
                spider.categoryContent(
                        tid == null ? "" : tid,
                        String.valueOf(Math.max(1, page)),
                        !extMap.isEmpty(),
                        extMap);
        return parseSpiderJson(raw);
    }

    public static JSONObject detail(Context context, LiteCatalog.Site site, String vodId)
            throws Exception {
        Spider spider = getOrCreateSpider(context, site);
        List<String> ids = new ArrayList<String>(1);
        ids.add(vodId == null ? "" : vodId);
        String raw = spider.detailContent(ids);
        return parseSpiderJson(raw);
    }

    public static JSONObject search(
            Context context, LiteCatalog.Site site, String keyword, int page) throws Exception {
        Spider spider = getOrCreateSpider(context, site);
        String raw;
        if (page > 1) {
            raw = spider.searchContent(keyword == null ? "" : keyword, false, String.valueOf(page));
        } else {
            raw = spider.searchContent(keyword == null ? "" : keyword, false);
        }
        return parseSpiderJson(raw);
    }

    public static JSONObject player(
            Context context, LiteCatalog.Site site, String flag, String id) throws Exception {
        Spider spider = getOrCreateSpider(context, site);
        List<String> vipFlags = new ArrayList<String>();
        String raw = spider.playerContent(flag == null ? "" : flag, id == null ? "" : id, vipFlags);
        return parseSpiderJson(raw);
    }

    public static String action(Context context, LiteCatalog.Site site, String actionCode)
            throws Exception {
        Spider spider = getOrCreateSpider(context, site);
        String res = spider.action(actionCode == null ? "" : actionCode);
        return res == null ? "" : res;
    }

    private static JSONObject parseSpiderJson(String raw) throws Exception {
        if (raw == null || raw.trim().isEmpty()) {
            return new JSONObject();
        }
        String trimmed = raw.trim();
        int obj = trimmed.indexOf('{');
        if (obj > 0) trimmed = trimmed.substring(obj);
        return new JSONObject(trimmed);
    }

    private static Spider getOrCreateSpider(Context context, LiteCatalog.Site site)
            throws Exception {
        if (context == null) throw new IOException("缺少 Android Context，无法加载 Spider 插件");
        Context app = context.getApplicationContext();
        LiteLocalProxy.ensureStarted(app);
        String jarSpec = site.effectiveJar();
        if (jarSpec == null || jarSpec.trim().isEmpty()) {
            throw new IOException("当前站点未声明可用的 Spider JAR 地址");
        }
        String className = "com.github.catvod.spider." + site.api.trim().substring(4);
        String extStr = resolveExtString(site);
        String spiderCacheKey = jarSpec + "|" + className + "|" + sha256Hex(extStr.getBytes("UTF-8"));
        Spider existing = SPIDERS.get(spiderCacheKey);
        if (existing != null) {
            ClassLoader cl = existing.getClass().getClassLoader();
            if (cl instanceof DexClassLoader) activeProxyLoader = (DexClassLoader) cl;
            syncProxyPortToLoader(cl, proxyPort());
            return existing;
        }

        DexClassLoader loader = loadJarClassLoader(app, jarSpec, site.headers);
        activeProxyLoader = loader;
        syncProxyPortToLoader(loader, proxyPort());
        Activity act = foregroundActivity.get();
        if (act != null) syncActivityToLoader(loader, act);

        try {
            Class<?> cls = loader.loadClass(className);
            Object obj = cls.newInstance();
            if (!(obj instanceof Spider)) {
                throw new IOException("插件类未继承 Spider：" + className);
            }
            Spider spider = (Spider) obj;
            spider.siteKey = site.key == null ? "" : site.key;
            try {
                spider.initApi(new SpiderApi());
            } catch (Throwable ignored) {
            }
            spider.init(app, extStr);
            SPIDERS.put(spiderCacheKey, spider);
            return spider;
        } catch (LinkageError le) {
            throw new IOException(
                    "该插件 JAR 需要更高版本 Android 系统 API（" + le.getClass().getSimpleName() + "），当前旧系统不支持",
                    le);
        } catch (ClassNotFoundException cnfe) {
            throw new IOException("插件 JAR 中未找到爬虫类：" + className, cnfe);
        }
    }

    private static String resolveExtString(LiteCatalog.Site site) {
        if (site == null || site.ext == null || JSONObject.NULL.equals(site.ext)) return "";
        String raw = site.ext.toString().trim();
        if (raw.startsWith("http://") || raw.startsWith("https://")) {
            try {
                String fetched =
                        LiteCatalog.fetchText(
                                raw,
                                LiteCatalog.safeSiteMediaHeaders(
                                        site.api, raw, site.headers));
                if (fetched != null && fetched.trim().length() > 0) {
                    return fetched.trim();
                }
            } catch (Throwable ignored) {
            }
        }
        return raw;
    }

    private static DexClassLoader loadJarClassLoader(
            Context app, String jarSpec, Map<String, String> headers) throws Exception {
        DexClassLoader cached = LOADERS.get(jarSpec);
        if (cached != null) return cached;

        synchronized (LOAD_LOCK) {
            cached = LOADERS.get(jarSpec);
            if (cached != null) return cached;

            String[] parts = jarSpec.split(";md5;", 2);
            String jarUrl = parts[0].trim();
            String expectedMd5 = parts.length == 2 ? parts[1].trim().toLowerCase(Locale.ROOT) : "";

            File cspDir = new File(app.getFilesDir(), "csp");
            if (!cspDir.exists()) cspDir.mkdirs();
            String keyHash = sha256Hex(jarSpec.getBytes("UTF-8")).substring(0, 24);
            File jarFile = new File(cspDir, "spider_" + keyHash + ".jar");

            boolean needDownload = !jarFile.exists() || jarFile.length() < 128;
            if (!needDownload && expectedMd5.length() == 32) {
                String actualMd5 = md5FileHex(jarFile);
                if (!expectedMd5.equals(actualMd5)) {
                    needDownload = true;
                }
            }
            if (needDownload) {
                downloadJarToFile(jarUrl, headers, jarFile);
            }
            if (!hasDexEntry(jarFile)) {
                jarFile.delete();
                throw new IOException("下载的插件包不是有效的 Android DEX JAR");
            }

            File optDir = new File(app.getCacheDir(), "csp-opt-" + keyHash);
            if (!optDir.exists()) optDir.mkdirs();
            File nativeDir = new File(app.getFilesDir(), "csp-lib-" + keyHash);
            extractNativeLibs(jarFile, nativeDir);

            DexClassLoader loader =
                    new DexClassLoader(
                            jarFile.getAbsolutePath(),
                            optDir.getAbsolutePath(),
                            nativeDir.exists() ? nativeDir.getAbsolutePath() : null,
                            app.getClassLoader());
            initLoaderEnvironment(app, loader);
            LOADERS.put(jarSpec, loader);
            ALL_LOADERS.add(loader);
            return loader;
        }
    }

    private static void initLoaderEnvironment(Context app, ClassLoader loader) {
        syncProxyPortToLoader(loader, proxyPort());
        String[] initClasses = {
            "com.github.catvod.spider.Init", "com.github.catvod.spider.InitOrigin"
        };
        for (int i = 0; i < initClasses.length; i++) {
            try {
                Class<?> initCls = loader.loadClass(initClasses[i]);
                Method m = initCls.getMethod("init", Context.class);
                m.invoke(null, app);
            } catch (Throwable ignored) {
            }
        }
        Activity act = foregroundActivity.get();
        if (act != null) syncActivityToLoader(loader, act);
    }

    private static void syncActivityToLoader(ClassLoader loader, Activity activity) {
        if (loader == null || activity == null) return;
        String[] initClasses = {
            "com.github.catvod.spider.Init", "com.github.catvod.spider.InitOrigin"
        };
        for (int i = 0; i < initClasses.length; i++) {
            try {
                Class<?> cls = loader.loadClass(initClasses[i]);
                try {
                    Method setAct = cls.getMethod("setActivity", Activity.class);
                    setAct.invoke(null, activity);
                    continue;
                } catch (Throwable ignored) {
                }
                Field[] fields = cls.getDeclaredFields();
                for (int j = 0; j < fields.length; j++) {
                    Field f = fields[j];
                    if (Modifier.isStatic(f.getModifiers())
                            && Activity.class.isAssignableFrom(f.getType())) {
                        f.setAccessible(true);
                        f.set(null, activity);
                    }
                }
            } catch (Throwable ignored) {
            }
        }
    }

    private static void syncProxyPortToLoader(ClassLoader loader, int port) {
        if (loader == null || port <= 0) return;
        try {
            com.github.catvod.Proxy.set(port);
        } catch (Throwable ignored) {
        }
        String[] proxyClasses = {
            "com.github.catvod.spider.Proxy",
            "com.github.catvod.spider.ProxyOrigin",
            "com.github.catvod.Proxy"
        };
        for (int i = 0; i < proxyClasses.length; i++) {
            try {
                Class<?> cls = loader.loadClass(proxyClasses[i]);
                try {
                    Method setM = cls.getMethod("set", int.class);
                    setM.invoke(null, Integer.valueOf(port));
                } catch (Throwable ignored) {
                }
                Field[] fields = cls.getDeclaredFields();
                Field singleInt = null;
                int intCount = 0;
                for (int j = 0; j < fields.length; j++) {
                    Field f = fields[j];
                    if (Modifier.isStatic(f.getModifiers())
                            && !Modifier.isFinal(f.getModifiers())
                            && f.getType() == int.class) {
                        intCount++;
                        singleInt = f;
                        if ("port".equalsIgnoreCase(f.getName()) || "a".equals(f.getName())) {
                            f.setAccessible(true);
                            f.setInt(null, port);
                        }
                    }
                }
                if (intCount == 1 && singleInt != null) {
                    singleInt.setAccessible(true);
                    singleInt.setInt(null, port);
                }
            } catch (Throwable ignored) {
            }
        }
    }

    static Object[] invokeProxy(Context app, Map<String, String> params) {
        List<ClassLoader> candidates = new ArrayList<ClassLoader>();
        if (activeProxyLoader != null) candidates.add(activeProxyLoader);
        synchronized (ALL_LOADERS) {
            for (ClassLoader cl : ALL_LOADERS) {
                if (cl != null && !candidates.contains(cl)) candidates.add(cl);
            }
        }
        String[] proxyClasses = {
            "com.github.catvod.spider.Proxy", "com.github.catvod.spider.ProxyOrigin"
        };
        for (int i = 0; i < candidates.size(); i++) {
            ClassLoader cl = candidates.get(i);
            for (int j = 0; j < proxyClasses.length; j++) {
                try {
                    Class<?> cls = cl.loadClass(proxyClasses[j]);
                    Method proxyMethod = cls.getMethod("proxy", Map.class);
                    Object result = proxyMethod.invoke(null, params);
                    if (result instanceof Object[] && ((Object[]) result).length >= 3) {
                        return (Object[]) result;
                    }
                } catch (Throwable ignored) {
                }
            }
        }
        return null;
    }

    private static void downloadJarToFile(
            String url, Map<String, String> headers, File target) throws IOException {
        if (url.startsWith("file://")) {
            File src = new File(Uri.parse(url).getPath());
            if (!src.exists()) throw new IOException("本地插件文件不存在：" + url);
            copyFile(src, target);
            return;
        }
        Request.Builder rb = new Request.Builder().url(url).header("User-Agent", LiteCatalog.USER_AGENT);
        if (headers != null) {
            for (Map.Entry<String, String> e : headers.entrySet()) {
                if (e.getKey() != null && e.getValue() != null) {
                    rb.header(e.getKey(), e.getValue());
                }
            }
        }
        Response resp = Spider.client().newCall(rb.build()).execute();
        try {
            if (!resp.isSuccessful()) {
                throw new IOException("下载 Spider JAR 失败：HTTP " + resp.code());
            }
            ResponseBody body = resp.body();
            if (body == null) throw new IOException("Spider JAR 响应为空");
            File tmp = new File(target.getParentFile(), target.getName() + ".tmp");
            InputStream in = body.byteStream();
            FileOutputStream fos = new FileOutputStream(tmp);
            try {
                byte[] buf = new byte[16384];
                int n;
                int total = 0;
                while ((n = in.read(buf)) != -1) {
                    total += n;
                    if (total > MAX_JAR_BYTES) {
                        throw new IOException("Spider JAR 超过 48MB 上限");
                    }
                    fos.write(buf, 0, n);
                }
                fos.flush();
            } finally {
                try {
                    fos.close();
                } catch (Throwable ignored) {
                }
                try {
                    in.close();
                } catch (Throwable ignored) {
                }
            }
            if (target.exists()) target.delete();
            if (!tmp.renameTo(target)) {
                copyFile(tmp, target);
                tmp.delete();
            }
        } finally {
            resp.close();
        }
    }

    private static boolean hasDexEntry(File jarFile) {
        ZipFile zf = null;
        try {
            zf = new ZipFile(jarFile);
            return zf.getEntry("classes.dex") != null;
        } catch (Throwable ignored) {
            return false;
        } finally {
            if (zf != null) {
                try {
                    zf.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    @SuppressWarnings("deprecation")
    private static void extractNativeLibs(File jarFile, File nativeDir) {
        String abi = Build.CPU_ABI != null && Build.CPU_ABI.length() > 0 ? Build.CPU_ABI : "armeabi-v7a";
        String[] prefixes = {
            "lib/" + abi + "/", "jni/" + abi + "/", "lib/armeabi-v7a/", "jni/armeabi-v7a/", "lib/armeabi/"
        };
        ZipFile zf = null;
        try {
            zf = new ZipFile(jarFile);
            Enumeration<? extends ZipEntry> en = zf.entries();
            while (en.hasMoreElements()) {
                ZipEntry entry = en.nextElement();
                if (entry.isDirectory()) continue;
                String name = entry.getName();
                if (!name.endsWith(".so")) continue;
                String matchedPrefix = null;
                for (int i = 0; i < prefixes.length; i++) {
                    if (name.startsWith(prefixes[i])) {
                        matchedPrefix = prefixes[i];
                        break;
                    }
                }
                if (matchedPrefix == null) continue;
                String fileName = name.substring(matchedPrefix.length());
                if (fileName.indexOf('/') >= 0 || fileName.contains("..")) continue;
                if (!nativeDir.exists()) nativeDir.mkdirs();
                File out = new File(nativeDir, fileName);
                if (out.exists() && out.length() == entry.getSize()) continue;
                InputStream in = zf.getInputStream(entry);
                FileOutputStream fos = new FileOutputStream(out);
                try {
                    byte[] buf = new byte[16384];
                    int n;
                    while ((n = in.read(buf)) != -1) fos.write(buf, 0, n);
                } finally {
                    try {
                        fos.close();
                    } catch (Throwable ignored) {
                    }
                    try {
                        in.close();
                    } catch (Throwable ignored) {
                    }
                }
            }
        } catch (Throwable ignored) {
        } finally {
            if (zf != null) {
                try {
                    zf.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    private static void copyFile(File src, File dst) throws IOException {
        java.io.FileInputStream in = new java.io.FileInputStream(src);
        FileOutputStream out = new FileOutputStream(dst);
        try {
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) != -1) out.write(buf, 0, n);
        } finally {
            try {
                out.close();
            } catch (Throwable ignored) {
            }
            try {
                in.close();
            } catch (Throwable ignored) {
            }
        }
    }

    private static String sha256Hex(byte[] data) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            return toHex(md.digest(data));
        } catch (Exception e) {
            return String.valueOf(data.length);
        }
    }

    private static String md5FileHex(File file) {
        java.io.FileInputStream in = null;
        try {
            MessageDigest md = MessageDigest.getInstance("MD5");
            in = new java.io.FileInputStream(file);
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) != -1) md.update(buf, 0, n);
            return toHex(md.digest());
        } catch (Exception e) {
            return "";
        } finally {
            if (in != null) {
                try {
                    in.close();
                } catch (Throwable ignored) {
                }
            }
        }
    }

    private static String toHex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (int i = 0; i < bytes.length; i++) {
            int v = bytes[i] & 0xff;
            if (v < 16) sb.append('0');
            sb.append(Integer.toHexString(v));
        }
        return sb.toString();
    }

    // -------------------------------------------------------------------------
    // Dead external loopback proxy detection & unwrapping (backported from TV)
    // -------------------------------------------------------------------------

    public static int extractExternalLoopbackPort(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return -1;
        String lower = rawUrl.trim().toLowerCase(Locale.ROOT);
        if (!lower.startsWith("http://127.0.0.1:") && !lower.startsWith("http://localhost:")) {
            return -1;
        }
        int colon = lower.indexOf(':', 7);
        if (colon < 0) return -1;
        int end = lower.indexOf('/', colon + 1);
        if (end < 0) end = lower.indexOf('?', colon + 1);
        if (end < 0) end = lower.length();
        try {
            int port = Integer.parseInt(lower.substring(colon + 1, end));
            if (port <= 0 || port > 65535) return -1;
            if (port == proxyPort() || LiteMediaProxy.isActiveProxyPort(port)) return -1;
            return port;
        } catch (Exception ignored) {
            return -1;
        }
    }

    public static boolean isLoopbackPortReachable(int port) {
        if (port <= 0 || port > 65535) return false;
        long now = System.currentTimeMillis();
        long[] cached = LOOPBACK_PORT_CACHE.get(Integer.valueOf(port));
        if (cached != null && now - cached[1] < LOOPBACK_PROBE_TTL_MS) {
            return cached[0] == 1L;
        }
        boolean ok = false;
        Socket s = new Socket();
        try {
            s.connect(new InetSocketAddress("127.0.0.1", port), 120);
            ok = true;
        } catch (Throwable ignored) {
            ok = false;
        } finally {
            try {
                s.close();
            } catch (Throwable ignored) {
            }
        }
        LOOPBACK_PORT_CACHE.put(Integer.valueOf(port), new long[] {ok ? 1L : 0L, now});
        return ok;
    }

    public static void clearLoopbackPortCache() {
        LOOPBACK_PORT_CACHE.clear();
    }

    public static boolean isUnreachableExternalLoopbackUrl(String rawUrl) {
        int port = extractExternalLoopbackPort(rawUrl);
        return port > 0 && !isLoopbackPortReachable(port);
    }

    public static boolean isDeadExternalLoopbackUrl(String rawUrl) {
        return isUnreachableExternalLoopbackUrl(rawUrl);
    }

    public static String unwrapDeadLoopbackUrl(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return "";
        String unwrapped = unwrapUnreachableLoopbackProxyUrl(rawUrl, null);
        return unwrapped.length() > 0 ? unwrapped : rawUrl;
    }

    public static boolean isGoProxyLineName(String lineName) {
        if (lineName == null || lineName.trim().isEmpty()) return false;
        String upper = lineName.trim().toUpperCase(Locale.ROOT);
        return upper.contains("GO原画")
                || upper.contains("GO原畫")
                || upper.contains("GOPROXY")
                || upper.contains("ALIPROXY");
    }

    public static boolean isDeadGoProxyLine(String lineName) {
        return isGoProxyLineName(lineName) && !isLoopbackPortReachable(10078);
    }

    /**
     * Unwraps a nested {@code ?url=...} + {@code ?header=...} target from a dead external loopback
     * Go proxy URL, or reroutes {@code /proxy?do=...} to Lite's active {@link LiteLocalProxy}.
     */
    public static String unwrapUnreachableLoopbackProxyUrl(
            String rawUrl, Map<String, String> headersOut) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return "";
        int port = extractExternalLoopbackPort(rawUrl);
        if (port <= 0 || isLoopbackPortReachable(port)) return rawUrl;
        int q = rawUrl.indexOf('?');
        if (q < 0) return "";
        String path = rawUrl.substring(0, q);
        String query = rawUrl.substring(q + 1);
        Map<String, String> params = LiteLocalProxy.parseQuery(query);
        String nestedUrl = params.get("url");
        if (nestedUrl != null
                && (nestedUrl.startsWith("http://") || nestedUrl.startsWith("https://"))
                && extractExternalLoopbackPort(nestedUrl) <= 0) {
            String nestedHeader = params.get("header");
            if (nestedHeader == null) nestedHeader = params.get("headers");
            if (nestedHeader != null && headersOut != null && nestedHeader.trim().startsWith("{")) {
                try {
                    JSONObject ho = new JSONObject(nestedHeader.trim());
                    Iterator<String> it = ho.keys();
                    while (it.hasNext()) {
                        String k = it.next();
                        String v = ho.optString(k, "").trim();
                        if (k != null && !v.isEmpty()) headersOut.put(k, v);
                    }
                } catch (Throwable ignored) {
                }
            }
            return nestedUrl;
        }
        String doParam = params.get("do");
        if (doParam != null && !doParam.isEmpty() && path.toLowerCase(Locale.ROOT).endsWith("/proxy")) {
            return "http://127.0.0.1:" + proxyPort() + "/proxy?" + query;
        }
        return "";
    }
}
