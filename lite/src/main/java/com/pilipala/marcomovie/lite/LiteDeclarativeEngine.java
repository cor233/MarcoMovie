// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.util.Base64;
import android.util.Xml;
import com.github.catvod.crawler.Spider;
import java.io.IOException;
import java.io.StringReader;
import java.net.URI;
import java.net.URL;
import java.net.URLEncoder;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import okhttp3.MediaType;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONObject;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Document;
import org.jsoup.nodes.Element;
import org.jsoup.select.Elements;
import org.xmlpull.v1.XmlPullParser;

/**
 * Built-in API 14+ pure-Java declarative source engine for Marco Movie Lite.
 *
 * <p>Handles high-volume TVBox {@code type=3} declarative sources natively with zero dynamic DEX
 * execution required:
 *
 * <ul>
 *   <li>App CMS JSON family ({@code csp_AppYsV2}, {@code csp_AppV2}, {@code csp_AppFox}, {@code
 *       csp_AppGet}, {@code csp_AppShark}, {@code csp_AppQi})
 *   <li>XBPQ declarative HTML/JSON rule scraper ({@code csp_XBPQ})
 *   <li>XYQ / XYQHiker / XYQBiu Jsoup CSS rule scraper ({@code csp_XYQHiker}, {@code csp_XYQBiu})
 *   <li>AList v2/v3 media drives ({@code csp_Alist} / {@code alist://})
 *   <li>WebDAV PROPFIND media folders ({@code csp_WebDAV} / {@code webdav://})
 * </ul>
 */
public final class LiteDeclarativeEngine {
    public static final int KIND_NONE = 0;
    public static final int KIND_APP_CMS = 1;
    public static final int KIND_XBPQ = 2;
    public static final int KIND_XYQ = 3;
    public static final int KIND_ALIST = 4;
    public static final int KIND_WEBDAV = 5;

    private static final String[] VIDEO_EXTS = {
        ".mp4", ".mkv", ".m3u8", ".ts", ".flv", ".avi", ".mov", ".webm", ".m4v", ".rmvb", ".wmv",
        ".mpg", ".mpeg", ".3gp", ".iso"
    };

    private LiteDeclarativeEngine() {}

    public static int detectKind(LiteCatalog.Site site) {
        if (site == null) return KIND_NONE;
        String api = site.api == null ? "" : site.api.trim();
        String lower = api.toLowerCase(Locale.ROOT);
        if (lower.startsWith("alist://")) return KIND_ALIST;
        if (lower.startsWith("webdav://") || lower.startsWith("dav://") || lower.startsWith("davs://")) {
            return KIND_WEBDAV;
        }
        boolean hasExt = hasUsableExt(site);
        if (!hasExt) return KIND_NONE;
        if (lower.equals("csp_appysv2")
                || lower.equals("csp_appys")
                || lower.equals("csp_appv2")
                || lower.equals("csp_appfox")
                || lower.equals("csp_appget")
                || lower.equals("csp_appshark")
                || lower.equals("csp_appqi")
                || lower.startsWith("csp_appys")) {
            return KIND_APP_CMS;
        }
        if (lower.equals("csp_xbpq") || lower.startsWith("csp_xbpq")) {
            return KIND_XBPQ;
        }
        if (lower.equals("csp_xyqhiker")
                || lower.equals("csp_xyqbiu")
                || lower.equals("csp_xyq")) {
            return KIND_XYQ;
        }
        if (lower.equals("csp_alist")) {
            return KIND_ALIST;
        }
        if (lower.equals("csp_webdav")) {
            return KIND_WEBDAV;
        }
        return KIND_NONE;
    }

    public static boolean isNativeSupported(LiteCatalog.Site site) {
        return detectKind(site) != KIND_NONE;
    }

    private static boolean hasUsableExt(LiteCatalog.Site site) {
        if (site == null || site.ext == null || JSONObject.NULL.equals(site.ext)) return false;
        String s = site.ext.toString().trim();
        return s.length() > 0 && !"{}".equals(s) && !"[]".equals(s);
    }

    public static JSONObject home(LiteCatalog.Site site) throws Exception {
        int kind = detectKind(site);
        if (kind == KIND_APP_CMS) return appHome(site);
        if (kind == KIND_XBPQ) return xbpqHome(site);
        if (kind == KIND_XYQ) return xyqHome(site);
        if (kind == KIND_ALIST) return alistHome(site);
        if (kind == KIND_WEBDAV) return webdavHome(site);
        throw new IOException("不支持的原生规则类型：" + site.api);
    }

    public static JSONObject category(LiteCatalog.Site site, String tid, int page) throws Exception {
        int kind = detectKind(site);
        if (kind == KIND_APP_CMS) return appCategory(site, tid, page);
        if (kind == KIND_XBPQ) return xbpqCategory(site, tid, page);
        if (kind == KIND_XYQ) return xyqCategory(site, tid, page);
        if (kind == KIND_ALIST) return alistCategory(site, tid, page);
        if (kind == KIND_WEBDAV) return webdavCategory(site, tid, page);
        throw new IOException("不支持的原生规则类型：" + site.api);
    }

    public static JSONObject detail(LiteCatalog.Site site, String vodId) throws Exception {
        int kind = detectKind(site);
        if (kind == KIND_APP_CMS) return appDetail(site, vodId);
        if (kind == KIND_XBPQ) return xbpqDetail(site, vodId);
        if (kind == KIND_XYQ) return xyqDetail(site, vodId);
        if (kind == KIND_ALIST) return alistDetail(site, vodId);
        if (kind == KIND_WEBDAV) return webdavDetail(site, vodId);
        throw new IOException("不支持的原生规则类型：" + site.api);
    }

    public static JSONObject search(LiteCatalog.Site site, String keyword, int page)
            throws Exception {
        int kind = detectKind(site);
        if (kind == KIND_APP_CMS) return appSearch(site, keyword, page);
        if (kind == KIND_XBPQ) return xbpqSearch(site, keyword, page);
        if (kind == KIND_XYQ) return xyqSearch(site, keyword, page);
        if (kind == KIND_ALIST) return alistSearch(site, keyword, page);
        if (kind == KIND_WEBDAV) return webdavSearch(site, keyword);
        throw new IOException("不支持的原生规则类型：" + site.api);
    }

    public static JSONObject player(LiteCatalog.Site site, String flag, String id) throws Exception {
        int kind = detectKind(site);
        if (kind == KIND_ALIST) return alistPlayer(site, id);
        if (kind == KIND_WEBDAV) return webdavPlayer(site, id);
        if (kind == KIND_XBPQ) return xbpqPlayer(site, flag, id);
        if (kind == KIND_XYQ) return xyqPlayer(site, flag, id);
        JSONObject out = new JSONObject();
        out.put("url", id == null ? "" : id);
        out.put("parse", LiteCatalog.isDirectStreamUrl(id) ? 0 : 1);
        return out;
    }

    // -------------------------------------------------------------------------
    // Shared ext resolution
    // -------------------------------------------------------------------------

    private static String resolveExtRaw(LiteCatalog.Site site) throws Exception {
        if (site == null || site.ext == null || JSONObject.NULL.equals(site.ext)) return "";
        String raw = site.ext.toString().trim();
        if (raw.startsWith("http://") || raw.startsWith("https://")) {
            raw =
                    LiteCatalog.fetchText(
                                    raw,
                                    LiteCatalog.safeSiteMediaHeaders(
                                            site.api, raw, site.headers))
                            .trim();
        }
        if (!raw.startsWith("{") && !raw.startsWith("[") && !raw.startsWith("http")) {
            try {
                byte[] dec = Base64.decode(raw, Base64.DEFAULT);
                String s = new String(dec, "UTF-8").trim();
                if (s.startsWith("{") || s.startsWith("[") || s.startsWith("http")) {
                    return s;
                }
            } catch (Throwable ignored) {
            }
        }
        return raw;
    }

    private static JSONObject resolveRuleJson(LiteCatalog.Site site) throws Exception {
        String rawExt =
                site.ext == null || JSONObject.NULL.equals(site.ext)
                        ? ""
                        : site.ext.toString().trim();
        String raw;
        if ((rawExt.startsWith("http://") || rawExt.startsWith("https://"))
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".json")
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".txt")) {
            raw = rawExt;
        } else {
            raw = resolveExtRaw(site);
        }
        if (raw.startsWith("{")) {
            return new JSONObject(LiteCatalog.stripJsonComments(raw));
        }
        JSONObject wrapper = new JSONObject();
        wrapper.put("url", raw);
        return wrapper;
    }

    private static Map<String, String> buildRuleHeaders(LiteCatalog.Site site, JSONObject rule) {
        Map<String, String> hdr = new LinkedHashMap<String, String>();
        if (site != null && site.headers != null) hdr.putAll(site.headers);
        if (rule != null) {
            String reqHdr = rule.optString("请求头", rule.optString("headers", "")).trim();
            if (reqHdr.length() > 0) {
                if (reqHdr.startsWith("{")) {
                    try {
                        JSONObject o = new JSONObject(reqHdr);
                        Iterator<String> it = o.keys();
                        while (it.hasNext()) {
                            String k = it.next();
                            String v = o.optString(k, "").trim();
                            if (!v.isEmpty()) hdr.put(k, v);
                        }
                    } catch (Throwable ignored) {
                    }
                } else {
                    String[] parts = reqHdr.split("#");
                    for (int i = 0; i < parts.length; i++) {
                        int sep = parts[i].indexOf('$');
                        if (sep <= 0) sep = parts[i].indexOf(':');
                        if (sep > 0) {
                            String k = parts[i].substring(0, sep).trim();
                            String v = parts[i].substring(sep + 1).trim();
                            if ("手机".equals(v)) v = LiteCatalog.SAFARI_USER_AGENT;
                            if (!k.isEmpty() && !v.isEmpty()) hdr.put(k, v);
                        }
                    }
                }
            }
            String ua = rule.optString("ua", rule.optString("User-Agent", "")).trim();
            if (!ua.isEmpty()) hdr.put("User-Agent", ua);
        }
        if (!hdr.containsKey("User-Agent")) {
            hdr.put("User-Agent", LiteCatalog.SAFARI_USER_AGENT);
        }
        return hdr;
    }

    // -------------------------------------------------------------------------
    // 1. App CMS JSON family (AppYsV2 / AppV2 / AppFox / AppGet / AppShark)
    // -------------------------------------------------------------------------

    private static String appBaseUrl(LiteCatalog.Site site) throws Exception {
        if (site == null || site.ext == null || JSONObject.NULL.equals(site.ext)) return "";
        String direct = site.ext.toString().trim();
        if (direct.startsWith("http://") || direct.startsWith("https://")) {
            String lower = direct.toLowerCase(Locale.ROOT).split("[?#]", 2)[0];
            if (!lower.endsWith(".json") && !lower.endsWith(".txt")) {
                int dollar = direct.indexOf('$');
                return dollar > 0 ? direct.substring(0, dollar).trim() : direct;
            }
        }
        String rawExt =
                site.ext == null || JSONObject.NULL.equals(site.ext)
                        ? ""
                        : site.ext.toString().trim();
        String raw;
        if ((rawExt.startsWith("http://") || rawExt.startsWith("https://"))
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".json")
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".txt")) {
            raw = rawExt;
        } else {
            raw = resolveExtRaw(site);
        }
        if (raw.startsWith("{")) {
            JSONObject obj = new JSONObject(LiteCatalog.stripJsonComments(raw));
            String u = obj.optString("url", obj.optString("site", obj.optString("host", ""))).trim();
            if (!u.isEmpty()) return u;
        }
        int dollar = raw.indexOf('$');
        if (dollar > 0) raw = raw.substring(0, dollar).trim();
        return raw;
    }

    private static boolean isV1VodApi(String base) {
        String lower = base.toLowerCase(Locale.ROOT);
        return lower.contains("v1.vod") || lower.contains("/vod");
    }

    private static String trimSlash(String u) {
        while (u.endsWith("/")) u = u.substring(0, u.length() - 1);
        return u;
    }

    private static JSONObject appHome(LiteCatalog.Site site) throws Exception {
        String base = appBaseUrl(site);
        if (base.isEmpty()) throw new IOException("App 源缺少接口地址");
        String navUrl =
                isV1VodApi(base)
                        ? base + (base.indexOf('?') >= 0 ? "&" : "?") + "ac=list"
                        : trimSlash(base) + "/nav";
        String raw = LiteCatalog.fetchText(navUrl, site.headers);
        JSONObject resp = LiteCatalog.parseCmsResponse(raw);
        JSONArray cats = new JSONArray();
        JSONArray list = resp.optJSONArray("list");
        if (list == null) list = resp.optJSONArray("data");
        if (list == null) list = resp.optJSONArray("class");
        if (list != null) {
            for (int i = 0; i < list.length(); i++) {
                JSONObject c = list.optJSONObject(i);
                if (c == null) continue;
                String id = c.optString("type_id", c.optString("id", ""));
                String name = c.optString("type_name", c.optString("name", ""));
                if (!id.isEmpty() && !name.isEmpty()) {
                    JSONObject item = new JSONObject();
                    item.put("type_id", id);
                    item.put("type_name", name);
                    cats.put(item);
                }
            }
        }
        JSONObject out = new JSONObject();
        out.put("class", cats);
        if (cats.length() > 0) {
            try {
                JSONObject first = appCategory(site, cats.getJSONObject(0).getString("type_id"), 1);
                if (first.optJSONArray("list") != null) {
                    out.put("list", first.optJSONArray("list"));
                }
            } catch (Throwable ignored) {
            }
        }
        return out;
    }

    private static JSONObject appCategory(LiteCatalog.Site site, String tid, int page)
            throws Exception {
        String base = appBaseUrl(site);
        String url;
        if (isV1VodApi(base)) {
            String sep = base.indexOf('?') >= 0 ? "&" : "?";
            url = base + sep + "type=" + URLEncoder.encode(tid, "UTF-8") + "&page=" + Math.max(1, page) + "&limit=20";
        } else {
            url =
                    trimSlash(base)
                            + "/video?tid="
                            + URLEncoder.encode(tid, "UTF-8")
                            + "&pg="
                            + Math.max(1, page);
        }
        JSONObject resp = LiteCatalog.parseCmsResponse(LiteCatalog.fetchText(url, site.headers));
        return normalizeAppList(resp, page);
    }

    private static JSONObject appDetail(LiteCatalog.Site site, String vodId) throws Exception {
        String base = appBaseUrl(site);
        String url;
        if (isV1VodApi(base)) {
            String sep = base.indexOf('?') >= 0 ? "&" : "?";
            url = base + sep + "ac=detail&ids=" + URLEncoder.encode(vodId, "UTF-8");
        } else {
            url = trimSlash(base) + "/video_detail?id=" + URLEncoder.encode(vodId, "UTF-8");
        }
        JSONObject resp = LiteCatalog.parseCmsResponse(LiteCatalog.fetchText(url, site.headers));
        JSONObject data = resp.optJSONObject("data");
        if (data == null) {
            JSONArray list = resp.optJSONArray("list");
            if (list != null && list.length() > 0) data = list.optJSONObject(0);
        }
        if (data == null) data = resp;
        JSONObject vod = normalizeAppVod(data);
        JSONArray players = data.optJSONArray("vod_url_with_player");
        if (players != null && players.length() > 0) {
            StringBuilder froms = new StringBuilder();
            StringBuilder urls = new StringBuilder();
            for (int i = 0; i < players.length(); i++) {
                JSONObject p = players.optJSONObject(i);
                if (p == null) continue;
                String name = p.optString("name", p.optString("code", "线路" + (i + 1)));
                String u = p.optString("url", "");
                if (u.isEmpty()) continue;
                if (froms.length() > 0) {
                    froms.append("$$$");
                    urls.append("$$$");
                }
                froms.append(name);
                urls.append(u);
            }
            if (froms.length() > 0) {
                vod.put("vod_play_from", froms.toString());
                vod.put("vod_play_url", urls.toString());
            }
        }
        JSONObject out = new JSONObject();
        JSONArray arr = new JSONArray();
        arr.put(vod);
        out.put("list", arr);
        return out;
    }

    private static JSONObject appSearch(LiteCatalog.Site site, String keyword, int page)
            throws Exception {
        String base = appBaseUrl(site);
        String url;
        if (isV1VodApi(base)) {
            String sep = base.indexOf('?') >= 0 ? "&" : "?";
            url = base + sep + "wd=" + URLEncoder.encode(keyword, "UTF-8") + "&page=" + Math.max(1, page);
        } else {
            url =
                    trimSlash(base)
                            + "/search?text="
                            + URLEncoder.encode(keyword, "UTF-8")
                            + "&pg="
                            + Math.max(1, page);
        }
        JSONObject resp = LiteCatalog.parseCmsResponse(LiteCatalog.fetchText(url, site.headers));
        return normalizeAppList(resp, page);
    }

    private static JSONObject normalizeAppList(JSONObject resp, int page) throws Exception {
        JSONArray src = resp.optJSONArray("list");
        if (src == null) {
            Object dataObj = resp.opt("data");
            if (dataObj instanceof JSONArray) {
                src = (JSONArray) dataObj;
            } else if (dataObj instanceof JSONObject) {
                src = ((JSONObject) dataObj).optJSONArray("list");
            }
        }
        JSONArray outList = new JSONArray();
        if (src != null) {
            for (int i = 0; i < src.length(); i++) {
                JSONObject item = src.optJSONObject(i);
                if (item != null) outList.put(normalizeAppVod(item));
            }
        }
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", Math.max(page, resp.optInt("pagecount", page + (outList.length() >= 15 ? 1 : 0))));
        out.put("list", outList);
        return out;
    }

    private static JSONObject normalizeAppVod(JSONObject src) throws Exception {
        JSONObject v = new JSONObject();
        v.put("vod_id", src.optString("vod_id", src.optString("id", "")));
        v.put("vod_name", src.optString("vod_name", src.optString("name", src.optString("title", ""))));
        v.put("vod_pic", src.optString("vod_pic", src.optString("pic", "")));
        v.put("vod_remarks", src.optString("vod_remarks", src.optString("remarks", "")));
        v.put("vod_year", src.optString("vod_year", ""));
        v.put("vod_area", src.optString("vod_area", ""));
        v.put("vod_actor", src.optString("vod_actor", ""));
        v.put("vod_director", src.optString("vod_director", ""));
        v.put("vod_content", src.optString("vod_content", src.optString("vod_blurb", "")));
        v.put("vod_play_from", src.optString("vod_play_from", ""));
        v.put("vod_play_url", src.optString("vod_play_url", ""));
        return v;
    }

    // -------------------------------------------------------------------------
    // 2. XBPQ Declarative JSON HTML Rule Scraper (csp_XBPQ)
    // -------------------------------------------------------------------------

    private static JSONObject xbpqHome(LiteCatalog.Site site) throws Exception {
        JSONObject rule = resolveRuleJson(site);
        JSONArray cats = new JSONArray();
        String clsStr = rule.optString("分类", "").trim();
        if (!clsStr.isEmpty()) {
            String[] entries = clsStr.split("#");
            for (int i = 0; i < entries.length; i++) {
                String[] kv = entries[i].split("\\$", 2);
                if (kv.length == 2 && !kv[0].trim().isEmpty() && !kv[1].trim().isEmpty()) {
                    JSONObject c = new JSONObject();
                    c.put("type_name", kv[0].trim());
                    c.put("type_id", kv[1].trim());
                    cats.put(c);
                }
            }
        }
        JSONObject out = new JSONObject();
        out.put("class", cats);
        String homeUrl = rule.optString("主页url", "").trim();
        if (!homeUrl.isEmpty()) {
            try {
                String html = LiteCatalog.fetchText(homeUrl, buildRuleHeaders(site, rule));
                out.put("list", xbpqParseVideoList(html, homeUrl, rule, false));
            } catch (Throwable ignored) {
            }
        }
        if ((out.optJSONArray("list") == null || out.optJSONArray("list").length() == 0)
                && cats.length() > 0) {
            try {
                JSONObject first = xbpqCategory(site, cats.getJSONObject(0).getString("type_id"), 1);
                if (first.optJSONArray("list") != null) out.put("list", first.optJSONArray("list"));
            } catch (Throwable ignored) {
            }
        }
        return out;
    }

    private static JSONObject xbpqCategory(LiteCatalog.Site site, String tid, int page)
            throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String tpl = rule.optString("分类url", "").trim();
        if (tpl.isEmpty()) throw new IOException("XBPQ 规则缺少分类url");
        if (tpl.contains(";;")) tpl = tpl.substring(0, tpl.indexOf(";;"));
        String url =
                tpl.replace("{cateId}", tid == null ? "" : tid)
                        .replace("{catePg}", String.valueOf(Math.max(1, page)))
                        .replace("{class}", "")
                        .replace("{area}", "")
                        .replace("{year}", "")
                        .replace("{by}", "")
                        .replace("{lang}", "")
                        .replace("{letter}", "");
        // Resolve optional [firstPage=...] syntax
        int brStart = url.indexOf('[');
        int brEnd = url.indexOf(']', brStart + 1);
        if (brStart >= 0 && brEnd > brStart) {
            String inside = url.substring(brStart + 1, brEnd);
            if (page <= 1 && inside.startsWith("firstPage=")) {
                url = inside.substring("firstPage=".length());
            } else {
                url = url.substring(0, brStart) + url.substring(brEnd + 1);
            }
        }
        String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
        JSONArray list = xbpqParseVideoList(html, url, rule, false);
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", list.length() > 0 ? page + 1 : page);
        out.put("list", list);
        return out;
    }

    private static JSONObject xbpqSearch(LiteCatalog.Site site, String keyword, int page)
            throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String tpl = rule.optString("搜索url", "").trim();
        if (tpl.isEmpty()) {
            JSONObject empty = new JSONObject();
            empty.put("list", new JSONArray());
            return empty;
        }
        String url =
                tpl.replace("{wd}", URLEncoder.encode(keyword == null ? "" : keyword, "UTF-8"))
                        .replace("{pg}", String.valueOf(Math.max(1, page)));
        String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
        JSONArray list = xbpqParseVideoList(html, url, rule, true);
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", list.length() > 0 ? page + 1 : page);
        out.put("list", list);
        return out;
    }

    private static JSONObject xbpqDetail(LiteCatalog.Site site, String vodId) throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String baseUrl = rule.optString("主页url", "");
        String detailUrl = resolveAbsUrl(baseUrl, vodId);
        String html = LiteCatalog.fetchText(detailUrl, buildRuleHeaders(site, rule));

        JSONObject vod = new JSONObject();
        vod.put("vod_id", vodId);
        String title = xbpqExtractFirst(html, rule.optString("影片名称", ""), "");
        if (title.isEmpty()) title = xbpqExtractFirst(html, "<h1&&</h1>", "");
        if (title.isEmpty()) title = xbpqExtractFirst(html, "<title>&&</title>", "");
        vod.put("vod_name", stripHtml(title));
        vod.put("vod_content", stripHtml(xbpqExtractFirst(html, rule.optString("简介", ""), "")));
        vod.put("vod_year", stripHtml(xbpqExtractFirst(html, rule.optString("影片年代", ""), "")));
        vod.put("vod_area", stripHtml(xbpqExtractFirst(html, rule.optString("影片地区", ""), "")));
        vod.put("vod_actor", stripHtml(xbpqExtractFirst(html, rule.optString("主演", ""), "")));
        vod.put("vod_director", stripHtml(xbpqExtractFirst(html, rule.optString("导演", ""), "")));

        List<String> lineTitles = new ArrayList<String>();
        String lineArrRule = rule.optString("线路数组", "").trim();
        String lineTitleRule = rule.optString("线路标题", ">&&<").trim();
        if (!lineArrRule.isEmpty()) {
            List<String> blocks = xbpqSliceAll(html, lineArrRule);
            for (int i = 0; i < blocks.size(); i++) {
                String lt = stripHtml(xbpqExtractFirst(blocks.get(i), lineTitleRule, "线路" + (i + 1)));
                lineTitles.add(lt.isEmpty() ? ("线路" + (i + 1)) : lt);
            }
        }

        String playArrRule = rule.optString("播放数组", "<ul&&</ul>").trim();
        String playListRule = rule.optString("播放列表", "<a&&/a>").trim();
        String epTitleRule = rule.optString("播放标题", ">&&<").trim();
        String epLinkRule = rule.optString("播放链接", "href=\"&&\"").trim();
        String linkPrefix = rule.optString("播放链接前缀", "");
        String linkSuffix = rule.optString("播放链接后缀", "");

        List<String> playBlocks = xbpqSliceAll(html, playArrRule);
        StringBuilder froms = new StringBuilder();
        StringBuilder urls = new StringBuilder();
        for (int i = 0; i < playBlocks.size(); i++) {
            List<String> epItems = xbpqSliceAll(playBlocks.get(i), playListRule);
            StringBuilder lineEps = new StringBuilder();
            for (int j = 0; j < epItems.size(); j++) {
                String item = epItems.get(j);
                String epName = stripHtml(xbpqExtractFirst(item, epTitleRule, "第" + (j + 1) + "集"));
                String epLink = xbpqExtractFirst(item, epLinkRule, "");
                if (epLink.isEmpty()) continue;
                epLink = resolveAbsUrl(detailUrl, linkPrefix + epLink + linkSuffix);
                if (lineEps.length() > 0) lineEps.append('#');
                lineEps.append(epName.replace("$", "").replace("#", "")).append('$').append(epLink);
            }
            if (lineEps.length() == 0) continue;
            if (froms.length() > 0) {
                froms.append("$$$");
                urls.append("$$$");
            }
            String lname = i < lineTitles.size() ? lineTitles.get(i) : ("线路" + (i + 1));
            froms.append(lname);
            urls.append(lineEps.toString());
        }
        vod.put("vod_play_from", froms.toString());
        vod.put("vod_play_url", urls.toString());

        JSONObject out = new JSONObject();
        JSONArray arr = new JSONArray();
        arr.put(vod);
        out.put("list", arr);
        return out;
    }

    private static JSONObject xbpqPlayer(LiteCatalog.Site site, String flag, String id)
            throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String url = id == null ? "" : id.trim();
        JSONObject out = new JSONObject();
        if (LiteCatalog.isDirectStreamUrl(url)) {
            out.put("url", url);
            out.put("parse", 0);
            return out;
        }
        String jumpRule = rule.optString("跳转播放链接", "").trim();
        if (!jumpRule.isEmpty() && (url.startsWith("http://") || url.startsWith("https://"))) {
            try {
                String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
                String extracted = xbpqExtractFirst(html, jumpRule, "").replace("\\/", "/");
                if (extracted.startsWith("http://") || extracted.startsWith("https://")) {
                    url = extracted;
                }
            } catch (Throwable ignored) {
            }
        }
        if (!LiteCatalog.isDirectStreamUrl(url)
                && (url.startsWith("http://") || url.startsWith("https://"))) {
            // Try fast HTML player_aaaa JSON extraction before falling back to WebView sniffing
            try {
                String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
                String sniffed = extractMacCmsPlayerUrl(html);
                if (!sniffed.isEmpty()) {
                    url = sniffed;
                }
            } catch (Throwable ignored) {
            }
        }
        out.put("url", url);
        out.put("parse", LiteCatalog.isDirectStreamUrl(url) ? 0 : 1);
        return out;
    }

    private static JSONArray xbpqParseVideoList(
            String html, String pageUrl, JSONObject rule, boolean isSearch) throws Exception {
        String arrRule =
                isSearch && !rule.optString("搜索数组", "").isEmpty()
                        ? rule.optString("搜索数组")
                        : rule.optString("数组", "<li&&</li>");
        String titleRule =
                isSearch && !rule.optString("搜索标题", "").isEmpty()
                        ? rule.optString("搜索标题")
                        : rule.optString("标题", "title=\"&&\"");
        String linkRule =
                isSearch && !rule.optString("搜索链接", "").isEmpty()
                        ? rule.optString("搜索链接")
                        : rule.optString("链接", "href=\"&&\"");
        String picRule =
                isSearch && !rule.optString("搜索图片", "").isEmpty()
                        ? rule.optString("搜索图片")
                        : rule.optString("图片", "data-original=\"&&\"");
        String subRule =
                isSearch && !rule.optString("搜索副标题", "").isEmpty()
                        ? rule.optString("搜索副标题")
                        : rule.optString("副标题", "");
        String linkPrefix = rule.optString("链接前缀", "");
        String linkSuffix = rule.optString("链接后缀", "");
        String picPrefix = rule.optString("图片前缀", "");

        List<String> blocks = xbpqSliceAll(html, arrRule);
        JSONArray out = new JSONArray();
        for (int i = 0; i < blocks.size() && out.length() < 80; i++) {
            String block = blocks.get(i);
            String title = stripHtml(xbpqExtractFirst(block, titleRule, ""));
            String link = xbpqExtractFirst(block, linkRule, "");
            if (title.isEmpty() || link.isEmpty()) continue;
            String pic = xbpqExtractFirst(block, picRule, "");
            if (pic.isEmpty()) pic = xbpqExtractFirst(block, "src=\"&&\"", "");
            String sub = subRule.isEmpty() ? "" : stripHtml(xbpqExtractFirst(block, subRule, ""));

            JSONObject item = new JSONObject();
            item.put("vod_id", resolveAbsUrl(pageUrl, linkPrefix + link + linkSuffix));
            item.put("vod_name", title);
            item.put("vod_pic", pic.isEmpty() ? "" : resolveAbsUrl(pageUrl, picPrefix + pic));
            item.put("vod_remarks", sub);
            out.put(item);
        }
        return out;
    }

    static List<String> xbpqSliceAll(String src, String rule) {
        List<String> out = new ArrayList<String>();
        if (src == null || src.isEmpty() || rule == null || rule.trim().isEmpty()) return out;
        String[] alts = rule.split("\\|\\|");
        for (int a = 0; a < alts.length; a++) {
            String[] parts = alts[a].split("&&", 2);
            if (parts.length < 2) continue;
            String start = parts[0];
            String end = parts[1];
            int pos = 0;
            while (pos < src.length()) {
                int sIdx = start.isEmpty() ? pos : src.indexOf(start, pos);
                if (sIdx < 0) break;
                int contentStart = sIdx + start.length();
                int eIdx = end.isEmpty() ? src.length() : src.indexOf(end, contentStart);
                if (eIdx < 0) break;
                out.add(src.substring(contentStart, eIdx));
                pos = eIdx + end.length();
                if (out.size() >= 300) break;
            }
            if (!out.isEmpty()) break;
        }
        return out;
    }

    static String xbpqExtractFirst(String src, String rule, String fallback) {
        if (src == null || src.isEmpty() || rule == null || rule.trim().isEmpty()) return fallback;
        String[] alts = rule.split("\\|\\|");
        for (int a = 0; a < alts.length; a++) {
            String[] chain = alts[a].split("&&");
            if (chain.length < 2) continue;
            String cur = src;
            boolean matched = true;
            for (int c = 0; c + 1 < chain.length; c++) {
                String start = chain[c];
                String end = chain[c + 1];
                int sIdx = start.isEmpty() ? 0 : cur.indexOf(start);
                if (sIdx < 0) {
                    matched = false;
                    break;
                }
                int cs = sIdx + start.length();
                int eIdx = end.isEmpty() ? cur.length() : cur.indexOf(end, cs);
                if (eIdx < 0) {
                    matched = false;
                    break;
                }
                cur = cur.substring(cs, eIdx);
            }
            if (matched && !cur.trim().isEmpty()) return cur.trim();
        }
        return fallback;
    }

    // -------------------------------------------------------------------------
    // 3. XYQ / XYQHiker Jsoup CSS Selector Rule Scraper (csp_XYQHiker / XYQBiu)
    // -------------------------------------------------------------------------

    private static JSONObject xyqHome(LiteCatalog.Site site) throws Exception {
        JSONObject rule = resolveRuleJson(site);
        JSONArray cats = new JSONArray();
        String names = rule.optString("分类名称", "").trim();
        String vals = rule.optString("分类名称替换词", "").trim();
        if (!names.isEmpty() && !vals.isEmpty()) {
            String[] nArr = names.split("&");
            String[] vArr = vals.split("&");
            int len = Math.min(nArr.length, vArr.length);
            for (int i = 0; i < len; i++) {
                JSONObject c = new JSONObject();
                c.put("type_name", nArr[i].trim());
                c.put("type_id", vArr[i].trim());
                cats.put(c);
            }
        }
        JSONObject out = new JSONObject();
        out.put("class", cats);
        if (cats.length() > 0) {
            try {
                JSONObject first = xyqCategory(site, cats.getJSONObject(0).getString("type_id"), 1);
                if (first.optJSONArray("list") != null) out.put("list", first.optJSONArray("list"));
            } catch (Throwable ignored) {
            }
        }
        return out;
    }

    private static JSONObject xyqCategory(LiteCatalog.Site site, String tid, int page)
            throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String tpl = rule.optString("分类链接", "").trim();
        if (tpl.isEmpty()) throw new IOException("XYQ 规则缺少分类链接");
        String url =
                tpl.replace("{cateId}", tid == null ? "" : tid)
                        .replace("{catePg}", String.valueOf(Math.max(1, page)));
        String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
        Document doc = Jsoup.parse(html, url);
        JSONArray list = new JSONArray();
        String listSel = rule.optString("分类列表数组规则", "").trim();
        if (!listSel.isEmpty()) {
            Elements els = selectJsoup(doc, listSel);
            String titleSel = rule.optString("分类片单标题", "a&&Text");
            String linkSel = rule.optString("分类片单链接", "a&&href");
            String picSel = rule.optString("分类片单图片", "img&&data-original");
            String subSel = rule.optString("分类片单副标题", "");
            String linkPre = rule.optString("分类片单链接加前缀", "");
            for (int i = 0; i < els.size() && list.length() < 80; i++) {
                Element el = els.get(i);
                String t = extractJsoup(el, titleSel);
                String l = extractJsoup(el, linkSel);
                if (t.isEmpty() || l.isEmpty()) continue;
                String p = extractJsoup(el, picSel);
                String sub = subSel.isEmpty() ? "" : extractJsoup(el, subSel);
                JSONObject item = new JSONObject();
                item.put("vod_id", resolveAbsUrl(url, linkPre + l));
                item.put("vod_name", t);
                item.put("vod_pic", p.isEmpty() ? "" : resolveAbsUrl(url, p));
                item.put("vod_remarks", sub);
                list.put(item);
            }
        }
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", list.length() > 0 ? page + 1 : page);
        out.put("list", list);
        return out;
    }

    private static JSONObject xyqSearch(LiteCatalog.Site site, String keyword, int page)
            throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String tpl = rule.optString("搜索链接", "").trim();
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", page);
        if (tpl.isEmpty()) {
            out.put("list", new JSONArray());
            return out;
        }
        String url =
                tpl.replace("{wd}", URLEncoder.encode(keyword == null ? "" : keyword, "UTF-8"))
                        .replace("{catePg}", String.valueOf(Math.max(1, page)));
        String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
        Document doc = Jsoup.parse(html, url);
        JSONArray list = new JSONArray();
        String listSel = rule.optString("搜索列表数组规则", "").trim();
        if (!listSel.isEmpty()) {
            Elements els = selectJsoup(doc, listSel);
            String titleSel = rule.optString("搜索片单标题", "a&&Text");
            String linkSel = rule.optString("搜索片单链接", "a&&href");
            String picSel = rule.optString("搜索片单图片", "img&&data-original");
            String linkPre = rule.optString("搜索片单链接加前缀", "");
            for (int i = 0; i < els.size() && list.length() < 60; i++) {
                Element el = els.get(i);
                String t = extractJsoup(el, titleSel);
                String l = extractJsoup(el, linkSel);
                if (t.isEmpty() || l.isEmpty()) continue;
                String p = extractJsoup(el, picSel);
                JSONObject item = new JSONObject();
                item.put("vod_id", resolveAbsUrl(url, linkPre + l));
                item.put("vod_name", t);
                item.put("vod_pic", p.isEmpty() ? "" : resolveAbsUrl(url, p));
                list.put(item);
            }
        }
        out.put("list", list);
        return out;
    }

    private static JSONObject xyqDetail(LiteCatalog.Site site, String vodId) throws Exception {
        JSONObject rule = resolveRuleJson(site);
        String url = resolveAbsUrl(rule.optString("首页推荐链接", ""), vodId);
        String html = LiteCatalog.fetchText(url, buildRuleHeaders(site, rule));
        Document doc = Jsoup.parse(html, url);

        JSONObject vod = new JSONObject();
        vod.put("vod_id", vodId);
        String name = extractJsoup(doc, rule.optString("详情名称", "h1&&Text"));
        if (name.isEmpty()) name = doc.title();
        vod.put("vod_name", name);
        vod.put("vod_content", extractJsoup(doc, rule.optString("详情简介", "")));

        List<String> lineNames = new ArrayList<String>();
        String lineSel = rule.optString("线路列表数组规则", "").trim();
        if (!lineSel.isEmpty()) {
            Elements lels = selectJsoup(doc, lineSel);
            String ltSel = rule.optString("线路标题", "Text");
            for (int i = 0; i < lels.size(); i++) {
                String n = extractJsoup(lels.get(i), ltSel);
                lineNames.add(n.isEmpty() ? ("线路" + (i + 1)) : n);
            }
        }

        String epArrSel = rule.optString("播放列表数组规则", "").trim();
        String epItemSel = rule.optString("选集列表数组规则", "a").trim();
        String epTitleSel = rule.optString("选集标题链接是否Jsoup写法", "1").equals("1")
                ? rule.optString("选集标题", "Text")
                : "Text";
        String epLinkSel = rule.optString("选集链接", "href");
        String linkPre = rule.optString("选集链接加前缀", "");

        StringBuilder froms = new StringBuilder();
        StringBuilder urls = new StringBuilder();
        if (!epArrSel.isEmpty()) {
            Elements groups = selectJsoup(doc, epArrSel);
            for (int i = 0; i < groups.size(); i++) {
                Elements eps = selectJsoup(groups.get(i), epItemSel);
                StringBuilder lineEps = new StringBuilder();
                for (int j = 0; j < eps.size(); j++) {
                    Element ep = eps.get(j);
                    String et = extractJsoup(ep, epTitleSel);
                    String el = extractJsoup(ep, epLinkSel);
                    if (el.isEmpty()) continue;
                    if (et.isEmpty()) et = "第" + (j + 1) + "集";
                    if (lineEps.length() > 0) lineEps.append('#');
                    lineEps.append(et.replace("$", "").replace("#", ""))
                            .append('$')
                            .append(resolveAbsUrl(url, linkPre + el));
                }
                if (lineEps.length() == 0) continue;
                if (froms.length() > 0) {
                    froms.append("$$$");
                    urls.append("$$$");
                }
                froms.append(i < lineNames.size() ? lineNames.get(i) : ("线路" + (i + 1)));
                urls.append(lineEps.toString());
            }
        }
        vod.put("vod_play_from", froms.toString());
        vod.put("vod_play_url", urls.toString());
        JSONObject out = new JSONObject();
        JSONArray arr = new JSONArray();
        arr.put(vod);
        out.put("list", arr);
        return out;
    }

    private static JSONObject xyqPlayer(LiteCatalog.Site site, String flag, String id)
            throws Exception {
        String url = id == null ? "" : id.trim();
        if (!LiteCatalog.isDirectStreamUrl(url)
                && (url.startsWith("http://") || url.startsWith("https://"))) {
            try {
                String html = LiteCatalog.fetchText(url, site.headers);
                String sniffed = extractMacCmsPlayerUrl(html);
                if (!sniffed.isEmpty()) url = sniffed;
            } catch (Throwable ignored) {
            }
        }
        JSONObject out = new JSONObject();
        out.put("url", url);
        out.put("parse", LiteCatalog.isDirectStreamUrl(url) ? 0 : 1);
        return out;
    }

    private static Elements selectJsoup(Element root, String expr) {
        if (root == null || expr == null || expr.trim().isEmpty()) return new Elements();
        String css = expr.trim().replace("&&", " ");
        try {
            return root.select(css);
        } catch (Throwable ignored) {
            return new Elements();
        }
    }

    private static String extractJsoup(Element el, String expr) {
        if (el == null || expr == null || expr.trim().isEmpty()) return "";
        String[] parts = expr.trim().split("&&");
        Element cur = el;
        for (int i = 0; i < parts.length; i++) {
            String tok = parts[i].trim();
            if (tok.isEmpty()) continue;
            if ("Text".equalsIgnoreCase(tok)) return cur.text().trim();
            if ("Html".equalsIgnoreCase(tok)) return cur.html().trim();
            if (i == parts.length - 1
                    && ("href".equalsIgnoreCase(tok)
                            || "src".equalsIgnoreCase(tok)
                            || "title".equalsIgnoreCase(tok)
                            || "alt".equalsIgnoreCase(tok)
                            || tok.startsWith("data-"))) {
                return cur.attr(tok).trim();
            }
            try {
                Element next = cur.selectFirst(tok);
                if (next == null) return "";
                cur = next;
            } catch (Throwable ignored) {
                return "";
            }
        }
        return cur.text().trim();
    }

    // -------------------------------------------------------------------------
    // 4. AList v2 / v3 Native Engine (csp_Alist / alist://)
    // -------------------------------------------------------------------------

    private static List<JSONObject> alistDrives(LiteCatalog.Site site) throws Exception {
        List<JSONObject> out = new ArrayList<JSONObject>();
        String api = site.api == null ? "" : site.api.trim();
        if (api.toLowerCase(Locale.ROOT).startsWith("alist://")) {
            JSONObject d = new JSONObject();
            d.put("name", site.name != null && !site.name.isEmpty() ? site.name : "AList");
            d.put("server", "https://" + api.substring("alist://".length()));
            if (site.ext instanceof JSONObject) {
                JSONObject eo = (JSONObject) site.ext;
                if (!eo.optString("server", "").isEmpty()) d.put("server", eo.optString("server"));
                if (!eo.optString("token", "").isEmpty()) d.put("token", eo.optString("token"));
                if (!eo.optString("password", "").isEmpty()) d.put("password", eo.optString("password"));
            }
            out.add(d);
            return out;
        }
        String rawExt =
                site.ext == null || JSONObject.NULL.equals(site.ext)
                        ? ""
                        : site.ext.toString().trim();
        String raw;
        if ((rawExt.startsWith("http://") || rawExt.startsWith("https://"))
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".json")
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".txt")) {
            raw = rawExt;
        } else {
            raw = resolveExtRaw(site);
        }
        if (raw.startsWith("{")) {
            JSONObject root = new JSONObject(LiteCatalog.stripJsonComments(raw));
            JSONArray drives = root.optJSONArray("drives");
            if (drives != null) {
                for (int i = 0; i < drives.length(); i++) {
                    JSONObject d = drives.optJSONObject(i);
                    if (d != null && !d.optString("server", "").isEmpty()) out.add(d);
                }
            } else if (!root.optString("server", "").isEmpty()) {
                out.add(root);
            }
        } else if (raw.startsWith("http://") || raw.startsWith("https://")) {
            String[] lines = raw.split("#");
            for (int i = 0; i < lines.length; i++) {
                String[] kv = lines[i].split("\\$", 2);
                JSONObject d = new JSONObject();
                if (kv.length == 2) {
                    d.put("name", kv[0].trim());
                    d.put("server", kv[1].trim());
                } else {
                    d.put("name", "AList " + (i + 1));
                    d.put("server", lines[i].trim());
                }
                if (!d.optString("server", "").isEmpty()) out.add(d);
            }
        }
        return out;
    }

    private static JSONObject alistHome(LiteCatalog.Site site) throws Exception {
        List<JSONObject> drives = alistDrives(site);
        JSONArray cats = new JSONArray();
        for (int i = 0; i < drives.size(); i++) {
            JSONObject d = drives.get(i);
            JSONObject c = new JSONObject();
            c.put("type_id", String.valueOf(i) + "|/");
            c.put("type_name", d.optString("name", "AList " + (i + 1)));
            cats.put(c);
        }
        JSONObject out = new JSONObject();
        out.put("class", cats);
        if (cats.length() > 0) {
            try {
                JSONObject first = alistCategory(site, "0|/", 1);
                if (first.optJSONArray("list") != null) out.put("list", first.optJSONArray("list"));
            } catch (Throwable ignored) {
            }
        }
        return out;
    }

    private static JSONObject alistCategory(LiteCatalog.Site site, String tid, int page)
            throws Exception {
        List<JSONObject> drives = alistDrives(site);
        int sep = tid != null ? tid.indexOf('|') : -1;
        int driveIdx = 0;
        String path = "/";
        if (sep > 0) {
            try {
                driveIdx = Integer.parseInt(tid.substring(0, sep));
            } catch (Exception ignored) {
            }
            path = tid.substring(sep + 1);
        } else if (tid != null && tid.startsWith("/")) {
            path = tid;
        }
        if (driveIdx < 0 || driveIdx >= drives.size()) {
            throw new IOException("AList 驱动器不存在");
        }
        JSONObject drive = drives.get(driveIdx);
        String server = trimSlash(drive.optString("server", ""));
        String token = drive.optString("token", "");
        String password = drive.optString("password", "");

        JSONObject body = new JSONObject();
        body.put("path", path);
        body.put("password", password);
        body.put("page", Math.max(1, page));
        body.put("per_page", 60);
        body.put("refresh", false);

        Map<String, String> hdr = new LinkedHashMap<String, String>();
        hdr.put("Content-Type", "application/json; charset=utf-8");
        if (!token.isEmpty()) hdr.put("Authorization", token);

        String respStr = postJsonText(server + "/api/fs/list", hdr, body.toString());
        JSONObject resp = new JSONObject(respStr);
        JSONObject data = resp.optJSONObject("data");
        JSONArray content = data != null ? data.optJSONArray("content") : null;
        JSONArray outList = new JSONArray();
        if (content != null) {
            for (int i = 0; i < content.length(); i++) {
                JSONObject entry = content.optJSONObject(i);
                if (entry == null) continue;
                String name = entry.optString("name", "");
                if (name.isEmpty()) continue;
                boolean isDir = entry.optBoolean("is_dir", false);
                if (!isDir && !isVideoFileName(name)) continue;
                String childPath = (path.endsWith("/") ? path : path + "/") + name;
                JSONObject vod = new JSONObject();
                vod.put("vod_id", driveIdx + "|" + childPath);
                vod.put("vod_name", name);
                vod.put("vod_pic", entry.optString("thumb", ""));
                vod.put("vod_tag", isDir ? "folder" : "file");
                long sz = entry.optLong("size", 0L);
                vod.put("vod_remarks", isDir ? "文件夹" : formatFileSize(sz));
                outList.put(vod);
            }
        }
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", outList.length() >= 60 ? page + 1 : page);
        out.put("list", outList);
        return out;
    }

    private static JSONObject alistDetail(LiteCatalog.Site site, String vodId) throws Exception {
        String name = vodId;
        int slash = vodId.lastIndexOf('/');
        if (slash >= 0 && slash + 1 < vodId.length()) name = vodId.substring(slash + 1);
        JSONObject vod = new JSONObject();
        vod.put("vod_id", vodId);
        vod.put("vod_name", name);
        vod.put("vod_play_from", "AList直连");
        vod.put("vod_play_url", name.replace("$", "").replace("#", "") + "$" + vodId);
        JSONObject out = new JSONObject();
        JSONArray arr = new JSONArray();
        arr.put(vod);
        out.put("list", arr);
        return out;
    }

    private static JSONObject alistPlayer(LiteCatalog.Site site, String id) throws Exception {
        List<JSONObject> drives = alistDrives(site);
        int sep = id != null ? id.indexOf('|') : -1;
        int driveIdx = 0;
        String path = id == null ? "/" : id;
        if (sep > 0) {
            try {
                driveIdx = Integer.parseInt(id.substring(0, sep));
            } catch (Exception ignored) {
            }
            path = id.substring(sep + 1);
        }
        JSONObject drive = drives.get(Math.max(0, Math.min(driveIdx, drives.size() - 1)));
        String server = trimSlash(drive.optString("server", ""));
        String token = drive.optString("token", "");
        String password = drive.optString("password", "");

        JSONObject body = new JSONObject();
        body.put("path", path);
        body.put("password", password);
        Map<String, String> hdr = new LinkedHashMap<String, String>();
        hdr.put("Content-Type", "application/json; charset=utf-8");
        if (!token.isEmpty()) hdr.put("Authorization", token);

        String respStr = postJsonText(server + "/api/fs/get", hdr, body.toString());
        JSONObject resp = new JSONObject(respStr);
        JSONObject data = resp.optJSONObject("data");
        String rawUrl = data != null ? data.optString("raw_url", "") : "";
        if (rawUrl.isEmpty()) throw new IOException("AList 未返回直链地址");
        JSONObject out = new JSONObject();
        out.put("url", rawUrl);
        out.put("parse", 0);
        return out;
    }

    private static JSONObject alistSearch(LiteCatalog.Site site, String keyword, int page)
            throws Exception {
        List<JSONObject> drives = alistDrives(site);
        JSONArray outList = new JSONArray();
        for (int i = 0; i < drives.size() && outList.length() < 40; i++) {
            JSONObject drive = drives.get(i);
            String server = trimSlash(drive.optString("server", ""));
            String token = drive.optString("token", "");
            try {
                JSONObject body = new JSONObject();
                body.put("parent", "/");
                body.put("keywords", keyword);
                body.put("scope", 1);
                body.put("page", Math.max(1, page));
                body.put("per_page", 20);
                Map<String, String> hdr = new LinkedHashMap<String, String>();
                hdr.put("Content-Type", "application/json; charset=utf-8");
                if (!token.isEmpty()) hdr.put("Authorization", token);
                JSONObject resp = new JSONObject(postJsonText(server + "/api/fs/search", hdr, body.toString()));
                JSONObject data = resp.optJSONObject("data");
                JSONArray content = data != null ? data.optJSONArray("content") : null;
                if (content != null) {
                    for (int j = 0; j < content.length(); j++) {
                        JSONObject e = content.optJSONObject(j);
                        if (e == null || e.optBoolean("is_dir", false)) continue;
                        String name = e.optString("name", "");
                        if (!isVideoFileName(name)) continue;
                        String parent = e.optString("parent", "/");
                        String full = (parent.endsWith("/") ? parent : parent + "/") + name;
                        JSONObject vod = new JSONObject();
                        vod.put("vod_id", i + "|" + full);
                        vod.put("vod_name", name);
                        vod.put("vod_remarks", drive.optString("name", "AList"));
                        outList.put(vod);
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        JSONObject out = new JSONObject();
        out.put("list", outList);
        return out;
    }

    // -------------------------------------------------------------------------
    // 5. WebDAV PROPFIND Native Engine (csp_WebDAV / webdav://) via OkHttp 3.12
    // -------------------------------------------------------------------------

    private static JSONObject webdavConfig(LiteCatalog.Site site) throws Exception {
        JSONObject cfg = new JSONObject();
        String api = site.api == null ? "" : site.api.trim();
        if (api.toLowerCase(Locale.ROOT).startsWith("webdav://")) {
            cfg.put("url", "http://" + api.substring("webdav://".length()));
        } else if (api.toLowerCase(Locale.ROOT).startsWith("davs://")) {
            cfg.put("url", "https://" + api.substring("davs://".length()));
        } else if (api.toLowerCase(Locale.ROOT).startsWith("dav://")) {
            cfg.put("url", "http://" + api.substring("dav://".length()));
        }
        String rawExt =
                site.ext == null || JSONObject.NULL.equals(site.ext)
                        ? ""
                        : site.ext.toString().trim();
        String raw;
        if ((rawExt.startsWith("http://") || rawExt.startsWith("https://"))
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".json")
                && !rawExt.toLowerCase(Locale.ROOT).split("[?#]", 2)[0].endsWith(".txt")) {
            raw = rawExt;
        } else {
            raw = resolveExtRaw(site);
        }
        if (raw.startsWith("{")) {
            JSONObject extObj = new JSONObject(LiteCatalog.stripJsonComments(raw));
            JSONArray drives = extObj.optJSONArray("drives");
            JSONObject first =
                    drives != null && drives.length() > 0 ? drives.optJSONObject(0) : extObj;
            if (first != null) {
                if (!first.optString("server", first.optString("url", "")).isEmpty()) {
                    cfg.put("url", first.optString("server", first.optString("url", "")));
                }
                cfg.put("user", first.optString("user", first.optString("username", "")));
                cfg.put("pass", first.optString("pass", first.optString("password", "")));
            }
        } else if (raw.startsWith("http://") || raw.startsWith("https://")) {
            cfg.put("url", raw);
        }
        return cfg;
    }

    private static JSONObject webdavHome(LiteCatalog.Site site) throws Exception {
        JSONObject cfg = webdavConfig(site);
        String url = cfg.optString("url", "");
        if (url.isEmpty()) throw new IOException("WebDAV 缺少服务器地址");
        JSONArray cats = new JSONArray();
        JSONObject rootCat = new JSONObject();
        rootCat.put("type_id", url);
        rootCat.put("type_name", site.name != null && !site.name.isEmpty() ? site.name : "WebDAV 根目录");
        cats.put(rootCat);
        JSONObject out = webdavCategory(site, url, 1);
        out.put("class", cats);
        return out;
    }

    private static JSONObject webdavCategory(LiteCatalog.Site site, String dirUrl, int page)
            throws Exception {
        JSONObject cfg = webdavConfig(site);
        String targetUrl =
                dirUrl != null && (dirUrl.startsWith("http://") || dirUrl.startsWith("https://"))
                        ? dirUrl
                        : cfg.optString("url", "");
        if (!targetUrl.endsWith("/")) targetUrl = targetUrl + "/";
        String user = cfg.optString("user", "");
        String pass = cfg.optString("pass", "");
        String auth = buildBasicAuth(user, pass);

        String propfindXml =
                "<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop>"
                        + "<d:displayname/><d:getcontentlength/><d:resourcetype/>"
                        + "</d:prop></d:propfind>";
        Request.Builder rb =
                new Request.Builder()
                        .url(targetUrl)
                        .header("Depth", "1")
                        .header("User-Agent", LiteCatalog.USER_AGENT)
                        .method(
                                "PROPFIND",
                                RequestBody.create(
                                        MediaType.parse("application/xml; charset=utf-8"),
                                        propfindXml));
        if (!auth.isEmpty()) rb.header("Authorization", auth);

        Response resp = Spider.client().newCall(rb.build()).execute();
        String xml;
        try {
            if (resp.code() < 200 || resp.code() >= 300) {
                throw new IOException("WebDAV PROPFIND 失败：HTTP " + resp.code());
            }
            ResponseBody rbBody = resp.body();
            xml = rbBody != null ? rbBody.string() : "";
        } finally {
            resp.close();
        }
        JSONArray list = parseWebdavMultistatus(xml, targetUrl);
        JSONObject out = new JSONObject();
        out.put("page", 1);
        out.put("pagecount", 1);
        out.put("list", list);
        return out;
    }

    static JSONArray parseWebdavMultistatus(String xml, String baseDirUrl) throws Exception {
        JSONArray out = new JSONArray();
        if (xml == null || xml.trim().isEmpty()) return out;
        String normBase = trimSlash(baseDirUrl);
        XmlPullParser p = Xml.newPullParser();
        p.setInput(new StringReader(xml));
        boolean inResp = false;
        String href = "", displayName = "";
        boolean isDir = false;
        long size = 0L;
        int ev = p.getEventType();
        while (ev != XmlPullParser.END_DOCUMENT) {
            if (ev == XmlPullParser.START_TAG) {
                String tag = localTag(p.getName());
                if ("response".equalsIgnoreCase(tag)) {
                    inResp = true;
                    href = "";
                    displayName = "";
                    isDir = false;
                    size = 0L;
                } else if (inResp) {
                    if ("href".equalsIgnoreCase(tag)) {
                        href = safeNextText(p).trim();
                    } else if ("displayname".equalsIgnoreCase(tag)) {
                        displayName = safeNextText(p).trim();
                    } else if ("collection".equalsIgnoreCase(tag)) {
                        isDir = true;
                    } else if ("getcontentlength".equalsIgnoreCase(tag)) {
                        try {
                            size = Long.parseLong(safeNextText(p).trim());
                        } catch (Exception ignored) {
                        }
                    }
                }
            } else if (ev == XmlPullParser.END_TAG) {
                String tag = localTag(p.getName());
                if ("response".equalsIgnoreCase(tag) && inResp) {
                    inResp = false;
                    if (!href.isEmpty()) {
                        String fullUrl = resolveAbsUrl(baseDirUrl, href);
                        if (!trimSlash(fullUrl).equalsIgnoreCase(normBase)) {
                            String name = displayName;
                            if (name.isEmpty()) {
                                String cleaned = trimSlash(fullUrl);
                                int slash = cleaned.lastIndexOf('/');
                                name = slash >= 0 ? cleaned.substring(slash + 1) : cleaned;
                                try {
                                    name = java.net.URLDecoder.decode(name, "UTF-8");
                                } catch (Exception ignored) {
                                }
                            }
                            if (isDir || isVideoFileName(name)) {
                                JSONObject vod = new JSONObject();
                                vod.put("vod_id", fullUrl);
                                vod.put("vod_name", name);
                                vod.put("vod_tag", isDir ? "folder" : "file");
                                vod.put("vod_remarks", isDir ? "文件夹" : formatFileSize(size));
                                out.put(vod);
                            }
                        }
                    }
                }
            }
            ev = p.next();
        }
        return out;
    }

    private static JSONObject webdavDetail(LiteCatalog.Site site, String vodId) throws Exception {
        String name = vodId;
        int slash = vodId.lastIndexOf('/');
        if (slash >= 0 && slash + 1 < vodId.length()) {
            name = vodId.substring(slash + 1);
            try {
                name = java.net.URLDecoder.decode(name, "UTF-8");
            } catch (Exception ignored) {
            }
        }
        JSONObject vod = new JSONObject();
        vod.put("vod_id", vodId);
        vod.put("vod_name", name);
        vod.put("vod_play_from", "WebDAV直连");
        vod.put("vod_play_url", name.replace("$", "").replace("#", "") + "$" + vodId);
        JSONObject out = new JSONObject();
        JSONArray arr = new JSONArray();
        arr.put(vod);
        out.put("list", arr);
        return out;
    }

    private static JSONObject webdavPlayer(LiteCatalog.Site site, String id) throws Exception {
        JSONObject cfg = webdavConfig(site);
        String auth = buildBasicAuth(cfg.optString("user", ""), cfg.optString("pass", ""));
        JSONObject out = new JSONObject();
        out.put("url", id == null ? "" : id);
        out.put("parse", 0);
        if (!auth.isEmpty()) {
            JSONObject hdr = new JSONObject();
            hdr.put("Authorization", auth);
            out.put("header", hdr);
        }
        return out;
    }

    private static JSONObject webdavSearch(LiteCatalog.Site site, String keyword) throws Exception {
        JSONObject root = webdavHome(site);
        JSONArray list = root.optJSONArray("list");
        JSONArray matched = new JSONArray();
        String kw = keyword == null ? "" : keyword.trim().toLowerCase(Locale.ROOT);
        if (list != null && !kw.isEmpty()) {
            for (int i = 0; i < list.length(); i++) {
                JSONObject item = list.optJSONObject(i);
                if (item != null
                        && item.optString("vod_name", "").toLowerCase(Locale.ROOT).contains(kw)) {
                    matched.put(item);
                }
            }
        }
        JSONObject out = new JSONObject();
        out.put("list", matched);
        return out;
    }

    // -------------------------------------------------------------------------
    // Helpers
    // -------------------------------------------------------------------------

    private static String postJsonText(String url, Map<String, String> headers, String jsonBody)
            throws IOException {
        Request.Builder rb =
                new Request.Builder()
                        .url(url)
                        .header("User-Agent", LiteCatalog.USER_AGENT)
                        .post(
                                RequestBody.create(
                                        MediaType.parse("application/json; charset=utf-8"),
                                        jsonBody));
        if (headers != null) {
            for (Map.Entry<String, String> e : headers.entrySet()) {
                rb.header(e.getKey(), e.getValue());
            }
        }
        Response resp = Spider.client().newCall(rb.build()).execute();
        try {
            if (!resp.isSuccessful()) {
                throw new IOException("HTTP " + resp.code() + " (" + url + ")");
            }
            ResponseBody body = resp.body();
            return body != null ? body.string() : "";
        } finally {
            resp.close();
        }
    }

    static String extractMacCmsPlayerUrl(String html) {
        if (html == null || html.isEmpty()) return "";
        Matcher m =
                Pattern.compile("player_aaaa\\s*=\\s*(\\{[^<]{10,4000}\\})", Pattern.DOTALL)
                        .matcher(html);
        if (m.find()) {
            try {
                JSONObject obj = new JSONObject(m.group(1));
                String u = obj.optString("url", "").trim().replace("\\/", "/");
                int enc = obj.optInt("encrypt", 0);
                if (enc == 1) {
                    u = java.net.URLDecoder.decode(u, "UTF-8");
                } else if (enc == 2) {
                    u =
                            java.net.URLDecoder.decode(
                                    new String(Base64.decode(u, Base64.DEFAULT), "UTF-8"),
                                    "UTF-8");
                }
                if (u.startsWith("http://") || u.startsWith("https://")) return u;
            } catch (Throwable ignored) {
            }
        }
        Matcher m2 =
                Pattern.compile("(https?://[^\"'\\s<>]+\\.(?:m3u8|mp4|flv)(?:\\?[^\"'\\s<>]*)?)",
                                Pattern.CASE_INSENSITIVE)
                        .matcher(html);
        if (m2.find()) {
            return m2.group(1).replace("\\/", "/");
        }
        return "";
    }

    private static String buildBasicAuth(String user, String pass) {
        if ((user == null || user.isEmpty()) && (pass == null || pass.isEmpty())) return "";
        try {
            String token = (user == null ? "" : user) + ":" + (pass == null ? "" : pass);
            return "Basic " + Base64.encodeToString(token.getBytes("UTF-8"), Base64.NO_WRAP);
        } catch (Exception e) {
            return "";
        }
    }

    public static boolean isVideoFileName(String name) {
        if (name == null || name.trim().isEmpty()) return false;
        String lower = name.trim().toLowerCase(Locale.ROOT);
        for (int i = 0; i < VIDEO_EXTS.length; i++) {
            if (lower.endsWith(VIDEO_EXTS[i])) return true;
        }
        return false;
    }

    private static String formatFileSize(long bytes) {
        if (bytes <= 0) return "";
        if (bytes >= 1073741824L) {
            return String.format(Locale.US, "%.2fGB", bytes / 1073741824.0);
        }
        if (bytes >= 1048576L) {
            return String.format(Locale.US, "%.1fMB", bytes / 1048576.0);
        }
        return (bytes / 1024L) + "KB";
    }

    private static String localTag(String name) {
        if (name == null) return "";
        int colon = name.indexOf(':');
        return colon >= 0 ? name.substring(colon + 1) : name;
    }

    private static String safeNextText(XmlPullParser p) {
        try {
            String t = p.nextText();
            return t == null ? "" : t;
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static String stripHtml(String s) {
        if (s == null || s.isEmpty()) return "";
        return s.replaceAll("<[^>]+>", "").replace("&nbsp;", " ").replace("&amp;", "&").trim();
    }

    private static String resolveAbsUrl(String baseUrl, String target) {
        if (target == null || target.trim().isEmpty()) return "";
        String t = target.trim();
        if (t.startsWith("http://") || t.startsWith("https://")) return t;
        if (t.startsWith("//")) return "https:" + t;
        if (baseUrl == null || baseUrl.trim().isEmpty()) return t;
        try {
            return new URL(new URL(baseUrl), t).toString();
        } catch (Exception e) {
            return t;
        }
    }
}
