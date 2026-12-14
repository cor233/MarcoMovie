package com.pilipala.marcomovie;

import android.os.SystemClock;
import android.util.Log;
import java.net.SocketTimeoutException;

/** Debug-only, bounded counters for one overlay. Never emit URLs or exception text. */
final class TvSeekPerf {
    enum Event {
        CREATED,
        REQUEST,
        COMMIT,
        COMMIT_DRAW,
        INDEX,
        SEGMENT,
        FAILURE,
        DECODED,
        DROPPED,
        BOUND,
        SHOWN
    }

    private static final String TAG = "MarcoSeekPerf";
    private final int[] counts = new int[Event.values().length];
    private final String kind;
    private final boolean enabled = Log.isLoggable(TAG, Log.DEBUG);

    TvSeekPerf(String kind) {
        this.kind = kind;
    }

    static void rejected(String reason) {
        if (Log.isLoggable(TAG, Log.DEBUG)) Log.d(TAG, "event=CREATED reason=" + reason);
    }

    synchronized void report(
            Event event,
            String code,
            int position,
            int reference,
            long started,
            int width,
            int height) {
        if (!enabled) return;
        int limit = event == Event.FAILURE || event == Event.DROPPED ? 5 : 2;
        if (counts[event.ordinal()] >= limit) return;
        counts[event.ordinal()]++;
        long elapsed = started <= 0 ? 0 : SystemClock.uptimeMillis() - started;
        Log.d(
                TAG,
                "event="
                        + event
                        + " source="
                        + kind
                        + " reason="
                        + code
                        + " positionMs="
                        + position
                        + " referenceMs="
                        + reference
                        + " elapsedMs="
                        + elapsed
                        + " width="
                        + width
                        + " height="
                        + height);
    }

    static boolean isTransient(Throwable error) {
        return error instanceof SocketTimeoutException
                || "Preview deadline".equals(error.getMessage());
    }

    static String failure(Throwable error) {
        if (error instanceof TvSeekStoryboard.HttpFailure)
            return "http_" + ((TvSeekStoryboard.HttpFailure) error).status;
        if (error instanceof SocketTimeoutException) return "network_timeout";
        if (error instanceof javax.net.ssl.SSLException) return "tls";
        if (error instanceof java.net.UnknownHostException) return "dns";
        if (error instanceof java.net.ConnectException) return "connect";
        // Map only first-party, constant reasons. OS and server messages may contain sensitive
        // URLs.
        String message = error.getMessage();
        if (message == null) return "unavailable";
        switch (message) {
            case "Preview cancelled":
                return "cancelled";
            case "Preview budget exhausted":
                return "byte_budget";
            case "Preview limit":
            case "Preview deadline":
                return "read_limit";
            case "Invalid preview range":
                return "range";
            case "Preview too large":
                return "size_or_encoding";
            case "Incomplete preview":
                return "short_response";
            case "Unsupported HLS timeline":
                return "unsupported_hls";
            case "Incomplete or live HLS playlist":
            case "No VOD media playlist":
                return "missing_vod_or_variant";
            case "Invalid HLS":
            case "Invalid HLS variant":
            case "Invalid HLS duration":
            case "Invalid HLS segments":
                return "invalid_index";
            case "HLS segment format":
                return "ts_sync";
            case "Preview decoder source":
                return "decoder_source";
            case "Preview decoder frame":
                return "decoder_frame";
            default:
                return "unavailable";
        }
    }
}
