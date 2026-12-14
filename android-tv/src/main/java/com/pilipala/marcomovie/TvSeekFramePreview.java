// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaDataSource;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.LruCache;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.IOException;
import java.net.URL;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** One playback session. Only this passive overlay and its worker read preview frames. */
final class TvSeekFramePreview {
    private static final ExecutorService WORKER =
            Executors.newSingleThreadExecutor(
                    r -> {
                        Thread t = new Thread(r, "tv-preview-frame");
                        t.setDaemon(true);
                        return t;
                    });
    private final Context app;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final FrameLayout layer;
    private final TvSeekPreviewAnchor anchor;
    private final String address;
    private final boolean network;
    private final Map<String, String> playbackHeaders;
    private final TvSeekStoryboard storyboard;
    private final TvHlsFramePreview hls;
    private final TvSeekPerf perf;
    private final TvSeekCommitWindow commit = new TvSeekCommitWindow();
    private final Runnable expireCommit = this::endCommit;
    private int readingKey = -1, readingGesture;
    private boolean readingIndex;
    private volatile boolean transientFailure;
    private final int width, height;
    private final LruCache<Integer, Bitmap> cache = new LruCache<>(12);
    private final Runnable dispatch = this::startLatest;
    private final android.util.SparseBooleanArray missing = new android.util.SparseBooleanArray();
    private LinearLayout panel;
    private ImageView image;
    private TextView caption;
    private boolean closed, busy;
    private int wanted = -1, shown = -1, lastReady = -1, target, duration;
    private long nextRead, retryAfter, readMs;
    private SeekGesture remoteGesture;
    private volatile int gesture;
    private TvPreviewRangeFile.Budget budget;

    static TvSeekFramePreview create(
            MainActivity host, Cms.Site site, Cms.Episode episode, TvSeekPreviewAnchor anchor) {
        if (host == null
                || host.playbackLayer == null
                || host.switchingPrivacy
                || !host.isTvDevice()
                || episode == null
                || episode.media == null
                || site == null) {
            TvSeekPerf.rejected("no_session");
            return null;
        }
        if ("live".equals(site.key)
                || episode.media.optBoolean("live")
                || episode.media.has("drm")
                || !episode.media.optString("drmLicenseUrl").isEmpty()
                || !episode.media.optString("drmScheme").isEmpty()) {
            TvSeekPerf.rejected("live_or_protected");
            return null;
        }
        String address = episode.url;
        if (address == null || address.isEmpty()) {
            TvSeekPerf.rejected("no_media");
            return null;
        }
        Uri uri = Uri.parse(address);
        boolean local =
                "file".equalsIgnoreCase(uri.getScheme())
                        || "content".equalsIgnoreCase(uri.getScheme())
                        || (uri.getScheme() == null && address.startsWith("/"));
        if (host.privateMode && !local) {
            TvSeekPerf.rejected("private_network");
            return null;
        }
        String vtt = "";
        org.json.JSONArray qualities = episode.media.optJSONArray("qualities");
        if (qualities == null || qualities.length() <= 1) {
            vtt = episode.media.optString("previewVtt", "");
            if (vtt.isEmpty() && episode.media.optJSONObject("media") != null)
                vtt = episode.media.optJSONObject("media").optString("previewVtt", "");
        } else {
            org.json.JSONObject q = qualities.optJSONObject(episode.media.optInt("_qualityIdx", 0));
            if (q != null && address.equals(q.optString("url")))
                vtt = q.optString("previewVtt", "");
        }
        if (vtt.isEmpty()
                && episode.details != null
                && address.equals(episode.details.optString("url", ""))) {
            vtt = episode.details.optString("previewVtt", "");
        }
        Cms.Episode selected = host.activeEpisode;
        if (vtt.isEmpty()
                && selected != null
                && address.equals(selected.url)
                && selected.details != null) {
            vtt = selected.details.optString("previewVtt", "");
        }
        TvSeekStoryboard track = TvSeekStoryboard.from(address, vtt);
        TvHlsFramePreview hls = null;
        Map<String, String> headers = java.util.Collections.emptyMap();
        if (!local && track == null) {
            headers = Cms.inheritedHeaders(site.api, address, site.headers);
            Cms.mergeHeaders(headers, episode.headers);
            hls = TvHlsFramePreview.from(address, headers);
            if (hls == null && !TvPreviewRangeFile.isPlaybackFile(address)) {
                TvSeekPerf.rejected("media_policy");
                return null;
            }
        }
        return new TvSeekFramePreview(host, address, !local, track, hls, headers, anchor);
    }

    private TvSeekFramePreview(
            MainActivity host,
            String address,
            boolean network,
            TvSeekStoryboard track,
            TvHlsFramePreview hls,
            Map<String, String> playbackHeaders,
            TvSeekPreviewAnchor anchor) {
        this.app = host.getApplicationContext();
        this.layer = host.playbackLayer;
        this.anchor = anchor;
        this.address = address;
        this.network = network;
        this.playbackHeaders = playbackHeaders;
        this.storyboard = track;
        this.hls = hls;
        perf =
                new TvSeekPerf(
                        track != null ? "vtt" : hls != null ? "hls" : network ? "mp4" : "local");
        // HLS reads include a segment fetch and a cold TS decoder, unlike progressive Range reads.
        readMs = hls != null ? 1800 : network ? 400 : 100;
        width = PlayerChrome.vp(host, 192);
        height = PlayerChrome.vp(host, 108);
        perf.report(TvSeekPerf.Event.CREATED, "eligible", 0, 0, 0L, width, height);
    }

    void request(int positionMs, int durationMs) {
        endCommit();
        remoteGesture = null;
        update(positionMs, durationMs);
    }

    void requestRemote(SeekGesture remote) {
        endCommit();
        remoteGesture = remote;
        update(remote.target, remote.duration);
    }

    void settle(int positionMs, int durationMs) {
        if (closed || durationMs <= 0 || budget == null) {
            anchor.end();
            cancel();
            return;
        }
        long now = SystemClock.uptimeMillis();
        remoteGesture = null;
        duration = durationMs;
        int point = Math.max(0, Math.min(positionMs, durationMs - 1));
        boolean sameRead = busy && readingGesture == gesture;
        commit.open(
                now,
                sameRead && readingIndex,
                sameRead && !readingIndex && readingKey == keyAt(point));
        if (transientFailure) retryAfter = 0;
        nextRead = now;
        ui.removeCallbacks(dispatch);
        anchor.update(positionMs, durationMs);
        perf.report(TvSeekPerf.Event.COMMIT, "remote_release", point, durationMs, 0L, 0, 0);
        ui.postAtTime(expireCommit, commit.expiresAt());
        update(point, durationMs);
        if (shown >= 0) panel.postInvalidateOnAnimation();
    }

    boolean holdingCommit() {
        return commit.active();
    }

    void endCommit() {
        if (!commit.active()) return;
        anchor.end();
        cancel();
    }

    private int keyAt(int time) {
        if (storyboard != null) return storyboard.ready() ? storyboard.find(time) : time;
        if (hls != null) return hls.ready() ? hls.startAt(time, duration) : time;
        int bucketMs = network ? 5000 : 2000;
        return (time / bucketMs) * bucketMs;
    }

    private int sampleTime(int key) {
        return storyboard == null ? key : storyboard.cue(key).start;
    }

    private boolean near(int key, long now) {
        return key >= 0 && remoteGesture != null && remoteGesture.nearFrame(sampleTime(key), now);
    }

    private void update(int positionMs, int durationMs) {
        if (closed || durationMs <= 0) return;
        if (commit.expired(SystemClock.uptimeMillis())) {
            endCommit();
            return;
        }
        duration = durationMs;
        target = Math.max(0, Math.min(positionMs, durationMs - 1));
        wanted = keyAt(target);
        if (budget == null) {
            budget = new TvPreviewRangeFile.Budget(hls == null ? null : hls.userAgent, hls != null);
            ensurePanel();
            anchor.preparePicture(panel);
            perf.report(
                    TvSeekPerf.Event.REQUEST,
                    remoteGesture == null ? "touch" : "remote",
                    target,
                    duration,
                    0L,
                    0,
                    0);
        }
        if (wanted < 0) {
            if (hls != null && hls.ready()) {
                boolean mismatch = !hls.matchesDuration(duration);
                perf.report(
                        TvSeekPerf.Event.FAILURE,
                        mismatch ? "duration_mismatch" : "segment_gap",
                        target,
                        mismatch ? hls.durationMs() : duration,
                        0L,
                        0,
                        0);
            } else if (storyboard != null) {
                perf.report(TvSeekPerf.Event.FAILURE, "cue_gap", target, duration, 0L, 0, 0);
            }
            hide();
            return;
        }
        Bitmap hit = cache.get(wanted);
        if (hit != null) {
            if (!commit.active()
                    || Math.abs((long) sampleTime(wanted) - target) <= SeekGesture.TAP_MS) {
                show(wanted, hit);
            } else {
                hide();
            }
            if (remoteGesture == null || !remoteGesture.accelerated(SystemClock.uptimeMillis()))
                return;
        } else {
            long now = SystemClock.uptimeMillis();
            int closest = near(shown, now) ? shown : -1;
            if (near(lastReady, now)
                    && (closest < 0
                            || Math.abs((long) sampleTime(lastReady) - target)
                                    < Math.abs((long) sampleTime(closest) - target)))
                closest = lastReady;
            Bitmap nearby = closest < 0 ? null : cache.get(closest);
            if (nearby != null) show(closest, nearby);
            else if (shown >= 0) hide();
        }
        if (!busy && !missing.get(wanted) && SystemClock.uptimeMillis() >= retryAfter) {
            // Keep a single pending dispatch. Repeated key pulses replace the target, never queue
            // work.
            ui.removeCallbacks(dispatch);
            long time = SystemClock.uptimeMillis();
            if (nextRead == 0) nextRead = time + (network ? 175 : 32);
            ui.postAtTime(dispatch, Math.max(time, nextRead));
        }
    }

    private void startLatest() {
        if (closed
                || busy
                || wanted < 0
                || budget == null
                || SystemClock.uptimeMillis() < retryAfter) return;
        if (!budget.active()) {
            perf.report(
                    TvSeekPerf.Event.FAILURE,
                    budget.cancelled() ? "cancelled" : "byte_budget",
                    target,
                    duration,
                    0L,
                    0,
                    0);
            return;
        }
        final int token = gesture;
        long now = SystemClock.uptimeMillis();
        // Aim half a remote pulse past decoder completion. The sample still has to match the
        // current cursor before display, including if a fast decoder returns a future segment.
        int requested =
                remoteGesture == null
                        ? target
                        : remoteGesture.frameReadPosition(now, readMs + (hls != null ? 60 : 0));
        int predicted = keyAt(Math.min(requested, duration - 1));
        final int key = predicted < 0 ? wanted : predicted;
        if (cache.get(key) != null || missing.get(key)) return;
        final TvPreviewRangeFile.Budget currentBudget = budget;
        boolean index =
                (storyboard != null && !storyboard.ready()) || (hls != null && !hls.ready());
        if (!commit.reserve(index, now)) return;
        readingKey = key;
        readingGesture = gesture;
        readingIndex = index;
        transientFailure = false;
        busy = true;
        if (index) {
            WORKER.execute(
                    () -> {
                        List<TvSeekStoryboard.Cue> parsed = null;
                        try {
                            if (token == gesture) {
                                if (hls != null) hls.prepare(currentBudget);
                                else parsed = storyboard.load(currentBudget);
                            }
                        } catch (Exception unavailable) {
                            if (token == gesture)
                                transientFailure = TvSeekPerf.isTransient(unavailable);
                            perf.report(
                                    TvSeekPerf.Event.FAILURE,
                                    TvSeekPerf.failure(unavailable),
                                    key,
                                    0,
                                    now,
                                    0,
                                    0);
                        }
                        final List<TvSeekStoryboard.Cue> cues = parsed;
                        ui.post(
                                () -> {
                                    busy = false;
                                    if (closed || wanted < 0) return;
                                    if (token == gesture) {
                                        if (cues == null && !(hls != null && hls.ready())) {
                                            retryAfter = SystemClock.uptimeMillis() + 15000;
                                            return;
                                        }
                                        if (cues != null) storyboard.install(cues);
                                        perf.report(
                                                TvSeekPerf.Event.INDEX,
                                                "ready",
                                                hls == null ? 0 : hls.durationMs(),
                                                duration,
                                                now,
                                                0,
                                                0);
                                        wanted = -1;
                                    }
                                    update(target, duration);
                                });
                    });
            return;
        }
        final long started = now;
        nextRead = now + (network && storyboard == null ? 650 : 130);
        WORKER.execute(
                () -> {
                    Bitmap frame = null;
                    if (token == gesture) frame = extract(key, currentBudget);
                    final Bitmap result = frame;
                    ui.post(
                            () -> {
                                busy = false;
                                if (!closed && token == gesture) {
                                    if (result != null) {
                                        cache.put(key, result);
                                        lastReady = key;
                                        perf.report(
                                                TvSeekPerf.Event.DECODED,
                                                "ready",
                                                sampleTime(key),
                                                target,
                                                started,
                                                result.getWidth(),
                                                result.getHeight());
                                        if (key != wanted && !near(key, SystemClock.uptimeMillis()))
                                            perf.report(
                                                    TvSeekPerf.Event.DROPPED,
                                                    "outside_cursor",
                                                    sampleTime(key),
                                                    target,
                                                    started,
                                                    0,
                                                    0);
                                        readMs =
                                                Math.min(
                                                        3000L,
                                                        SystemClock.uptimeMillis() - started);
                                    } else if (network) {
                                        // One failure must not trigger a request storm on a server
                                        // without Range.
                                        retryAfter =
                                                transientFailure && commit.active() && key != wanted
                                                        ? 0
                                                        : SystemClock.uptimeMillis() + 15000;
                                    } else {
                                        missing.put(key, true);
                                    }
                                } else if (result != null) {
                                    perf.report(
                                            TvSeekPerf.Event.DROPPED,
                                            "gesture_ended",
                                            sampleTime(key),
                                            target,
                                            started,
                                            0,
                                            0);
                                }
                                if (!closed && wanted >= 0) update(target, duration);
                            });
                });
    }

    private Bitmap extract(int position, TvPreviewRangeFile.Budget currentBudget) {
        long started = SystemClock.uptimeMillis();
        if (storyboard != null) {
            Bitmap picture =
                    TvStoryboardImage.decode(storyboard, storyboard.cue(position), currentBudget);
            if (picture == null)
                perf.report(
                        TvSeekPerf.Event.FAILURE,
                        "cue_image",
                        sampleTime(position),
                        0,
                        started,
                        0,
                        0);
            return picture;
        }
        MediaMetadataRetriever retriever = null;
        MediaDataSource remote = null;
        try {
            if (hls != null) return hls.frame(position, currentBudget, perf);
            retriever = new MediaMetadataRetriever();
            if (network) {
                TvPreviewRangeFile file =
                        new TvPreviewRangeFile(new URL(address), currentBudget, playbackHeaders);
                remote =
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
                retriever.setDataSource(remote);
            } else {
                Uri uri = Uri.parse(address);
                if (uri.getScheme() == null) retriever.setDataSource(address);
                else if ("file".equalsIgnoreCase(uri.getScheme()))
                    retriever.setDataSource(uri.getPath());
                else retriever.setDataSource(app, uri);
            }
            Bitmap result = decodeStill(retriever, position * 1000L);
            if (result == null)
                perf.report(TvSeekPerf.Event.FAILURE, "decoder_frame", position, 0, started, 0, 0);
            return result;
        } catch (Exception | OutOfMemoryError unreadable) {
            if (!currentBudget.cancelled()) transientFailure = TvSeekPerf.isTransient(unreadable);
            perf.report(
                    TvSeekPerf.Event.FAILURE,
                    TvSeekPerf.failure(unreadable),
                    position,
                    0,
                    started,
                    0,
                    0);
            return null;
        } finally {
            try {
                if (retriever != null) retriever.release();
            } catch (Exception ignored) {
            }
            if (remote != null)
                try {
                    remote.close();
                } catch (IOException ignored) {
                }
        }
    }

    static Bitmap decodeStill(MediaMetadataRetriever retriever, long micros) {
        if (Build.VERSION.SDK_INT >= 27) {
            return retriever.getScaledFrameAtTime(
                    micros, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 256, 144);
        }
        int w =
                Integer.parseInt(
                        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH));
        int h =
                Integer.parseInt(
                        retriever.extractMetadata(
                                MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT));
        if (w <= 0 || h <= 0 || (long) w * h > 1920L * 1080) return null;
        Bitmap full = retriever.getFrameAtTime(micros, MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
        if (full == null) return null;
        float scale = Math.min(1f, Math.min(256f / full.getWidth(), 144f / full.getHeight()));
        Bitmap small =
                Bitmap.createScaledBitmap(
                        full,
                        Math.max(1, Math.round(full.getWidth() * scale)),
                        Math.max(1, Math.round(full.getHeight() * scale)),
                        true);
        if (small != full) full.recycle();
        return small;
    }

    private void ensurePanel() {
        if (panel == null) {
            Context context = layer.getContext();
            panel =
                    new LinearLayout(context) {
                        private int lastDrawn = -1;

                        @Override
                        protected void dispatchDraw(android.graphics.Canvas canvas) {
                            long now = SystemClock.uptimeMillis();
                            if (commit.expired(now)) return;
                            super.dispatchDraw(canvas);
                            if (shown >= 0 && commit.drew(now)) {
                                perf.report(
                                        TvSeekPerf.Event.COMMIT_DRAW,
                                        "drawn",
                                        sampleTime(shown),
                                        target,
                                        commit.startedAt(),
                                        getWidth(),
                                        getHeight());
                                ui.removeCallbacks(expireCommit);
                                ui.postAtTime(expireCommit, commit.expiresAt());
                            }
                            if (shown >= 0 && shown != lastDrawn) {
                                lastDrawn = shown;
                                perf.report(
                                        TvSeekPerf.Event.SHOWN,
                                        "drawn",
                                        sampleTime(shown),
                                        target,
                                        0L,
                                        getWidth(),
                                        getHeight());
                            }
                        }
                    };
            panel.setTag("tv-seek-frame-preview");
            panel.setOrientation(LinearLayout.VERTICAL);
            panel.setGravity(Gravity.CENTER_HORIZONTAL);
            panel.setImportantForAccessibility(
                    View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
            GradientDrawable background = new GradientDrawable();
            background.setColor(0xEE12151C);
            background.setCornerRadius(Math.max(4, width / 20));
            panel.setBackground(background);
            panel.setClipToOutline(true);
            image = new ImageView(context);
            image.setScaleType(ImageView.ScaleType.FIT_CENTER);
            image.setBackgroundColor(Color.BLACK);
            panel.addView(image, new LinearLayout.LayoutParams(-1, height));
            caption = new TextView(context);
            caption.setGravity(Gravity.CENTER);
            caption.setTextColor(Color.WHITE);
            caption.setTextSize(13);
            caption.setTypeface(Typeface.MONOSPACE);
            caption.setSingleLine();
            caption.setText("00:00");
            panel.addView(caption, new LinearLayout.LayoutParams(-1, -2));
            FrameLayout.LayoutParams lp =
                    new FrameLayout.LayoutParams(width, -2, Gravity.TOP | Gravity.LEFT);
            panel.setVisibility(View.INVISIBLE);
            layer.addView(panel, lp);
        }
    }

    private void show(int key, Bitmap frame) {
        boolean changed = shown != key;
        if (changed) {
            image.setImageBitmap(frame);
            caption.setText(
                    (storyboard == null ? "约 " : "")
                            + PlaybackController.formatTime(sampleTime(key)));
        }
        shown = key;
        String placement = anchor.showPicture(panel);
        if (changed) {
            perf.report(
                    TvSeekPerf.Event.BOUND,
                    placement,
                    sampleTime(key),
                    target,
                    0L,
                    panel.getWidth(),
                    panel.getHeight());
            panel.postInvalidateOnAnimation();
        }
    }

    private void hide() {
        anchor.clearPicture();
        if (panel != null) {
            if (budget == null) panel.setVisibility(View.GONE);
            image.setImageDrawable(null);
        }
        shown = -1;
    }

    void cancel() {
        commit.clear();
        transientFailure = false;
        ui.removeCallbacks(expireCommit);
        gesture++;
        ui.removeCallbacks(dispatch);
        if (budget != null) budget.cancel();
        budget = null;
        wanted = -1;
        lastReady = -1;
        remoteGesture = null;
        nextRead = 0;
        hide();
    }

    void close() {
        if (closed) return;
        closed = true;
        cancel();
        if (panel != null) layer.removeView(panel);
        cache.evictAll();
    }
}
