// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Unified multi-protocol source dispatcher for Marco Movie Lite (API 14+).
 *
 * <p>Routes catalog, category, detail, search, and playback resolution seamlessly across:
 * <ul>
 *   <li>MacCMS XML / JSON ({@code type=0/1})
 *   <li>Remote T4 HTTP JSON ({@code type=4})
 *   <li>Native Pure-Java Declarative Engines ({@code csp_AppYsV2/AppV2/AppFox/AppGet/AppShark/AppQi},
 *       {@code csp_XBPQ}, {@code csp_XYQHiker/XYQBiu}, {@code csp_Alist/alist://}, {@code csp_WebDAV/webdav://})
 *   <li>Dynamic CatVod / TVBox CSP JAR Spiders ({@code type=3} {@code csp_*} with resolved JAR)
 *   <li>Embedded WebView sniffing fallback ({@code type=0} parses &amp; {@code parse=1}/{@code jx=1})
 * </ul>
 */
public final class LiteSourceEngine {
    public static final int ENGINE_UNSUPPORTED = 0;
    public static final int ENGINE_CMS = 1;
    public static final int ENGINE_T4 = 2;
    public static final int ENGINE_DECLARATIVE = 3;
    public static final int ENGINE_CSP = 4;
    public static final int ENGINE_EMBY = 5;

    public static final class PlayResolution {
        public final String url;
        public final Map<String, String> headers;
        public final String mode;
        public final String parseName;
        public final String danmakuUrl;
        public final String subtitleUrl;
        public final String rawUrl;

        public PlayResolution(
                String url,
                Map<String, String> headers,
                String mode,
                String parseName,
                String danmakuUrl,
                String subtitleUrl,
                String rawUrl) {
            this.url = url == null ? "" : url;
            this.headers =
                    headers == null || headers.isEmpty()
                            ? Collections.<String, String>emptyMap()
                            : Collections.unmodifiableMap(
                                    new LinkedHashMap<String, String>(headers));
            this.mode = mode == null ? "direct" : mode;
            this.parseName = parseName == null ? "" : parseName;
            this.danmakuUrl = danmakuUrl == null ? "" : danmakuUrl;
            this.subtitleUrl = subtitleUrl == null ? "" : subtitleUrl;
            this.rawUrl = rawUrl == null ? "" : rawUrl;
        }
    }

    private LiteSourceEngine() {}

    public static int engineKind(LiteCatalog.Site site) {
        if (site == null) return ENGINE_UNSUPPORTED;
        if (site.api != null && site.api.startsWith("emby://account/")) {
            return ENGINE_EMBY;
        }
        if (LiteT4Engine.isEligible(site)) {
            return ENGINE_T4;
        }
        if (LiteDeclarativeEngine.isNativeSupported(site)) {
            return ENGINE_DECLARATIVE;
        }
        if (LiteCspEngine.isEligible(site)) {
            return ENGINE_CSP;
        }
        if (LiteCatalog.Site.STATUS_OK.equals(site.capabilityStatus())) {
            return ENGINE_CMS;
        }
        return ENGINE_UNSUPPORTED;
    }

    public static String engineBadge(LiteCatalog.Site site) {
        int kind = engineKind(site);
        if (kind == ENGINE_EMBY) return "Emby";
        if (kind == ENGINE_T4) return "T4";
        if (kind == ENGINE_DECLARATIVE) {
            int dk = LiteDeclarativeEngine.detectKind(site);
            if (dk == LiteDeclarativeEngine.KIND_ALIST) return "AList";
            if (dk == LiteDeclarativeEngine.KIND_WEBDAV) return "WebDAV";
            if (dk == LiteDeclarativeEngine.KIND_APP_CMS) return "AppCMS";
            if (dk == LiteDeclarativeEngine.KIND_XBPQ) return "XBPQ";
            if (dk == LiteDeclarativeEngine.KIND_XYQ) return "XYQ";
            return "规则";
        }
        if (kind == ENGINE_CSP) return "JAR插件";
        if (kind == ENGINE_CMS) return site != null && site.type == 0 ? "XML" : "CMS";
        return "不支持";
    }

    public static boolean isFolderLikeSite(LiteCatalog.Site site) {
        int dk = LiteDeclarativeEngine.detectKind(site);
        return dk == LiteDeclarativeEngine.KIND_ALIST || dk == LiteDeclarativeEngine.KIND_WEBDAV;
    }

    public static JSONObject loadHome(Context context, LiteCatalog.Site site) throws Exception {
        int kind = engineKind(site);
        if (kind == ENGINE_T4) {
            return normalizeListingResponse(LiteT4Engine.home(site));
        }
        if (kind == ENGINE_DECLARATIVE) {
            return normalizeListingResponse(LiteDeclarativeEngine.home(site));
        }
        if (kind == ENGINE_CSP) {
            return normalizeListingResponse(LiteCspEngine.home(context, site));
        }
        if (kind == ENGINE_CMS) {
            String rawList = LiteCatalog.fetch(LiteCatalog.cmsCategoriesUrl(site), site.headers);
            JSONObject catObj = LiteCatalog.parseCmsResponse(rawList);
            JSONArray classes = catObj.optJSONArray("class");
            JSONArray items = catObj.optJSONArray("list");
            // Fetch detail feed for rich home thumbnails if ac=list omitted pics
            boolean needDetail = items == null || items.length() == 0;
            if (!needDetail && items.length() > 0) {
                JSONObject first = items.optJSONObject(0);
                if (first != null && first.optString("vod_pic", "").trim().length() == 0) {
                    needDetail = true;
                }
            }
            if (needDetail) {
                try {
                    String rawDet =
                            LiteCatalog.fetch(LiteCatalog.cmsListUrl(site, "", "", 1), site.headers);
                    JSONObject detObj = LiteCatalog.parseCmsResponse(rawDet);
                    JSONArray detItems = detObj.optJSONArray("list");
                    if (detItems != null && detItems.length() > 0) {
                        catObj.put("list", detItems);
                    }
                    if ((classes == null || classes.length() == 0)
                            && detObj.optJSONArray("class") != null) {
                        catObj.put("class", detObj.optJSONArray("class"));
                    }
                    if (detObj.has("page")) catObj.put("page", detObj.opt("page"));
                    if (detObj.has("pagecount")) catObj.put("pagecount", detObj.opt("pagecount"));
                } catch (Exception ignored) {
                }
            }
            return normalizeListingResponse(catObj);
        }
        throw new IOException(site != null ? site.limitation() : "片源不可用");
    }

    public static JSONObject loadCategory(
            Context context,
            LiteCatalog.Site site,
            String tid,
            int page,
            Map<String, String> filters)
            throws Exception {
        int kind = engineKind(site);
        if (kind == ENGINE_T4) {
            return normalizeListingResponse(LiteT4Engine.category(site, tid, page, filters));
        }
        if (kind == ENGINE_DECLARATIVE) {
            return normalizeListingResponse(LiteDeclarativeEngine.category(site, tid, page));
        }
        if (kind == ENGINE_CSP) {
            return normalizeListingResponse(
                    LiteCspEngine.category(context, site, tid, page, filters));
        }
        if (kind == ENGINE_CMS) {
            String url = LiteCatalog.cmsListUrl(site, tid, "", page);
            String raw = LiteCatalog.fetch(url, site.headers);
            return normalizeListingResponse(LiteCatalog.parseCmsResponse(raw));
        }
        throw new IOException(site != null ? site.limitation() : "片源不可用");
    }

    public static JSONObject loadDetail(Context context, LiteCatalog.Site site, String vodId)
            throws Exception {
        int kind = engineKind(site);
        if (kind == ENGINE_T4) {
            return normalizeListingResponse(LiteT4Engine.detail(site, vodId));
        }
        if (kind == ENGINE_DECLARATIVE) {
            return normalizeListingResponse(LiteDeclarativeEngine.detail(site, vodId));
        }
        if (kind == ENGINE_CSP) {
            return normalizeListingResponse(LiteCspEngine.detail(context, site, vodId));
        }
        if (kind == ENGINE_CMS) {
            String raw = LiteCatalog.fetch(LiteCatalog.cmsDetailUrl(site, vodId), site.headers);
            return normalizeListingResponse(LiteCatalog.parseCmsResponse(raw));
        }
        throw new IOException(site != null ? site.limitation() : "片源不可用");
    }

    public static JSONObject search(
            Context context, LiteCatalog.Site site, String keyword, int page) throws Exception {
        int kind = engineKind(site);
        if (kind == ENGINE_T4) {
            return normalizeListingResponse(LiteT4Engine.search(site, keyword, page));
        }
        if (kind == ENGINE_DECLARATIVE) {
            return normalizeListingResponse(LiteDeclarativeEngine.search(site, keyword, page));
        }
        if (kind == ENGINE_CSP) {
            return normalizeListingResponse(LiteCspEngine.search(context, site, keyword, page));
        }
        if (kind == ENGINE_CMS) {
            String raw =
                    LiteCatalog.fetch(
                            LiteCatalog.cmsListUrl(site, "", keyword, page), site.headers);
            return normalizeListingResponse(LiteCatalog.parseCmsResponse(raw));
        }
        throw new IOException(site != null ? site.limitation() : "片源不可用");
    }

    public static PlayResolution resolvePlay(
            Context context,
            LiteCatalog.Site site,
            String lineName,
            String rawFlag,
            String episodeUrl)
            throws Exception {
        if (episodeUrl == null || episodeUrl.trim().length() == 0) {
            throw new IOException("剧集播放地址为空");
        }
        String raw = episodeUrl.trim();
        int kind = engineKind(site);
        String effectiveFlag =
                rawFlag != null && rawFlag.trim().length() > 0
                        ? rawFlag.trim()
                        : (lineName == null ? "" : lineName.trim());

        if (kind == ENGINE_CSP || kind == ENGINE_T4 || kind == ENGINE_DECLARATIVE) {
            JSONObject playObj = null;
            try {
                if (kind == ENGINE_CSP) {
                    playObj = LiteCspEngine.player(context, site, effectiveFlag, raw);
                } else if (kind == ENGINE_T4) {
                    playObj = LiteT4Engine.player(site, effectiveFlag, raw);
                } else {
                    playObj = LiteDeclarativeEngine.player(site, effectiveFlag, raw);
                }
            } catch (Exception ex) {
                if (LiteCatalog.isDirectStreamUrl(raw) || isNonHttpMediaScheme(raw)) {
                    return new PlayResolution(
                            raw,
                            LiteCatalog.safeSiteMediaHeaders(site, raw),
                            "direct",
                            "",
                            "",
                            "",
                            raw);
                }
                throw ex;
            }
            return finalizePluginPlayResult(context, site, lineName, raw, playObj);
        }

        // Standard CMS (type=0 / type=1)
        if (isNonHttpMediaScheme(raw)) {
            return new PlayResolution(
                    raw, Collections.<String, String>emptyMap(), "direct", "", "", "", raw);
        }
        try {
            LiteCatalog.ResolvedPlay rp = LiteCatalog.resolvePlayUrl(raw, site, lineName);
            String cleaned = LiteCspEngine.unwrapDeadLoopbackUrl(rp.url);
            return new PlayResolution(cleaned, rp.headers, rp.mode, rp.parseName, "", "", raw);
        } catch (Exception cmsErr) {
            // Fall back to embedded WebView sniffing when type=0 web parses exist or HTML was returned
            PlayResolution sniffed = tryWebSniffFallback(context, site, lineName, raw, null);
            if (sniffed != null) return sniffed;
            throw cmsErr;
        }
    }

    private static PlayResolution finalizePluginPlayResult(
            Context context,
            LiteCatalog.Site site,
            String lineName,
            String originalEpisodeUrl,
            JSONObject playObj)
            throws Exception {
        if (playObj == null) {
            throw new IOException("插件未返回播放地址");
        }
        String danmaku =
                firstNonEmpty(
                        playObj.optString("danmaku", ""),
                        playObj.optString("danmu", ""),
                        playObj.optString("dm", ""));
        String subtitle = extractSubtitleFromPlayJson(playObj);
        Map<String, String> headers = new LinkedHashMap<String, String>();
        extractHeadersInto(headers, playObj.opt("header"));
        extractHeadersInto(headers, playObj.opt("headers"));
        String ua = playObj.optString("ua", "").trim();
        if (ua.length() > 0) LiteCatalog.putSafeSingleHeader(headers, "User-Agent", ua);

        String resolvedUrl = extractUrlFromPlayJson(playObj);
        if (resolvedUrl.length() == 0 && LiteCatalog.isDirectStreamUrl(originalEpisodeUrl)) {
            resolvedUrl = originalEpisodeUrl;
        }
        if (resolvedUrl.length() == 0) {
            String msg =
                    firstNonEmpty(
                            playObj.optString("msg", ""),
                            playObj.optString("message", ""),
                            "插件返回空播放地址");
            throw new IOException(msg);
        }

        // Unwrap dead external Go-proxy loopback URLs (e.g. 127.0.0.1:10078 / 10172)
        resolvedUrl = LiteCspEngine.unwrapDeadLoopbackUrl(resolvedUrl);
        if (LiteCspEngine.isDeadExternalLoopbackUrl(resolvedUrl)) {
            throw new IOException("该线路依赖已失效的本地网盘代理端口，请切换其他线路");
        }

        if (isNonHttpMediaScheme(resolvedUrl)) {
            return new PlayResolution(
                    resolvedUrl, headers, "plugin-direct", "", danmaku, subtitle, originalEpisodeUrl);
        }

        boolean needsParse =
                playObj.optInt("parse", 0) == 1 || playObj.optInt("jx", 0) == 1;
        if (!needsParse && LiteCatalog.isDirectStreamUrl(resolvedUrl)) {
            Map<String, String> merged = mergeSiteAndPluginHeaders(site, resolvedUrl, headers);
            return new PlayResolution(
                    resolvedUrl, merged, "plugin-direct", "", danmaku, subtitle, originalEpisodeUrl);
        }

        if (needsParse) {
            // First try JSON parses from config
            try {
                LiteCatalog.ResolvedPlay rp =
                        LiteCatalog.resolvePlayUrl(resolvedUrl, site, lineName);
                Map<String, String> merged = new LinkedHashMap<String, String>(rp.headers);
                for (Map.Entry<String, String> e : headers.entrySet()) {
                    LiteCatalog.putSafeSingleHeader(merged, e.getKey(), e.getValue());
                }
                return new PlayResolution(
                        LiteCspEngine.unwrapDeadLoopbackUrl(rp.url),
                        merged,
                        rp.mode,
                        rp.parseName,
                        danmaku,
                        subtitle,
                        originalEpisodeUrl);
            } catch (Exception ignored) {
            }
            // Fallback to WebView sniffing (type=0 parses or direct web page URL)
            PlayResolution sniffed =
                    tryWebSniffFallback(context, site, lineName, resolvedUrl, headers);
            if (sniffed != null) {
                return new PlayResolution(
                        sniffed.url,
                        sniffed.headers,
                        sniffed.mode,
                        sniffed.parseName,
                        danmaku,
                        subtitle,
                        originalEpisodeUrl);
            }
        }

        // Final fallback: treat HTTP(S) URL directly (many plugins return extensionless CDN URLs)
        if (resolvedUrl.startsWith("http://") || resolvedUrl.startsWith("https://")) {
            Map<String, String> merged = mergeSiteAndPluginHeaders(site, resolvedUrl, headers);
            return new PlayResolution(
                    resolvedUrl, merged, "plugin-direct", "", danmaku, subtitle, originalEpisodeUrl);
        }
        throw new IOException("无法解析该线路播放地址：" + resolvedUrl);
    }

    private static PlayResolution tryWebSniffFallback(
            Context context,
            LiteCatalog.Site site,
            String lineName,
            String rawTargetUrl,
            Map<String, String> extraHeaders) {
        if (context == null || rawTargetUrl == null || rawTargetUrl.trim().length() == 0) {
            return null;
        }
        List<String> candidates = new ArrayList<String>();
        List<String> names = new ArrayList<String>();
        List<Map<String, String>> headerList = new ArrayList<Map<String, String>>();

        if (site != null && !site.webParses.isEmpty()) {
            // Prefer flag-matching web parses first
            List<LiteCatalog.Parse> ordered = orderParsesByLine(site.webParses, lineName);
            for (int i = 0; i < ordered.size() && candidates.size() < 4; i++) {
                LiteCatalog.Parse wp = ordered.get(i);
                try {
                    String built = LiteCatalog.buildParseRequestUrl(wp.url, rawTargetUrl);
                    candidates.add(built);
                    names.add(wp.name.length() > 0 ? wp.name : "网页嗅探");
                    Map<String, String> h = new LinkedHashMap<String, String>();
                    h.putAll(wp.headers);
                    if (extraHeaders != null) h.putAll(extraHeaders);
                    headerList.add(h);
                } catch (Exception ignored) {
                }
            }
        }
        if (rawTargetUrl.startsWith("http://") || rawTargetUrl.startsWith("https://")) {
            candidates.add(rawTargetUrl);
            names.add("直连嗅探");
            headerList.add(
                    extraHeaders != null
                            ? new LinkedHashMap<String, String>(extraHeaders)
                            : new LinkedHashMap<String, String>());
        }

        for (int i = 0; i < candidates.size(); i++) {
            if (Thread.currentThread().isInterrupted()) return null;
            LiteWebSniffer.SniffResult res =
                    LiteWebSniffer.sniffSync(context, candidates.get(i), headerList.get(i), 10000L);
            if (res != null && res.url != null && res.url.length() > 0) {
                Map<String, String> merged = new LinkedHashMap<String, String>(res.headers);
                if (extraHeaders != null) {
                    for (Map.Entry<String, String> e : extraHeaders.entrySet()) {
                        if (!merged.containsKey(e.getKey())) {
                            LiteCatalog.putSafeSingleHeader(merged, e.getKey(), e.getValue());
                        }
                    }
                }
                return new PlayResolution(
                        res.url, merged, "web-sniff", names.get(i), "", "", rawTargetUrl);
            }
        }
        return null;
    }

    private static List<LiteCatalog.Parse> orderParsesByLine(
            List<LiteCatalog.Parse> parses, String lineName) {
        List<LiteCatalog.Parse> matched = new ArrayList<LiteCatalog.Parse>();
        List<LiteCatalog.Parse> rest = new ArrayList<LiteCatalog.Parse>();
        String lowerLine = lineName == null ? "" : lineName.toLowerCase(Locale.ROOT);
        for (int i = 0; i < parses.size(); i++) {
            LiteCatalog.Parse p = parses.get(i);
            boolean hit = false;
            if (lowerLine.length() > 0 && !p.flags.isEmpty()) {
                for (int j = 0; j < p.flags.size(); j++) {
                    String fl = p.flags.get(j).trim().toLowerCase(Locale.ROOT);
                    if (fl.length() > 0 && lowerLine.contains(fl)) {
                        hit = true;
                        break;
                    }
                }
            }
            if (hit) matched.add(p);
            else rest.add(p);
        }
        matched.addAll(rest);
        return matched;
    }

    private static Map<String, String> mergeSiteAndPluginHeaders(
            LiteCatalog.Site site, String targetUrl, Map<String, String> pluginHeaders) {
        Map<String, String> merged =
                new LinkedHashMap<String, String>(
                        LiteCatalog.safeSiteMediaHeaders(site, targetUrl));
        if (pluginHeaders != null) {
            for (Map.Entry<String, String> e : pluginHeaders.entrySet()) {
                LiteCatalog.putSafeSingleHeader(merged, e.getKey(), e.getValue());
            }
        }
        return merged;
    }

    private static String extractUrlFromPlayJson(JSONObject playObj) {
        Object rawUrl = playObj.opt("url");
        if (rawUrl instanceof JSONArray) {
            JSONArray arr = (JSONArray) rawUrl;
            // TVBox multi-quality array: ["4K", "https://...", "1080P", "https://..."]
            // or ["https://...", ...]
            String firstNonDead = "";
            String firstAny = "";
            for (int i = 0; i < arr.length(); i++) {
                String s = arr.optString(i, "").trim();
                if (s.startsWith("http://")
                        || s.startsWith("https://")
                        || isNonHttpMediaScheme(s)) {
                    if (firstAny.length() == 0) firstAny = s;
                    if (!LiteCspEngine.isDeadExternalLoopbackUrl(s)) {
                        firstNonDead = s;
                        break;
                    }
                }
            }
            return firstNonDead.length() > 0 ? firstNonDead : firstAny;
        }
        String u = playObj.optString("url", "").trim();
        if (u.length() == 0) u = playObj.optString("play_url", "").trim();
        if (u.length() == 0) u = playObj.optString("playUrl", "").trim();
        return u;
    }

    private static String extractSubtitleFromPlayJson(JSONObject playObj) {
        String s = firstNonEmpty(playObj.optString("subt", ""), playObj.optString("subtitle", ""));
        if (s.length() > 0) return s;
        JSONArray subs = playObj.optJSONArray("subs");
        if (subs != null && subs.length() > 0) {
            for (int i = 0; i < subs.length(); i++) {
                JSONObject item = subs.optJSONObject(i);
                if (item != null) {
                    String u = item.optString("url", "").trim();
                    if (u.startsWith("http://") || u.startsWith("https://")) return u;
                } else {
                    String u = subs.optString(i, "").trim();
                    if (u.startsWith("http://") || u.startsWith("https://")) return u;
                }
            }
        }
        return "";
    }

    private static void extractHeadersInto(Map<String, String> target, Object raw) {
        if (raw == null || JSONObject.NULL.equals(raw)) return;
        JSONObject obj = null;
        if (raw instanceof JSONObject) {
            obj = (JSONObject) raw;
        } else if (raw instanceof String) {
            String s = ((String) raw).trim();
            if (s.startsWith("{")) {
                try {
                    obj = new JSONObject(s);
                } catch (Exception ignored) {
                }
            }
        }
        if (obj != null) {
            Iterator<String> it = obj.keys();
            while (it.hasNext()) {
                String k = it.next();
                if (k == null || obj.isNull(k)) continue;
                LiteCatalog.putSafeSingleHeader(target, k, obj.optString(k, ""));
            }
        }
    }

    public static boolean isNonHttpMediaScheme(String url) {
        if (url == null) return false;
        String lower = url.trim().toLowerCase(Locale.ROOT);
        return lower.startsWith("rtsp://")
                || lower.startsWith("rtmp://")
                || lower.startsWith("rtmps://")
                || lower.startsWith("rtp://")
                || lower.startsWith("udp://")
                || lower.startsWith("mms://")
                || lower.startsWith("mmsh://")
                || lower.startsWith("mmst://")
                || lower.startsWith("file://");
    }

    private static JSONObject normalizeListingResponse(JSONObject raw) {
        if (raw == null) return new JSONObject();
        try {
            if (!raw.has("list") && raw.optJSONArray("data") != null) {
                raw.put("list", raw.optJSONArray("data"));
            }
            if (!raw.has("class") && raw.optJSONArray("classes") != null) {
                raw.put("class", raw.optJSONArray("classes"));
            }
        } catch (Exception ignored) {
        }
        return raw;
    }

    private static String firstNonEmpty(String... values) {
        for (int i = 0; i < values.length; i++) {
            if (values[i] != null && values[i].trim().length() > 0) {
                return values[i].trim();
            }
        }
        return "";
    }
}
