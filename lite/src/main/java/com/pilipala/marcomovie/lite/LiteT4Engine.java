// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.util.Base64;
import java.io.IOException;
import java.net.URLEncoder;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONObject;

/**
 * Pure-HTTP TVBox {@code type=4} remote T4 JSON spider adapter for Marco Movie Lite (API 14+).
 *
 * <p>Requires zero dynamic code execution or native binaries. Works with any HTTP(S) T4 endpoint
 * supporting standard {@code filter}, {@code ac=detail}, {@code t/pg/ext}, {@code ids}, {@code wd},
 * and {@code play/flag} query contracts.
 */
public final class LiteT4Engine {
    private LiteT4Engine() {}

    public static boolean isEligible(LiteCatalog.Site site) {
        if (site == null || site.type != 4) return false;
        String api = site.api == null ? "" : site.api.trim();
        if (LiteCatalog.isScriptOrJarApi(api)) return false;
        try {
            LiteCatalog.http(api);
            return true;
        } catch (Exception ignored) {
            return false;
        }
    }

    private static String resolveExtend(LiteCatalog.Site site) {
        if (site == null || site.ext == null || JSONObject.NULL.equals(site.ext)) return "";
        String value = site.ext.toString().trim();
        if (value.startsWith("http://") || value.startsWith("https://")) {
            try {
                String fetched =
                        LiteCatalog.fetchText(
                                value,
                                LiteCatalog.safeSiteMediaHeaders(
                                        site.api, value, site.headers));
                if (fetched != null && fetched.trim().length() > 0) {
                    return fetched.trim();
                }
            } catch (Throwable ignored) {
            }
        }
        return value;
    }

    private static JSONObject call(LiteCatalog.Site site, String... pairs) throws Exception {
        String ext = resolveExtend(site);
        Map<String, String> params = new LinkedHashMap<String, String>();
        for (int i = 0; i + 1 < pairs.length; i += 2) {
            params.put(pairs[i], pairs[i + 1]);
        }
        if (ext.length() > 0) {
            params.put("extend", ext);
        }
        String raw;
        if (ext.length() > 1000) {
            raw = LiteCatalog.postFormText(site.api, site.headers, params);
        } else {
            String url = appendQuery(site.api, params);
            raw = LiteCatalog.fetchText(url, site.headers);
        }
        if (raw == null || raw.trim().isEmpty()) {
            throw new IOException("T4 接口返回空内容");
        }
        return LiteCatalog.parseCmsResponse(raw);
    }

    public static JSONObject home(LiteCatalog.Site site) throws Exception {
        return call(site, "filter", "true");
    }

    public static JSONObject category(
            LiteCatalog.Site site, String tid, int page, Map<String, String> filters)
            throws Exception {
        String filterJson =
                filters != null && !filters.isEmpty() ? new JSONObject(filters).toString() : "{}";
        String encoded =
                Base64.encodeToString(
                                filterJson.getBytes("UTF-8"),
                                Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING)
                        .trim();
        return call(
                site,
                "ac",
                "detail",
                "t",
                tid == null ? "" : tid,
                "pg",
                String.valueOf(Math.max(1, page)),
                "ext",
                encoded);
    }

    public static JSONObject detail(LiteCatalog.Site site, String ids) throws Exception {
        return call(site, "ac", "detail", "ids", ids == null ? "" : ids);
    }

    public static JSONObject search(LiteCatalog.Site site, String keyword, int page)
            throws Exception {
        return call(
                site,
                "wd",
                keyword == null ? "" : keyword,
                "quick",
                "false",
                "pg",
                String.valueOf(Math.max(1, page)));
    }

    public static JSONObject player(LiteCatalog.Site site, String flag, String id)
            throws Exception {
        return call(site, "play", id == null ? "" : id, "flag", flag == null ? "" : flag);
    }

    private static String appendQuery(String baseUrl, Map<String, String> params) throws Exception {
        StringBuilder sb = new StringBuilder(baseUrl);
        char sep = baseUrl.indexOf('?') >= 0 ? '&' : '?';
        for (Map.Entry<String, String> e : params.entrySet()) {
            sb.append(sep)
                    .append(URLEncoder.encode(e.getKey(), "UTF-8"))
                    .append('=')
                    .append(URLEncoder.encode(e.getValue() == null ? "" : e.getValue(), "UTF-8"));
            sep = '&';
        }
        return sb.toString();
    }
}
