package com.pilipala.marcomovie;

/** Monotonic deadlines for one playback generation. A negative delay means disarmed. */
final class LiveRecoveryClock {
    static final long BUFFER_LIMIT_MS = 12_000L;
    static final long STABLE_LIMIT_MS = 30_000L;
    private long startupRemaining;
    private long startupUntil = -1L;
    private long bufferingSince = -1L;
    private long stableSince = -1L;
    private boolean ready;
    private boolean buffering;
    private boolean playing = true;

    void start(long now, long startupBudget) {
        startupRemaining = startupBudget;
        if (playing) startupUntil = now + startupBudget;
    }

    void ready(long now) {
        if (ready) return;
        ready = true;
        startupUntil = -1L;
        updatePlaybackDeadlines(now);
    }

    boolean buffering(boolean next, long now) {
        if (buffering == next) return false;
        buffering = next;
        updatePlaybackDeadlines(now);
        return true;
    }

    boolean playIntent(boolean next, long now) {
        if (playing == next) return false;
        playing = next;
        if (!ready) {
            if (playing) startupUntil = now + startupRemaining;
            else if (startupUntil >= 0L) {
                startupRemaining = Math.max(0L, startupUntil - now);
                startupUntil = -1L;
            }
        }
        updatePlaybackDeadlines(now);
        return true;
    }

    boolean playing() {
        return playing;
    }

    private void updatePlaybackDeadlines(long now) {
        // Separate incidents and pauses require a fresh uninterrupted window.
        bufferingSince = playing && buffering ? now : -1L;
        stableSince = playing && ready && !buffering ? now : -1L;
    }

    long startupDelay(long now) {
        return delay(startupUntil, now);
    }

    long bufferDelay(long now) {
        return delay(bufferingSince < 0L ? -1L : bufferingSince + BUFFER_LIMIT_MS, now);
    }

    long stableDelay(long now) {
        return delay(stableSince < 0L ? -1L : stableSince + STABLE_LIMIT_MS, now);
    }

    private static long delay(long deadline, long now) {
        return deadline < 0L ? -1L : Math.max(0L, deadline - now);
    }
}
