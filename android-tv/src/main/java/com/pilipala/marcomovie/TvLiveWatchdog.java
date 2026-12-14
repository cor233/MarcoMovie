package com.pilipala.marcomovie;

import android.os.SystemClock;

/** One watchdog per player build. Generation checks make callbacks from the old player inert. */
final class TvLiveWatchdog {
    private final LiveRecoveryClock clock = new LiveRecoveryClock();
    private final MainActivity a;
    private final int ticket;
    private final long playbackId;
    private final Cms.Site site;
    private final Cms.Video video;
    private final Cms.Episode episode;
    private final Runnable startupTimeout = () -> fail("直播线路起播超时");
    private final Runnable bufferTimeout = this::bufferExpired;
    private final Runnable stableTimeout = this::clearReconnectAfterStablePlayback;
    private String deferredFailure;
    private boolean finished;

    TvLiveWatchdog(MainActivity a, int ticket, long playbackId, Cms.Site site,
            Cms.Video video, Cms.Episode episode) {
        this.a = a;
        this.ticket = ticket;
        this.playbackId = playbackId;
        this.site = site;
        this.video = video;
        this.episode = episode;
    }

    void start() {
        long now = SystemClock.elapsedRealtime();
        long elapsed = Math.max(0L, now - episode.media.optLong("_liveResolveStarted", now));
        episode.media.remove("_liveResolveStarted");
        clock.start(now, Math.max(0L, LiveQualityPolicy.liveStartupTimeout(episode.media) - elapsed));
        rearm(now);
    }

    void ready() {
        if (!isCurrent()) return;
        long now = SystemClock.elapsedRealtime();
        clock.ready(now);
        rearm(now);
    }

    void buffering(boolean active) {
        if (!isCurrent()) return;
        long now = SystemClock.elapsedRealtime();
        if (clock.buffering(active, now)) rearm(now);
    }

    void playIntent(boolean wantsPlayback) {
        if (!isCurrent()) return;
        long now = SystemClock.elapsedRealtime();
        if (!clock.playIntent(wantsPlayback, now)) return;
        if (wantsPlayback && deferredFailure != null) {
            fail(deferredFailure);
            return;
        }
        rearm(now);
    }

    private void rearm(long now) {
        cancelTimers();
        arm(startupTimeout, clock.startupDelay(now));
        arm(bufferTimeout, clock.bufferDelay(now));
        if (episode.media.optBoolean("_liveReconnected")) arm(stableTimeout, clock.stableDelay(now));
    }

    private void arm(Runnable timer, long delay) {
        if (delay >= 0L) a.ui.postDelayed(timer, delay);
    }

    void stop() {
        finished = true;
        cancelTimers();
    }

    private void cancelTimers() {
        a.ui.removeCallbacks(startupTimeout);
        a.ui.removeCallbacks(bufferTimeout);
        a.ui.removeCallbacks(stableTimeout);
    }

    void fail(String reason) {
        if (!isCurrent()) return;
        if (!clock.playing()) {
            deferredFailure = reason;
            return;
        }
        stop();
        if (!PlaybackController.tryAdvanceQualityOrLiveStream(a, ticket, site, video, episode)) {
            PlaybackController.showLivePlaybackFailure(a, reason);
        }
    }

    boolean isCurrent() {
        return !finished && ticket == a.generation && playbackId == a.playbackSessionId
                && a.current != null && a.current.player && !a.isFinishing() && !a.isDestroyed();
    }

    private void bufferExpired() {
        if (!isCurrent() || clock.bufferDelay(SystemClock.elapsedRealtime()) != 0L) return;
        if (episode.media.optBoolean("_liveReconnected")) {
            fail("重连后仍无法播放");
            return;
        }
        try {
            episode.media.put("_liveReconnected", true);
        } catch (org.json.JSONException malformed) {
            fail("直播线路无响应");
            return;
        }
        stop();
        if (a.liveOsd != null) {
            a.liveOsd.status("线路无响应，正在重连…");
            a.liveOsd.starting(a.liveSession.index);
        }
        PlaybackController.reconnectTvLiveLine(a, site, video, episode);
    }

    private void clearReconnectAfterStablePlayback() {
        if (isCurrent() && clock.stableDelay(SystemClock.elapsedRealtime()) == 0L) {
            episode.media.remove("_liveReconnected");
        }
    }
}
