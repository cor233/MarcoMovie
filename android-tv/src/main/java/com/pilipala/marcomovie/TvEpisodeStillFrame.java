// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Bitmap;
import android.media.MediaDataSource;
import android.media.MediaMetadataRetriever;
import android.os.Build;

import org.json.JSONObject;

import java.io.IOException;
import java.net.URI;
import java.net.URL;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/** A one-shot, read-only decoder for metadata explicitly attached to the current episode. */
final class TvEpisodeStillFrame {
    // A vendor codec can ignore interruption. Never queue other cards or grow the native thread
    // count.
    private static final ThreadPoolExecutor DECODER =
            new ThreadPoolExecutor(
                    0,
                    1,
                    15,
                    TimeUnit.SECONDS,
                    new SynchronousQueue<>(),
                    r -> {
                        Thread thread = new Thread(r, "tv-episode-still-decoder");
                        thread.setDaemon(true);
                        return thread;
                    });
    private final Context app;
    private final Source source;
    private final TvPreviewRangeFile.Budget budget = new TvPreviewRangeFile.Budget(Cms.USER_AGENT);
    private final FutureTask<Bitmap> work = new FutureTask<>(this::load);

    static final class Source {
        final String address;
        final boolean local;
        final TvSeekStoryboard track;
        final Source fallback;
        final TvHlsFramePreview hls;

        Source(String address, boolean local, TvSeekStoryboard track, Source fallback) {
            this(address, local, track, null, fallback);
        }

        Source(
                String address,
                boolean local,
                TvSeekStoryboard track,
                TvHlsFramePreview hls,
                Source fallback) {
            this.hls = hls;
            this.address = address;
            this.local = local;
            this.track = track;
            this.fallback = fallback;
        }
    }

    static TvEpisodeStillFrame forEpisode(
            MainActivity host, Cms.Site site, Cms.Episode ep, String clipUrl) {
        if (host == null || host.switchingPrivacy) return null;
        Source source = sourceFor(site, ep, clipUrl, host.privateMode);
        return source == null
                ? null
                : new TvEpisodeStillFrame(host.getApplicationContext(), source);
    }

    static Source sourceFor(Cms.Site site, Cms.Episode ep, String clipUrl, boolean privateMode) {
        if (site == null
                || ep == null
                || ep.url == null
                || "live".equals(site.key)
                || restricted(ep.media)
                || restricted(ep.details)) return null;
        String local = TvLocalEpisodeSample.candidate(ep.url);
        if (!local.isEmpty()) return new Source(local, true, null, null);
        // Never resolve a player/plugin or synthesize/forward private media headers for a card.
        if (privateMode
                || site.requiresParser
                || site.isNetdiskSite()
                || "mydrive".equals(site.key)
                || (site.api != null
                        && (site.api.startsWith(com.pilipala.emby.EmbyLibrary.PREFIX)
                                || site.api.startsWith(AlistEngine.PREFIX)))
                || hasCustomHeaders(site.headers)
                || hasCustomHeaders(ep.headers)) return null;
        Source fallback = null;
        if (ep.details != null
                && clipUrl != null
                && !clipUrl.equals(ep.url)
                && clipUrl.equals(ep.details.optString("preview_clip_url"))
                && TvPreviewRangeFile.isPublicFile(clipUrl, null))
            fallback = new Source(clipUrl, false, null, null);
        if (TvPreviewRangeFile.isPublicFile(ep.url, null))
            fallback = new Source(ep.url, false, null, fallback);
        else {
            TvHlsFramePreview hls =
                    TvHlsFramePreview.from(
                            ep.url,
                            java.util.Collections.singletonMap("User-Agent", Cms.USER_AGENT));
            if (hls != null) fallback = new Source(ep.url, false, null, hls, fallback);
        }
        String vtt = ep.details == null ? "" : ep.details.optString("previewVtt");
        if (!vtt.isEmpty()) {
            try {
                URI media = URI.create(ep.url);
                if (media.getRawQuery() == null && media.getRawFragment() == null) {
                    TvSeekStoryboard track = TvSeekStoryboard.from(ep.url, vtt);
                    if (track != null) return new Source(ep.url, false, track, fallback);
                }
            } catch (IllegalArgumentException invalid) {
                /* Not a public media URL. */
            }
        }
        return fallback;
    }

    private static boolean restricted(JSONObject obj) {
        if (obj == null) return false;
        JSONObject nested = obj.optJSONObject("media");
        return restrictedFields(obj) || (nested != null && restrictedFields(nested));
    }

    private static boolean restrictedFields(JSONObject obj) {
        return obj.optBoolean("live")
                || obj.optInt("live") != 0
                || obj.optBoolean("is_live")
                || obj.optInt("is_live") != 0
                || obj.optInt("parse") != 0
                || obj.optBoolean("parse")
                || obj.optInt("jx") != 0
                || obj.optBoolean("jx")
                || obj.has("drm")
                || !obj.optString("drmScheme").isEmpty()
                || !obj.optString("drmLicenseUrl").isEmpty()
                || !obj.optString("licenseUrl").isEmpty()
                || hasHeaders(obj, "header")
                || hasHeaders(obj, "headers");
    }

    private static boolean hasHeaders(JSONObject obj, String key) {
        Object headers = obj.opt(key);
        if (headers == null || headers == JSONObject.NULL) return false;
        if (headers instanceof String) {
            String raw = ((String) headers).trim();
            if (raw.isEmpty()) return false;
            try {
                org.json.JSONTokener tokens = new org.json.JSONTokener(raw);
                headers = tokens.nextValue();
                if (tokens.nextClean() != 0) return true;
            } catch (org.json.JSONException invalid) {
                return true;
            }
        }
        if (!(headers instanceof JSONObject)) return true;
        JSONObject map = (JSONObject) headers;
        for (java.util.Iterator<String> keys = map.keys(); keys.hasNext(); ) {
            String name = keys.next();
            if (!defaultUserAgent(name, map.opt(name))) return true;
        }
        return false;
    }

    private static boolean hasCustomHeaders(java.util.Map<String, String> headers) {
        for (java.util.Map.Entry<String, String> header : headers.entrySet())
            if (!defaultUserAgent(header.getKey(), header.getValue())) return true;
        return false;
    }

    private static boolean defaultUserAgent(String name, Object value) {
        return "User-Agent".equalsIgnoreCase(name) && Cms.USER_AGENT.equals(value);
    }

    TvEpisodeStillFrame(Context app, Source source) {
        this.app = app;
        this.source = source;
    }

    /**
     * Call once off the UI thread; even a stalled platform retriever cannot hold the card worker.
     */
    Bitmap read() {
        if (work.isCancelled() || Thread.currentThread().isInterrupted()) return null;
        try {
            DECODER.execute(work);
            return work.get(4, TimeUnit.SECONDS);
        } catch (InterruptedException interrupted) {
            cancel();
            Thread.currentThread().interrupt();
        } catch (TimeoutException
                | RejectedExecutionException
                | ExecutionException
                | CancellationException ignored) {
            cancel();
        }
        return null;
    }

    void cancel() {
        budget.cancel();
        work.cancel(true);
    }

    static long sampleMs(long duration) {
        return duration <= 0 ? -1 : Math.min(45000L, duration / 12);
    }

    private Bitmap load() {
        for (Source item = source; item != null && budget.active(); item = item.fallback) {
            try {
                Bitmap frame = decode(item);
                if (frame != null) return compact(frame);
            } catch (Exception | LinkageError unavailable) {
                // The declared source was unusable. Any fallback shares this request's
                // budget/deadline.
            }
        }
        return null;
    }

    private Bitmap decode(Source source) throws Exception {
        if (source.track != null) {
            List<TvSeekStoryboard.Cue> cues = source.track.load(budget);
            if (cues.isEmpty() || !budget.active()) return null;
            source.track.install(cues);
            int cue = source.track.find((int) sampleMs(cues.get(cues.size() - 1).end));
            return TvStoryboardImage.decode(source.track, cues.get(Math.max(0, cue)), budget);
        }
        if (source.hls != null) return source.hls.frame(-1, budget);
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        MediaDataSource data = null;
        try {
            if (source.local) TvLocalEpisodeSample.setSource(app, source.address, retriever);
            else {
                TvPreviewRangeFile file = new TvPreviewRangeFile(new URL(source.address), budget);
                data =
                        new MediaDataSource() {
                            @Override
                            public synchronized int readAt(long p, byte[] b, int off, int n)
                                    throws IOException {
                                return file.read(p, b, off, n);
                            }

                            @Override
                            public synchronized long getSize() throws IOException {
                                return file.size();
                            }

                            @Override
                            public synchronized void close() {
                                file.close();
                            }
                        };
                retriever.setDataSource(data);
            }
            if (!budget.active()
                    || !"yes"
                            .equalsIgnoreCase(
                                    retriever.extractMetadata(
                                            MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO)))
                return null;
            int w =
                    Integer.parseInt(
                            retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH));
            int h =
                    Integer.parseInt(
                            retriever.extractMetadata(
                                    MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT));
            long ms =
                    sampleMs(
                            Long.parseLong(
                                    retriever.extractMetadata(
                                            MediaMetadataRetriever.METADATA_KEY_DURATION)));
            if (ms < 0 || w <= 0 || h <= 0) return null;
            Bitmap frame;
            if (Build.VERSION.SDK_INT >= 27) {
                frame =
                        retriever.getScaledFrameAtTime(
                                ms * 1000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 320, 180);
            } else {
                if ((long) w * h > 1920L * 1080) return null;
                frame =
                        retriever.getFrameAtTime(
                                ms * 1000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
            }
            return frame;
        } finally {
            try {
                retriever.release();
            } finally {
                if (data != null) data.close();
            }
        }
    }

    private Bitmap compact(Bitmap frame) {
        if (work.isCancelled()) {
            frame.recycle();
            return null;
        }
        float scale = Math.min(1f, Math.min(320f / frame.getWidth(), 180f / frame.getHeight()));
        if (scale >= 1) return frame;
        Bitmap compact =
                Bitmap.createScaledBitmap(
                        frame,
                        Math.max(1, Math.round(frame.getWidth() * scale)),
                        Math.max(1, Math.round(frame.getHeight() * scale)),
                        true);
        if (compact != frame) frame.recycle();
        return compact;
    }
}
