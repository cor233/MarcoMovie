// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;

/**
 * Built-in cache size inspector, auto-cap pruner, and manual cleaner for Marco Movie Lite (API 14+).
 */
public final class LiteCacheManager {
    private static final String PREF_NAME = "marco_lite_cache";
    private static final String KEY_AUTO_CLEAN = "auto_clean";
    private static final String KEY_MAX_MB = "max_cache_mb";

    public static final int[] LIMIT_OPTIONS_MB = {50, 100, 200, 500, 0};

    public static final class CacheStats {
        public final long totalBytes;
        public final long spiderBytes;
        public final long otherCacheBytes;
        public final int fileCount;

        public CacheStats(long totalBytes, long spiderBytes, long otherCacheBytes, int fileCount) {
            this.totalBytes = totalBytes;
            this.spiderBytes = spiderBytes;
            this.otherCacheBytes = otherCacheBytes;
            this.fileCount = fileCount;
        }
    }

    private LiteCacheManager() {}

    public static boolean isAutoCleanEnabled(Context context) {
        if (context == null) return true;
        return context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_AUTO_CLEAN, true);
    }

    public static void setAutoCleanEnabled(Context context, boolean enabled) {
        if (context == null) return;
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_AUTO_CLEAN, enabled)
                .apply();
    }

    /** Returns cache ceiling in MB; {@code 0} means unlimited. Default is {@code 100} MB for Lite TVs. */
    public static int getMaxCacheMb(Context context) {
        if (context == null) return 100;
        return context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                .getInt(KEY_MAX_MB, 100);
    }

    public static void setMaxCacheMb(Context context, int maxMb) {
        if (context == null) return;
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt(KEY_MAX_MB, Math.max(0, maxMb))
                .apply();
    }

    public static CacheStats inspect(Context context) {
        if (context == null) return new CacheStats(0L, 0L, 0L, 0);
        return inspectDirectory(context.getCacheDir());
    }

    public static CacheStats inspectDirectory(File cacheRoot) {
        if (cacheRoot == null || !cacheRoot.exists()) {
            return new CacheStats(0L, 0L, 0L, 0);
        }
        List<File> all = new ArrayList<File>();
        collectFiles(cacheRoot, all);
        long total = 0L;
        long spider = 0L;
        for (int i = 0; i < all.size(); i++) {
            File f = all.get(i);
            long len = Math.max(0L, f.length());
            total += len;
            String p = f.getAbsolutePath().toLowerCase(Locale.ROOT);
            if (p.contains("lite_spiders") || p.endsWith(".jar") || p.endsWith(".dex") || p.endsWith(".so")) {
                spider += len;
            }
        }
        return new CacheStats(total, spider, Math.max(0L, total - spider), all.size());
    }

    /** Clears all app cache files and resets in-memory poster & spider caches. Returns freed bytes. */
    public static long clearAll(Context context) {
        if (context == null) return 0L;
        LiteImageLoader.clearCache(context);
        LiteCspEngine.clearCache();
        return clearDirectory(context.getCacheDir());
    }

    public static long clearDirectory(File root) {
        if (root == null || !root.exists()) return 0L;
        List<File> files = new ArrayList<File>();
        collectFiles(root, files);
        long freed = 0L;
        for (int i = 0; i < files.size(); i++) {
            File f = files.get(i);
            long len = Math.max(0L, f.length());
            if (f.delete()) freed += len;
        }
        deleteEmptySubdirs(root, false);
        return freed;
    }

    /**
     * Enforces configured max cache limit by deleting oldest files first when auto-clean is enabled.
     * Returns bytes freed.
     */
    public static long enforceAutoLimit(Context context) {
        if (context == null || !isAutoCleanEnabled(context)) return 0L;
        int maxMb = getMaxCacheMb(context);
        if (maxMb <= 0) return 0L;
        return pruneDirectoryToLimit(context.getCacheDir(), maxMb * 1024L * 1024L);
    }

    public static long pruneDirectoryToLimit(File root, long maxBytes) {
        if (root == null || !root.exists() || maxBytes <= 0L) return 0L;
        List<File> files = new ArrayList<File>();
        collectFiles(root, files);
        long total = 0L;
        for (int i = 0; i < files.size(); i++) {
            total += Math.max(0L, files.get(i).length());
        }
        if (total <= maxBytes) return 0L;
        Collections.sort(
                files,
                new Comparator<File>() {
                    @Override
                    public int compare(File a, File b) {
                        long ta = a.lastModified();
                        long tb = b.lastModified();
                        return ta < tb ? -1 : (ta > tb ? 1 : 0);
                    }
                });
        long target = (long) (maxBytes * 0.8);
        long freed = 0L;
        for (int i = 0; i < files.size() && total - freed > target; i++) {
            File f = files.get(i);
            long len = Math.max(0L, f.length());
            if (f.delete()) {
                freed += len;
            }
        }
        deleteEmptySubdirs(root, false);
        return freed;
    }

    public static String formatBytes(long bytes) {
        if (bytes <= 0L) return "0 MB";
        if (bytes < 1024L * 1024L) {
            return String.format(Locale.US, "%.1f KB", bytes / 1024.0);
        }
        return String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0));
    }

    public static String formatLimitLabel(int maxMb) {
        return maxMb <= 0 ? "无上限" : (maxMb + " MB");
    }

    private static void collectFiles(File dir, List<File> out) {
        File[] children = dir.listFiles();
        if (children == null) return;
        for (int i = 0; i < children.length; i++) {
            File f = children[i];
            if (f.isDirectory()) {
                collectFiles(f, out);
            } else if (f.isFile()) {
                out.add(f);
            }
        }
    }

    private static void deleteEmptySubdirs(File dir, boolean deleteSelf) {
        File[] children = dir.listFiles();
        if (children != null) {
            for (int i = 0; i < children.length; i++) {
                if (children[i].isDirectory()) {
                    deleteEmptySubdirs(children[i], true);
                }
            }
        }
        if (deleteSelf) {
            File[] after = dir.listFiles();
            if (after == null || after.length == 0) {
                dir.delete();
            }
        }
    }
}
