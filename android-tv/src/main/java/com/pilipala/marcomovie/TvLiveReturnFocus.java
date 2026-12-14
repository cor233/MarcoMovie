package com.pilipala.marcomovie;

import com.pilipala.marcomovie.TvV17LiveScreen.ReturnFocusMatch;
import com.pilipala.marcomovie.TvV17LiveScreen.ReturnFocusState;
import java.util.List;

final class TvLiveReturnFocus {
    private static volatile ReturnFocusState lastReturnFocus;
    private TvLiveReturnFocus() {}

    static int resolveActiveGroupIndex(
            List<LiveCatalog.Group> groups, String preferredGroupName, int fallbackIdx) {
        if (groups == null || groups.isEmpty()) return 0;
        if (preferredGroupName != null && !preferredGroupName.isEmpty()) {
            for (int i = 0; i < groups.size(); i++) {
                LiveCatalog.Group g = groups.get(i);
                if (g != null && preferredGroupName.equals(g.name)) return i;
            }
        }
        return Math.max(0, Math.min(fallbackIdx, groups.size() - 1));
    }

    static void clearReturnFocus() {
        lastReturnFocus = null;
    }

    static ReturnFocusState peekReturnFocus() {
        return lastReturnFocus;
    }

    static void rememberReturnFocus(
            String sourceUrl, String groupName, String orderKey, LiveCatalog.Channel channel) {
        if (channel == null) return;
        String streamUrl =
                channel.streams != null
                                && !channel.streams.isEmpty()
                                && channel.streams.get(0) != null
                        ? channel.streams.get(0).url
                        : "";
        lastReturnFocus =
                new ReturnFocusState(
                        sourceUrl, groupName, orderKey, channel.name, channel.id, streamUrl);
    }

    static void rememberLiveChannel(
            LiveCatalog.Source source, LiveSession session, LiveCatalog.Channel channel) {
        if (channel == null) return;
        String srcUrl = source != null && source.url != null ? source.url.trim() : "";
        ReturnFocusState prev = lastReturnFocus;
        String preferredGroup =
                prev != null && (srcUrl.isEmpty() || srcUrl.equals(prev.sourceUrl))
                        ? prev.groupName
                        : "";
        String matchedGroup = "";
        String matchedOrderKey = "";
        if (session != null && session.groups != null) {
            // Preserve the user's entry group if the active channel still belongs to
            // it.
            if (!preferredGroup.isEmpty()) {
                for (LiveCatalog.Group g : session.groups) {
                    if (g != null && preferredGroup.equals(g.name)) {
                        int idx = g.channels.indexOf(channel);
                        if (idx >= 0) {
                            matchedGroup = g.name;
                            matchedOrderKey = LivePreferences.channelOrderKeyAt(g.channels, idx);
                            break;
                        }
                    }
                }
            }
            if (matchedGroup.isEmpty()) {
                for (LiveCatalog.Group g : session.groups) {
                    if (g == null || LivePreferences.SEARCH_GROUP_NAME.equals(g.name)) continue;
                    int idx = g.channels.indexOf(channel);
                    if (idx >= 0) {
                        matchedGroup = g.name;
                        matchedOrderKey = LivePreferences.channelOrderKeyAt(g.channels, idx);
                        break;
                    }
                }
            }
        }
        if (matchedGroup.isEmpty()) matchedGroup = preferredGroup;
        rememberReturnFocus(srcUrl, matchedGroup, matchedOrderKey, channel);
    }

    static ReturnFocusMatch resolveReturnFocus(
            List<LiveCatalog.Group> displayGroups, ReturnFocusState state) {
        if (displayGroups == null || displayGroups.isEmpty() || state == null) return null;
        if (!state.groupName.isEmpty()) {
            for (int gIdx = 0; gIdx < displayGroups.size(); gIdx++) {
                LiveCatalog.Group g = displayGroups.get(gIdx);
                if (g == null || !state.groupName.equals(g.name)) continue;
                ReturnFocusMatch hit = matchChannelInGroup(gIdx, g, state, true);
                if (hit != null) return hit;
                break;
            }
        }
        for (int gIdx = 0; gIdx < displayGroups.size(); gIdx++) {
            LiveCatalog.Group g = displayGroups.get(gIdx);
            if (g == null || LivePreferences.SEARCH_GROUP_NAME.equals(g.name)) continue;
            if (!state.groupName.isEmpty() && state.groupName.equals(g.name)) continue;
            ReturnFocusMatch hit = matchChannelInGroup(gIdx, g, state, false);
            if (hit != null) return hit;
        }
        return null;
    }

    private static ReturnFocusMatch matchChannelInGroup(
            int gIdx, LiveCatalog.Group group, ReturnFocusState state, boolean allowOrderKey) {
        if (group == null || group.channels == null || group.channels.isEmpty()) return null;
        List<String> keys = LivePreferences.assignGroupChannelKeys(group.channels);
        if (allowOrderKey && !state.channelOrderKey.isEmpty()) {
            for (int i = 0; i < keys.size(); i++) {
                if (state.channelOrderKey.equals(keys.get(i))) {
                    return new ReturnFocusMatch(gIdx, group.name, i, keys.get(i));
                }
            }
        }
        if (!state.firstStreamUrl.isEmpty()) {
            for (int i = 0; i < group.channels.size(); i++) {
                LiveCatalog.Channel ch = group.channels.get(i);
                if (ch == null || ch.streams == null) continue;
                for (LiveCatalog.Stream st : ch.streams) {
                    if (st != null && state.firstStreamUrl.equals(st.url)) {
                        String key = i < keys.size() ? keys.get(i) : "";
                        return new ReturnFocusMatch(gIdx, group.name, i, key);
                    }
                }
            }
        }
        if (!state.channelId.isEmpty() && !state.channelName.isEmpty()) {
            for (int i = 0; i < group.channels.size(); i++) {
                LiveCatalog.Channel ch = group.channels.get(i);
                if (ch != null
                        && state.channelId.equals(ch.id)
                        && state.channelName.equals(ch.name)) {
                    String key = i < keys.size() ? keys.get(i) : "";
                    return new ReturnFocusMatch(gIdx, group.name, i, key);
                }
            }
        }
        if (!state.channelName.isEmpty()) {
            for (int i = 0; i < group.channels.size(); i++) {
                LiveCatalog.Channel ch = group.channels.get(i);
                if (ch != null && state.channelName.equals(ch.name)) {
                    String key = i < keys.size() ? keys.get(i) : "";
                    return new ReturnFocusMatch(gIdx, group.name, i, key);
                }
            }
        }
        return null;
    }
}
