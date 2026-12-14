package com.pilipala.marcomovie;

/** Playback input decisions that do not depend on the Android view hierarchy. */
final class TvLiveInputPolicy {
    static final long STEP_SETTLE_MS = 400L;
    static final long STEP_REPEAT_MS = 120L;
    static final long STEP_RELEASE_TIMEOUT_MS = 1500L;

    static boolean acceptsNumber(boolean currentSession, boolean livePlayback,
            boolean dialogOpen, boolean drawerShowing) {
        return currentSession && livePlayback && !dialogOpen && !drawerShowing;
    }

    static boolean modalOwnsPress(long presentedAt, long downTime) {
        return downTime >= presentedAt;
    }

    static boolean hidesBannerOnBack(boolean visible, boolean connecting, boolean buffering) {
        return visible && !connecting && !buffering;
    }

    static final class Step {
        private int heldKey;
        private long lastStepAt;

        long press(int key, boolean repeated, long now) {
            if (repeated && (heldKey != key || now - lastStepAt < STEP_REPEAT_MS)) return 0L;
            heldKey = key;
            lastStepAt = now;
            return STEP_RELEASE_TIMEOUT_MS;
        }

        boolean release(int key) {
            if (heldKey != key) return false;
            reset();
            return true;
        }

        void reset() {
            heldKey = 0;
        }
    }

    static final class Digits {
        private String value = "";

        void append(int digit, int channelCount) {
            if (value.length() >= Integer.toString(Math.max(1, channelCount)).length()) clear();
            value += digit;
        }

        String value() {
            return value;
        }

        int index(int channelCount) {
            try {
                int number = Integer.parseInt(value);
                return number > 0 && number <= channelCount ? number - 1 : -1;
            } catch (NumberFormatException ignored) {
                return -1;
            }
        }

        void clear() {
            value = "";
        }
    }

    static final class Buffering {
        enum Notice { NONE, CHIP, BANNER }

        private boolean active;
        private static final long REPEAT_WINDOW_MS = 60_000L;
        private long lastIncident = -1L;

        Notice update(boolean buffering, boolean connecting, long now) {
            if (active == buffering) return Notice.NONE;
            active = buffering;
            if (!active || connecting) return Notice.NONE;
            boolean repeated = lastIncident >= 0L && now - lastIncident <= REPEAT_WINDOW_MS;
            lastIncident = now;
            return repeated ? Notice.BANNER : Notice.CHIP;
        }

        boolean active() {
            return active;
        }

        void reset() {
            active = false;
            lastIncident = -1L;
        }
    }
}
