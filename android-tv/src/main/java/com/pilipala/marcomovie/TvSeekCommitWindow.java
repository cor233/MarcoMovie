package com.pilipala.marcomovie;

/** Read the committed point using the existing gesture's budget. Times are monotonic. */
final class TvSeekCommitWindow {
    private long started = -1, expires;
    private boolean indexStarted, frameStarted, displayed;

    void open(long now, boolean readingIndex, boolean readingExactFrame) {
        started = now;
        expires = now + 2500;
        indexStarted = readingIndex;
        frameStarted = readingExactFrame;
        displayed = false;
    }

    boolean active() {
        return started >= 0;
    }

    boolean expired(long now) {
        return active() && now >= expires;
    }

    long expiresAt() {
        return expires;
    }

    long startedAt() {
        return started;
    }

    boolean reserve(boolean index, long now) {
        if (!active()) return true;
        if (displayed || expired(now) || (index ? indexStarted : frameStarted)) return false;
        if (index) indexStarted = true;
        else frameStarted = true;
        return true;
    }

    boolean drew(long now) {
        if (!active() || displayed || expired(now)) return false;
        displayed = true;
        expires = Math.min(started + 3000, now + 850);
        return true;
    }

    void clear() {
        started = -1;
    }
}
