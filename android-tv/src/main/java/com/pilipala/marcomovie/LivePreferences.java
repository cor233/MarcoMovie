package com.pilipala.marcomovie;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Pure-Java user preferences for Live TV (favorite channels, hidden/blocked groups, custom channel
 * ordering, channel filtering, and virtual group synthesis). Stored in dedicated {@link
 * SharedPreferences} ({@value #ORDER_PREF_FILE}) for ordering so {@link Prefs#KEYS} stays invariant.
 */
final class LivePreferences {
    static final String FAVORITES_GROUP_NAME = "★ 收藏频道";
    static final String SEARCH_GROUP_NAME = "搜索结果";
    static final String ORDER_PREF_FILE = "live_channel_order";
    static final String KEY_GROUP_ORDERS_JSON = "group_orders_v1";

    static final String ORDER_UP = "up";
    static final String ORDER_DOWN = "down";
    static final String ORDER_TOP = "top";
    static final String ORDER_BOTTOM = "bottom";
    static final String ORDER_RESET = "reset";

    private LivePreferences() {}

    static String channelFavoriteKey(LiveCatalog.Channel channel) {
        return LiveSession.channelFavoriteKey(channel);
    }

    static String channelFavoriteKey(String channelName) {
        return LiveSession.channelFavoriteKey(channelName);
    }

    static String channelOrderBaseKey(LiveCatalog.Channel channel) {
        return LiveSession.channelOrderBaseKey(channel);
    }

    static List<String> assignGroupChannelKeys(List<LiveCatalog.Channel> channels) {
        return LiveSession.assignGroupChannelKeys(channels);
    }

    static String channelOrderKeyAt(List<LiveCatalog.Channel> channels, int index) {
        if (channels == null || index < 0 || index >= channels.size()) return "";
        List<String> keys = assignGroupChannelKeys(channels);
        return index < keys.size() ? keys.get(index) : "";
    }

    static Map<String, List<String>> readGroupOrders(String rawJson) {
        Map<String, List<String>> out = new LinkedHashMap<String, List<String>>();
        if (rawJson == null || rawJson.trim().isEmpty()) return out;
        try {
            JSONObject obj = new JSONObject(rawJson);
            Iterator<String> it = obj.keys();
            while (it.hasNext()) {
                String gName = it.next();
                if (gName == null) continue;
                String cleanGroup = gName.trim();
                if (cleanGroup.isEmpty() || SEARCH_GROUP_NAME.equals(cleanGroup)) continue;
                JSONArray arr = obj.optJSONArray(gName);
                if (arr == null || arr.length() == 0) continue;
                List<String> keys = new ArrayList<String>(arr.length());
                Set<String> seen = new LinkedHashSet<String>();
                for (int i = 0; i < arr.length(); i++) {
                    String k = arr.optString(i, "").trim();
                    if (!k.isEmpty() && seen.add(k)) {
                        keys.add(k);
                    }
                }
                if (!keys.isEmpty()) {
                    out.put(cleanGroup, keys);
                }
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    static String serializeGroupOrders(Map<String, List<String>> orders) {
        JSONObject obj = new JSONObject();
        if (orders != null) {
            for (Map.Entry<String, List<String>> entry : orders.entrySet()) {
                String gName = entry.getKey() == null ? "" : entry.getKey().trim();
                List<String> keys = entry.getValue();
                if (gName.isEmpty()
                        || SEARCH_GROUP_NAME.equals(gName)
                        || keys == null
                        || keys.isEmpty()) {
                    continue;
                }
                JSONArray arr = new JSONArray();
                Set<String> seen = new LinkedHashSet<String>();
                for (String k : keys) {
                    if (k != null) {
                        String clean = k.trim();
                        if (!clean.isEmpty() && seen.add(clean)) {
                            arr.put(clean);
                        }
                    }
                }
                if (arr.length() > 0) {
                    try {
                        obj.put(gName, arr);
                    } catch (Exception ignored) {
                    }
                }
            }
        }
        return obj.toString();
    }

    static Map<String, List<String>> loadGroupOrders(Context ctx) {
        if (ctx == null) return Collections.emptyMap();
        try {
            SharedPreferences sp = ctx.getSharedPreferences(ORDER_PREF_FILE, Context.MODE_PRIVATE);
            return readGroupOrders(sp.getString(KEY_GROUP_ORDERS_JSON, "{}"));
        } catch (Exception ignored) {
            return Collections.emptyMap();
        }
    }

    static void saveGroupOrders(Context ctx, Map<String, List<String>> orders) {
        if (ctx == null) return;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(ORDER_PREF_FILE, Context.MODE_PRIVATE);
            if (orders == null || orders.isEmpty()) {
                sp.edit().remove(KEY_GROUP_ORDERS_JSON).apply();
            } else {
                sp.edit().putString(KEY_GROUP_ORDERS_JSON, serializeGroupOrders(orders)).apply();
            }
        } catch (Exception ignored) {
        }
    }

    static List<LiveCatalog.Channel> applyGroupChannelOrder(
            List<LiveCatalog.Channel> channels, List<String> customOrder) {
        return LiveSession.applyGroupChannelOrder(channels, customOrder);
    }

    static Map<String, List<String>> reorderChannelInGroup(
            Map<String, List<String>> currentOrders,
            String groupName,
            List<LiveCatalog.Channel> displayedChannels,
            int index,
            String op) {
        Map<String, List<String>> next = new LinkedHashMap<String, List<String>>();
        if (currentOrders != null) {
            for (Map.Entry<String, List<String>> entry : currentOrders.entrySet()) {
                if (entry.getKey() != null && entry.getValue() != null) {
                    next.put(entry.getKey(), new ArrayList<String>(entry.getValue()));
                }
            }
        }
        String gKey = groupName == null ? "" : groupName.trim();
        if (gKey.isEmpty() || SEARCH_GROUP_NAME.equals(gKey)) return next;
        if (ORDER_RESET.equals(op)) {
            next.remove(gKey);
            return next;
        }
        if (displayedChannels == null
                || displayedChannels.isEmpty()
                || index < 0
                || index >= displayedChannels.size()) {
            return next;
        }
        List<String> keys = new ArrayList<String>(assignGroupChannelKeys(displayedChannels));
        if (ORDER_UP.equals(op)) {
            if (index > 0) {
                Collections.swap(keys, index, index - 1);
            }
        } else if (ORDER_DOWN.equals(op)) {
            if (index + 1 < keys.size()) {
                Collections.swap(keys, index, index + 1);
            }
        } else if (ORDER_TOP.equals(op)) {
            if (index > 0) {
                String moved = keys.remove(index);
                keys.add(0, moved);
            }
        } else if (ORDER_BOTTOM.equals(op)) {
            if (index + 1 < keys.size()) {
                String moved = keys.remove(index);
                keys.add(moved);
            }
        }
        next.put(gKey, keys);
        return next;
    }

    static int reorderChannel(
            Context ctx,
            String groupName,
            List<LiveCatalog.Channel> displayedChannels,
            int index,
            String op) {
        Map<String, List<String>> current = loadGroupOrders(ctx);
        Map<String, List<String>> updated =
                reorderChannelInGroup(current, groupName, displayedChannels, index, op);
        saveGroupOrders(ctx, updated);
        if (displayedChannels == null || displayedChannels.isEmpty()) return 0;
        int last = displayedChannels.size() - 1;
        if (ORDER_UP.equals(op)) return Math.max(0, index - 1);
        if (ORDER_DOWN.equals(op)) return Math.min(last, index + 1);
        if (ORDER_TOP.equals(op)) return 0;
        if (ORDER_BOTTOM.equals(op)) return last;
        return Math.max(0, Math.min(last, index));
    }

    static boolean setGroupCustomOrderKeys(
            Context ctx, String groupName, List<String> orderedKeys) {
        String gKey = groupName == null ? "" : groupName.trim();
        if (ctx == null || gKey.isEmpty() || SEARCH_GROUP_NAME.equals(gKey)) return false;
        Map<String, List<String>> current =
                new LinkedHashMap<String, List<String>>(loadGroupOrders(ctx));
        if (orderedKeys == null || orderedKeys.isEmpty()) {
            current.remove(gKey);
        } else {
            List<String> clean = new ArrayList<String>(orderedKeys.size());
            Set<String> seen = new LinkedHashSet<String>();
            for (String k : orderedKeys) {
                if (k != null) {
                    String t = k.trim();
                    if (!t.isEmpty() && seen.add(t)) clean.add(t);
                }
            }
            if (clean.isEmpty()) current.remove(gKey);
            else current.put(gKey, clean);
        }
        saveGroupOrders(ctx, current);
        return true;
    }

    static Set<String> readStringSet(String rawJson) {
        Set<String> out = new LinkedHashSet<String>();
        if (rawJson == null || rawJson.trim().isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(rawJson);
            for (int i = 0; i < arr.length(); i++) {
                String v = arr.optString(i, "").trim();
                if (!v.isEmpty()) out.add(v);
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    static String serializeStringSet(Set<String> items) {
        JSONArray arr = new JSONArray();
        if (items != null) {
            for (String item : items) {
                if (item != null && !item.trim().isEmpty()) arr.put(item.trim());
            }
        }
        return arr.toString();
    }

    static boolean isFavorite(Set<String> favorites, LiveCatalog.Channel channel) {
        if (favorites == null || favorites.isEmpty() || channel == null) return false;
        String key = channelFavoriteKey(channel);
        return !key.isEmpty() && favorites.contains(key);
    }

    static Set<String> toggleFavorite(Set<String> current, String channelName) {
        Set<String> next = new LinkedHashSet<String>();
        if (current != null) next.addAll(current);
        String key = channelFavoriteKey(channelName);
        if (!key.isEmpty()) {
            if (!next.remove(key)) next.add(key);
        }
        return next;
    }

    static Set<String> toggleBlockedGroup(Set<String> current, String groupName) {
        Set<String> next = new LinkedHashSet<String>();
        if (current != null) next.addAll(current);
        String key = groupName == null ? "" : groupName.trim();
        if (!key.isEmpty() && !FAVORITES_GROUP_NAME.equals(key) && !SEARCH_GROUP_NAME.equals(key)) {
            if (!next.remove(key)) next.add(key);
        }
        return next;
    }

    static Set<String> loadFavorites(MainActivity a) {
        if (a == null || a.prefs == null) return Collections.emptySet();
        return readStringSet(a.prefs.getString(Prefs.LIVE_FAVORITE_CHANNELS, "[]"));
    }

    static boolean toggleFavorite(MainActivity a, LiveCatalog.Channel channel) {
        if (a == null || a.prefs == null || channel == null) return false;
        Set<String> cur = loadFavorites(a);
        Set<String> next = toggleFavorite(cur, channel.name);
        a.prefs.edit().putString(Prefs.LIVE_FAVORITE_CHANNELS, serializeStringSet(next)).apply();
        return isFavorite(next, channel);
    }

    static Set<String> loadBlockedGroups(MainActivity a) {
        if (a == null || a.prefs == null) return Collections.emptySet();
        return readStringSet(a.prefs.getString(Prefs.LIVE_BLOCKED_GROUPS, "[]"));
    }

    static boolean toggleBlockedGroup(MainActivity a, String groupName) {
        if (a == null || a.prefs == null || groupName == null) return false;
        Set<String> cur = loadBlockedGroups(a);
        Set<String> next = toggleBlockedGroup(cur, groupName);
        a.prefs.edit().putString(Prefs.LIVE_BLOCKED_GROUPS, serializeStringSet(next)).apply();
        return next.contains(groupName.trim());
    }

    static void clearBlockedGroups(MainActivity a) {
        if (a == null || a.prefs == null) return;
        a.prefs.edit().putString(Prefs.LIVE_BLOCKED_GROUPS, "[]").apply();
    }

    /**
     * Applies blocked-group filtering, search filtering, custom per-group ordering, and
     * favorite-group synthesis (preserving user insertion/custom order) without mutating the
     * original cached {@link LiveCatalog.Catalog}.
     */
    static List<LiveCatalog.Group> buildDisplayGroups(
            LiveCatalog.Catalog raw,
            Set<String> favorites,
            Set<String> blockedGroups,
            String searchQuery) {
        return buildDisplayGroups(raw, favorites, blockedGroups, searchQuery, null);
    }

    static List<LiveCatalog.Group> buildDisplayGroups(
            LiveCatalog.Catalog raw,
            Set<String> favorites,
            Set<String> blockedGroups,
            String searchQuery,
            Map<String, List<String>> groupOrders) {
        return LiveSession.buildDisplayGroups(
                raw, favorites, blockedGroups, searchQuery, groupOrders);
    }

    static List<LiveCatalog.Group> buildDisplayGroups(
            LiveCatalog.Catalog raw, Set<String> favorites, Set<String> blockedGroups,
            String searchQuery, Map<String, List<String>> groupOrders, LiveEpgService.Guide guide) {
        return LiveSession.buildDisplayGroups(raw, favorites, blockedGroups, searchQuery, groupOrders, guide);
    }

    static LiveSession openSession(
            MainActivity a, LiveCatalog.Source source, LiveCatalog.Catalog catalog) {
        return new LiveSession(
                source, catalog, loadFavorites(a), loadBlockedGroups(a), loadGroupOrders(a));
    }

    static LiveSession openSessionForChannel(
            MainActivity a,
            LiveCatalog.Source source,
            LiveCatalog.Catalog catalog,
            LiveCatalog.Channel channel) {
        return LiveSession.forChannel(
                source,
                catalog,
                channel,
                loadFavorites(a),
                loadBlockedGroups(a),
                loadGroupOrders(a));
    }

    static void refreshSession(MainActivity a, LiveSession session) {
        if (a == null || session == null) return;
        session.refresh(loadFavorites(a), loadBlockedGroups(a), loadGroupOrders(a));
    }

    /** Resolves preferred initial live source index honoring the user's last selected source. */
    static int resolveInitialSourceIndex(List<LiveCatalog.Source> sources, String lastSourceUrl) {
        if (sources == null || sources.isEmpty()) return 0;
        if (lastSourceUrl != null && !lastSourceUrl.trim().isEmpty()) {
            String wanted = lastSourceUrl.trim();
            for (int i = 0; i < sources.size(); i++) {
                LiveCatalog.Source s = sources.get(i);
                if (s != null && (wanted.equals(s.selectionKey()) || wanted.equals(s.url)))
                    return i;
            }
        }
        return 0;
    }

    /** Computes EPG current programme progress in [0f, 1f], or -1f when unavailable. */
    static float computeEpgProgress(long startMs, long stopMs, long nowMs) {
        if (startMs <= 0L || stopMs <= startMs || nowMs < startMs) return -1f;
        float ratio = (float) (nowMs - startMs) / (float) (stopMs - startMs);
        return Math.max(0f, Math.min(1f, ratio));
    }

    /** Extracts crisp 2–4 char channel badge monogram when a channel has no tvg-logo. */
    static String channelMonogram(String channelName) {
        if (channelName == null) return "TV";
        String clean = channelName.trim();
        if (clean.isEmpty()) return "TV";
        String upper = clean.toUpperCase(Locale.ROOT);
        if (upper.startsWith("CCTV")) {
            StringBuilder digits = new StringBuilder();
            for (int i = 4; i < upper.length() && digits.length() < 2; i++) {
                char c = upper.charAt(i);
                if (c >= '0' && c <= '9') digits.append(c);
                else if (c == '+') {
                    digits.append('+');
                    break;
                } else if (digits.length() > 0) {
                    break;
                }
            }
            return digits.length() > 0 ? "C" + digits : "CCTV";
        }
        StringBuilder compact = new StringBuilder();
        for (int i = 0; i < clean.length() && compact.length() < 2; i++) {
            char c = clean.charAt(i);
            if (!Character.isWhitespace(c) && c != '-' && c != '_' && c != '[' && c != '【') {
                compact.append(c);
            }
        }
        return compact.length() > 0 ? compact.toString().toUpperCase(Locale.ROOT) : "TV";
    }
}
