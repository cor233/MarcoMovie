package com.pilipala.marcomovie;

import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Public HLS VOD only. Timing comes from the declared durations, including discontinuities. */
final class TvPreviewHlsIndex {
    private static final int MAX_INDEX = 256 * 1024;
    private static final Pattern BANDWIDTH = Pattern.compile("(?:^|,)BANDWIDTH=([0-9]+)(?:,|$)");
    private static final Pattern CODECS = Pattern.compile("(?:^|,)CODECS=\"([^\"]+)\"");

    static final class Segment {
        final int start, end;
        final URI uri;

        Segment(int start, int end, URI uri) {
            this.start = start;
            this.end = end;
            this.uri = uri;
        }
    }

    final List<Segment> segments = new ArrayList<>();
    private URI variant;
    private long variantRate = Long.MAX_VALUE;
    private boolean variantHasVideo;

    static URI publicIndex(String address, Map<String, String> headers) {
        if (address == null) return null;
        if (headers != null)
            for (String name : headers.keySet())
                if (!"User-Agent".equalsIgnoreCase(name) && !"Accept".equalsIgnoreCase(name))
                    return null;
        try {
            URI uri = URI.create(address);
            URI checked = TvSeekStoryboard.resolve(uri, address);
            if (checked == null || uri.getRawFragment() != null) return null;
            String path = uri.getPath().toLowerCase(Locale.ROOT);
            return path.endsWith(".m3u8") && !path.contains("/proxy/") && !path.contains("/stream/")
                    ? uri
                    : null;
        } catch (IllegalArgumentException invalid) {
            return null;
        }
    }

    static TvPreviewHlsIndex load(URI uri, TvPreviewRangeFile.Budget budget) throws IOException {
        TvPreviewHlsIndex playlist = read(uri, budget);
        if (playlist.variant != null) playlist = read(playlist.variant, budget);
        if (playlist.segments.isEmpty()) throw new IOException("No VOD media playlist");
        return playlist;
    }

    private static TvPreviewHlsIndex read(URI uri, TvPreviewRangeFile.Budget budget)
            throws IOException {
        return parse(
                uri,
                new String(
                        TvSeekStoryboard.download(uri, MAX_INDEX, budget), StandardCharsets.UTF_8));
    }

    static TvPreviewHlsIndex parse(URI base, String doc) throws IOException {
        TvPreviewHlsIndex list = new TvPreviewHlsIndex();
        if (doc.length() > MAX_INDEX) throw new IOException("Large HLS index");
        String[] lines = doc.trim().split("\\r?\\n");
        if (!"#EXTM3U".equals(lines[0].replace("\uFEFF", "").trim()))
            throw new IOException("Invalid HLS");
        long timeUs = 0, durationUs = -1;
        boolean ended = false, master = false, gap = false;
        String attrs = null;
        for (int i = 1; i < lines.length; i++) {
            String s = lines[i].trim();
            if (s.isEmpty()) continue;
            if (s.startsWith("#EXT-X-KEY:") && !s.equals("#EXT-X-KEY:METHOD=NONE")
                    || s.startsWith("#EXT-X-SESSION-KEY")
                    || s.startsWith("#EXT-X-BYTERANGE")
                    || s.startsWith("#EXT-X-MAP")
                    || s.startsWith("#EXT-X-I-FRAMES-ONLY")
                    || s.startsWith("#EXT-X-SKIP")
                    || s.startsWith("#EXT-X-PART:"))
                throw new IOException("Unsupported HLS timeline");
            if ("#EXT-X-ENDLIST".equals(s)) {
                ended = true;
                continue;
            }
            if ("#EXT-X-GAP".equals(s)) {
                gap = true;
                continue;
            }
            if (s.startsWith("#EXT-X-STREAM-INF:")) {
                if (attrs != null || !list.segments.isEmpty())
                    throw new IOException("Invalid HLS variant");
                attrs = s.substring(18);
                master = true;
                continue;
            }
            if (s.startsWith("#EXTINF:")) {
                if (master || ended || durationUs != -1)
                    throw new IOException("Invalid HLS duration");
                int comma = s.indexOf(',');
                try {
                    double sec = Double.parseDouble(s.substring(8, comma < 0 ? s.length() : comma));
                    if (!(sec > 0 && sec <= Integer.MAX_VALUE / 1000d))
                        throw new NumberFormatException();
                    durationUs = Math.round(sec * 1_000_000d);
                } catch (NumberFormatException invalid) {
                    throw new IOException("Invalid HLS duration");
                }
                continue;
            }
            if (s.startsWith("#")) continue;
            URI uri;
            try {
                uri = TvSeekStoryboard.resolve(base, s);
            } catch (IllegalArgumentException invalid) {
                uri = null;
            }
            if (uri != null && uri.getFragment() != null) uri = null;
            if (attrs != null) {
                if (uri != null) list.considerVariant(attrs, uri);
                attrs = null;
                continue;
            }
            if (ended || durationUs < 1000 || list.segments.size() >= 8192)
                throw new IOException("Invalid HLS segments");
            int start = (int) ((timeUs + 500) / 1000);
            timeUs += durationUs;
            if (timeUs > (long) Integer.MAX_VALUE * 1000)
                throw new IOException("Long HLS playlist");
            // Keep gaps in the time map. Unsafe or excessively long segments never become a
            // preview.
            list.segments.add(
                    new Segment(
                            start,
                            (int) ((timeUs + 500) / 1000),
                            gap || durationUs > 30_000_000 ? null : uri));
            durationUs = -1;
            gap = false;
        }
        if (durationUs >= 0
                || attrs != null
                || (master ? list.variant == null : !ended || list.segments.isEmpty()))
            throw new IOException("Incomplete or live HLS playlist");
        return list;
    }

    private void considerVariant(String attrs, URI u) {
        Matcher rate = BANDWIDTH.matcher(attrs);
        if (!rate.find()) return;
        long bandwidth;
        try {
            bandwidth = Long.parseLong(rate.group(1));
        } catch (NumberFormatException invalid) {
            return;
        }
        Matcher codecs = CODECS.matcher(attrs);
        boolean hasCodecs = codecs.find();
        String video = hasCodecs ? codecs.group(1).toLowerCase(Locale.ROOT) : "";
        boolean hasVideo =
                attrs.contains("RESOLUTION=")
                        || video.contains("avc")
                        || video.contains("hvc")
                        || video.contains("hev")
                        || video.contains("av01")
                        || video.contains("vp09")
                        || video.contains("mp4v")
                        || video.contains("dvh");
        if (bandwidth <= 0 || hasCodecs && !hasVideo || !hasVideo && variantHasVideo) return;
        if (variant == null || hasVideo && !variantHasVideo || bandwidth < variantRate) {
            variant = u;
            variantRate = bandwidth;
            variantHasVideo = hasVideo;
        }
    }

    Segment at(long ms) {
        int lo = 0, hi = segments.size() - 1;
        while (lo <= hi) {
            int mid = (lo + hi) >>> 1;
            Segment s = segments.get(mid);
            if (ms < s.start) hi = mid - 1;
            else if (ms >= s.end) lo = mid + 1;
            else return s.uri == null ? null : s;
        }
        return null;
    }

    boolean matchesPlaybackDuration(int playerMs) {
        int end = segments.get(segments.size() - 1).end;
        // A proxy may have removed ad periods from the playing timeline. Never show an unaligned
        // shot.
        return playerMs > 0
                && Math.abs((long) end - playerMs) <= Math.max(1500, Math.min(3000, end / 1000));
    }
}
