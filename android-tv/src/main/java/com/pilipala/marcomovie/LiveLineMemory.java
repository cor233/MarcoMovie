package com.pilipala.marcomovie;

import java.nio.charset.StandardCharsets;
import java.util.UUID;

/** Live-only settings, kept separate from the published preference manifest. */
final class LiveLineMemory {
    static final String FILE = "live_state";
    private static final String REVERSE = "reverse_steps";
    private static final String AUTO_PLAY = "auto_play_last";

    interface Store {
        String read(String key);
        void write(String key, String value);
    }

    private final Store store;

    LiveLineMemory(Store store) {
        this.store = store;
    }

    String lastChannel(String sourceKey) {
        return store.read(key("channel", sourceKey));
    }

    void rememberChannel(String sourceKey, String channelKey) {
        if (!sourceKey.isEmpty() && !channelKey.isEmpty()) store.write(key("channel", sourceKey), channelKey);
    }

    String preferredStream(String channelKey) {
        return store.read(key("stream", channelKey));
    }

    void rememberStream(String channelKey, String metricKey) {
        if (!channelKey.isEmpty() && !metricKey.isEmpty()) store.write(key("stream", channelKey), metricKey);
    }

    boolean reverseSteps() {
        return Boolean.parseBoolean(store.read(REVERSE));
    }

    void reverseSteps(boolean reversed) {
        store.write(REVERSE, Boolean.toString(reversed));
    }

    boolean autoPlayLastChannel() {
        return Boolean.parseBoolean(store.read(AUTO_PLAY));
    }

    void autoPlayLastChannel(boolean enabled) {
        store.write(AUTO_PLAY, Boolean.toString(enabled));
    }

    static String channelKey(LiveCatalog.Channel channel) {
        if (channel == null) return "";
        String name = LiveSession.channelOrderBaseKey(channel);
        String id = channel.id == null ? "" : channel.id.trim();
        return id.isEmpty() ? name : id + "|" + name;
    }

    private static String key(String prefix, String value) {
        return prefix + "." + UUID.nameUUIDFromBytes(value.getBytes(StandardCharsets.UTF_8));
    }
}
