// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The media source explicitly names this public, same-origin WebVTT image track. */
final class TvSeekStoryboard {
    private static final Pattern TIMING =
            Pattern.compile(
                    "((?:[0-9]{2,8}:)?[0-5][0-9]:[0-5][0-9]\\.[0-9]{3})\\s+-->\\s+((?:[0-9]{2,8}:)?[0-5][0-9]:[0-5][0-9]\\.[0-9]{3})(?:\\s+.*)?");
    private static final Pattern CROP =
            Pattern.compile("xywh=(?:pixel:)?([0-9]{1,5}),([0-9]{1,5}),([0-9]{1,5}),([0-9]{1,5})");
    private static final Pattern PREFIX_RANGE =
            Pattern.compile("bytes 0-([0-9]{1,18})/([0-9]{1,18})");
    static final int MAX_INDEX = 512 * 1024, MAX_SHEET = 1536 * 1024;

    static final class Cue {
        final int start, end;
        final URI image;
        final int x, y, w, h;

        Cue(int start, int end, URI image, int x, int y, int w, int h) {
            this.start = start;
            this.end = end;
            this.image = image;
            this.x = x;
            this.y = y;
            this.w = w;
            this.h = h;
        }
    }

    final URI index;
    private List<Cue> cues;
    // Single worker only. Cache compressed bytes instead of retaining a full-size sprite bitmap.
    private URI sheetUri;
    private byte[] lastSheet;

    private TvSeekStoryboard(URI index) {
        this.index = index;
    }

    static TvSeekStoryboard from(String mediaUrl, String declared) {
        if (mediaUrl == null || declared == null || declared.trim().isEmpty()) return null;
        try {
            URI base = URI.create(mediaUrl);
            URI url = resolve(base, declared.trim());
            if (url == null || url.getFragment() != null) return null;
            return new TvSeekStoryboard(url);
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    static URI resolve(URI base, String value) {
        URI url = base.resolve(value);
        String scheme = url.getScheme();
        if (!("http".equalsIgnoreCase(scheme) || "https".equalsIgnoreCase(scheme))
                || !scheme.equalsIgnoreCase(base.getScheme())
                || url.getHost() == null
                || base.getHost() == null
                || !url.getHost().equalsIgnoreCase(base.getHost())
                || port(url) != port(base)
                || base.getUserInfo() != null
                || url.getUserInfo() != null
                || url.getRawQuery() != null) return null;
        return url;
    }

    private static int port(URI uri) {
        return uri.getPort() >= 0
                ? uri.getPort()
                : ("https".equalsIgnoreCase(uri.getScheme()) ? 443 : 80);
    }

    boolean ready() {
        return cues != null;
    }

    void install(List<Cue> result) {
        cues = result;
    }

    List<Cue> load(TvPreviewRangeFile.Budget budget) throws IOException {
        return parse(index, new String(download(index, MAX_INDEX, budget), StandardCharsets.UTF_8));
    }

    static List<Cue> parse(URI index, String doc) throws IOException {
        String text = doc.replace("\r\n", "\n").replace('\r', '\n');
        if (text.startsWith("\uFEFF")) text = text.substring(1);
        if (text.length() > MAX_INDEX || !text.matches("(?s)^WEBVTT(?:[ \\t][^\\n]*)?\\n.*"))
            throw new IOException("Invalid image track");
        List<Cue> cues = new ArrayList<>();
        for (String block : text.split("\\n[ \\t]*\\n+")) {
            String[] lines = block.trim().split("\n");
            if (lines.length < 2 || lines[0].startsWith("NOTE") || lines[0].startsWith("WEBVTT"))
                continue;
            int row = lines[0].contains("-->") ? 0 : 1;
            if (lines.length != row + 2) continue;
            Matcher match = TIMING.matcher(lines[row].trim());
            if (!match.matches()) continue;
            try {
                int start = timeMs(match.group(1)), end = timeMs(match.group(2));
                URI uri = resolve(index, lines[row + 1].trim());
                if (uri == null || end <= start) continue;
                int x = 0, y = 0, w = 0, h = 0;
                String fragment = uri.getRawFragment();
                if (fragment != null) {
                    Matcher crop = CROP.matcher(fragment);
                    if (!crop.matches()) continue;
                    x = Integer.parseInt(crop.group(1));
                    y = Integer.parseInt(crop.group(2));
                    w = Integer.parseInt(crop.group(3));
                    h = Integer.parseInt(crop.group(4));
                    if (w == 0 || h == 0 || x + w > 8192 || y + h > 8192) continue;
                    String raw = uri.toASCIIString();
                    uri = URI.create(raw.substring(0, raw.indexOf('#')));
                }
                String path = uri.getPath().toLowerCase(Locale.ROOT);
                if (!(path.endsWith(".jpg")
                        || path.endsWith(".jpeg")
                        || path.endsWith(".png")
                        || path.endsWith(".webp"))) continue;
                if (cues.size() >= 8192
                        || (!cues.isEmpty() && start < cues.get(cues.size() - 1).end))
                    throw new IOException("Ambiguous image track");
                cues.add(new Cue(start, end, uri, x, y, w, h));
            } catch (IllegalArgumentException invalid) {
                /* Ignore malformed cue. */
            }
        }
        if (cues.isEmpty()) throw new IOException("Empty image track");
        return cues;
    }

    private static int timeMs(String timestamp) {
        String[] parts = timestamp.split("[:.]");
        long result = 0;
        for (int i = 0; i < parts.length - 1; i++) result = result * 60 + Long.parseLong(parts[i]);
        result = result * 1000 + Long.parseLong(parts[parts.length - 1]);
        if (result > Integer.MAX_VALUE) throw new NumberFormatException();
        return (int) result;
    }

    int find(int timeMs) {
        int lo = 0, hi = cues.size() - 1;
        while (lo <= hi) {
            int mid = (lo + hi) >>> 1;
            Cue cue = cues.get(mid);
            if (timeMs < cue.start) hi = mid - 1;
            else if (timeMs >= cue.end) lo = mid + 1;
            else return mid;
        }
        return -1;
    }

    Cue cue(int index) {
        return cues.get(index);
    }

    byte[] sheet(Cue cue, TvPreviewRangeFile.Budget budget) throws IOException {
        if (!cue.image.equals(sheetUri)) {
            byte[] bytes = download(cue.image, MAX_SHEET, budget);
            lastSheet = bytes;
            sheetUri = cue.image;
        }
        return lastSheet;
    }

    static byte[] download(URI uri, int maxBytes, TvPreviewRangeFile.Budget budget)
            throws IOException {
        return download(uri, maxBytes, budget, false);
    }

    static final class HttpFailure extends IOException {
        final int status;

        HttpFailure(int status) {
            super("Preview unavailable");
            this.status = status;
        }
    }

    static byte[] download(URI uri, int maxBytes, TvPreviewRangeFile.Budget budget, boolean prefix)
            throws IOException {
        if (!budget.active()) throw new IOException("Preview cancelled");
        long deadline = System.nanoTime() + (budget.seekHls ? 3_750_000_000L : 3_000_000_000L);
        HttpURLConnection connection = (HttpURLConnection) uri.toURL().openConnection();
        try {
            budget.attach(connection);
            connection.setInstanceFollowRedirects(false);
            int timeout = budget.seekHls ? 2000 : 1500;
            connection.setConnectTimeout(timeout);
            connection.setReadTimeout(timeout);
            connection.setUseCaches(false);
            connection.setRequestProperty("Accept-Encoding", "identity");
            if (prefix) connection.setRequestProperty("Range", "bytes=0-" + (maxBytes - 1));
            if (budget.userAgent != null)
                connection.setRequestProperty("User-Agent", budget.userAgent);
            int status = connection.getResponseCode();
            if (status != 200 && !(prefix && status == 206)) throw new HttpFailure(status);
            int length = connection.getContentLength();
            if (status == 206) {
                String range = connection.getHeaderField("Content-Range");
                Matcher m = PREFIX_RANGE.matcher(range == null ? "" : range);
                if (!m.matches()) throw new IOException("Invalid preview range");
                long last = Long.parseLong(m.group(1));
                long total = Long.parseLong(m.group(2));
                if (last >= total || last >= maxBytes || (length >= 0 && length != last + 1))
                    throw new IOException("Invalid preview range");
                length = (int) last + 1;
            }
            String coding = connection.getHeaderField("Content-Encoding");
            if ((!prefix && length > maxBytes)
                    || (coding != null && !"identity".equalsIgnoreCase(coding)))
                throw new IOException("Preview too large");
            ByteArrayOutputStream bytes =
                    new ByteArrayOutputStream(Math.min(maxBytes, length > 0 ? length : 8192));
            byte[] buf = new byte[8192];
            try (InputStream input = connection.getInputStream()) {
                int n;
                while ((!prefix || bytes.size() < maxBytes)
                        && (n =
                                        input.read(
                                                buf,
                                                0,
                                                prefix
                                                        ? Math.min(
                                                                buf.length, maxBytes - bytes.size())
                                                        : buf.length))
                                > 0) {
                    budget.charge(n);
                    if (System.nanoTime() > deadline) throw new IOException("Preview deadline");
                    if (n > maxBytes - bytes.size()) throw new IOException("Preview limit");
                    bytes.write(buf, 0, n);
                }
            }
            if (length >= 0 && (prefix ? Math.min(maxBytes, length) : length) != bytes.size())
                throw new IOException("Incomplete preview");
            return bytes.toByteArray();
        } finally {
            budget.detach(connection);
            connection.disconnect();
        }
    }
}
