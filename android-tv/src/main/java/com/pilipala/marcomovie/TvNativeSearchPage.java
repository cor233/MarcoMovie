package com.pilipala.marcomovie;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.net.URI;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/** A single full listing through an anonymous pipe; the Binder message contains no results. */
final class TvNativeSearchPage {
    static boolean affected(int type, String api) {
        return type == 3 && "csp_Bili".equals(api);
    }

    // The Android 9 crash stacks identified several entries from the same downloaded JAR.
    // A site label, warehouse display name or another csp_ class name is not a package identity.
    static final class Family {
        interface Cache {
            String contentId(String declaration);
        }

        private final Set<String> anchors = new HashSet<>();
        private final Set<String> normalized = new HashSet<>();
        private final Set<String> digests = new HashSet<>();
        private final Map<String, String> recentSelections = new HashMap<>();
        private long retryAfter;

        Family(Cms.Config cfg) {
            for (Cms.Site s : cfg.sites) {
                if (!affected(s.type, s.api)) continue;
                String primary = s.primaryJar(cfg);
                if (!primary.isEmpty() && anchors.add(primary)) {
                    normalized.add(normalize(primary));
                }
            }
        }

        synchronized boolean contains(String declaration, Cache cache, long now) {
            if (declaration == null || declaration.isEmpty() || anchors.isEmpty()) return false;
            if (anchors.contains(declaration) || normalized.contains(normalize(declaration)))
                return true;
            if (now >= retryAfter) {
                retryAfter = now + 5000;
                recentSelections.clear();
                digests.clear();
                for (String anchor : anchors) {
                    String id = cache.contentId(anchor);
                    if (id != null) digests.add(id);
                }
            }
            if (digests.isEmpty()) return false;
            if (!recentSelections.containsKey(declaration)) {
                recentSelections.put(declaration, cache.contentId(declaration));
            }
            return digests.contains(recentSelections.get(declaration));
        }

        private static String normalize(String declaration) {
            String[] parts = declaration.trim().split("(?i);md5;", 2);
            String address = parts[0];
            try {
                URI uri = URI.create(address).normalize();
                // Scheme and authority host are case-insensitive. Preserve path, credentials and
                // query.
                String host = uri.getHost();
                if (host != null && uri.getScheme() != null) {
                    StringBuilder key =
                            new StringBuilder(uri.getScheme().toLowerCase(Locale.ROOT))
                                    .append("://");
                    if (uri.getRawUserInfo() != null) key.append(uri.getRawUserInfo()).append('@');
                    key.append(host.toLowerCase(Locale.ROOT));
                    int port = uri.getPort();
                    if (port >= 0
                            && !(port == 80 && "http".equalsIgnoreCase(uri.getScheme()))
                            && !(port == 443 && "https".equalsIgnoreCase(uri.getScheme())))
                        key.append(':').append(port);
                    key.append(uri.getRawPath());
                    if (uri.getRawQuery() != null) key.append('?').append(uri.getRawQuery());
                    address = key.toString();
                } else address = uri.toString();
            } catch (IllegalArgumentException ignored) {
            }
            return parts.length == 1
                    ? address
                    : address + ";md5;" + parts[1].toLowerCase(Locale.ROOT);
        }
    }

    static boolean canRun(long deadline, long now) {
        return !Thread.currentThread().isInterrupted() && now < deadline;
    }

    static void write(String raw, OutputStream out) throws IOException {
        if (raw == null || raw.isEmpty() || raw.length() > Cms.MAX_JSON)
            throw new IOException("来源返回的搜索页为空或超过大小限制");
        byte[] bytes = raw.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > Cms.MAX_JSON) throw new IOException("搜索页超过大小限制");
        DataOutputStream data = new DataOutputStream(out);
        data.writeInt(bytes.length);
        data.write(bytes);
    }

    static String read(InputStream in) throws IOException {
        DataInputStream data = new DataInputStream(in);
        int length = data.readInt();
        if (length <= 0 || length > Cms.MAX_JSON) throw new IOException("来源未返回有效的搜索页");
        byte[] bytes = new byte[length];
        data.readFully(bytes);
        return new String(bytes, StandardCharsets.UTF_8);
    }
}
