package com.pilipala.marcomovie;

import java.util.List;
import java.util.Map;

/** Observes one linear HTTP transfer during initial preparation of one progressive movie. */
final class StartupTransferRate {
    private static final long WINDOW_MS = 300;
    private static final long MAX_GAP_MS = 200;
    private static final long MIN_START_US = 1_000_000;
    private static final long MIN_BYTES = 1024 * 1024;
    private volatile Object active;
    private boolean opened;
    private long fileLength;
    private long previousWindowBps, lastWindowBps;
    private long startMs, lastMs = -1, windowBytes, totalBytes;

    // Unknown full length is acceptable only with a trustworthy selected track bitrate.
    // A partial HTTP response, including an initial range capped by a proxy, is ineligible.
    static long fullLength(Map<String, List<String>> headers) {
        String range = "", length = "";
        for (Map.Entry<String, List<String>> h : headers.entrySet()) {
            if (h.getKey() == null || h.getValue().isEmpty()) continue;
            String value = h.getValue().get(0);
            if ("Content-Encoding".equalsIgnoreCase(h.getKey())
                    && !"identity".equalsIgnoreCase(value)) return -2;
            if ("Content-Range".equalsIgnoreCase(h.getKey())) range = value;
            if ("Content-Length".equalsIgnoreCase(h.getKey())) length = value;
        }
        try {
            long bytes = length.isEmpty() ? -1 : Long.parseLong(length.trim());
            if (range.isEmpty()) return bytes;
            if (!range.startsWith("bytes 0-")) return -2;
            int slash = range.indexOf('/');
            long last = Long.parseLong(range.substring(8, slash));
            long complete = Long.parseLong(range.substring(slash + 1));
            return complete > 0 && last == complete - 1 && (bytes == -1 || bytes == complete)
                    ? complete
                    : -2;
        } catch (RuntimeException invalidRange) {
            return -2;
        }
    }

    synchronized void open(Object source, boolean fullGet, long length) {
        if (opened || !fullGet || length < -1) {
            abandon();
            return;
        }
        opened = true;
        active = source;
        fileLength = length;
    }

    synchronized void abandon() {
        opened = true;
        active = null;
    }

    boolean observing(Object source) {
        return source == active;
    }

    void end(Object source) {
        if (active == source) abandon();
    }

    void bytes(Object source, long now, int count) {
        if (source != active || count <= 0) return;
        synchronized (this) {
            if (active != source) return;
            if (lastMs < 0 || now < lastMs || now - lastMs > MAX_GAP_MS) {
                // Discard the first arriving block and any buffered burst after a gap.
                lastMs = startMs = now;
                previousWindowBps = lastWindowBps = windowBytes = totalBytes = 0;
                return;
            }
            windowBytes += count;
            totalBytes += count;
            lastMs = now;
            if (now - startMs >= WINDOW_MS) {
                previousWindowBps = lastWindowBps;
                lastWindowBps = windowBytes * 8000L / (now - startMs);
                startMs = now;
                windowBytes = 0;
            }
        }
    }

    synchronized boolean sustained(long now, long reserveUs, long durationUs, long selectedBps) {
        if (active == null
                || reserveUs < MIN_START_US
                || totalBytes < MIN_BYTES
                || now < lastMs
                || now - lastMs > MAX_GAP_MS) return false;
        double mediaBps = selectedBps;
        if (fileLength > 0 && durationUs > 0)
            mediaBps = Math.max(mediaBps, fileLength * 8_000_000.0 / durationUs);
        if (mediaBps <= 0) return false;
        // These are bytes consumed by the extractor, which can read more slowly than the
        // connection during codec startup. The real playable second above is the primary signal.
        // Still keep the normal reserve on a consistently weak or newly collapsing transfer.
        if (previousWindowBps <= 0 || lastWindowBps <= 0) return false;
        double weak = mediaBps * (2.0 / 3.0);
        if ((previousWindowBps + (double) lastWindowBps) / 2 < weak
                || lastWindowBps < Math.min(mediaBps, previousWindowBps * 0.6)) return false;
        long partialMs = now - startMs;
        if (partialMs < WINDOW_MS / 2) return true;
        double recent = windowBytes * 8000.0 / partialMs;
        return recent >= Math.min(mediaBps, lastWindowBps * 0.6) && recent >= weak;
    }
}
