package com.pilipala.marcomovie;

import android.app.ActivityManager;
import android.content.Context;
import android.media.MediaCodecList;
import android.os.Build;
import android.os.SystemClock;
import java.util.concurrent.atomic.AtomicBoolean;

/** The first codec-list lookup on Android 9 builds a process-wide platform table. */
final class TvPlatformCodecList {
    private static final AtomicBoolean started = new AtomicBoolean();

    private TvPlatformCodecList() {}

    static void onPlatformListUsed() {
        started.set(true);
    }

    static void onForegroundVodSelected(Context context) {
        if (Build.VERSION.SDK_INT != 28 || !started.compareAndSet(false, true)) return;
        try {
            Context application = context.getApplicationContext();
            Thread worker =
                    new Thread(() -> readPlatformList(application), "tv-requested-codec-list");
            worker.setDaemon(true);
            worker.start();
        } catch (RuntimeException | OutOfMemoryError ignored) {
            // A saturated process can continue preparing playback on its existing threads.
        }
    }

    private static void readPlatformList(Context application) {
        try {
            ActivityManager am =
                    (ActivityManager) application.getSystemService(Context.ACTIVITY_SERVICE);
            if (am == null || am.isLowRamDevice() || am.getMemoryClass() <= 128) return;
            ActivityManager.MemoryInfo memory = new ActivityManager.MemoryInfo();
            am.getMemoryInfo(memory);
            Runtime heap = Runtime.getRuntime();
            long freeHeap = heap.maxMemory() - (heap.totalMemory() - heap.freeMemory());
            if (!hasMemoryHeadroom(memory.lowMemory, memory.availMem, memory.threshold, freeHeap))
                return;
            long before = SystemClock.elapsedRealtime();
            // Android 9 initializes its regular and all-codec arrays under the same framework lock.
            int count = new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos().length;
            AppLog.i(
                    "TvCodecList",
                    "Platform codec table ready in "
                            + (SystemClock.elapsedRealtime() - before)
                            + " ms ("
                            + count
                            + " entries)");
        } catch (RuntimeException | LinkageError | OutOfMemoryError ignored) {
            // Media3 can perform its usual lookup on demand.
        }
    }

    static boolean hasMemoryHeadroom(
            boolean lowMemory, long available, long threshold, long freeHeap) {
        return !lowMemory && available > threshold && freeHeap >= 32L * 1024 * 1024;
    }
}
