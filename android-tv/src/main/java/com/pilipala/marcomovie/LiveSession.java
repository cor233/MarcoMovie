package com.pilipala.marcomovie;

import java.util.*;

/**
 * Pure-Java stable catalogue order for cross-group channel stepping and numeric tuning, aligned 1:1
 * with favorite ordering, custom per-group ordering, and blocked-group filters.
 */
final class LiveSession {
    static final String FAVORITES_GROUP_NAME = "★ 收藏频道";
    static final String SEARCH_GROUP_NAME = "搜索结果";

    final LiveCatalog.Source source;
    final LiveCatalog.Catalog catalog;
    final List<LiveCatalog.Group> groups = new ArrayList<>();
    final List<LiveCatalog.Channel> channels = new ArrayList<>();
    List<LiveCatalog.Group> displayGroups = Collections.emptyList();
    volatile LiveEpgService.Guide epgGuide;
    enum EpgUpdate { SNAPSHOT, COMPLETE, SUPERSEDED }

    interface EpgListener {
        void receive(LiveEpgService.Guide guide, EpgUpdate update);
    }

    private final List<EpgListener> epgListeners = new ArrayList<>();
    boolean epgLoading;
    boolean epgLoadFailed;
    LiveEpgService.Request epgRequest;
    long epgCheckedAt;
    int index = -1;
    private LiveCatalog.Channel pendingStep;
    String digits = "";

    void addEpgListener(EpgListener listener) {
        if (listener != null) epgListeners.add(listener);
    }

    void beginEpgRequest(LiveEpgService.Request request, EpgListener listener) {
        epgRequest = request;
        epgLoading = request != null;
        epgLoadFailed = false;
        notifyEpgListeners(null, EpgUpdate.SUPERSEDED);
        addEpgListener(listener);
    }

    void notifyEpgListeners(LiveEpgService.Guide guide, EpgUpdate update) {
        List<EpgListener> listeners = new ArrayList<>(epgListeners);
        if (update != EpgUpdate.SNAPSHOT) epgListeners.clear();
        for (EpgListener listener : listeners) listener.receive(guide, update);
    }

    void completeEpgRequest(LiveEpgService.Guide fresh, long checkedAt) {
        epgLoading = false;
        epgCheckedAt = checkedAt;
        epgLoadFailed = fresh == null && (epgGuide == null || epgGuide.isEmpty());
        notifyEpgListeners(epgGuide, EpgUpdate.COMPLETE);
    }

    LiveSession(LiveCatalog.Source selected, LiveCatalog.Catalog catalog) {
        this(selected, catalog, null, null, null);
    }

    LiveSession(
            LiveCatalog.Source selected,
            LiveCatalog.Catalog catalog,
            Set<String> favorites,
            Set<String> blockedGroups,
            Map<String, List<String>> groupOrders) {
        source = selected;
        this.catalog = catalog;
        rebuild(favorites, blockedGroups, groupOrders);
    }

    static LiveSession forChannel(
            LiveCatalog.Source source, LiveCatalog.Catalog catalog, LiveCatalog.Channel channel) {
        return forChannel(source, catalog, channel, null, null, null);
    }

    static LiveSession forChannel(
            LiveCatalog.Source source,
            LiveCatalog.Catalog catalog,
            LiveCatalog.Channel channel,
            Set<String> favorites,
            Set<String> blockedGroups,
            Map<String, List<String>> groupOrders) {
        if (source == null || catalog == null || channel == null)
            throw new IllegalArgumentException("直播目录已失效");
        LiveSession session =
                new LiveSession(source, catalog, favorites, blockedGroups, groupOrders);
        session.index = session.channels.indexOf(channel);
        if (session.index < 0) throw new IllegalArgumentException("频道不在当前直播目录中");
        return session;
    }

    static String channelFavoriteKey(LiveCatalog.Channel channel) {
        if (channel == null) return "";
        return channelFavoriteKey(channel.name);
    }

    static String channelFavoriteKey(String channelName) {
        if (channelName == null) return "";
        String canon = LiveQualityPolicy.canonicalChannelName(channelName);
        String clean = canon == null || canon.trim().isEmpty() ? channelName.trim() : canon.trim();
        return clean.toLowerCase(Locale.ROOT);
    }

    static String channelOrderBaseKey(LiveCatalog.Channel channel) {
        if (channel == null) return "";
        String raw = channel.name == null ? "" : channel.name.trim().toLowerCase(Locale.ROOT);
        return raw.isEmpty() ? channelFavoriteKey(channel) : raw;
    }

    static List<String> assignGroupChannelKeys(List<LiveCatalog.Channel> channels) {
        if (channels == null || channels.isEmpty()) return Collections.emptyList();
        Map<String, Integer> counts = new HashMap<String, Integer>();
        for (LiveCatalog.Channel ch : channels) {
            String base = channelOrderBaseKey(ch);
            Integer prev = counts.get(base);
            counts.put(base, prev == null ? 1 : prev + 1);
        }
        List<String> keys = new ArrayList<String>(channels.size());
        Set<String> used = new LinkedHashSet<String>();
        for (int i = 0; i < channels.size(); i++) {
            LiveCatalog.Channel ch = channels.get(i);
            String base = channelOrderBaseKey(ch);
            Integer count = counts.get(base);
            String candidate = base;
            if (count != null && count > 1) {
                String disambig = "";
                if (ch != null && ch.id != null && !ch.id.trim().isEmpty()) {
                    disambig = ch.id.trim().toLowerCase(Locale.ROOT);
                } else if (ch != null && ch.streams != null && !ch.streams.isEmpty()) {
                    LiveCatalog.Stream first = ch.streams.get(0);
                    if (first != null && first.url != null) {
                        disambig = LiveQualityPolicy.metricKey(first.url);
                    }
                }
                if (!disambig.isEmpty()) {
                    candidate = base + "|" + disambig;
                }
            }
            String unique = candidate;
            int seq = 1;
            while (!used.add(unique)) {
                unique = candidate + "#" + (++seq);
            }
            keys.add(unique);
        }
        return keys;
    }

    static List<LiveCatalog.Channel> applyGroupChannelOrder(
            List<LiveCatalog.Channel> channels, List<String> customOrder) {
        if (channels == null || channels.isEmpty()) return new ArrayList<LiveCatalog.Channel>();
        if (customOrder == null || customOrder.isEmpty()) {
            return new ArrayList<LiveCatalog.Channel>(channels);
        }
        List<String> keys = assignGroupChannelKeys(channels);
        Map<String, LiveCatalog.Channel> byKey = new LinkedHashMap<String, LiveCatalog.Channel>();
        for (int i = 0; i < channels.size(); i++) {
            byKey.put(keys.get(i), channels.get(i));
        }
        List<LiveCatalog.Channel> ordered = new ArrayList<LiveCatalog.Channel>(channels.size());
        for (String key : customOrder) {
            if (key == null) continue;
            LiveCatalog.Channel hit = byKey.remove(key);
            if (hit != null) ordered.add(hit);
        }
        ordered.addAll(byKey.values());
        return ordered;
    }

    static List<LiveCatalog.Group> buildDisplayGroups(
            LiveCatalog.Catalog raw,
            Set<String> favorites,
            Set<String> blockedGroups,
            String searchQuery,
            Map<String, List<String>> groupOrders) {
        return buildDisplayGroups(raw, favorites, blockedGroups, searchQuery, groupOrders, null);
    }

    static List<LiveCatalog.Group> buildDisplayGroups(
            LiveCatalog.Catalog raw, Set<String> favorites, Set<String> blockedGroups,
            String searchQuery, Map<String, List<String>> groupOrders, LiveEpgService.Guide guide) {
        List<LiveCatalog.Group> out = new ArrayList<LiveCatalog.Group>();
        if (raw == null || raw.groups == null || raw.groups.isEmpty()) return out;
        String q = searchQuery == null ? "" : searchQuery.trim().toLowerCase(Locale.ROOT);
        Set<String> favSet = favorites == null ? Collections.<String>emptySet() : favorites;
        Set<String> blockedSet =
                blockedGroups == null ? Collections.<String>emptySet() : blockedGroups;
        Map<String, List<String>> orders =
                groupOrders == null ? Collections.<String, List<String>>emptyMap() : groupOrders;

        if (!q.isEmpty()) {
            LiveCatalog.Group searchGroup = new LiveCatalog.Group();
            searchGroup.name = SEARCH_GROUP_NAME;
            Set<String> seen = new LinkedHashSet<String>();
            long now = System.currentTimeMillis();
            for (LiveCatalog.Group g : raw.groups) {
                if (g == null || g.channels == null) continue;
                String gName = g.name == null ? "" : g.name.trim();
                if (!gName.isEmpty() && blockedSet.contains(gName)) continue;
                for (LiveCatalog.Channel ch : g.channels) {
                    if (ch == null || ch.name == null) continue;
                    LiveEpgService.Program programme = guide == null ? null
                            : guide.currentProgram(ch.id, ch.options.get("tvg-name"), ch.name, now);
                    String epg = programme == null ? ch.options.get("epg") : programme.title;
                    boolean matchName = ch.name.toLowerCase(Locale.ROOT).contains(q);
                    boolean matchEpg = epg != null && epg.toLowerCase(Locale.ROOT).contains(q);
                    if (matchName || matchEpg) {
                        String key = channelFavoriteKey(ch) + "|" + ch.name;
                        if (seen.add(key)) {
                            searchGroup.channels.add(ch);
                        }
                    }
                }
            }
            out.add(searchGroup);
            return out;
        }

        Map<String, LiveCatalog.Channel> favByKey =
                new LinkedHashMap<String, LiveCatalog.Channel>();
        List<LiveCatalog.Group> visible = new ArrayList<LiveCatalog.Group>(raw.groups.size());

        for (LiveCatalog.Group g : raw.groups) {
            if (g == null || g.channels == null || g.channels.isEmpty()) continue;
            String gName = g.name == null ? "" : g.name.trim();
            if (!gName.isEmpty() && blockedSet.contains(gName)) continue;

            LiveCatalog.Group orderedGroup = new LiveCatalog.Group();
            orderedGroup.name = g.name;
            orderedGroup.channels.addAll(applyGroupChannelOrder(g.channels, orders.get(gName)));
            visible.add(orderedGroup);

            if (!favSet.isEmpty()) {
                for (LiveCatalog.Channel ch : orderedGroup.channels) {
                    if (ch == null) continue;
                    String key = channelFavoriteKey(ch);
                    if (!key.isEmpty() && favSet.contains(key)) {
                        LiveCatalog.Channel prev = favByKey.get(key);
                        boolean prevEmpty =
                                prev == null || prev.streams == null || prev.streams.isEmpty();
                        boolean curPlayable = ch.streams != null && !ch.streams.isEmpty();
                        if (prev == null || (prevEmpty && curPlayable)) {
                            favByKey.put(key, ch);
                        }
                    }
                }
            }
        }
        if (!favSet.isEmpty() && !favByKey.isEmpty()) {
            LiveCatalog.Group favGroup = new LiveCatalog.Group();
            favGroup.name = FAVORITES_GROUP_NAME;
            for (String favKey : favSet) {
                LiveCatalog.Channel hit = favByKey.get(favKey);
                if (hit == null) hit = favByKey.get(channelFavoriteKey(favKey));
                if (hit != null && !favGroup.channels.contains(hit)) {
                    favGroup.channels.add(hit);
                }
            }
            if (!favGroup.channels.isEmpty()) {
                List<LiveCatalog.Channel> orderedFavs =
                        applyGroupChannelOrder(favGroup.channels, orders.get(FAVORITES_GROUP_NAME));
                favGroup.channels.clear();
                favGroup.channels.addAll(orderedFavs);
                out.add(favGroup);
            }
        }
        out.addAll(visible);
        return out;
    }

    void rebuild(
            Set<String> favorites,
            Set<String> blockedGroups,
            Map<String, List<String>> groupOrders) {
        groups.clear();
        channels.clear();
        displayGroups = buildDisplayGroups(catalog, favorites, blockedGroups, "", groupOrders);
        IdentityHashMap<LiveCatalog.Channel, Boolean> seen = new IdentityHashMap<>();
        for (LiveCatalog.Group g : displayGroups) {
            if (g == null || g.channels == null) continue;
            LiveCatalog.Group playable = new LiveCatalog.Group();
            playable.name = g.name;
            for (LiveCatalog.Channel ch : g.channels) {
                if (ch != null && !ch.streams.isEmpty()) {
                    playable.channels.add(ch);
                    if (seen.put(ch, Boolean.TRUE) == null) {
                        channels.add(ch);
                    }
                }
            }
            if (!playable.channels.isEmpty()) {
                groups.add(playable);
            }
        }
    }

    Set<LiveCatalog.Channel> numbersAssignedInFavorites() {
        if (groups.isEmpty() || !FAVORITES_GROUP_NAME.equals(groups.get(0).name)) return Collections.emptySet();
        return new HashSet<>(groups.get(0).channels);
    }

    void refresh(
            Set<String> favorites,
            Set<String> blockedGroups,
            Map<String, List<String>> groupOrders) {
        LiveCatalog.Channel current =
                (index >= 0 && index < channels.size()) ? channels.get(index) : null;
        rebuild(favorites, blockedGroups, groupOrders);
        if (current != null) {
            int exact = channels.indexOf(current);
            if (exact >= 0) {
                index = exact;
                return;
            }
            String curKey = channelFavoriteKey(current);
            if (!curKey.isEmpty()) {
                for (int i = 0; i < channels.size(); i++) {
                    if (curKey.equals(channelFavoriteKey(channels.get(i)))) {
                        index = i;
                        return;
                    }
                }
            }
        }
        index = channels.isEmpty() ? -1 : Math.max(0, Math.min(index, channels.size() - 1));
    }

    int step(int direction) {
        return stepFrom(index, direction);
    }

    boolean queueStep(int direction) {
        int pendingIndex = pendingStep == null ? -1 : channels.indexOf(pendingStep);
        int next = stepFrom(pendingIndex < 0 ? index : pendingIndex, direction);
        pendingStep = next < 0 ? null : channels.get(next);
        return pendingStep != null;
    }

    int takeQueuedStep() {
        int target = peekQueuedTarget();
        pendingStep = null;
        return target;
    }

    int peekQueuedTarget() {
        return pendingStep == null ? -1 : channels.indexOf(pendingStep);
    }

    private int stepFrom(int current, int direction) {
        if (channels.isEmpty()) return -1;
        if (current < 0) return direction < 0 ? channels.size() - 1 : 0;
        int n = channels.size();
        return ((current + direction) % n + n) % n;
    }

    boolean digit(int digit) {
        if (digit < 0 || digit > 9) return false;
        int max = Integer.toString(Math.max(1, channels.size())).length();
        if (digits.length() >= max) digits = "";
        digits += digit;
        return true;
    }

    int selectedNumber() {
        try {
            int n = Integer.parseInt(digits);
            return n > 0 && n <= channels.size() ? n - 1 : -1;
        } catch (Exception ignored) {
            return -1;
        }
    }

    void clear() {
        digits = "";
    }
}
