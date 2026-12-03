// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Lightweight API 14 persistence for TV Lite watch history, favorites, and search history.
 */
public final class LiteStore {
    private static final String PREF_NAME = "marco_lite_store";
    private static final String KEY_HISTORY = "watch_history_v1";
    private static final String KEY_FAVORITES = "favorites_v1";
    private static final String KEY_SEARCH_HISTORY = "search_history_v1";
    private static final String KEY_SYNC_TOMBSTONES = "sync_tombstones_v1";
    private static final String KEY_SUBSCRIPTIONS = "subscriptions_v1";
    private static final String KEY_DRIVES = "custom_drives_v1";
    public static final String KEY_HISTORY_CORRUPTED = "watch_history_corrupted";
    public static final int MAX_HISTORY = 40;
    public static final int MAX_FAVORITES = 100;
    public static final int MAX_SEARCH_HISTORY = 16;
    public static final int MAX_SUBSCRIPTIONS = 20;
    public static final int MAX_DRIVES = 20;

    public static final class SubscriptionEntry {
        public String name = "";
        public String url = "";
        public long updatedAt;

        public JSONObject toJson() throws Exception {
            return new JSONObject()
                    .put("name", name)
                    .put("url", url)
                    .put("updatedAt", updatedAt);
        }

        public static SubscriptionEntry fromJson(JSONObject o) {
            if (o == null) return null;
            String u = o.optString("url", "").trim();
            if (u.length() == 0) return null;
            SubscriptionEntry e = new SubscriptionEntry();
            e.name = o.optString("name", "").trim();
            e.url = u;
            e.updatedAt = o.optLong("updatedAt", 0L);
            return e;
        }
    }

    public static final class DriveEntry {
        public String id = "";
        public String name = "";
        public String kind = "alist"; // "alist" or "webdav"
        public String url = "";
        public String user = "";
        public String pass = "";

        public JSONObject toJson() throws Exception {
            return new JSONObject()
                    .put("id", id)
                    .put("name", name)
                    .put("kind", kind)
                    .put("url", url)
                    .put("user", user)
                    .put("pass", pass);
        }

        public static DriveEntry fromJson(JSONObject o) {
            if (o == null) return null;
            String u = o.optString("url", "").trim();
            if (u.length() == 0) return null;
            DriveEntry e = new DriveEntry();
            e.id = o.optString("id", "").trim();
            e.name = o.optString("name", "").trim();
            e.kind = "webdav".equalsIgnoreCase(o.optString("kind", "")) ? "webdav" : "alist";
            e.url = u;
            e.user = o.optString("user", "");
            e.pass = o.optString("pass", "");
            if (e.id.length() == 0) e.id = e.kind + "_" + Math.abs(u.hashCode());
            if (e.name.length() == 0) e.name = "webdav".equals(e.kind) ? "WebDAV 网盘" : "AList 网盘";
            return e;
        }

        public LiteCatalog.Site toLiteSite() {
            LiteCatalog.Site s = new LiteCatalog.Site();
            s.key = "drive_" + id;
            s.originalKey = s.key;
            s.name = name;
            s.group = "个人网盘";
            s.type = 3;
            s.searchable = true;
            if ("webdav".equals(kind)) {
                s.api = "csp_WebDAV";
                try {
                    s.ext =
                            new JSONObject()
                                    .put("url", url)
                                    .put("user", user)
                                    .put("pass", pass);
                } catch (Exception ignored) {
                }
            } else {
                s.api = "csp_Alist";
                try {
                    s.ext =
                            new JSONObject()
                                    .put("name", name)
                                    .put("server", url)
                                    .put("username", user)
                                    .put("password", pass);
                } catch (Exception ignored) {
                }
            }
            s.originalApi = s.api;
            s.supported = true;
            return s;
        }
    }
    public static volatile boolean historyCorrupted = false;

    public static boolean isHistoryCorrupted() {
        return historyCorrupted;
    }

    public static boolean isHistoryCorrupted(Context context) {
        return isHistoryCorrupted(context == null ? null : prefs(context));
    }

    public static boolean isHistoryCorrupted(SharedPreferences sp) {
        if (sp != null && sp.getBoolean(KEY_HISTORY_CORRUPTED, false)) {
            historyCorrupted = true;
        }
        return historyCorrupted;
    }

    public static void setHistoryCorrupted(boolean corrupted) {
        historyCorrupted = corrupted;
    }

    public static String clearHistoryJson() {
        historyCorrupted = false;
        return "[]";
    }

    public static boolean isMalformedHistory(String raw) {
        if (raw == null) return false;
        String t = raw.trim();
        if (t.length() == 0 || "[]".equals(t)) return false;
        try {
            JSONArray arr = new JSONArray(t);
            for (int i = 0; i < arr.length(); i++) {
                if (!(arr.get(i) instanceof JSONObject)) {
                    return true;
                }
            }
            return false;
        } catch (Exception e) {
            return true;
        }
    }

    public static final class HistoryEntry {
        public String siteKey = "";
        public String siteName = "";
        public String siteApi = "";
        public String vodId = "";
        public String vodName = "";
        public String vodPic = "";
        public String lineName = "";
        public String lineFrom = "";
        public int lineIndex;
        public String epName = "";
        public String epUrl = "";
        public int epIndex;
        public int positionMs;
        public int durationMs;
        public long updatedAt;

        public JSONObject toJson() throws Exception {
            return new JSONObject()
                    .put("siteKey", siteKey)
                    .put("siteName", siteName)
                    .put("siteApi", siteApi)
                    .put("vodId", vodId)
                    .put("vodName", vodName)
                    .put("vodPic", vodPic)
                    .put("lineName", lineName)
                    .put("lineFrom", lineFrom)
                    .put("lineIndex", lineIndex)
                    .put("epName", epName)
                    .put("epUrl", epUrl)
                    .put("epIndex", epIndex)
                    .put("positionMs", positionMs)
                    .put("durationMs", durationMs)
                    .put("updatedAt", updatedAt);
        }

        public static HistoryEntry fromJson(JSONObject o) {
            if (o == null) return null;
            HistoryEntry e = new HistoryEntry();
            e.siteKey = o.optString("siteKey", "");
            e.siteName = o.optString("siteName", "");
            e.siteApi = o.optString("siteApi", "");
            e.vodId = o.optString("vodId", "");
            e.vodName = o.optString("vodName", "");
            e.vodPic = o.optString("vodPic", "");
            e.lineName = o.optString("lineName", "");
            e.lineFrom = o.optString("lineFrom", "");
            e.lineIndex = o.optInt("lineIndex", 0);
            e.epName = o.optString("epName", "");
            e.epUrl = o.optString("epUrl", "");
            e.epIndex = o.optInt("epIndex", 0);
            e.positionMs = o.optInt("positionMs", 0);
            e.durationMs = o.optInt("durationMs", 0);
            e.updatedAt = o.optLong("updatedAt", 0L);
            return e;
        }
    }

    public static final class FavoriteEntry {
        public String siteKey = "";
        public String siteName = "";
        public String siteApi = "";
        public String vodId = "";
        public String vodName = "";
        public String vodPic = "";
        public String vodRemarks = "";
        public long addedAt;

        public JSONObject toJson() throws Exception {
            return new JSONObject()
                    .put("siteKey", siteKey)
                    .put("siteName", siteName)
                    .put("siteApi", siteApi)
                    .put("vodId", vodId)
                    .put("vodName", vodName)
                    .put("vodPic", vodPic)
                    .put("vodRemarks", vodRemarks)
                    .put("addedAt", addedAt);
        }

        public static FavoriteEntry fromJson(JSONObject o) {
            if (o == null) return null;
            FavoriteEntry e = new FavoriteEntry();
            e.siteKey = o.optString("siteKey", "");
            e.siteName = o.optString("siteName", "");
            e.siteApi = o.optString("siteApi", "");
            e.vodId = o.optString("vodId", "");
            e.vodName = o.optString("vodName", "");
            e.vodPic = o.optString("vodPic", "");
            e.vodRemarks = o.optString("vodRemarks", "");
            e.addedAt = o.optLong("addedAt", 0L);
            return e;
        }
    }

    static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE);
    }

    static volatile String lastWarnMessage;

    static void logWarn(String message, Throwable error) {
        lastWarnMessage = message;
        try {
            if (error != null) {
                android.util.Log.w("LiteStore", message, error);
            } else {
                android.util.Log.w("LiteStore", message);
            }
        } catch (Throwable stubUnavailable) {
            if (stubUnavailable instanceof Error) throw (Error) stubUnavailable;
            System.err.println(
                    "W/LiteStore: "
                            + message
                            + (error != null ? " (" + error + ")" : ""));
        }
    }

    public static List<HistoryEntry> getHistory(Context context) {
        return getHistory(context == null ? null : prefs(context));
    }

    public static List<HistoryEntry> getHistory(SharedPreferences sp) {
        if (sp == null) return new ArrayList<HistoryEntry>();
        return parseHistoryJson(sp, sp.getString(KEY_HISTORY, "[]"));
    }

    public static List<HistoryEntry> parseHistoryJson(String raw) {
        return parseHistoryJson((SharedPreferences) null, raw);
    }

    public static List<HistoryEntry> parseHistoryJson(Context context, String raw) {
        return parseHistoryJson(context == null ? null : prefs(context), raw);
    }

    public static List<HistoryEntry> parseHistoryJson(SharedPreferences sp, String raw) {
        List<HistoryEntry> out = new ArrayList<HistoryEntry>();
        if (raw == null) return out;
        String t = raw.trim();
        if (t.length() == 0 || "[]".equals(t)) return out;
        try {
            JSONArray arr = new JSONArray(t);
            for (int i = 0; i < arr.length() && out.size() < MAX_HISTORY; i++) {
                HistoryEntry e = HistoryEntry.fromJson(arr.optJSONObject(i));
                if (e != null && e.vodId.length() > 0 && e.vodName.length() > 0) {
                    out.add(e);
                }
            }
        } catch (Exception e) {
            boolean alreadyCorrupted =
                    historyCorrupted || (sp != null && sp.getBoolean(KEY_HISTORY_CORRUPTED, false));
            historyCorrupted = true;
            if (!alreadyCorrupted && sp != null) {
                long ts = System.currentTimeMillis();
                sp.edit()
                        .putString("watch_history_corrupt_" + ts, raw)
                        .putBoolean(KEY_HISTORY_CORRUPTED, true)
                        .apply();
            }
            logWarn("History JSON corrupted, parse failed: " + e.getMessage(), e);
        }
        return out;
    }

    public static String recordHistoryJson(String existingRaw, HistoryEntry entry) {
        return recordHistoryJson(existingRaw, entry, false);
    }

    public static String recordHistoryJson(
            String existingRaw, HistoryEntry entry, boolean collapseLegacyEmptyApi) {
        if (historyCorrupted || isMalformedHistory(existingRaw)) {
            historyCorrupted = true;
            logWarn("Skipping history record because history is corrupted", null);
            return existingRaw == null ? "[]" : existingRaw;
        }
        if (entry == null || entry.vodId == null || entry.vodId.length() == 0) {
            return existingRaw == null ? "[]" : existingRaw;
        }
        List<HistoryEntry> current = parseHistoryJson(existingRaw);
        JSONArray next = new JSONArray();
        String entryApi = normApi(entry.siteApi);
        boolean safeCollapseLegacy =
                collapseLegacyEmptyApi
                        && entryApi.length() > 0
                        && !hasConflictingApiInHistory(current, entry.siteKey, entryApi);
        try {
            if (entry.updatedAt <= 0L) entry.updatedAt = System.currentTimeMillis();
            next.put(entry.toJson());
            for (int i = 0; i < current.size() && next.length() < MAX_HISTORY; i++) {
                HistoryEntry old = current.get(i);
                boolean dupExact =
                        sameVideo(
                                old.siteKey,
                                old.siteApi,
                                old.vodId,
                                entry.siteKey,
                                entryApi,
                                entry.vodId);
                boolean dupLegacy =
                        safeCollapseLegacy
                                && normApi(old.siteApi).length() == 0
                                && sameVideoLegacy(old.siteKey, old.vodId, entry.siteKey, entry.vodId);
                if (dupExact || dupLegacy) continue;
                next.put(old.toJson());
            }
        } catch (Exception e) {
            logWarn("Failed to serialize history entry", e);
        }
        return next.toString();
    }

    public static void saveHistory(Context context, HistoryEntry entry) {
        saveHistory(context, entry, false);
    }

    public static void saveHistory(
            Context context, HistoryEntry entry, boolean collapseLegacyEmptyApi) {
        if (context == null) return;
        saveHistory(prefs(context), entry, collapseLegacyEmptyApi);
    }

    public static void saveHistory(SharedPreferences sp, HistoryEntry entry) {
        saveHistory(sp, entry, false);
    }

    public static void saveHistory(
            SharedPreferences sp, HistoryEntry entry, boolean collapseLegacyEmptyApi) {
        if (sp == null || entry == null) return;
        if (isHistoryCorrupted(sp)) {
            return;
        }
        String histRaw = sp.getString(KEY_HISTORY, "[]");
        boolean safeCollapse =
                collapseLegacyEmptyApi
                        && LiteSync.isSiteKeyUnambiguouslyUnique(
                                entry.siteKey,
                                null,
                                histRaw,
                                sp.getString(KEY_FAVORITES, "[]"),
                                sp.getString(KEY_SYNC_TOMBSTONES, ""));
        String updated = recordHistoryJson(histRaw, entry, safeCollapse);
        if (!isHistoryCorrupted()) {
            sp.edit().putString(KEY_HISTORY, updated).apply();
        }
    }

    public static HistoryEntry findHistory(Context context, String siteKey, String vodId) {
        if (context == null) return null;
        return findHistoryInList(getHistory(context), siteKey, "", vodId, true);
    }

    public static HistoryEntry findHistory(
            Context context,
            String siteKey,
            String siteApi,
            String vodId,
            boolean allowLegacyEmptyApi) {
        if (context == null) return null;
        return findHistoryInList(
                getHistory(context), siteKey, siteApi, vodId, allowLegacyEmptyApi);
    }

    public static HistoryEntry findHistoryInList(
            List<HistoryEntry> list,
            String siteKey,
            String siteApi,
            String vodId,
            boolean allowLegacyEmptyApi) {
        if (list == null || list.isEmpty()) return null;
        String api = normApi(siteApi);
        for (int i = 0; i < list.size(); i++) {
            HistoryEntry e = list.get(i);
            if (sameVideo(e.siteKey, e.siteApi, e.vodId, siteKey, api, vodId)) return e;
        }
        if (api.length() == 0) {
            for (int i = 0; i < list.size(); i++) {
                HistoryEntry e = list.get(i);
                if (sameVideoLegacy(e.siteKey, e.vodId, siteKey, vodId)) return e;
            }
        } else if (allowLegacyEmptyApi && !hasConflictingApiInHistory(list, siteKey, api)) {
            for (int i = 0; i < list.size(); i++) {
                HistoryEntry e = list.get(i);
                if (normApi(e.siteApi).length() == 0
                        && sameVideoLegacy(e.siteKey, e.vodId, siteKey, vodId)) {
                    return e;
                }
            }
        }
        return null;
    }

    public static void removeHistory(Context context, String siteKey, String vodId) {
        if (context == null) return;
        removeHistory(prefs(context), siteKey, null, vodId);
    }

    public static void removeHistory(
            Context context, String siteKey, String siteApi, String vodId) {
        if (context == null) return;
        removeHistory(prefs(context), siteKey, siteApi, vodId);
    }

    public static void removeHistory(SharedPreferences sp, String siteKey, String vodId) {
        removeHistory(sp, siteKey, null, vodId);
    }

    public static void removeHistory(
            SharedPreferences sp, String siteKey, String siteApi, String vodId) {
        if (sp == null || isHistoryCorrupted(sp)) return;
        List<HistoryEntry> current = getHistory(sp);
        JSONArray next = new JSONArray();
        try {
            for (int i = 0; i < current.size(); i++) {
                HistoryEntry old = current.get(i);
                boolean matched =
                        siteApi == null
                                ? sameVideoLegacy(old.siteKey, old.vodId, siteKey, vodId)
                                : sameVideo(
                                        old.siteKey,
                                        old.siteApi,
                                        old.vodId,
                                        siteKey,
                                        siteApi,
                                        vodId);
                if (!matched) {
                    next.put(old.toJson());
                }
            }
        } catch (Exception e) {
            logWarn(
                    "Failed to serialize history while removing entry " + siteKey + ":" + vodId,
                    e);
            return;
        }
        if (!isHistoryCorrupted()) {
            sp.edit().putString(KEY_HISTORY, next.toString()).apply();
        }
    }

    public static void clearHistory(Context context) {
        clearHistory(context == null ? null : prefs(context));
    }

    public static void clearHistory(SharedPreferences sp) {
        historyCorrupted = false;
        if (sp != null) {
            sp.edit()
                    .putString(KEY_HISTORY, "[]")
                    .putBoolean(KEY_HISTORY_CORRUPTED, false)
                    .apply();
        }
    }

    /**
     * Resets watch history while preserving any {@code watch_history_corrupt_*} backups. When the
     * store is already marked corrupted, tombstone recording and cloud sync push are skipped so a
     * local recovery reset never wipes valid history on other devices.
     */
    public static boolean resetHistoryKeepBackups(
            SharedPreferences storePrefs,
            SharedPreferences appPrefs,
            Runnable recordTombstonesAndSync) {
        boolean wasCorrupted = isHistoryCorrupted(storePrefs);
        if (!wasCorrupted && recordTombstonesAndSync != null) {
            recordTombstonesAndSync.run();
        }
        clearHistory(storePrefs);
        if (appPrefs != null) {
            appPrefs.edit()
                    .remove("resume_address")
                    .remove("resume_site_api")
                    .remove("resume_vod_id")
                    .remove("resume_ep_name")
                    .remove("resume_line_from")
                    .remove("resume_ms")
                    .apply();
        }
        return !wasCorrupted;
    }

    public static List<FavoriteEntry> getFavorites(Context context) {
        return parseFavoritesJson(prefs(context).getString(KEY_FAVORITES, "[]"));
    }

    public static List<FavoriteEntry> parseFavoritesJson(String raw) {
        List<FavoriteEntry> out = new ArrayList<FavoriteEntry>();
        if (raw == null || raw.length() == 0) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length() && out.size() < MAX_FAVORITES; i++) {
                FavoriteEntry e = FavoriteEntry.fromJson(arr.optJSONObject(i));
                if (e != null && e.vodId.length() > 0 && e.vodName.length() > 0) {
                    out.add(e);
                }
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public static boolean isFavorite(Context context, String siteKey, String vodId) {
        return containsFavorite(prefs(context).getString(KEY_FAVORITES, "[]"), siteKey, vodId);
    }

    public static boolean isFavorite(
            Context context,
            String siteKey,
            String siteApi,
            String vodId,
            boolean allowLegacyEmptyApi) {
        return containsFavorite(
                prefs(context).getString(KEY_FAVORITES, "[]"),
                siteKey,
                siteApi,
                vodId,
                allowLegacyEmptyApi);
    }

    public static boolean containsFavorite(String raw, String siteKey, String vodId) {
        List<FavoriteEntry> list = parseFavoritesJson(raw);
        for (int i = 0; i < list.size(); i++) {
            FavoriteEntry e = list.get(i);
            if (sameVideoLegacy(e.siteKey, e.vodId, siteKey, vodId)) return true;
        }
        return false;
    }

    public static boolean containsFavorite(
            String raw,
            String siteKey,
            String siteApi,
            String vodId,
            boolean allowLegacyEmptyApi) {
        List<FavoriteEntry> list = parseFavoritesJson(raw);
        String api = normApi(siteApi);
        for (int i = 0; i < list.size(); i++) {
            FavoriteEntry e = list.get(i);
            if (sameVideo(e.siteKey, e.siteApi, e.vodId, siteKey, api, vodId)) return true;
        }
        if (allowLegacyEmptyApi
                && api.length() > 0
                && !hasConflictingApiInFavorites(list, siteKey, api)) {
            for (int i = 0; i < list.size(); i++) {
                FavoriteEntry e = list.get(i);
                if (normApi(e.siteApi).length() == 0
                        && sameVideoLegacy(e.siteKey, e.vodId, siteKey, vodId)) {
                    return true;
                }
            }
        }
        return false;
    }

    public static String toggleFavoriteJson(String existingRaw, FavoriteEntry entry) {
        return toggleFavoriteJson(existingRaw, entry, false);
    }

    public static String toggleFavoriteJson(
            String existingRaw, FavoriteEntry entry, boolean allowLegacyEmptyApi) {
        List<FavoriteEntry> list = parseFavoritesJson(existingRaw);
        boolean removedExact = false;
        boolean removedLegacy = false;
        String entryApi = normApi(entry.siteApi);
        boolean safeAllowLegacy =
                allowLegacyEmptyApi
                        && entryApi.length() > 0
                        && !hasConflictingApiInFavorites(list, entry.siteKey, entryApi);
        for (int i = 0; i < list.size(); i++) {
            FavoriteEntry old = list.get(i);
            if (sameVideo(
                    old.siteKey,
                    old.siteApi,
                    old.vodId,
                    entry.siteKey,
                    entryApi,
                    entry.vodId)) {
                removedExact = true;
            }
        }
        if (!removedExact && safeAllowLegacy) {
            for (int i = 0; i < list.size(); i++) {
                FavoriteEntry old = list.get(i);
                if (normApi(old.siteApi).length() == 0
                        && sameVideoLegacy(old.siteKey, old.vodId, entry.siteKey, entry.vodId)) {
                    removedLegacy = true;
                    break;
                }
            }
        }
        boolean removed = removedExact || removedLegacy;
        JSONArray next = new JSONArray();
        try {
            if (!removed) {
                if (entry.addedAt <= 0L) entry.addedAt = System.currentTimeMillis();
                next.put(entry.toJson());
            }
            for (int i = 0; i < list.size() && next.length() < MAX_FAVORITES; i++) {
                FavoriteEntry old = list.get(i);
                boolean skipExact =
                        removedExact
                                && sameVideo(
                                        old.siteKey,
                                        old.siteApi,
                                        old.vodId,
                                        entry.siteKey,
                                        entryApi,
                                        entry.vodId);
                boolean skipLegacy =
                        (removedLegacy || (removedExact && safeAllowLegacy))
                                && normApi(old.siteApi).length() == 0
                                && sameVideoLegacy(
                                        old.siteKey,
                                        old.vodId,
                                        entry.siteKey,
                                        entry.vodId);
                if (!skipExact && !skipLegacy) {
                    next.put(old.toJson());
                }
            }
        } catch (Exception ignored) {
        }
        return next.toString();
    }

    public static boolean toggleFavorite(Context context, FavoriteEntry entry) {
        return toggleFavorite(context, entry, false);
    }

    public static boolean toggleFavorite(
            Context context, FavoriteEntry entry, boolean allowLegacyEmptyApi) {
        SharedPreferences sp = prefs(context);
        String raw = sp.getString(KEY_FAVORITES, "[]");
        boolean safeAllowLegacy =
                allowLegacyEmptyApi
                        && LiteSync.isSiteKeyUnambiguouslyUnique(
                                entry.siteKey,
                                null,
                                sp.getString(KEY_HISTORY, "[]"),
                                raw,
                                sp.getString(KEY_SYNC_TOMBSTONES, ""));
        String updated = toggleFavoriteJson(raw, entry, safeAllowLegacy);
        sp.edit().putString(KEY_FAVORITES, updated).commit();
        return containsFavorite(
                updated, entry.siteKey, entry.siteApi, entry.vodId, safeAllowLegacy);
    }

    public static void clearFavorites(Context context) {
        prefs(context).edit().putString(KEY_FAVORITES, "[]").commit();
    }

    public static List<String> getSearchHistory(Context context) {
        List<String> out = new ArrayList<String>();
        try {
            JSONArray arr = new JSONArray(prefs(context).getString(KEY_SEARCH_HISTORY, "[]"));
            for (int i = 0; i < arr.length() && out.size() < MAX_SEARCH_HISTORY; i++) {
                String kw = arr.optString(i, "").trim();
                if (kw.length() > 0 && !out.contains(kw)) out.add(kw);
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public static void addSearchKeyword(Context context, String keyword) {
        if (context == null || keyword == null) return;
        String kw = keyword.trim();
        if (kw.length() == 0) return;
        List<String> existing = getSearchHistory(context);
        JSONArray next = new JSONArray();
        next.put(kw);
        for (int i = 0; i < existing.size() && next.length() < MAX_SEARCH_HISTORY; i++) {
            String item = existing.get(i);
            if (!kw.equalsIgnoreCase(item)) next.put(item);
        }
        prefs(context).edit().putString(KEY_SEARCH_HISTORY, next.toString()).commit();
    }

    public static void clearSearchHistory(Context context) {
        prefs(context).edit().putString(KEY_SEARCH_HISTORY, "[]").commit();
    }

    public static String getHistoryRaw(Context context) {
        return prefs(context).getString(KEY_HISTORY, "[]");
    }

    public static void setHistoryRaw(Context context, String raw) {
        setHistoryRaw(context == null ? null : prefs(context), raw);
    }

    public static void setHistoryRaw(SharedPreferences sp, String raw) {
        String normalized = raw == null || raw.trim().length() == 0 ? "[]" : raw.trim();
        if (isMalformedHistory(normalized)) {
            logWarn("Rejected malformed history overwrite", null);
            return;
        }
        historyCorrupted = false;
        if (sp != null) {
            sp.edit()
                    .putString(KEY_HISTORY, normalized)
                    .putBoolean(KEY_HISTORY_CORRUPTED, false)
                    .apply();
        }
    }

    public static String getFavoritesRaw(Context context) {
        return prefs(context).getString(KEY_FAVORITES, "[]");
    }

    public static void setFavoritesRaw(Context context, String raw) {
        prefs(context).edit().putString(KEY_FAVORITES, raw == null ? "[]" : raw).commit();
    }

    public static String getTombstonesRaw(Context context) {
        return prefs(context).getString(KEY_SYNC_TOMBSTONES, "");
    }

    public static void setTombstonesRaw(Context context, String raw) {
        prefs(context).edit().putString(KEY_SYNC_TOMBSTONES, raw == null ? "" : raw).commit();
    }

    public static List<SubscriptionEntry> parseSubscriptionsJson(String raw) {
        List<SubscriptionEntry> out = new ArrayList<SubscriptionEntry>();
        if (raw == null || raw.trim().length() == 0) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length() && out.size() < MAX_SUBSCRIPTIONS; i++) {
                SubscriptionEntry e = SubscriptionEntry.fromJson(arr.optJSONObject(i));
                if (e != null) out.add(e);
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public static List<SubscriptionEntry> getSubscriptions(Context context) {
        if (context == null) return new ArrayList<SubscriptionEntry>();
        return parseSubscriptionsJson(prefs(context).getString(KEY_SUBSCRIPTIONS, "[]"));
    }

    public static String upsertSubscriptionJson(String existingRaw, String name, String url) {
        if (url == null || url.trim().length() == 0) return existingRaw == null ? "[]" : existingRaw;
        String cleanUrl = url.trim();
        String cleanName = name == null ? "" : name.trim();
        if (cleanName.length() == 0) {
            try {
                cleanName = new java.net.URL(cleanUrl).getHost();
            } catch (Exception ignored) {
                cleanName = "订阅源";
            }
        }
        List<SubscriptionEntry> current = parseSubscriptionsJson(existingRaw);
        JSONArray next = new JSONArray();
        try {
            SubscriptionEntry head = new SubscriptionEntry();
            head.name = cleanName;
            head.url = cleanUrl;
            head.updatedAt = System.currentTimeMillis();
            next.put(head.toJson());
            for (int i = 0; i < current.size() && next.length() < MAX_SUBSCRIPTIONS; i++) {
                SubscriptionEntry old = current.get(i);
                if (!cleanUrl.equals(old.url)) {
                    next.put(old.toJson());
                }
            }
        } catch (Exception ignored) {
        }
        return next.toString();
    }

    public static void saveSubscription(Context context, String name, String url) {
        if (context == null) return;
        SharedPreferences sp = prefs(context);
        String updated = upsertSubscriptionJson(sp.getString(KEY_SUBSCRIPTIONS, "[]"), name, url);
        sp.edit().putString(KEY_SUBSCRIPTIONS, updated).apply();
    }

    public static void removeSubscription(Context context, String url) {
        if (context == null || url == null) return;
        SharedPreferences sp = prefs(context);
        List<SubscriptionEntry> current = getSubscriptions(context);
        JSONArray next = new JSONArray();
        try {
            for (int i = 0; i < current.size(); i++) {
                if (!url.trim().equals(current.get(i).url)) {
                    next.put(current.get(i).toJson());
                }
            }
        } catch (Exception ignored) {
        }
        sp.edit().putString(KEY_SUBSCRIPTIONS, next.toString()).apply();
    }

    public static List<DriveEntry> parseDrivesJson(String raw) {
        List<DriveEntry> out = new ArrayList<DriveEntry>();
        if (raw == null || raw.trim().length() == 0) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length() && out.size() < MAX_DRIVES; i++) {
                DriveEntry e = DriveEntry.fromJson(arr.optJSONObject(i));
                if (e != null) out.add(e);
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public static List<DriveEntry> getDrives(Context context) {
        if (context == null) return new ArrayList<DriveEntry>();
        return parseDrivesJson(prefs(context).getString(KEY_DRIVES, "[]"));
    }

    public static void saveDrive(Context context, DriveEntry entry) {
        if (context == null || entry == null || entry.url == null || entry.url.trim().length() == 0) {
            return;
        }
        SharedPreferences sp = prefs(context);
        List<DriveEntry> current = getDrives(context);
        if (entry.id == null || entry.id.trim().length() == 0) {
            entry.id = entry.kind + "_" + Math.abs(entry.url.trim().hashCode());
        }
        JSONArray next = new JSONArray();
        try {
            next.put(entry.toJson());
            for (int i = 0; i < current.size() && next.length() < MAX_DRIVES; i++) {
                DriveEntry old = current.get(i);
                if (!entry.id.equals(old.id) && !entry.url.trim().equals(old.url)) {
                    next.put(old.toJson());
                }
            }
        } catch (Exception ignored) {
        }
        sp.edit().putString(KEY_DRIVES, next.toString()).apply();
    }

    public static void removeDrive(Context context, String driveId) {
        if (context == null || driveId == null) return;
        SharedPreferences sp = prefs(context);
        List<DriveEntry> current = getDrives(context);
        JSONArray next = new JSONArray();
        try {
            for (int i = 0; i < current.size(); i++) {
                if (!driveId.equals(current.get(i).id)) {
                    next.put(current.get(i).toJson());
                }
            }
        } catch (Exception ignored) {
        }
        sp.edit().putString(KEY_DRIVES, next.toString()).apply();
    }

    private static String normApi(String api) {
        return api == null ? "" : api.trim();
    }

    private static boolean hasConflictingApiInHistory(
            List<HistoryEntry> list, String siteKey, String targetApi) {
        if (list == null || list.isEmpty()) return false;
        String sk = siteKey == null ? "" : siteKey.trim();
        if (sk.length() == 0) return false;
        String firstApi = normApi(targetApi);
        for (int i = 0; i < list.size(); i++) {
            HistoryEntry e = list.get(i);
            if (e == null) continue;
            String esk = e.siteKey == null ? "" : e.siteKey.trim();
            if (!sk.equals(esk)) continue;
            String ea = normApi(e.siteApi);
            if (ea.length() == 0) continue;
            if (firstApi.length() == 0) {
                firstApi = ea;
            } else if (!firstApi.equals(ea)) {
                return true;
            }
        }
        return false;
    }

    private static boolean hasConflictingApiInFavorites(
            List<FavoriteEntry> list, String siteKey, String targetApi) {
        if (list == null || list.isEmpty()) return false;
        String sk = siteKey == null ? "" : siteKey.trim();
        if (sk.length() == 0) return false;
        String firstApi = normApi(targetApi);
        for (int i = 0; i < list.size(); i++) {
            FavoriteEntry e = list.get(i);
            if (e == null) continue;
            String esk = e.siteKey == null ? "" : e.siteKey.trim();
            if (!sk.equals(esk)) continue;
            String ea = normApi(e.siteApi);
            if (ea.length() == 0) continue;
            if (firstApi.length() == 0) {
                firstApi = ea;
            } else if (!firstApi.equals(ea)) {
                return true;
            }
        }
        return false;
    }

    public static boolean sameVideoLegacy(String siteA, String vodA, String siteB, String vodB) {
        String sa = siteA == null ? "" : siteA.trim();
        String sb = siteB == null ? "" : siteB.trim();
        String va = vodA == null ? "" : vodA.trim();
        String vb = vodB == null ? "" : vodB.trim();
        return sa.equals(sb) && va.equals(vb) && va.length() > 0;
    }

    public static boolean sameVideo(
            String siteA,
            String apiA,
            String vodA,
            String siteB,
            String apiB,
            String vodB) {
        if (!sameVideoLegacy(siteA, vodA, siteB, vodB)) return false;
        return normApi(apiA).equals(normApi(apiB));
    }
}
