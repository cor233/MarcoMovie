// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.ComponentCallbacks2;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;
import org.json.JSONObject;

/**
 * Built-in Android TV cache manager supporting automatic scheduled/cap cleanup, configurable disk
 * cache cap with LRU eviction, and one-click / category-level manual cleanup.
 *
 * <p>Stores policy preferences in its own {@code tv_cache_policy} SharedPreferences file so {@link
 * Prefs#KEYS} stays strictly untouched at 46 keys.
 */
final class TvCacheManager {
    static final String PREF_FILE = "tv_cache_policy";
    static final String KEY_AUTO_MODE = "auto_clean_mode";
    static final String KEY_LIMIT_MB = "cache_limit_mb";
    static final String KEY_LAST_CLEAN_MS = "last_auto_clean_ms";
    static final String KEY_LAST_CLEAN_FREED = "last_auto_clean_freed";

    static final int AUTO_OFF = 0;
    static final int AUTO_ON_LIMIT = 1;
    static final int AUTO_ON_START = 2;
    static final int AUTO_EVERY_3_DAYS = 3;
    static final int AUTO_EVERY_7_DAYS = 4;

    static final int DEFAULT_AUTO_MODE = AUTO_ON_LIMIT;
    static final int DEFAULT_LIMIT_MB = 256;

    static final int[] AUTO_MODE_VALUES = {
        AUTO_OFF, AUTO_ON_LIMIT, AUTO_ON_START, AUTO_EVERY_3_DAYS, AUTO_EVERY_7_DAYS
    };
    static final String[] AUTO_MODE_LABELS = {
        "关闭自动清理", "超限时自动清理（推荐）", "每次启动自动清理", "每 3 天自动清理", "每 7 天自动清理"
    };

    static final int[] LIMIT_MB_VALUES = {64, 128, 256, 512, 1024, 0};
    static final String[] LIMIT_MB_LABELS = {
        "64 MB", "128 MB", "256 MB（默认）", "512 MB", "1024 MB", "不限容量"
    };

    static final String CATEGORY_ALL = "all";
    static final String CATEGORY_IMAGES = "images";
    static final String CATEGORY_SNAPSHOTS = "snapshots";
    static final String CATEGORY_MEDIA_TEMP = "media";

    private static final long THREE_DAYS_MS = 3L * 24L * 60L * 60L * 1000L;
    private static final long SEVEN_DAYS_MS = 7L * 24L * 60L * 60L * 1000L;
    private static final double LRU_TRIM_TARGET_RATIO = 0.75d;
    private static final AtomicBoolean STARTUP_CLEAN_RAN = new AtomicBoolean(false);

    static final class CacheReport {
        final long totalBytes;
        final int fileCount;
        final long posterBytes;
        final long artworkBytes;
        final long snapshotBytes;
        final long mediaTempBytes;

        CacheReport(
                long totalBytes,
                int fileCount,
                long posterBytes,
                long artworkBytes,
                long snapshotBytes,
                long mediaTempBytes) {
            this.totalBytes = Math.max(0L, totalBytes);
            this.fileCount = Math.max(0, fileCount);
            this.posterBytes = Math.max(0L, posterBytes);
            this.artworkBytes = Math.max(0L, artworkBytes);
            this.snapshotBytes = Math.max(0L, snapshotBytes);
            this.mediaTempBytes = Math.max(0L, mediaTempBytes);
        }

        JSONObject toJson() {
            JSONObject o = new JSONObject();
            try {
                o.put("totalBytes", totalBytes);
                o.put("totalLabel", formatBytes(totalBytes));
                o.put("fileCount", fileCount);
                o.put("posterBytes", posterBytes);
                o.put("posterLabel", formatBytes(posterBytes));
                o.put("artworkBytes", artworkBytes);
                o.put("artworkLabel", formatBytes(artworkBytes));
                o.put("snapshotBytes", snapshotBytes);
                o.put("snapshotLabel", formatBytes(snapshotBytes));
                o.put("mediaTempBytes", mediaTempBytes);
                o.put("mediaTempLabel", formatBytes(mediaTempBytes));
            } catch (Exception ignored) {
            }
            return o;
        }
    }

    static final class CleanOutcome {
        final int deletedFiles;
        final long freedBytes;
        final long remainingBytes;
        final String message;

        CleanOutcome(int deletedFiles, long freedBytes, long remainingBytes, String message) {
            this.deletedFiles = Math.max(0, deletedFiles);
            this.freedBytes = Math.max(0L, freedBytes);
            this.remainingBytes = Math.max(0L, remainingBytes);
            this.message = message == null ? "" : message;
        }
    }

    private TvCacheManager() {}

    static SharedPreferences prefs(Context ctx) {
        return ctx.getApplicationContext().getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE);
    }

    static int normalizeAutoMode(int mode) {
        for (int v : AUTO_MODE_VALUES) {
            if (v == mode) return mode;
        }
        return DEFAULT_AUTO_MODE;
    }

    static int normalizeLimitMb(int mb) {
        if (mb <= 0) return 0;
        if (mb < 32) return 64;
        if (mb > 4096) return 4096;
        return mb;
    }

    static int getAutoMode(Context ctx) {
        if (ctx == null) return DEFAULT_AUTO_MODE;
        try {
            return normalizeAutoMode(prefs(ctx).getInt(KEY_AUTO_MODE, DEFAULT_AUTO_MODE));
        } catch (Throwable ignored) {
            return DEFAULT_AUTO_MODE;
        }
    }

    static void setAutoMode(Context ctx, int mode) {
        if (ctx == null) return;
        try {
            prefs(ctx).edit().putInt(KEY_AUTO_MODE, normalizeAutoMode(mode)).apply();
        } catch (Throwable ignored) {
        }
    }

    static int getCacheLimitMb(Context ctx) {
        if (ctx == null) return DEFAULT_LIMIT_MB;
        try {
            return normalizeLimitMb(prefs(ctx).getInt(KEY_LIMIT_MB, DEFAULT_LIMIT_MB));
        } catch (Throwable ignored) {
            return DEFAULT_LIMIT_MB;
        }
    }

    static void setCacheLimitMb(Context ctx, int limitMb) {
        if (ctx == null) return;
        try {
            prefs(ctx).edit().putInt(KEY_LIMIT_MB, normalizeLimitMb(limitMb)).apply();
        } catch (Throwable ignored) {
        }
    }

    static long getLastAutoCleanMs(Context ctx) {
        if (ctx == null) return 0L;
        try {
            return prefs(ctx).getLong(KEY_LAST_CLEAN_MS, 0L);
        } catch (Throwable ignored) {
            return 0L;
        }
    }

    static long getLastAutoCleanFreed(Context ctx) {
        if (ctx == null) return 0L;
        try {
            return prefs(ctx).getLong(KEY_LAST_CLEAN_FREED, 0L);
        } catch (Throwable ignored) {
            return 0L;
        }
    }

    static void recordAutoClean(Context ctx, long nowMs, long freedBytes) {
        if (ctx == null) return;
        try {
            prefs(ctx)
                    .edit()
                    .putLong(KEY_LAST_CLEAN_MS, nowMs)
                    .putLong(KEY_LAST_CLEAN_FREED, Math.max(0L, freedBytes))
                    .apply();
        } catch (Throwable ignored) {
        }
    }

    static String autoModeLabel(int mode) {
        int m = normalizeAutoMode(mode);
        for (int i = 0; i < AUTO_MODE_VALUES.length; i++) {
            if (AUTO_MODE_VALUES[i] == m) return AUTO_MODE_LABELS[i];
        }
        return AUTO_MODE_LABELS[1];
    }

    static String limitLabel(int limitMb) {
        int lim = normalizeLimitMb(limitMb);
        if (lim <= 0) return "不限容量";
        return lim + " MB";
    }

    static String formatBytes(long bytes) {
        long safe = Math.max(0L, bytes);
        if (safe < 1024L) return safe + " B";
        if (safe < 1024L * 1024L) {
            return String.format(Locale.US, "%.1f KB", safe / 1024.0);
        }
        if (safe < 1024L * 1024L * 1024L) {
            return String.format(Locale.US, "%.2f MB", safe / (1024.0 * 1024.0));
        }
        return String.format(Locale.US, "%.2f GB", safe / (1024.0 * 1024.0 * 1024.0));
    }

    static String summaryText(Context ctx) {
        if (ctx == null) return "设置自动清理、缓存空间上限与手动清理";
        CacheReport r = measure(ctx);
        int mode = getAutoMode(ctx);
        int limitMb = getCacheLimitMb(ctx);
        String cap = limitMb > 0 ? (" / 上限 " + limitMb + " MB") : " / 不限容量";
        return "已用 " + formatBytes(r.totalBytes) + cap + " · " + autoModeLabel(mode);
    }

    static JSONObject policyToJson(Context ctx) {
        JSONObject o = new JSONObject();
        try {
            int mode = getAutoMode(ctx);
            int limitMb = getCacheLimitMb(ctx);
            o.put("autoMode", mode);
            o.put("autoModeLabel", autoModeLabel(mode));
            o.put("limitMb", limitMb);
            o.put("limitLabel", limitLabel(limitMb));
            o.put("lastAutoCleanMs", getLastAutoCleanMs(ctx));
            o.put("lastAutoCleanFreed", getLastAutoCleanFreed(ctx));
            o.put("summary", summaryText(ctx));
        } catch (Exception ignored) {
        }
        return o;
    }

    static boolean isProtectedCacheEntryName(String name) {
        if (name == null || name.isEmpty()) return true;
        String lower = name.toLowerCase(Locale.ROOT);
        return lower.startsWith("startup_boot_guard")
                || lower.startsWith("boot_guard")
                || lower.startsWith("crash_")
                || lower.equals("code_cache");
    }

    static boolean shouldRunScheduledAutoClean(int mode, long lastCleanMs, long nowMs) {
        int m = normalizeAutoMode(mode);
        if (m == AUTO_ON_START) return true;
        if (m == AUTO_EVERY_3_DAYS) {
            return lastCleanMs <= 0L || (nowMs - lastCleanMs) >= THREE_DAYS_MS;
        }
        if (m == AUTO_EVERY_7_DAYS) {
            return lastCleanMs <= 0L || (nowMs - lastCleanMs) >= SEVEN_DAYS_MS;
        }
        return false;
    }

    static CacheReport measure(Context ctx) {
        if (ctx == null) return new CacheReport(0L, 0, 0L, 0L, 0L, 0L);
        File internal = null;
        File external = null;
        try {
            internal = ctx.getCacheDir();
        } catch (Throwable ignored) {
        }
        try {
            external = ctx.getExternalCacheDir();
            if (external != null && internal != null && external.equals(internal)) {
                external = null;
            }
        } catch (Throwable ignored) {
        }
        return measureCacheDirectories(internal, external);
    }

    static CacheReport measureCacheDirectories(File internalCacheDir, File externalCacheDir) {
        long[] poster = {0L, 0L};
        long[] artwork = {0L, 0L};
        long[] snap = {0L, 0L};
        long[] mediaTemp = {0L, 0L};
        scanCacheRoot(internalCacheDir, poster, artwork, snap, mediaTemp);
        scanCacheRoot(externalCacheDir, poster, artwork, snap, mediaTemp);
        long total = poster[0] + artwork[0] + snap[0] + mediaTemp[0];
        int files = (int) (poster[1] + artwork[1] + snap[1] + mediaTemp[1]);
        return new CacheReport(total, files, poster[0], artwork[0], snap[0], mediaTemp[0]);
    }

    private static void scanCacheRoot(
            File root, long[] poster, long[] artwork, long[] snap, long[] mediaTemp) {
        if (root == null || !root.isDirectory()) return;
        File[] children = root.listFiles();
        if (children == null) return;
        for (File child : children) {
            if (child == null) continue;
            String name = child.getName();
            if (isProtectedCacheEntryName(name)) continue;
            if (child.isDirectory()) {
                if ("posters_v2".equals(name)) {
                    accumulateDir(child, poster);
                } else if ("home_snap_v1".equals(name) || "detail_v1".equals(name)) {
                    accumulateDir(child, snap);
                } else {
                    accumulateDir(child, mediaTemp);
                }
            } else if (child.isFile()) {
                long len = Math.max(0L, child.length());
                if (name.startsWith("tv_wide_") || name.startsWith("tv_clearlogo_")) {
                    artwork[0] += len;
                    artwork[1]++;
                } else if ("tv_curated_home_v1.json".equals(name)) {
                    snap[0] += len;
                    snap[1]++;
                } else {
                    mediaTemp[0] += len;
                    mediaTemp[1]++;
                }
            }
        }
    }

    private static void accumulateDir(File dir, long[] acc) {
        if (dir == null || !dir.isDirectory()) return;
        File[] files = dir.listFiles();
        if (files == null) return;
        for (File f : files) {
            if (f == null) continue;
            if (f.isDirectory()) {
                accumulateDir(f, acc);
            } else if (f.isFile()) {
                acc[0] += Math.max(0L, f.length());
                acc[1]++;
            }
        }
    }

    static CleanOutcome trimDirectoriesToLimit(
            File internalCacheDir, File externalCacheDir, long limitBytes) {
        if (limitBytes <= 0L) {
            CacheReport cur = measureCacheDirectories(internalCacheDir, externalCacheDir);
            return new CleanOutcome(0, 0L, cur.totalBytes, "当前未设置缓存上限");
        }
        List<File> files = new ArrayList<>();
        collectDeletableFiles(internalCacheDir, CATEGORY_ALL, files);
        collectDeletableFiles(externalCacheDir, CATEGORY_ALL, files);
        long total = 0L;
        for (File f : files) {
            total += Math.max(0L, f.length());
        }
        if (total <= limitBytes) {
            return new CleanOutcome(
                    0, 0L, total, "当前缓存 " + formatBytes(total) + "，未超过上限");
        }
        long targetBytes = (long) Math.floor(limitBytes * LRU_TRIM_TARGET_RATIO);
        Collections.sort(
                files,
                new Comparator<File>() {
                    @Override
                    public int compare(File a, File b) {
                        int c = Long.compare(a.lastModified(), b.lastModified());
                        if (c != 0) return c;
                        return a.getName().compareTo(b.getName());
                    }
                });
        int deleted = 0;
        long freed = 0L;
        long remaining = total;
        for (File f : files) {
            if (remaining <= targetBytes) break;
            long len = Math.max(0L, f.length());
            try {
                if (f.delete()) {
                    deleted++;
                    freed += len;
                    remaining = Math.max(0L, remaining - len);
                }
            } catch (Throwable ignored) {
            }
        }
        String msg =
                "缓存已自动裁剪至 "
                        + formatBytes(remaining)
                        + "（释放 "
                        + formatBytes(freed)
                        + "，"
                        + deleted
                        + " 个旧文件）";
        return new CleanOutcome(deleted, freed, remaining, msg);
    }

    static CleanOutcome enforceLimitNow(Context ctx) {
        if (ctx == null) return new CleanOutcome(0, 0L, 0L, "");
        int limitMb = getCacheLimitMb(ctx);
        if (limitMb <= 0) {
            CacheReport r = measure(ctx);
            return new CleanOutcome(0, 0L, r.totalBytes, "缓存上限已设为不限");
        }
        File internal = null;
        File external = null;
        try {
            internal = ctx.getCacheDir();
        } catch (Throwable ignored) {
        }
        try {
            external = ctx.getExternalCacheDir();
            if (external != null && internal != null && external.equals(internal)) external = null;
        } catch (Throwable ignored) {
        }
        long limitBytes = limitMb * 1024L * 1024L;
        CleanOutcome out = trimDirectoriesToLimit(internal, external, limitBytes);
        if (out.freedBytes > 0L) {
            recordAutoClean(ctx, System.currentTimeMillis(), out.freedBytes);
        }
        return out;
    }

    static void runStartupAutoCleanAsync(final MainActivity a) {
        if (a == null || a.isFinishing()) return;
        if (!STARTUP_CLEAN_RAN.compareAndSet(false, true)) return;
        if (a.worker == null) return;
        a.worker.execute(
                () -> {
                    try {
                        int mode = getAutoMode(a);
                        int limitMb = getCacheLimitMb(a);
                        long now = System.currentTimeMillis();
                        long last = getLastAutoCleanMs(a);
                        if (mode == AUTO_OFF) {
                            return;
                        }
                        if (shouldRunScheduledAutoClean(mode, last, now)) {
                            CleanOutcome res = cleanManual(a, CATEGORY_ALL);
                            recordAutoClean(a, now, res.freedBytes);
                            return;
                        }
                        if (limitMb > 0) {
                            enforceLimitNow(a);
                        }
                    } catch (Throwable ignored) {
                    }
                });
    }

    static CleanOutcome cleanManual(MainActivity a, String category) {
        if (a == null) return new CleanOutcome(0, 0L, 0L, "清理失败");
        String cat = category == null || category.trim().isEmpty() ? CATEGORY_ALL : category.trim();
        if (CATEGORY_ALL.equals(cat) || CATEGORY_IMAGES.equals(cat)) {
            try {
                if (a.images != null) a.images.evictAll();
            } catch (Throwable ignored) {
            }
            try {
                ImmersivePoster.clearArtworkCaches();
                ImmersivePoster.trimMemory(ComponentCallbacks2.TRIM_MEMORY_MODERATE);
            } catch (Throwable ignored) {
            }
            try {
                TvClearLogoResolver.clearCache();
            } catch (Throwable ignored) {
            }
            try {
                TvTmdbArtworkClient.clearCache();
            } catch (Throwable ignored) {
            }
        }
        if (CATEGORY_ALL.equals(cat) || CATEGORY_SNAPSHOTS.equals(cat)) {
            try {
                if (a.homeData != null) a.homeData.clear();
            } catch (Throwable ignored) {
            }
        }
        File internal = null;
        File external = null;
        try {
            internal = a.getCacheDir();
        } catch (Throwable ignored) {
        }
        try {
            external = a.getExternalCacheDir();
            if (external != null && internal != null && external.equals(internal)) external = null;
        } catch (Throwable ignored) {
        }
        List<File> targets = new ArrayList<>();
        collectDeletableFiles(internal, cat, targets);
        collectDeletableFiles(external, cat, targets);
        int deleted = 0;
        long freed = 0L;
        for (File f : targets) {
            long len = Math.max(0L, f.length());
            try {
                if (f.delete()) {
                    deleted++;
                    freed += len;
                }
            } catch (Throwable ignored) {
            }
        }
        pruneEmptyCacheSubdirs(internal);
        pruneEmptyCacheSubdirs(external);
        CacheReport after = measureCacheDirectories(internal, external);
        String scopeLabel;
        if (CATEGORY_IMAGES.equals(cat)) scopeLabel = "封面与高清剧照缓存";
        else if (CATEGORY_SNAPSHOTS.equals(cat)) scopeLabel = "首页与详情片单缓存";
        else if (CATEGORY_MEDIA_TEMP.equals(cat)) scopeLabel = "播放与临时缓存";
        else scopeLabel = "全部缓存";
        String msg =
                "已清理"
                        + scopeLabel
                        + " "
                        + formatBytes(freed)
                        + "（共 "
                        + deleted
                        + " 个文件，内存缓存已释放）";
        return new CleanOutcome(deleted, freed, after.totalBytes, msg);
    }

    private static void collectDeletableFiles(File root, String category, List<File> out) {
        if (root == null || !root.isDirectory()) return;
        File[] children = root.listFiles();
        if (children == null) return;
        boolean all = CATEGORY_ALL.equals(category);
        boolean images = all || CATEGORY_IMAGES.equals(category);
        boolean snaps = all || CATEGORY_SNAPSHOTS.equals(category);
        boolean media = all || CATEGORY_MEDIA_TEMP.equals(category);

        for (File child : children) {
            if (child == null) continue;
            String name = child.getName();
            if (isProtectedCacheEntryName(name)) continue;
            if (child.isDirectory()) {
                if ("posters_v2".equals(name)) {
                    if (images) collectAllFilesRecursive(child, out);
                } else if ("home_snap_v1".equals(name) || "detail_v1".equals(name)) {
                    if (snaps) collectAllFilesRecursive(child, out);
                } else {
                    if (media) collectAllFilesRecursive(child, out);
                }
            } else if (child.isFile()) {
                if (name.startsWith("tv_wide_") || name.startsWith("tv_clearlogo_")) {
                    if (images) out.add(child);
                } else if ("tv_curated_home_v1.json".equals(name)) {
                    if (snaps) out.add(child);
                } else {
                    if (media) out.add(child);
                }
            }
        }
    }

    private static void collectAllFilesRecursive(File dir, List<File> out) {
        if (dir == null || !dir.isDirectory()) return;
        File[] files = dir.listFiles();
        if (files == null) return;
        for (File f : files) {
            if (f == null) continue;
            if (f.isDirectory()) {
                collectAllFilesRecursive(f, out);
            } else if (f.isFile()) {
                out.add(f);
            }
        }
    }

    private static void pruneEmptyCacheSubdirs(File root) {
        if (root == null || !root.isDirectory()) return;
        File[] children = root.listFiles();
        if (children == null) return;
        for (File child : children) {
            if (child == null || !child.isDirectory()) continue;
            String name = child.getName();
            if (isProtectedCacheEntryName(name)) continue;
            if ("posters_v2".equals(name)
                    || "home_snap_v1".equals(name)
                    || "detail_v1".equals(name)) {
                continue;
            }
            pruneEmptyRecursive(child);
        }
    }

    private static void pruneEmptyRecursive(File dir) {
        File[] files = dir.listFiles();
        if (files != null) {
            for (File f : files) {
                if (f != null && f.isDirectory()) {
                    pruneEmptyRecursive(f);
                }
            }
        }
        File[] after = dir.listFiles();
        if (after == null || after.length == 0) {
            try {
                dir.delete();
            } catch (Throwable ignored) {
            }
        }
    }

    // -------------------------------------------------------------------------
    // TV-Native Interactive Cache Manager Dialog
    // -------------------------------------------------------------------------

    static void showDialog(final MainActivity a, final Runnable onChanged) {
        if (a == null || a.isFinishing()) return;

        LinearLayout body = a.vertical();
        body.setClipChildren(false);
        body.setClipToPadding(false);
        body.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

        // 1. Live Storage Usage Card
        LinearLayout meterCard = a.vertical();
        meterCard.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(12));
        meterCard.setBackground(a.bg(0x1effffff, 12));

        LinearLayout meterTop = a.row();
        meterTop.setGravity(Gravity.CENTER_VERTICAL);
        final TextView usedTitleTv = a.text("正在统计缓存占用…", 15f, MainActivity.WHITE);
        usedTitleTv.setTypeface(null, Typeface.BOLD);
        meterTop.addView(usedTitleTv, new LinearLayout.LayoutParams(0, -2, 1f));
        final TextView capBadgeTv = a.text("", 12.5f, 0xff93c5fd);
        meterTop.addView(capBadgeTv, new LinearLayout.LayoutParams(-2, -2));
        meterCard.addView(meterTop, new LinearLayout.LayoutParams(-1, -2));

        // Usage progress track
        FrameLayout barTrack = new FrameLayout(a);
        barTrack.setBackground(a.bg(0x28ffffff, 5));
        final View barFill = new View(a);
        final GradientDrawable barFillBg = new GradientDrawable();
        barFillBg.setColor(0xff38bdf8);
        barFillBg.setCornerRadius(a.dp(5));
        barFill.setBackground(barFillBg);
        barTrack.addView(barFill, new FrameLayout.LayoutParams(a.dp(6), a.dp(8)));
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(-1, a.dp(8));
        barLp.topMargin = a.dp(8);
        barLp.bottomMargin = a.dp(8);
        meterCard.addView(barTrack, barLp);

        final TextView breakdownTv = a.text("", 12f, 0xffb8c5d9);
        breakdownTv.setLineSpacing(a.dp(2), 1.08f);
        meterCard.addView(breakdownTv, new LinearLayout.LayoutParams(-1, -2));
        body.addView(meterCard, new LinearLayout.LayoutParams(-1, -2));
        a.gap(body, 12);

        // 2. Policy Settings (Auto Clean Mode + Cache Limit)
        final TextView autoSubTv = a.text("", 12.5f, 0xff93c5fd);
        final TextView limitSubTv = a.text("", 12.5f, 0xff93c5fd);

        final Runnable[] refreshHolder = new Runnable[1];

        body.addView(
                buildPolicyRow(
                        a,
                        "自动清理策略",
                        autoSubTv,
                        "cache-auto-mode",
                        () ->
                                showAutoModePicker(
                                        a,
                                        () -> {
                                            if (refreshHolder[0] != null) refreshHolder[0].run();
                                            if (onChanged != null) onChanged.run();
                                        })),
                rowLp(a, 8));

        body.addView(
                buildPolicyRow(
                        a,
                        "缓存空间上限",
                        limitSubTv,
                        "cache-limit-mb",
                        () ->
                                showLimitPicker(
                                        a,
                                        () -> {
                                            if (refreshHolder[0] != null) refreshHolder[0].run();
                                            if (onChanged != null) onChanged.run();
                                        })),
                rowLp(a, 12));

        // 3. Granular Manual Cleanup Buttons
        TextView manualHdr = a.text("手动精准清理（保留收藏、观看历史、片源配置与登录状态）", 12f, 0xff94a3b8);
        body.addView(manualHdr, rowLp(a, 8));

        LinearLayout quickRow = a.row();
        quickRow.setClipChildren(false);
        quickRow.setClipToPadding(false);

        final Runnable runManualAll =
                () ->
                        runManualCleanWithRefresh(
                                a, CATEGORY_ALL, refreshHolder, onChanged);

        Button btnAll = a.button("一键清理全部缓存", "cache-clean-all", runManualAll);
        Button btnImg =
                a.button(
                        "仅清海报剧照",
                        "cache-clean-images",
                        () ->
                                runManualCleanWithRefresh(
                                        a, CATEGORY_IMAGES, refreshHolder, onChanged));
        Button btnSnap =
                a.button(
                        "仅清片单快照",
                        "cache-clean-snaps",
                        () ->
                                runManualCleanWithRefresh(
                                        a, CATEGORY_SNAPSHOTS, refreshHolder, onChanged));
        Button btnTemp =
                a.button(
                        "仅清播放临时",
                        "cache-clean-media",
                        () ->
                                runManualCleanWithRefresh(
                                        a, CATEGORY_MEDIA_TEMP, refreshHolder, onChanged));

        LinearLayout.LayoutParams b1 = new LinearLayout.LayoutParams(0, a.dp(42), 1.35f);
        b1.rightMargin = a.dp(8);
        quickRow.addView(btnAll, b1);

        LinearLayout.LayoutParams b2 = new LinearLayout.LayoutParams(0, a.dp(42), 1f);
        b2.rightMargin = a.dp(8);
        quickRow.addView(btnImg, b2);

        LinearLayout.LayoutParams b3 = new LinearLayout.LayoutParams(0, a.dp(42), 1f);
        b3.rightMargin = a.dp(8);
        quickRow.addView(btnSnap, b3);

        quickRow.addView(btnTemp, new LinearLayout.LayoutParams(0, a.dp(42), 1f));
        body.addView(quickRow, new LinearLayout.LayoutParams(-1, -2));

        refreshHolder[0] =
                () ->
                        a.worker.execute(
                                () -> {
                                    final CacheReport r = measure(a);
                                    final int mode = getAutoMode(a);
                                    final int limitMb = getCacheLimitMb(a);
                                    final long lastFreed = getLastAutoCleanFreed(a);
                                    a.ui.post(
                                            () -> {
                                                if (a.isFinishing()) return;
                                                usedTitleTv.setText(
                                                        "当前已用 "
                                                                + formatBytes(r.totalBytes)
                                                                + "（"
                                                                + r.fileCount
                                                                + " 个文件）");
                                                String capText;
                                                float ratio = 0f;
                                                if (limitMb > 0) {
                                                    long limBytes = limitMb * 1024L * 1024L;
                                                    ratio =
                                                            Math.min(
                                                                    1f,
                                                                    r.totalBytes
                                                                            / (float)
                                                                                    Math.max(
                                                                                            1L,
                                                                                            limBytes));
                                                    capText =
                                                            "上限 "
                                                                    + limitMb
                                                                    + " MB · "
                                                                    + Math.round(ratio * 100f)
                                                                    + "%";
                                                } else {
                                                    capText = "不限容量";
                                                }
                                                capBadgeTv.setText(capText);
                                                barFillBg.setColor(
                                                        ratio >= 0.92f
                                                                ? 0xfff87171
                                                                : (ratio >= 0.72f
                                                                        ? 0xfffbbf24
                                                                        : 0xff38bdf8));
                                                final float finalRatio = ratio;
                                                barTrack.post(
                                                        () -> {
                                                            int trackW = barTrack.getWidth();
                                                            if (trackW > 0) {
                                                                int fillW =
                                                                        Math.max(
                                                                                r.totalBytes > 0L
                                                                                        ? a.dp(8)
                                                                                        : 0,
                                                                                Math.round(
                                                                                        trackW
                                                                                                * finalRatio));
                                                                FrameLayout.LayoutParams flp =
                                                                        (FrameLayout.LayoutParams)
                                                                                barFill
                                                                                        .getLayoutParams();
                                                                flp.width = fillW;
                                                                barFill.setLayoutParams(flp);
                                                            }
                                                        });
                                                StringBuilder bd = new StringBuilder();
                                                bd.append("海报封面 ")
                                                        .append(formatBytes(r.posterBytes))
                                                        .append("  ·  高清剧照与艺术字 ")
                                                        .append(formatBytes(r.artworkBytes))
                                                        .append("  ·  片单快照 ")
                                                        .append(formatBytes(r.snapshotBytes))
                                                        .append("  ·  播放与临时 ")
                                                        .append(formatBytes(r.mediaTempBytes));
                                                if (lastFreed > 0L) {
                                                    bd.append("\n最近一次自动清理已释放 ")
                                                            .append(formatBytes(lastFreed));
                                                }
                                                breakdownTv.setText(bd.toString());
                                                autoSubTv.setText(autoModeLabel(mode));
                                                limitSubTv.setText(
                                                        limitMb > 0
                                                                ? (limitMb
                                                                        + " MB（超出上限时按最久未使用自动裁剪至 75%）")
                                                                : "不限容量（仅按周期或手动清理）");
                                            });
                                });

        new AppDialog.Builder(a)
                .setTitle("内置缓存管理")
                .setWide(true)
                .setView(body)
                .setPositiveButton("关闭", null)
                .show();
        refreshHolder[0].run();
    }

    private static LinearLayout.LayoutParams rowLp(MainActivity a, int bottomDp) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = a.dp(bottomDp);
        return lp;
    }

    private static View buildPolicyRow(
            MainActivity a, String title, TextView valueTv, String tag, final Runnable onClick) {
        LinearLayout row = a.row();
        row.setTag(tag);
        row.setFocusable(true);
        row.setClickable(true);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
        android.graphics.drawable.StateListDrawable sld =
                new android.graphics.drawable.StateListDrawable();
        GradientDrawable focused = a.bg(0x38ffffff, 10);
        focused.setStroke(a.dp(2), 0xe6ffffff);
        GradientDrawable normal = a.bg(0x1affffff, 10);
        normal.setStroke(a.dp(1), 0x24ffffff);
        sld.addState(new int[] {android.R.attr.state_focused}, focused);
        sld.addState(new int[] {android.R.attr.state_pressed}, focused);
        sld.addState(new int[0], normal);
        row.setBackground(sld);
        LinearLayout col = a.vertical();
        TextView t = a.text(title, 14f, MainActivity.WHITE);
        t.setTypeface(null, Typeface.BOLD);
        col.addView(t);
        valueTv.setPadding(0, a.dp(2), 0, 0);
        col.addView(valueTv);
        row.addView(col, new LinearLayout.LayoutParams(0, -2, 1f));
        TextView arrow = a.text("修改 ›", 13f, 0xffcbd5e1);
        row.addView(arrow, new LinearLayout.LayoutParams(-2, -2));
        row.setOnClickListener(v -> onClick.run());
        return row;
    }

    private static void showAutoModePicker(final MainActivity a, final Runnable onUpdated) {
        int cur = getAutoMode(a);
        int checked = 1;
        for (int i = 0; i < AUTO_MODE_VALUES.length; i++) {
            if (AUTO_MODE_VALUES[i] == cur) {
                checked = i;
                break;
            }
        }
        new AppDialog.Builder(a)
                .setTitle("选择自动清理策略")
                .setSingleChoiceItems(
                        AUTO_MODE_LABELS,
                        checked,
                        (d, which) -> {
                            d.dismiss();
                            int next = AUTO_MODE_VALUES[which];
                            setAutoMode(a, next);
                            a.toast("已设置自动清理：" + autoModeLabel(next));
                            if (next == AUTO_ON_LIMIT && getCacheLimitMb(a) > 0) {
                                a.worker.execute(
                                        () -> {
                                            CleanOutcome trim = enforceLimitNow(a);
                                            a.ui.post(
                                                    () -> {
                                                        if (trim.freedBytes > 0L) {
                                                            a.toast(trim.message);
                                                        }
                                                        if (onUpdated != null) onUpdated.run();
                                                    });
                                        });
                            } else if (onUpdated != null) {
                                onUpdated.run();
                            }
                        })
                .setNegativeButton("取消", null)
                .show();
    }

    private static void showLimitPicker(final MainActivity a, final Runnable onUpdated) {
        int cur = getCacheLimitMb(a);
        int checked = 2;
        for (int i = 0; i < LIMIT_MB_VALUES.length; i++) {
            if (LIMIT_MB_VALUES[i] == cur) {
                checked = i;
                break;
            }
        }
        new AppDialog.Builder(a)
                .setTitle("选择缓存空间上限")
                .setSingleChoiceItems(
                        LIMIT_MB_LABELS,
                        checked,
                        (d, which) -> {
                            d.dismiss();
                            int nextMb = LIMIT_MB_VALUES[which];
                            setCacheLimitMb(a, nextMb);
                            a.toast("缓存上限已设为：" + limitLabel(nextMb));
                            if (nextMb > 0) {
                                a.worker.execute(
                                        () -> {
                                            CleanOutcome trim = enforceLimitNow(a);
                                            a.ui.post(
                                                    () -> {
                                                        if (trim.freedBytes > 0L) {
                                                            a.toast(trim.message);
                                                        }
                                                        if (onUpdated != null) onUpdated.run();
                                                    });
                                        });
                            } else if (onUpdated != null) {
                                onUpdated.run();
                            }
                        })
                .setNegativeButton("取消", null)
                .show();
    }

    private static void runManualCleanWithRefresh(
            final MainActivity a,
            final String category,
            final Runnable[] refreshHolder,
            final Runnable onChanged) {
        a.worker.execute(
                () -> {
                    final CleanOutcome res = cleanManual(a, category);
                    a.ui.post(
                            () -> {
                                if (a.isFinishing()) return;
                                a.toast(res.message);
                                if (refreshHolder != null && refreshHolder[0] != null) {
                                    refreshHolder[0].run();
                                }
                                if (onChanged != null) onChanged.run();
                            });
                });
    }
}
