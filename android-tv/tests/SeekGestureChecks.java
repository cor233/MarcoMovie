package com.pilipala.marcomovie;

public final class SeekGestureChecks {
    static int checks;

    static void check(boolean value, String name) {
        if (!value) throw new AssertionError(name);
        checks++;
        System.out.println("PASS " + name);
    }

    static void movingFrameChecks(int direction) {
        SeekGesture remote = new SeekGesture();
        remote.begin(direction, 3600000, 7200000, 0);
        check(
                remote.frameReadPosition(200, 420) == remote.target
                        && !remote.nearFrame(remote.target, 200),
                "a tap reads its exact target, direction " + direction);
        int visible = 0;
        for (int dispatch = 800; dispatch <= 14000; dispatch += 700) {
            remote.advance(dispatch);
            int oldTarget = remote.target;
            int sample = (remote.frameReadPosition(dispatch, 420) / 5000) * 5000;
            if (remote.target != oldTarget) throw new AssertionError("read moved the cursor");
            // A 420 ms worker return lands between two of the real 100 ms cursor pulses.
            remote.advance(dispatch + 400);
            if (remote.nearFrame(sample, dispatch + 420)) visible++;
            if (dispatch > 7500 && remote.nearFrame(oldTarget, dispatch + 420))
                throw new AssertionError("remote would show a sample about 100 seconds away");
        }
        check(
                visible == 19,
                "moving cursor can show samples before the end of a long film, direction "
                        + direction);
        remote.cancel();
        check(
                !remote.nearFrame(remote.target, 15000),
                "cancel rejects pending nearby samples, direction " + direction);
    }

    public static void main(String[] args) {
        TvSeekCommitWindow window = new TvSeekCommitWindow();
        window.open(100, false, false);
        check(
                window.reserve(true, 101)
                        && !window.reserve(true, 102)
                        && window.reserve(false, 103)
                        && !window.reserve(false, 104),
                "Committed point allows only one index and one frame read");
        check(
                !window.expired(2599)
                        && window.drew(2599)
                        && window.expiresAt() == 3100
                        && !window.drew(2600),
                "A late committed draw is readable with a three-second hard stop");
        window.open(200, true, true);
        check(
                !window.reserve(true, 201) && !window.reserve(false, 202),
                "Reuse an already running exact index or frame");
        check(
                !window.expired(2699) && window.expired(2700) && !window.drew(2700),
                "No new frame can appear after the 2.5s acquisition deadline");
        window.open(300, false, false);
        check(
                window.drew(310) && window.expiresAt() == 1160,
                "An immediately available committed frame holds briefly");
        window.clear();
        check(
                !window.active() && !window.drew(1100),
                "Cancellation invalidates all committed display deadlines");
        movingFrameChecks(1);
        movingFrameChecks(-1);
        for (int direction : new int[] {1, -1}) {
            SeekGesture hls = new SeekGesture();
            hls.begin(direction, direction == 1 ? 56000 : 574000, 634584, 0);
            int reads = 0;
            long estimate = 1800;
            int dispatch = 1000;
            for (int cost : new int[] {1871, 1656}) {
                hls.advance(dispatch);
                int key = hls.frameReadPosition(dispatch, estimate + 60) / 10000 * 10000;
                int firstPulse = ((dispatch + cost + 99) / 100) * 100;
                boolean inRange = false;
                for (int pulse = firstPulse; pulse <= firstPulse + 400; pulse += 100) {
                    hls.advance(pulse);
                    if (hls.nearFrame(key, pulse)) {
                        inRange = true;
                        break;
                    }
                }
                if (inRange) reads++;
                estimate = cost;
                dispatch += cost + 100;
            }
            check(
                    reads == 2,
                    "Both measured 1.87s/1.66s HLS decodes reach the cursor with truthful 10s segment labels, direction "
                            + direction);
        }
        SeekGesture s = new SeekGesture();
        s.begin(1, 120000, 3600000, 1000);
        s.advance(1100);
        check(s.target == 135000, "single right tap adds exactly 15 seconds");
        s.begin(-1, 120000, 3600000, 1000);
        s.advance(1499);
        check(
                s.target == 105000,
                "single left tap subtracts exactly 15 seconds without early repeat");
        s.begin(1, 0, 3600000, 0);
        s.advance(1000);
        check(s.target == 33750, "holding starts a linear speed ramp after half-second threshold");
        s.advance(3000);
        check(
                s.target == 183750,
                "held seek integrates the increasing speed through three seconds");
        s.advance(4000);
        check(s.target == 303750, "four-second hold previews five minutes into a long video");
        check(s.accelerated(4000), "accelerated state exposed for feedback");
        SeekGesture frequent = new SeekGesture();
        frequent.begin(1, 0, 3600000, 0);
        for (int t = 100; t <= 4000; t += 100) frequent.advance(t);
        check(
                frequent.target == s.target,
                "speed independent of callback and remote repeat frequency");
        SeekGesture irregular = new SeekGesture();
        irregular.begin(1, 0, 3600000, 0);
        for (int t = 17; t < 4000; t += 17) irregular.advance(t);
        irregular.advance(4000);
        check(
                irregular.target == s.target,
                "irregular callback timing does not accumulate rounding drift");
        check(
                s.speed(1500) == 60 && s.speed(2500) == 90 && s.speed(3500) == 120,
                "speed grows linearly by thirty playback seconds per second held");
        check(
                s.speed(7500) == 240 && s.speed(20000) == 240,
                "maximum seek speed is capped to preserve control");
        s.advance(10000);
        check(s.target == 1560000, "capped ramp integrates correctly after reaching maximum speed");
        s.begin(-1, 600000, 3600000, 0);
        s.advance(4000);
        check(s.target == 296250, "rewind has symmetric acceleration");
        s.begin(-1, 10000, 3600000, 0);
        s.advance(10000);
        check(s.target == 0, "rewind clamps at beginning");
        s.begin(1, 3595000, 3600000, 0);
        s.advance(10000);
        check(s.target == 3600000, "forward clamps at duration");
        s.begin(1, 0, 0, 0);
        check(!s.active, "unknown duration does not start seeking");
        s.begin(1, 120000, 3600000, 0);
        s.advance(1000);
        int position = s.target;
        s.cancel();
        s.advance(4000);
        check(!s.active && s.target == position, "cancel stops future advancement");
        s.begin(1, 100000, 3600000, 0);
        s.advance(1500);
        position = s.target;
        s.begin(-1, position, 3600000, 1500);
        check(
                s.target == position - 15000 && !s.accelerated(1500),
                "direction change resets acceleration at preview position");
        s.begin(1, Integer.MAX_VALUE - 1000, Integer.MAX_VALUE, 0);
        s.advance(10000);
        check(s.target == Integer.MAX_VALUE, "long-duration arithmetic cannot overflow");
        check(
                SeekGesture.classifyDrag(4f, 3f, 200f, 1000f, 12f) == SeekGesture.MODE_NONE,
                "micro movement below touch slop does not start drag");
        check(
                SeekGesture.classifyDrag(120f, 20f, 200f, 1000f, 12f) == SeekGesture.MODE_SEEK,
                "horizontal swipe classifies as seek");
        check(
                SeekGesture.classifyDrag(10f, -90f, 250f, 1000f, 12f)
                        == SeekGesture.MODE_BRIGHTNESS,
                "left-side vertical swipe classifies as brightness");
        check(
                SeekGesture.classifyDrag(10f, -90f, 750f, 1000f, 12f) == SeekGesture.MODE_VOLUME,
                "right-side vertical swipe classifies as volume");
        check(
                SeekGesture.dragSeekTarget(60000, 600000, 250f, 1000f) == 90000
                        && SeekGesture.dragSeekTarget(60000, 600000, -1000f, 1000f) == 0,
                "touch seek target scales by swipe fraction and clamps to [0, duration]");
        check(
                SeekGesture.linearSeekSpeedMultiplier(2000f, 1000f)
                                > SeekGesture.linearSeekSpeedMultiplier(500f, 1000f)
                        && SeekGesture.stepLinearSeekTarget(60000, 600000, 100f, 2000f, 1000f)
                                > SeekGesture.stepLinearSeekTarget(
                                        60000, 600000, 100f, 500f, 1000f),
                "touch seek speed scales linearly with horizontal swipe velocity");
        check(
                Math.abs(SeekGesture.dragVerticalLevel(0.5f, -325f, 1000f) - 1.0f) < 0.001f
                        && SeekGesture.dragVerticalLevel(0.2f, 500f, 1000f) == 0f,
                "vertical swipe level adjusts and clamps to [0, 1]");
        System.out.println("OK " + checks + " seek gesture checks");
    }
}
