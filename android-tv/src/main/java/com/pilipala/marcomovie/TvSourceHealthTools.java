// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.ComponentCallbacks2;
import android.content.Context;
import android.graphics.Typeface;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Shared Android TV source health verification (一键核验) and cleanup (一键清理) engine used by both
 * native TV {@link SourcePicker} dialogs and the LAN QR remote console ({@link
 * TvRemoteConfigServer}).
 */
final class TvSourceHealthTools {
    static final String STATUS_PENDING = "pending";
    static final String STATUS_OK = "ok";
    static final String STATUS_EMPTY = "empty";
    static final String STATUS_FAIL = "fail";
    static final String STATUS_UNSUPPORTED = "unsupported";

    static final long SITE_VERIFY_TIMEOUT_MS = 5000L;
    private static final int VERIFY_CONCURRENCY = 4;

    static final class VerifyItem {
        final String key;
        final String siteId;
        final String name;
        final String group;
        volatile String status;
        volatile long latencyMs;
        volatile String detail;

        VerifyItem(String key, String siteId, String name, String group) {
            this.key = key == null ? "" : key;
            this.siteId = siteId == null ? "" : siteId;
            this.name = name == null ? "" : name;
            this.group = group == null ? SourcePicker.DEFAULT_GROUP : group;
            this.status = STATUS_PENDING;
            this.latencyMs = -1L;
            this.detail = "";
        }

        VerifyItem copy() {
            VerifyItem c = new VerifyItem(key, siteId, name, group);
            c.status = status;
            c.latencyMs = latencyMs;
            c.detail = detail;
            return c;
        }

        JSONObject toJson() {
            JSONObject o = new JSONObject();
            try {
                o.put("key", key);
                o.put("siteId", siteId);
                o.put("name", name);
                o.put("group", group);
                o.put("status", status);
                o.put("latencyMs", latencyMs);
                o.put("detail", detail == null ? "" : detail);
            } catch (Exception ignored) {
            }
            return o;
        }
    }

    static final class VerifySnapshot {
        final int runId;
        final boolean running;
        final boolean cancelled;
        final int total;
        final int checked;
        final int okCount;
        final int emptyCount;
        final int failCount;
        final int unsupportedCount;
        final long startedAt;
        final long finishedAt;
        final List<VerifyItem> items;

        VerifySnapshot(
                int runId,
                boolean running,
                boolean cancelled,
                int total,
                int checked,
                int okCount,
                int emptyCount,
                int failCount,
                int unsupportedCount,
                long startedAt,
                long finishedAt,
                List<VerifyItem> items) {
            this.runId = runId;
            this.running = running;
            this.cancelled = cancelled;
            this.total = total;
            this.checked = checked;
            this.okCount = okCount;
            this.emptyCount = emptyCount;
            this.failCount = failCount;
            this.unsupportedCount = unsupportedCount;
            this.startedAt = startedAt;
            this.finishedAt = finishedAt;
            this.items = Collections.unmodifiableList(items);
        }

        JSONObject toJson() {
            JSONObject o = new JSONObject();
            try {
                o.put("runId", runId);
                o.put("running", running);
                o.put("cancelled", cancelled);
                o.put("total", total);
                o.put("checked", checked);
                o.put("okCount", okCount);
                o.put("emptyCount", emptyCount);
                o.put("failCount", failCount);
                o.put("unsupportedCount", unsupportedCount);
                o.put("startedAt", startedAt);
                o.put("finishedAt", finishedAt);
                JSONArray arr = new JSONArray();
                for (VerifyItem it : items) arr.put(it.toJson());
                o.put("items", arr);
            } catch (Exception ignored) {
            }
            return o;
        }
    }

    static final class CacheStats {
        final long totalBytes;
        final int fileCount;
        final long posterBytes;
        final long artworkBytes;
        final long snapshotBytes;

        CacheStats(
                long totalBytes,
                int fileCount,
                long posterBytes,
                long artworkBytes,
                long snapshotBytes) {
            this.totalBytes = Math.max(0L, totalBytes);
            this.fileCount = Math.max(0, fileCount);
            this.posterBytes = Math.max(0L, posterBytes);
            this.artworkBytes = Math.max(0L, artworkBytes);
            this.snapshotBytes = Math.max(0L, snapshotBytes);
        }

        JSONObject toJson() {
            JSONObject o = new JSONObject();
            try {
                o.put("totalBytes", totalBytes);
                o.put("totalLabel", formatBytes(totalBytes));
                o.put("fileCount", fileCount);
                o.put("posterBytes", posterBytes);
                o.put("artworkBytes", artworkBytes);
                o.put("snapshotBytes", snapshotBytes);
            } catch (Exception ignored) {
            }
            return o;
        }
    }

    static final class CleanResult {
        final int removedCount;
        final int remainingCount;
        final long freedBytes;
        final String message;

        CleanResult(int removedCount, int remainingCount, long freedBytes, String message) {
            this.removedCount = removedCount;
            this.remainingCount = remainingCount;
            this.freedBytes = freedBytes;
            this.message = message == null ? "" : message;
        }
    }

    private static final Object LOCK = new Object();
    private static final AtomicInteger RUN_SEQ = new AtomicInteger(0);
    private static volatile int activeRunId = 0;
    private static volatile boolean verifyRunning = false;
    private static volatile boolean verifyCancelled = false;
    private static volatile long verifyStartedAt = 0L;
    private static volatile long verifyFinishedAt = 0L;
    private static final List<VerifyItem> VERIFY_ITEMS = new ArrayList<>();
    private static final Map<String, VerifyItem> LAST_BY_KEY = new ConcurrentHashMap<>();

    private static ExecutorService newDaemonPool(int threads, final String prefix) {
        return Executors.newFixedThreadPool(
                Math.max(1, threads),
                r -> {
                    Thread t = new Thread(r, prefix);
                    t.setDaemon(true);
                    return t;
                });
    }

    private static final ExecutorService VERIFY_COORDINATOR =
            newDaemonPool(1, "tv-source-verify-coord");
    private static final ExecutorService VERIFY_WORKERS =
            newDaemonPool(VERIFY_CONCURRENCY, "tv-source-verify-worker");
    private static final ExecutorService VERIFY_PROBES =
            newDaemonPool(VERIFY_CONCURRENCY * 2, "tv-source-verify-probe");

    private TvSourceHealthTools() {}

    static String formatBytes(long bytes) {
        if (bytes < 1024L) return bytes + " B";
        if (bytes < 1024L * 1024L) {
            return String.format(Locale.US, "%.1f KB", bytes / 1024.0);
        }
        return String.format(Locale.US, "%.2f MB", bytes / (1024.0 * 1024.0));
    }

    static VerifySnapshot snapshot() {
        synchronized (LOCK) {
            int ok = 0;
            int empty = 0;
            int fail = 0;
            int unsup = 0;
            int checked = 0;
            List<VerifyItem> copy = new ArrayList<>(VERIFY_ITEMS.size());
            for (VerifyItem it : VERIFY_ITEMS) {
                VerifyItem c = it.copy();
                copy.add(c);
                if (!STATUS_PENDING.equals(c.status)) checked++;
                if (STATUS_OK.equals(c.status)) ok++;
                else if (STATUS_EMPTY.equals(c.status)) empty++;
                else if (STATUS_FAIL.equals(c.status)) fail++;
                else if (STATUS_UNSUPPORTED.equals(c.status)) unsup++;
            }
            return new VerifySnapshot(
                    activeRunId,
                    verifyRunning,
                    verifyCancelled,
                    copy.size(),
                    checked,
                    ok,
                    empty,
                    fail,
                    unsup,
                    verifyStartedAt,
                    verifyFinishedAt,
                    copy);
        }
    }

    static void cancelVerify() {
        synchronized (LOCK) {
            if (!verifyRunning) return;
            verifyCancelled = true;
            verifyRunning = false;
            verifyFinishedAt = System.currentTimeMillis();
            activeRunId = RUN_SEQ.incrementAndGet();
        }
    }

    static VerifySnapshot startVerify(final MainActivity a, final Runnable onProgress) {
        if (a == null || a.config == null || a.config.sites == null) {
            return snapshot();
        }
        final Cms.Config cfg = a.config;
        final List<Cms.Site> siteSnapshot = new ArrayList<>(cfg.sites);
        final int runId = RUN_SEQ.incrementAndGet();
        final List<VerifyItem> freshItems = new ArrayList<>(siteSnapshot.size());
        for (Cms.Site s : siteSnapshot) {
            if (s == null) continue;
            freshItems.add(new VerifyItem(s.key, s.siteId(), s.name, SourcePicker.siteGroup(s)));
        }
        synchronized (LOCK) {
            activeRunId = runId;
            verifyRunning = !freshItems.isEmpty();
            verifyCancelled = false;
            verifyStartedAt = System.currentTimeMillis();
            verifyFinishedAt = verifyRunning ? 0L : verifyStartedAt;
            VERIFY_ITEMS.clear();
            VERIFY_ITEMS.addAll(freshItems);
            LAST_BY_KEY.clear();
        }
        if (freshItems.isEmpty()) {
            if (onProgress != null) onProgress.run();
            return snapshot();
        }

        final TvSearchContext ctx = new TvSearchContext(cfg, a.privateMode, a.engineEpoch);
        VERIFY_COORDINATOR.execute(
                () -> {
                    List<Future<?>> jobs = new ArrayList<>(siteSnapshot.size());
                    int idx = 0;
                    for (Cms.Site site : siteSnapshot) {
                        if (site == null) continue;
                        final VerifyItem item = freshItems.get(idx++);
                        final Cms.Site targetSite = site;
                        jobs.add(
                                VERIFY_WORKERS.submit(
                                        () -> {
                                            if (activeRunId != runId) return;
                                            probeSingleSite(a, cfg, ctx, targetSite, item, runId);
                                            if (activeRunId == runId) {
                                                LAST_BY_KEY.put(item.key, item.copy());
                                                if (onProgress != null) {
                                                    try {
                                                        onProgress.run();
                                                    } catch (Throwable ignored) {
                                                    }
                                                }
                                            }
                                        }));
                    }
                    for (Future<?> f : jobs) {
                        try {
                            f.get(SITE_VERIFY_TIMEOUT_MS + 2500L, TimeUnit.MILLISECONDS);
                        } catch (Throwable ignored) {
                            f.cancel(true);
                        }
                    }
                    synchronized (LOCK) {
                        if (activeRunId == runId) {
                            verifyRunning = false;
                            verifyFinishedAt = System.currentTimeMillis();
                        }
                    }
                    if (onProgress != null) {
                        try {
                            onProgress.run();
                        } catch (Throwable ignored) {
                        }
                    }
                });
        return snapshot();
    }

    private static void probeSingleSite(
            final MainActivity a,
            final Cms.Config cfg,
            final TvSearchContext ctx,
            final Cms.Site site,
            final VerifyItem item,
            final int runId) {
        if (activeRunId != runId) return;
        if (!SourceController.available(a, cfg, site)) {
            item.status = STATUS_UNSUPPORTED;
            item.latencyMs = 0L;
            item.detail = SourceController.siteSupportSummary(a, cfg, site);
            return;
        }
        final long startNs = System.nanoTime();
        Future<String[]> probe =
                VERIFY_PROBES.submit(
                        () -> {
                            SourceEngine eng = SourceController.engine(a, site, ctx);
                            String raw = eng.home();
                            if (raw == null || raw.trim().isEmpty()) {
                                return new String[] {STATUS_EMPTY, "返回为空"};
                            }
                            int catCount = 0;
                            int vodCount = 0;
                            try {
                                List<Cms.Category> cats = Cms.categories(raw);
                                catCount = cats == null ? 0 : cats.size();
                            } catch (Throwable ignored) {
                            }
                            try {
                                Cms.Listing list = Cms.listing(raw);
                                vodCount =
                                        (list == null || list.videos == null)
                                                ? 0
                                                : list.videos.size();
                            } catch (Throwable ignored) {
                            }
                            if (catCount > 0 || vodCount > 0) {
                                return new String[] {
                                    STATUS_OK, "分类 " + catCount + " · 影片 " + vodCount
                                };
                            }
                            return new String[] {STATUS_EMPTY, "无分类与片单"};
                        });
        try {
            String[] outcome = probe.get(SITE_VERIFY_TIMEOUT_MS, TimeUnit.MILLISECONDS);
            long ms = Math.max(1L, TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs));
            item.status = outcome[0];
            item.latencyMs = ms;
            item.detail = outcome[1];
        } catch (TimeoutException timeout) {
            probe.cancel(true);
            item.status = STATUS_FAIL;
            item.latencyMs = SITE_VERIFY_TIMEOUT_MS;
            item.detail = "请求超时 (>" + (SITE_VERIFY_TIMEOUT_MS / 1000L) + "s)";
        } catch (Throwable err) {
            probe.cancel(true);
            long ms = Math.max(1L, TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs));
            Throwable cause = err.getCause() != null ? err.getCause() : err;
            String msg = SourceController.message(cause);
            if (msg == null || msg.trim().isEmpty()) msg = "连接或解析失败";
            if (msg.length() > 64) msg = msg.substring(0, 64) + "…";
            item.status = STATUS_FAIL;
            item.latencyMs = ms;
            item.detail = msg;
        }
    }

    static List<String> collectCleanableSiteKeys(
            MainActivity a, boolean includeEmpty, boolean includeUnsupported) {
        List<String> keys = new ArrayList<>();
        if (a == null || a.config == null || a.config.sites == null) return keys;
        VerifySnapshot snap = snapshot();
        boolean hasVerifyData = !snap.items.isEmpty() && snap.checked > 0;
        Set<String> selected = new LinkedHashSet<>();
        if (hasVerifyData) {
            Map<String, VerifyItem> byKey = new LinkedHashMap<>();
            for (VerifyItem it : snap.items) byKey.put(it.key, it);
            for (Cms.Site s : a.config.sites) {
                if (s == null) continue;
                VerifyItem vi = byKey.get(s.key);
                if (vi == null) continue;
                if (STATUS_FAIL.equals(vi.status)
                        || (includeEmpty && STATUS_EMPTY.equals(vi.status))
                        || (includeUnsupported && STATUS_UNSUPPORTED.equals(vi.status))) {
                    selected.add(s.key);
                }
            }
        } else {
            for (Cms.Site s : a.config.sites) {
                if (s == null) continue;
                if (!SourceController.available(a, a.config, s)) {
                    selected.add(s.key);
                }
            }
        }
        keys.addAll(selected);
        return keys;
    }

    static CleanResult cleanFailedSites(
            MainActivity a, boolean includeEmpty, boolean includeUnsupported) {
        if (a == null || a.config == null) {
            return new CleanResult(0, 0, 0L, "当前未加载片源配置");
        }
        List<String> toRemove = collectCleanableSiteKeys(a, includeEmpty, includeUnsupported);
        if (toRemove.isEmpty()) {
            return new CleanResult(
                    0,
                    a.config.sites.size(),
                    0L,
                    "未发现可清理的失效/不可用线路（可先执行一键核验）");
        }
        int removed = SourcePicker.removeSitesProgrammatic(a, toRemove);
        int remaining = a.config != null ? a.config.sites.size() : 0;
        return new CleanResult(
                removed,
                remaining,
                0L,
                "已清理 " + removed + " 条失效线路，剩余 " + remaining + " 条（可在管理线路中恢复）");
    }

    static CacheStats measureCacheStats(Context context) {
        TvCacheManager.CacheReport r = TvCacheManager.measure(context);
        return new CacheStats(
                r.totalBytes, r.fileCount, r.posterBytes, r.artworkBytes, r.snapshotBytes);
    }

    static CleanResult cleanAllCaches(MainActivity a) {
        TvCacheManager.CleanOutcome out = TvCacheManager.cleanManual(a, TvCacheManager.CATEGORY_ALL);
        return new CleanResult(out.deletedFiles, 0, out.freedBytes, out.message);
    }

    static void showVerifyDialog(final MainActivity a, final Runnable onChanged) {
        if (a == null || a.isFinishing()) return;
        if (a.config == null || a.config.sites == null || a.config.sites.isEmpty()) {
            a.toast("当前暂无可核验的线路");
            return;
        }
        LinearLayout body = a.vertical();
        body.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

        final TextView statusTv = a.text("正在并发核验全部线路可用性…", 14.5f, MainActivity.WHITE);
        statusTv.setTypeface(null, Typeface.BOLD);
        body.addView(statusTv);

        final TextView summaryTv = a.text("", 12.5f, 0xffb8c5d9);
        summaryTv.setPadding(0, a.dp(6), 0, a.dp(10));
        body.addView(summaryTv);

        final LinearLayout listBox = a.vertical();
        body.addView(listBox, new LinearLayout.LayoutParams(-1, -2));

        final AppDialog[] holder = new AppDialog[1];
        final Runnable renderSnapshot =
                () -> {
                    if (a.isFinishing() || holder[0] == null || !holder[0].isShowing()) return;
                    VerifySnapshot s = snapshot();
                    statusTv.setText(
                            s.running
                                    ? ("正在核验 " + s.checked + " / " + s.total + " 条线路…")
                                    : ("核验完成（共 " + s.total + " 条线路）"));
                    summaryTv.setText(
                            "✓ 正常 "
                                    + s.okCount
                                    + "   ·   ○ 空数据 "
                                    + s.emptyCount
                                    + "   ·   ✕ 失效/超时 "
                                    + s.failCount
                                    + "   ·   不可用 "
                                    + s.unsupportedCount);
                    listBox.removeAllViews();
                    int shown = 0;
                    for (VerifyItem it : s.items) {
                        if (STATUS_PENDING.equals(it.status)) continue;
                        if (shown >= 36) break;
                        shown++;
                        LinearLayout row = a.row();
                        row.setGravity(Gravity.CENTER_VERTICAL);
                        row.setPadding(a.dp(10), a.dp(6), a.dp(10), a.dp(6));
                        row.setBackground(a.bg(0x18ffffff, 8));
                        String badge;
                        int col;
                        if (STATUS_OK.equals(it.status)) {
                            badge = "✓ " + it.latencyMs + "ms";
                            col = 0xff6ee7b7;
                        } else if (STATUS_EMPTY.equals(it.status)) {
                            badge = "○ 空内容";
                            col = 0xfffcd34d;
                        } else if (STATUS_UNSUPPORTED.equals(it.status)) {
                            badge = "— 暂不支持";
                            col = 0xff94a3b8;
                        } else {
                            badge = "✕ 失效";
                            col = 0xfffca5a5;
                        }
                        TextView nameTv = a.text(it.name, 13f, MainActivity.WHITE);
                        nameTv.setSingleLine(true);
                        row.addView(nameTv, new LinearLayout.LayoutParams(0, -2, 1f));
                        TextView stTv = a.text(badge, 12f, col);
                        stTv.setSingleLine(true);
                        row.addView(stTv, new LinearLayout.LayoutParams(-2, -2));
                        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                        rlp.bottomMargin = a.dp(4);
                        listBox.addView(row, rlp);
                    }
                    if (s.checked > 36) {
                        TextView more =
                                a.text("（仅展示前 36 条，手机扫码可查看完整明细并筛选）", 11.5f, 0xff94a3b8);
                        more.setPadding(a.dp(4), a.dp(4), 0, 0);
                        listBox.addView(more);
                    }
                };

        holder[0] =
                new AppDialog.Builder(a)
                        .setTitle("一键核验线路")
                        .setWide(true)
                        .setView(body)
                        .setPositiveButton(
                                "一键清理失效源",
                                (d, w) -> {
                                    cancelVerify();
                                    CleanResult res = cleanFailedSites(a, false, true);
                                    a.toast(res.message);
                                    if (onChanged != null) onChanged.run();
                                })
                        .setNeutralButton(
                                "手机扫码看明细",
                                (d, w) -> TvRemoteConfigDialog.show(a, onChanged))
                        .setNegativeButton(
                                "关闭",
                                (d, w) -> {
                                    cancelVerify();
                                    if (onChanged != null) onChanged.run();
                                })
                        .create();
        holder[0].setOnDismissListener(d -> cancelVerify());
        holder[0].show();
        renderSnapshot.run();
        startVerify(
                a,
                () -> {
                    if (a.ui != null) a.ui.post(renderSnapshot);
                });
    }

    static void showCleanDialog(final MainActivity a, final Runnable onChanged) {
        if (a == null || a.isFinishing()) return;
        CacheStats stats = measureCacheStats(a);
        int cleanableFail = collectCleanableSiteKeys(a, false, true).size();
        String[] actions =
                new String[] {
                    "清理失效与不可用线路（当前可清理 " + cleanableFail + " 条）",
                    "立即清理全部缓存（" + formatBytes(stats.totalBytes) + "）",
                    "缓存管理：设置自动清理与缓存上限（"
                            + TvCacheManager.limitLabel(TvCacheManager.getCacheLimitMb(a))
                            + " · "
                            + TvCacheManager.autoModeLabel(TvCacheManager.getAutoMode(a))
                            + "）",
                    "清空全站搜索历史记录",
                    "打开手机扫码全能配置控制台（支持勾选清理）"
                };
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("一键清理")
                .setMessage("清理失效线路不会删除订阅文件，后续可在「管理线路 → 恢复已删除的线路」随时找回。")
                .setItems(
                        actions,
                        (d, idx) -> {
                            if (idx == 0) {
                                CleanResult res = cleanFailedSites(a, false, true);
                                a.toast(res.message);
                                if (onChanged != null) onChanged.run();
                            } else if (idx == 1) {
                                a.worker.execute(
                                        () -> {
                                            CleanResult res = cleanAllCaches(a);
                                            a.ui.post(
                                                    () -> {
                                                        if (a.isFinishing()) return;
                                                        a.toast(res.message);
                                                        if (onChanged != null) onChanged.run();
                                                    });
                                        });
                            } else if (idx == 2) {
                                TvCacheManager.showDialog(a, onChanged);
                            } else if (idx == 3) {
                                if (a.prefs != null) {
                                    a.prefs.edit().remove(Prefs.GLOBAL_SEARCH_HISTORY).apply();
                                }
                                a.toast("已清空搜索历史记录");
                                if (onChanged != null) onChanged.run();
                            } else {
                                TvRemoteConfigDialog.show(a, onChanged);
                            }
                        })
                .setNegativeButton("返回", null)
                .show();
    }
}
