// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import java.io.Closeable;
import java.io.InputStream;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Small, bounded random-access reader for public, seekable progressive media. */
final class TvPreviewRangeFile implements Closeable {
    private static final int BLOCK = 96 * 1024;
    private static final Pattern RANGE =
            Pattern.compile("bytes (\\d+)-(\\d+)/(\\d+)", Pattern.CASE_INSENSITIVE);
    private final URL url;
    private final Map<String, String> playbackHeaders;
    private final Budget budget;
    private final Pages pages;
    private byte[] bytes = new byte[0];
    private long first, length = -1;
    private String validator;
    private int requests;
    private final long deadline = System.nanoTime() + 3_000_000_000L;

    /** Keep the MP4 header and six recent aligned blocks. Accessed only on the frame worker. */
    private static final class Pages {
        final String address;
        String validator;
        long length = -1;
        byte[] first;
        final LinkedHashMap<Long, byte[]> recent = new LinkedHashMap<>(8, .75f, true);

        Pages(String address) {
            this.address = address;
        }

        byte[] get(long at) {
            return at == 0 ? first : recent.get(at);
        }

        void put(long at, byte[] bytes) {
            if (at == 0) first = bytes;
            else if (at % BLOCK == 0) {
                recent.put(at, bytes);
                if (recent.size() > 6) recent.remove(recent.keySet().iterator().next());
            }
        }
    }

    static final class Budget {
        private static final java.util.concurrent.Executor DISCONNECT =
                java.util.concurrent.Executors.newSingleThreadExecutor(
                        task -> {
                            Thread thread = new Thread(task, "tv-preview-disconnect");
                            thread.setDaemon(true);
                            return thread;
                        });
        final String userAgent;
        final boolean seekHls;
        private volatile int available = 4 * 1024 * 1024;
        private volatile boolean cancelled;
        private HttpURLConnection current;
        private Pages sharedPages;

        Budget() {
            this(null);
        }

        Budget(String userAgent) {
            this(userAgent, false);
        }

        Budget(String userAgent, boolean seekHls) {
            this.userAgent = userAgent;
            this.seekHls = seekHls;
        }

        boolean active() {
            return !cancelled && available > 0;
        }

        boolean cancelled() {
            return cancelled;
        }

        synchronized void attach(HttpURLConnection connection) throws IOException {
            if (cancelled) throw new IOException("Preview cancelled");
            current = connection;
        }

        synchronized void detach(HttpURLConnection connection) {
            if (current == connection) current = null;
        }

        synchronized void cancel() {
            cancelled = true;
            HttpURLConnection pending = current;
            current = null;
            if (pending != null) DISCONNECT.execute(pending::disconnect);
        }

        void charge(int bytes) throws IOException {
            if (cancelled || bytes > available) throw new IOException("Preview budget exhausted");
            available -= bytes;
        }
    }

    TvPreviewRangeFile(URL url, Budget budget) {
        this(url, budget, java.util.Collections.emptyMap());
    }

    TvPreviewRangeFile(URL url, Budget budget, Map<String, String> playbackHeaders) {
        this.playbackHeaders = playbackHeaders;
        this.url = url;
        this.budget = budget;
        String address = url.toExternalForm();
        Pages shared = budget.sharedPages;
        pages = shared != null && address.equals(shared.address) ? shared : new Pages(address);
        length = pages.length;
        validator = pages.validator;
    }

    static boolean isPublicFile(String address, Map<String, String> headers) {
        if (address == null) return false;
        if (headers != null)
            for (String name : headers.keySet()) {
                if (!"User-Agent".equalsIgnoreCase(name) && !"Accept".equalsIgnoreCase(name))
                    return false;
            }
        try {
            URI uri = URI.create(address);
            String path = uri.getPath().toLowerCase(Locale.ROOT);
            return ("http".equalsIgnoreCase(uri.getScheme())
                            || "https".equalsIgnoreCase(uri.getScheme()))
                    && uri.getHost() != null
                    && uri.getUserInfo() == null
                    && uri.getRawQuery() == null
                    && uri.getRawFragment() == null
                    && (path.endsWith(".mp4") || path.endsWith(".m4v"))
                    && !path.contains("/proxy/")
                    && !path.contains("/stream/");
        } catch (RuntimeException e) {
            return false;
        }
    }

    // Called only for the URL selected by an active, unprotected playback session.
    static boolean isPlaybackFile(String address) {
        try {
            URI uri = URI.create(address);
            String path = uri.getPath().toLowerCase(Locale.ROOT);
            return ("http".equalsIgnoreCase(uri.getScheme())
                            || "https".equalsIgnoreCase(uri.getScheme()))
                    && uri.getHost() != null
                    && uri.getUserInfo() == null
                    && uri.getRawFragment() == null
                    && (path.endsWith(".mp4") || path.endsWith(".m4v") || path.endsWith(".mkv"));
        } catch (RuntimeException invalid) {
            return false;
        }
    }

    long size() throws IOException {
        if (budget.cancelled) throw new IOException("Cancelled");
        if (length < 0) fetch(0);
        return length;
    }

    int read(long position, byte[] dest, int offset, int count) throws IOException {
        if (position < 0 || offset < 0 || count < 0 || count > dest.length - offset)
            throw new IOException("Bad range");
        if (budget.cancelled) throw new IOException("Cancelled");
        if (count == 0) return 0;
        if (length >= 0 && position >= length) return -1;
        if (position < first || position - first >= bytes.length) {
            long base = position - position % BLOCK;
            byte[] page = pages.get(base);
            if (page != null && position - base < page.length) {
                first = base;
                bytes = page;
            } else {
                fetch(page == null ? base : position);
                if (position >= length) return -1;
                // Some servers honor Range with fewer bytes than requested.
                if (position - first >= bytes.length) fetch(position);
            }
        }
        int start = (int) (position - first);
        int n = Math.min(count, bytes.length - start);
        System.arraycopy(bytes, start, dest, offset, n);
        return n;
    }

    private void fetch(long at) throws IOException {
        if (System.nanoTime() > deadline || !budget.active() || ++requests > 12)
            throw new IOException("Preview budget exhausted");
        int limit = Math.min(BLOCK, budget.available);
        long end = at + limit - 1;
        if (length >= 0) end = Math.min(end, length - 1);
        HttpURLConnection con = (HttpURLConnection) url.openConnection();
        try {
            budget.attach(con);
            con.setConnectTimeout(1500);
            con.setReadTimeout(1500);
            con.setInstanceFollowRedirects(false);
            con.setUseCaches(false);
            for (Map.Entry<String, String> entry : playbackHeaders.entrySet()) {
                String name = entry.getKey();
                if ("User-Agent".equalsIgnoreCase(name)
                        || "Referer".equalsIgnoreCase(name)
                        || "Origin".equalsIgnoreCase(name)
                        || "Authorization".equalsIgnoreCase(name)
                        || "Cookie".equalsIgnoreCase(name)
                        || "Accept".equalsIgnoreCase(name)) {
                    con.setRequestProperty(name, entry.getValue());
                }
            }
            con.setRequestProperty("Range", "bytes=" + at + "-" + end);
            con.setRequestProperty("Accept-Encoding", "identity");
            if (budget.userAgent != null) con.setRequestProperty("User-Agent", budget.userAgent);
            if (validator != null) con.setRequestProperty("If-Range", validator);
            if (con.getResponseCode() != 206) throw new IOException("Range unavailable");
            String range = con.getHeaderField("Content-Range");
            String coding = con.getHeaderField("Content-Encoding");
            Matcher m = RANGE.matcher(range != null ? range : "");
            if (!m.matches() || (coding != null && !"identity".equalsIgnoreCase(coding)))
                throw new IOException("Invalid range");
            long start = Long.parseLong(m.group(1)),
                    last = Long.parseLong(m.group(2)),
                    total = Long.parseLong(m.group(3));
            if (start != at
                    || last < at
                    || last > end
                    || total <= last
                    || (length >= 0 && length != total))
                throw new IOException("Inconsistent range");
            String etag = con.getHeaderField("ETag");
            String version =
                    etag != null && !etag.startsWith("W/")
                            ? etag
                            : con.getHeaderField("Last-Modified");
            if (length >= 0 && (validator == null ? version != null : !validator.equals(version)))
                throw new IOException("Media changed");
            validator = version;
            byte[] part = new byte[(int) (last - start + 1)];
            budget.available -= part.length;
            try (InputStream input = con.getInputStream()) {
                int received = 0;
                while (received < part.length) {
                    if (budget.cancelled || System.nanoTime() > deadline)
                        throw new IOException("Preview expired");
                    int n = input.read(part, received, part.length - received);
                    if (n <= 0) throw new IOException("Truncated preview range");
                    received += n;
                }
            }
            length = total;
            first = at;
            bytes = part;
            pages.put(at, part);
            // Without an entity validator only reuse pages inside this retriever.
            if (validator != null) {
                pages.validator = validator;
                pages.length = total;
                budget.sharedPages = pages;
            }
        } catch (NumberFormatException malformed) {
            throw new IOException("Invalid range", malformed);
        } finally {
            budget.detach(con);
            con.disconnect();
        }
    }

    @Override
    public void close() {
        bytes = new byte[0];
    }
}
