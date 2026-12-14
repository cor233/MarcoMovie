package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import android.media.MediaDataSource;
import android.media.MediaMetadataRetriever;
import java.io.IOException;
import java.net.URI;
import java.util.Map;

/** Decode the leading sync frame of a bounded MPEG-TS segment, without starting playback. */
final class TvHlsFramePreview {
    private static final int MAX_PREFIX = 768 * 1024;
    private final URI uri;
    final String userAgent;
    private volatile TvPreviewHlsIndex index;

    private TvHlsFramePreview(URI uri, String userAgent) {
        this.uri = uri;
        this.userAgent = userAgent;
    }

    static TvHlsFramePreview from(String url, Map<String, String> headers) {
        URI uri = TvPreviewHlsIndex.publicIndex(url, headers);
        if (uri == null) return null;
        String ua = null;
        if (headers != null)
            for (Map.Entry<String, String> field : headers.entrySet())
                if ("User-Agent".equalsIgnoreCase(field.getKey())) ua = field.getValue();
        if (ua != null && (ua.length() > 512 || ua.contains("\r") || ua.contains("\n")))
            return null;
        return new TvHlsFramePreview(uri, ua);
    }

    boolean ready() {
        return index != null;
    }

    void prepare(TvPreviewRangeFile.Budget budget) throws IOException {
        if (index == null) {
            TvPreviewHlsIndex result = TvPreviewHlsIndex.load(uri, budget);
            if (!budget.active()) throw new IOException("Preview cancelled");
            index = result;
        }
    }

    int startAt(long ms, int playerDuration) {
        if (!index.matchesPlaybackDuration(playerDuration)) return -1;
        TvPreviewHlsIndex.Segment s = index.at(ms);
        return s == null ? -1 : s.start;
    }

    int durationMs() {
        return index.segments.get(index.segments.size() - 1).end;
    }

    boolean matchesDuration(int duration) {
        return index.matchesPlaybackDuration(duration);
    }

    Bitmap frame(long ms, TvPreviewRangeFile.Budget budget) throws IOException {
        return frame(ms, budget, null);
    }

    Bitmap frame(long ms, TvPreviewRangeFile.Budget budget, TvSeekPerf perf) throws IOException {
        prepare(budget);
        if (ms < 0) ms = Math.min(45000, index.segments.get(index.segments.size() - 1).end / 12);
        TvPreviewHlsIndex.Segment part = index.at(ms);
        if (part == null) return null;
        long started = android.os.SystemClock.uptimeMillis();
        byte[] bytes = TvSeekStoryboard.download(part.uri, MAX_PREFIX, budget, true);
        if (budget.cancelled()) throw new IOException("Preview cancelled");
        int first = HlsStreamProxy.findTsSyncOffset(bytes, bytes.length);
        if (bytes.length - first < 3 * 188
                || bytes[first] != 0x47
                || bytes[first + 188] != 0x47
                || bytes[first + 376] != 0x47) throw new IOException("HLS segment format");
        if (perf != null)
            perf.report(TvSeekPerf.Event.SEGMENT, "ts_ready", part.start, part.end, started, 0, 0);
        final int size = (bytes.length - first) / 188 * 188;
        MediaDataSource source =
                new MediaDataSource() {
                    @Override
                    public int readAt(long pos, byte[] out, int off, int len) {
                        if (pos < 0 || pos >= size || budget.cancelled()) return -1;
                        int n = Math.min(len, size - (int) pos);
                        System.arraycopy(bytes, first + (int) pos, out, off, n);
                        return n;
                    }

                    @Override
                    public long getSize() {
                        return size;
                    }

                    @Override
                    public void close() {}
                };
        MediaMetadataRetriever r = new MediaMetadataRetriever();
        try {
            try {
                r.setDataSource(source);
            } catch (RuntimeException invalid) {
                throw new IOException("Preview decoder source", invalid);
            }
            try {
                Bitmap frame = TvSeekFramePreview.decodeStill(r, 0);
                if (frame == null) throw new IOException("Preview decoder frame");
                return frame;
            } catch (RuntimeException invalid) {
                throw new IOException("Preview decoder frame", invalid);
            }
        } finally {
            try {
                r.release();
            } finally {
                source.close();
            }
        }
    }
}
