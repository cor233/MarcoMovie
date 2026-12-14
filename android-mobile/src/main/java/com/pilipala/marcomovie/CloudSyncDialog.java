package com.pilipala.marcomovie;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import com.pilipala.source.WebdavBindCrypto;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.lang.ref.WeakReference;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

/**
 * UI dialog and background coordinator for multi-device WebDAV cloud sync and LAN peer-to-peer
 * bidirectional sync ({@code marco-movie-sync} v2: watch history, favorites, and optional public
 * subscriptions).
 */
final class CloudSyncDialog {
    static final CloudSync.SyncRuntime RUNTIME = new CloudSync.SyncRuntime();
    private static final ExecutorService SYNC_EXEC = RUNTIME.syncExec;
    private static volatile Handler mainHandler;

    private static Handler mainHandler() {
        Handler h = mainHandler;
        if (h == null) {
            h = new Handler(Looper.getMainLooper());
            mainHandler = h;
        }
        return h;
    }

    private static final CloudSync.DelayScheduler MAIN_SCHEDULER =
            new CloudSync.DelayScheduler() {
                @Override
                public void postDelayed(Runnable task, long delayMs) {
                    mainHandler().postDelayed(task, delayMs);
                }

                @Override
                public void removeCallbacks(Runnable task) {
                    mainHandler().removeCallbacks(task);
                }
            };

    interface BooleanCallback {
        void onResult(boolean value);
    }

    interface SyncResultListener {
        void onDone(boolean ok, String summaryOrError);
    }

    private static final AtomicBoolean IN_FLIGHT = new AtomicBoolean(false);
    private static final AtomicBoolean PENDING_RESYNC = new AtomicBoolean(false);
    private static final List<Runnable> PENDING_COMPLETE_CALLBACKS =
            Collections.synchronizedList(new ArrayList<>());
    private static final List<SyncResultListener> PENDING_RESULT_LISTENERS =
            Collections.synchronizedList(new ArrayList<>());
    private static final ExecutorService CRED_EXEC =
            java.util.concurrent.Executors.newSingleThreadExecutor(
                    r -> {
                        Thread t = new Thread(r, "cloud-sync-cred");
                        t.setDaemon(true);
                        return t;
                    });
    private static WeakReference<android.app.Dialog> activeDialogRef;
    private static WeakReference<MainActivity> activeDialogOwnerRef;
    private static WeakReference<MainActivity> lastExitPushActivityRef;

    static void cancel() {
        cancel(null);
    }

    static void cancel(MainActivity a) {
        RUNTIME.cancelOwned(a);
        if (activeDialogRef != null) {
            MainActivity dialogOwner =
                    activeDialogOwnerRef == null ? null : activeDialogOwnerRef.get();
            if (a == null || dialogOwner == null || dialogOwner == a) {
                android.app.Dialog d = activeDialogRef.get();
                if (d != null) {
                    try {
                        d.dismiss();
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Failed to dismiss active CloudSyncDialog", e);
                    }
                }
                activeDialogRef = null;
                activeDialogOwnerRef = null;
            }
        }
    }

    private CloudSyncDialog() {}

    static boolean isConfigured(MainActivity a) {
        if (a == null || a.prefs == null) return false;
        String url = a.prefs.getString(Prefs.WEBDAV_URL, "").trim();
        return !url.isEmpty();
    }

    static boolean isAutoEnabled(MainActivity a) {
        return a != null && a.prefs != null && a.prefs.getBoolean(Prefs.WEBDAV_AUTO, true);
    }

    static final String PREF_WEBDAV_SYNC_HISTORY = "webdav_sync_history";

    static boolean isSyncSubscriptionsEnabled(MainActivity a) {
        return a != null && a.prefs != null && a.prefs.getBoolean(Prefs.WEBDAV_SYNC_SUBS, true);
    }

    static boolean isSyncHistoryEnabled(MainActivity a) {
        return a == null || a.prefs == null || a.prefs.getBoolean(PREF_WEBDAV_SYNC_HISTORY, true);
    }

    static String statusSummary(MainActivity a) {
        if (a == null || a.prefs == null) return "未配置";
        if (a.privateMode) return "隐私空间已隔离（不参与云同步）";
        if (!isConfigured(a)) return "支持坚果云 / Nextcloud / Alist / 群晖 WebDAV 与局域网互传";
        boolean auto = a.prefs.getBoolean(Prefs.WEBDAV_AUTO, true);
        boolean subs = a.prefs.getBoolean(Prefs.WEBDAV_SYNC_SUBS, true);
        boolean hist = a.prefs.getBoolean(PREF_WEBDAV_SYNC_HISTORY, true);
        long lastTs = a.prefs.getLong(Prefs.SYNC_LAST_TIME, 0L);
        String lastStatus = a.prefs.getString(Prefs.SYNC_LAST_STATUS, "");
        if (lastStatus.startsWith("失败")) {
            return lastStatus;
        }
        String scope = (subs && hist) ? " · 含订阅源" : (subs ? " · 仅同步源" : " · 仅进度收藏");
        String mode = (auto ? "自动云同步" : "手动云同步") + scope;
        if (lastTs > 0L) {
            String timeStr =
                    new SimpleDateFormat("MM-dd HH:mm", Locale.CHINA).format(new Date(lastTs));
            return mode
                    + " · 上次 "
                    + timeStr
                    + (lastStatus.isEmpty() ? "" : " (" + lastStatus + ")");
        }
        return mode + (lastStatus.isEmpty() ? " · 待首次同步" : " · " + lastStatus);
    }

    static String compactSettingsBadge(MainActivity a) {
        if (a == null || a.prefs == null) return "未配置";
        if (a.privateMode) return "隐私空间";
        if (!isConfigured(a)) return "未配置";
        String lastStatus = a.prefs.getString(Prefs.SYNC_LAST_STATUS, "");
        if (lastStatus.startsWith("失败")) return "同步异常";
        long lastTs = a.prefs.getLong(Prefs.SYNC_LAST_TIME, 0L);
        if (lastTs <= 0L) return "待首次同步";
        return isAutoEnabled(a) ? "已同步 · 自动" : "已同步 · 手动";
    }

    /**
     * Atomically removes one watch-history item and records its {@code hist:} tombstone in a single
     * {@link WatchHistory#STORAGE_EXECUTOR} step so {@link CloudSync#mergeSerial} can never
     * interleave and resurrect the deleted item.
     */
    static boolean removeHistoryWithTombstoneSync(
            SharedPreferences prefs, boolean privateMode, String itemKey, long deletedAt) {
        if (prefs == null || itemKey == null || itemKey.isEmpty()) return false;
        String currentJson = prefs.getString(Prefs.WATCH_HISTORY, "[]");
        long entryUpdated = 0L;
        for (WatchHistory.Entry e : WatchHistory.read(currentJson)) {
            if (itemKey.equals(e.key())) {
                entryUpdated = Math.max(entryUpdated, e.updated);
                break;
            }
        }
        String nextJson = WatchHistory.remove(currentJson, itemKey);
        SharedPreferences.Editor ed = prefs.edit();
        if (nextJson != null) {
            ed.putString(Prefs.WATCH_HISTORY, nextJson);
        }
        if (!privateMode) {
            String nextTombs =
                    CloudSync.Tombstones.recordHistoryDelete(
                            prefs.getString(Prefs.SYNC_TOMBSTONES, ""),
                            itemKey,
                            Math.max(deletedAt, entryUpdated));
            ed.putString(Prefs.SYNC_TOMBSTONES, nextTombs);
        }
        ed.commit();
        WatchHistory.bumpRevision();
        return true;
    }

    static void removeHistoryWithTombstone(
            final MainActivity a, final String itemKey, final Runnable onUiComplete) {
        if (a == null || a.prefs == null || itemKey == null || itemKey.isEmpty()) {
            if (onUiComplete != null) mainHandler().post(onUiComplete);
            return;
        }
        final SharedPreferences prefs = a.prefs;
        final boolean isPrivate = a.privateMode;
        final long deletedAt = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    try {
                        removeHistoryWithTombstoneSync(prefs, isPrivate, itemKey, deletedAt);
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Atomic history remove with tombstone failed", e);
                    }
                    mainHandler()
                            .post(
                                    () -> {
                                        if (onUiComplete != null
                                                && !a.isFinishing()
                                                && !a.isDestroyed()) {
                                            onUiComplete.run();
                                        }
                                        if (!isPrivate) {
                                            scheduleAutoPush(a, true);
                                        }
                                    });
                });
    }

    /**
     * Atomically clears all local watch history and records {@code hist:} tombstones for every
     * cleared item in one {@link WatchHistory#STORAGE_EXECUTOR} step.
     */
    static int clearHistoryWithTombstoneSync(
            SharedPreferences prefs, boolean privateMode, long clearedAt) {
        if (prefs == null) return 0;
        List<WatchHistory.Entry> previous =
                WatchHistory.read(prefs.getString(Prefs.WATCH_HISTORY, "[]"));
        WatchHistory.setCorrupted(false);
        SharedPreferences.Editor ed =
                prefs.edit()
                        .putString(Prefs.WATCH_HISTORY, "[]")
                        .putBoolean(WatchHistory.CORRUPTED_PREF, false);
        if (!privateMode && !previous.isEmpty()) {
            String nextTombs =
                    CloudSync.Tombstones.recordHistoryClear(
                            prefs.getString(Prefs.SYNC_TOMBSTONES, ""), previous, clearedAt);
            ed.putString(Prefs.SYNC_TOMBSTONES, nextTombs);
        }
        ed.commit();
        WatchHistory.bumpRevision();
        return previous.size();
    }

    static void clearHistoryWithTombstone(final MainActivity a, final Runnable onUiComplete) {
        if (a == null || a.prefs == null) {
            if (onUiComplete != null) mainHandler().post(onUiComplete);
            return;
        }
        final SharedPreferences prefs = a.prefs;
        final boolean isPrivate = a.privateMode;
        final long clearedAt = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    int clearedCount = 0;
                    try {
                        clearedCount = clearHistoryWithTombstoneSync(prefs, isPrivate, clearedAt);
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Atomic history clear with tombstones failed", e);
                    }
                    final boolean shouldPush = !isPrivate && clearedCount > 0;
                    mainHandler()
                            .post(
                                    () -> {
                                        if (onUiComplete != null
                                                && !a.isFinishing()
                                                && !a.isDestroyed()) {
                                            onUiComplete.run();
                                        }
                                        if (shouldPush) {
                                            scheduleAutoPush(a, true);
                                        }
                                    });
                });
    }

    /**
     * Atomically toggles a favorite and persists its {@code add:} / {@code fav:} tombstone in one
     * {@link WatchHistory#STORAGE_EXECUTOR} step before scheduling auto-push.
     */
    static boolean toggleFavoriteWithTombstoneSync(
            SharedPreferences prefs,
            boolean privateMode,
            String siteKey,
            Cms.Video video,
            long now) {
        if (prefs == null
                || siteKey == null
                || siteKey.isEmpty()
                || video == null
                || video.id == null
                || video.id.isEmpty()) {
            return false;
        }
        String currentFavs = prefs.getString(Prefs.FAVORITES, "[]");
        String nextFavs = Favorites.toggle(currentFavs, siteKey, video);
        boolean nowFavorited = Favorites.contains(nextFavs, siteKey, video.id);
        SharedPreferences.Editor ed = prefs.edit().putString(Prefs.FAVORITES, nextFavs);
        if (!privateMode) {
            String itemKey = siteKey + "\n" + video.id;
            String nextTombs =
                    CloudSync.Tombstones.recordFavoriteToggle(
                            prefs.getString(Prefs.SYNC_TOMBSTONES, ""), itemKey, nowFavorited, now);
            ed.putString(Prefs.SYNC_TOMBSTONES, nextTombs);
        }
        ed.apply();
        return nowFavorited;
    }

    /**
     * Idempotently removes a favorite and records its {@code fav:} delete tombstone in one
     * {@link WatchHistory#STORAGE_EXECUTOR} step. Repeated clicks or duplicate invocations after a
     * remote deletion always keep the entry absent and never flip it back to favorited.
     *
     * @return always {@code false} (item is absent after removal)
     */
    static boolean removeFavoriteWithTombstoneSync(
            SharedPreferences prefs,
            boolean privateMode,
            String siteKey,
            String videoId,
            long now) {
        if (prefs == null
                || siteKey == null
                || siteKey.isEmpty()
                || videoId == null
                || videoId.isEmpty()) {
            return false;
        }
        String currentFavs = prefs.getString(Prefs.FAVORITES, "[]");
        String nextFavs = Favorites.remove(currentFavs, siteKey, videoId);
        SharedPreferences.Editor ed = prefs.edit().putString(Prefs.FAVORITES, nextFavs);
        if (!privateMode) {
            String itemKey = siteKey + "\n" + videoId;
            String nextTombs =
                    CloudSync.Tombstones.recordFavoriteToggle(
                            prefs.getString(Prefs.SYNC_TOMBSTONES, ""), itemKey, false, now);
            ed.putString(Prefs.SYNC_TOMBSTONES, nextTombs);
        }
        ed.apply();
        return false;
    }

    static void removeFavoriteWithTombstone(
            final MainActivity a,
            final String siteKey,
            final String videoId,
            final Runnable onUiComplete) {
        if (a == null
                || a.prefs == null
                || siteKey == null
                || siteKey.isEmpty()
                || videoId == null
                || videoId.isEmpty()) {
            if (onUiComplete != null) mainHandler().post(onUiComplete);
            return;
        }
        final SharedPreferences prefs = a.prefs;
        final boolean isPrivate = a.privateMode;
        final long now = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    try {
                        removeFavoriteWithTombstoneSync(prefs, isPrivate, siteKey, videoId, now);
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Atomic favorite remove with tombstone failed", e);
                    }
                    mainHandler()
                            .post(
                                    () -> {
                                        if (onUiComplete != null
                                                && !a.isFinishing()
                                                && !a.isDestroyed()) {
                                            onUiComplete.run();
                                        }
                                        if (!isPrivate) {
                                            scheduleAutoPush(a, true);
                                        }
                                    });
                });
    }

    static void toggleFavoriteWithTombstone(
            final MainActivity a,
            final String siteKey,
            final Cms.Video video,
            final BooleanCallback onUiComplete) {
        if (a == null
                || a.prefs == null
                || siteKey == null
                || siteKey.isEmpty()
                || video == null
                || video.id == null
                || video.id.isEmpty()) {
            return;
        }
        final SharedPreferences prefs = a.prefs;
        final boolean isPrivate = a.privateMode;
        final long now = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    boolean faved = false;
                    try {
                        faved =
                                toggleFavoriteWithTombstoneSync(
                                        prefs, isPrivate, siteKey, video, now);
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Atomic favorite toggle with tombstone failed", e);
                    }
                    final boolean finalFaved = faved;
                    mainHandler()
                            .post(
                                    () -> {
                                        if (onUiComplete != null
                                                && !a.isFinishing()
                                                && !a.isDestroyed()) {
                                            onUiComplete.onResult(finalFaved);
                                        }
                                        if (!isPrivate) {
                                            scheduleAutoPush(a, true);
                                        }
                                    });
                });
    }

    /** Records a local watch-history deletion tombstone and schedules an auto-push. */
    static void onHistoryDeleted(final MainActivity a, final String itemKey) {
        if (a == null || a.privateMode || a.prefs == null || itemKey == null || itemKey.isEmpty())
            return;
        final SharedPreferences prefs = a.prefs;
        final long deletedAt = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    try {
                        String next =
                                CloudSync.Tombstones.recordHistoryDelete(
                                        prefs.getString(Prefs.SYNC_TOMBSTONES, ""),
                                        itemKey,
                                        deletedAt);
                        prefs.edit().putString(Prefs.SYNC_TOMBSTONES, next).apply();
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Failed to persist history deletion tombstone", e);
                    }
                    mainHandler().post(() -> scheduleAutoPush(a, true));
                });
    }

    /** Records deletion tombstones for all cleared watch-history items and schedules auto-push. */
    static void onHistoryCleared(
            final MainActivity a, final List<WatchHistory.Entry> previousEntries) {
        if (a == null || a.privateMode || a.prefs == null) return;
        if (previousEntries == null || previousEntries.isEmpty()) return;
        final SharedPreferences prefs = a.prefs;
        final List<WatchHistory.Entry> snapshot = new ArrayList<>(previousEntries);
        final long clearedAt = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    try {
                        String next =
                                CloudSync.Tombstones.recordHistoryClear(
                                        prefs.getString(Prefs.SYNC_TOMBSTONES, ""),
                                        snapshot,
                                        clearedAt);
                        prefs.edit().putString(Prefs.SYNC_TOMBSTONES, next).apply();
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Failed to persist history clear tombstones", e);
                    }
                    mainHandler().post(() -> scheduleAutoPush(a, true));
                });
    }

    /** Records a local favorite addition/removal timestamp and schedules auto-push. */
    static void onFavoriteToggled(
            final MainActivity a, String siteKey, String videoId, final boolean nowFavorited) {
        if (a == null
                || a.privateMode
                || a.prefs == null
                || siteKey == null
                || videoId == null
                || siteKey.isEmpty()
                || videoId.isEmpty()) return;
        final SharedPreferences prefs = a.prefs;
        final String itemKey = siteKey + "\n" + videoId;
        final long now = System.currentTimeMillis();
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    try {
                        String nextTomb =
                                CloudSync.Tombstones.recordFavoriteToggle(
                                        prefs.getString(Prefs.SYNC_TOMBSTONES, ""),
                                        itemKey,
                                        nowFavorited,
                                        now);
                        prefs.edit().putString(Prefs.SYNC_TOMBSTONES, nextTomb).apply();
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Failed to persist favorite tombstone", e);
                    }
                    mainHandler().post(() -> scheduleAutoPush(a, true));
                });
    }

    /** Clears any prior deletion tombstone when a public subscription is imported or updated. */
    static void onSubscriptionSaved(final MainActivity a, String origin, String raw) {
        if (a == null || a.privateMode || a.prefs == null) return;
        if (ConfigLibrary.isLocalFileOrigin(origin)) return;
        try {
            String cleanUrl = origin != null && Cms.isHttp(origin.trim()) ? origin.trim() : "";
            String publicRaw = CloudSync.sanitizePublicRawConfig(raw);
            if (cleanUrl.isEmpty() && publicRaw.isEmpty()) return;
            final String subId = ConfigLibrary.identity(cleanUrl, publicRaw);
            final SharedPreferences prefs = a.prefs;
            final boolean shouldPush = isSyncSubscriptionsEnabled(a);
            WatchHistory.STORAGE_EXECUTOR.execute(
                    () -> {
                        try {
                            String nextTomb =
                                    CloudSync.Tombstones.recordSubscriptionUpsert(
                                            prefs.getString(Prefs.SYNC_TOMBSTONES, ""), subId);
                            prefs.edit().putString(Prefs.SYNC_TOMBSTONES, nextTomb).apply();
                        } catch (Exception e) {
                            AppLog.w("CloudSync", "Failed to persist subscription upsert", e);
                        }
                        if (shouldPush) {
                            mainHandler().post(() -> scheduleAutoPush(a, true));
                        }
                    });
        } catch (Exception e) {
            AppLog.w("CloudSync", "onSubscriptionSaved failed", e);
        }
    }

    /** Records a subscription deletion tombstone so deleted subscriptions do not resurrect. */
    static void onSubscriptionDeleted(final MainActivity a, final String subId) {
        if (a == null || a.privateMode || a.prefs == null || subId == null || subId.isEmpty())
            return;
        final SharedPreferences prefs = a.prefs;
        final long now = System.currentTimeMillis();
        final boolean shouldPush = isSyncSubscriptionsEnabled(a);
        WatchHistory.STORAGE_EXECUTOR.execute(
                () -> {
                    try {
                        String nextTomb =
                                CloudSync.Tombstones.recordSubscriptionDelete(
                                        prefs.getString(Prefs.SYNC_TOMBSTONES, ""), subId, now);
                        prefs.edit().putString(Prefs.SYNC_TOMBSTONES, nextTomb).apply();
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "Failed to persist subscription delete tombstone", e);
                    }
                    if (shouldPush) {
                        mainHandler().post(() -> scheduleAutoPush(a, true));
                    }
                });
    }

    /** Schedules a background WebDAV sync when automatic cloud sync is enabled. */
    static void scheduleAutoPush(final MainActivity a, boolean immediate) {
        if (a == null || a.isDestroyed() || a.isFinishing() || a.privateMode || a.prefs == null)
            return;
        if (!isConfigured(a) || !a.prefs.getBoolean(Prefs.WEBDAV_AUTO, true)) return;
        long delayMs =
                RUNTIME.tracker.computeDelayMs(
                        System.currentTimeMillis(),
                        immediate,
                        a.prefs.getInt(Prefs.WEBDAV_INTERVAL_MINUTES, 5));
        final WeakReference<MainActivity> weakAct = new WeakReference<>(a);
        RUNTIME.scheduleOwned(
                a,
                MAIN_SCHEDULER,
                delayMs,
                () -> {
                    MainActivity act = weakAct.get();
                    if (act != null
                            && !act.isFinishing()
                            && !act.isDestroyed()
                            && !act.privateMode) {
                        runWebdavSync(act, true, null);
                    }
                });
    }

    /**
     * Submits a final un-cancellable WebDAV push using Application Context when exiting an
     * Activity ({@code isFinishing} / {@code onDestroy}).
     */
    static synchronized void pushOnExit(MainActivity a) {
        if (a == null || a.privateMode || a.switchingPrivacy || a.prefs == null) return;
        if (lastExitPushActivityRef != null && lastExitPushActivityRef.get() == a) {
            return;
        }
        final Context appCtx = a.getApplicationContext() != null ? a.getApplicationContext() : a;
        final SharedPreferences appPrefs =
                appCtx.getSharedPreferences(Prefs.FILE, Context.MODE_PRIVATE);
        final String url = appPrefs.getString(Prefs.WEBDAV_URL, "").trim();
        final boolean auto = appPrefs.getBoolean(Prefs.WEBDAV_AUTO, true);
        if (url.isEmpty() || !auto) return;
        lastExitPushActivityRef = new WeakReference<>(a);
        RUNTIME.cancelOwned(a);
        final String user = appPrefs.getString(Prefs.WEBDAV_USER, "").trim();
        final boolean syncSubs = appPrefs.getBoolean(Prefs.WEBDAV_SYNC_SUBS, true);
        final boolean syncHist = appPrefs.getBoolean(PREF_WEBDAV_SYNC_HISTORY, true);
        final File filesDir = appCtx.getFilesDir();

        SYNC_EXEC.execute(
                () -> {
                    if (!IN_FLIGHT.compareAndSet(false, true)) {
                        PENDING_RESYNC.set(true);
                        return;
                    }
                    final String pass = SecureStorage.getWebdavPass(appCtx);
                    if (SecureStorage.consumeReenterPasswordRequired(appCtx)) {
                        RUNTIME.tracker.onFailure(System.currentTimeMillis());
                        appPrefs.edit()
                                .putString(
                                        Prefs.SYNC_LAST_STATUS,
                                        "失败: " + SecureStorage.REENTER_PASSWORD_MESSAGE)
                                .apply();
                        IN_FLIGHT.set(false);
                        return;
                    }
                    final long startMs = System.currentTimeMillis();
                    RUNTIME.tracker.onAttemptStart(startMs);
                    try {
                        final List<CloudSync.SubscriptionItem> localSubs =
                                syncSubs
                                        ? collectPublicSubscriptionsFromDisk(filesDir, appPrefs)
                                        : null;
                        CloudSync.MergeResult merged =
                                CloudSync.syncWebdav(
                                        url,
                                        user,
                                        pass,
                                        remoteJson -> {
                                            CloudSync.MergeResult res =
                                                    CloudSync.mergeSerial(
                                                            WatchHistory.STORAGE_EXECUTOR,
                                                            buildPrefsStore(appPrefs),
                                                            localSubs,
                                                            syncSubs,
                                                            syncHist,
                                                            remoteJson,
                                                            startMs);
                                            if (syncSubs
                                                    && res.subscriptions != null
                                                    && filesDir != null) {
                                                persistMergedSubscriptionsToLibrary(
                                                        filesDir,
                                                        res.subscriptions,
                                                        res.tombstonesJson);
                                            }
                                            return res;
                                        });
                        long doneMs = System.currentTimeMillis();
                        RUNTIME.tracker.onSuccess(doneMs);
                        String okSummary = formatCounts("同步成功", merged, syncSubs);
                        appPrefs.edit()
                                .putLong(Prefs.SYNC_LAST_TIME, doneMs)
                                .putString(Prefs.SYNC_LAST_STATUS, okSummary)
                                .apply();
                    } catch (Exception e) {
                        RUNTIME.tracker.onFailure(System.currentTimeMillis());
                        AppLog.w("CloudSync", "Exit WebDAV sync failed", e);
                        String errMsg =
                                e.getMessage() == null
                                        ? e.getClass().getSimpleName()
                                        : e.getMessage();
                        appPrefs.edit().putString(Prefs.SYNC_LAST_STATUS, "失败: " + errMsg).apply();
                    } finally {
                        IN_FLIGHT.set(false);
                    }
                });
    }

    /** Silently pulls and merges cloud state shortly after app launch. */
    static void pullOnStartup(final MainActivity a) {
        if (a == null || a.isDestroyed() || a.isFinishing() || a.privateMode || a.prefs == null)
            return;
        if (!isConfigured(a) || !a.prefs.getBoolean(Prefs.WEBDAV_AUTO, true)) return;
        final WeakReference<MainActivity> weakAct = new WeakReference<>(a);
        mainHandler()
                .postDelayed(
                        () -> {
                            MainActivity act = weakAct.get();
                            if (act != null
                                    && !act.isFinishing()
                                    && !act.isDestroyed()
                                    && !act.privateMode) {
                                runWebdavSync(
                                        act,
                                        true,
                                        () -> {
                                            if (act.current != null
                                                    && act.current.home
                                                    && act.player == null) {
                                                act.refresh();
                                            }
                                        });
                            }
                        },
                        1800L);
    }

    /** Collects non-private subscriptions from {@link ConfigLibrary} and active config. */
    static List<CloudSync.SubscriptionItem> collectPublicSubscriptions(MainActivity a) {
        List<CloudSync.SubscriptionItem> out = new ArrayList<>();
        if (a == null || a.privateMode || a.configStore == null) return out;
        try {
            ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
            if (a.config != null
                    && a.config.raw != null
                    && !a.config.raw.isEmpty()
                    && !ConfigLibrary.isLocalFileOrigin(a.configOrigin)) {
                try {
                    library.rememberIfAbsent(
                            a.config.raw,
                            a.configOrigin,
                            SourceController.configName(a.config),
                            a.prefs.getString(Prefs.SELECTED_SITE, ""));
                } catch (Exception e) {
                    AppLog.w("CloudSync", "rememberIfAbsent active config failed", e);
                }
            }
            String activeId = "";
            if (a.config != null && a.config.raw != null && !a.config.raw.isEmpty()) {
                try {
                    activeId = ConfigLibrary.identity(a.configOrigin, a.config.raw);
                } catch (Exception e) {
                    AppLog.w("CloudSync", "identity active config failed", e);
                }
            }
            String currentSelectedSite = a.prefs.getString(Prefs.SELECTED_SITE, "");
            for (ConfigLibrary.Entry entry : library.entries()) {
                if (ConfigLibrary.isLocalFileOrigin(entry.origin)) {
                    continue;
                }
                try {
                    String raw = library.raw(entry);
                    String sel =
                            entry.id.equals(activeId) && !currentSelectedSite.isEmpty()
                                    ? currentSelectedSite
                                    : entry.selected;
                    CloudSync.SubscriptionItem item =
                            CloudSync.SubscriptionItem.create(
                                    entry.name, entry.origin, raw, true, sel, entry.updated);
                    if (item != null) out.add(item);
                } catch (Exception e) {
                    AppLog.w("CloudSync", "collectPublicSubscriptions entry failed", e);
                }
            }
        } catch (Exception e) {
            AppLog.w("CloudSync", "collectPublicSubscriptions failed", e);
        }
        return out;
    }

    private static List<CloudSync.SubscriptionItem> collectPublicSubscriptionsFromDisk(
            File filesDir, SharedPreferences prefs) {
        List<CloudSync.SubscriptionItem> out = new ArrayList<>();
        if (filesDir == null || prefs == null) return out;
        try {
            ConfigLibrary library = new ConfigLibrary(filesDir);
            String currentSelectedSite = prefs.getString(Prefs.SELECTED_SITE, "");
            for (ConfigLibrary.Entry entry : library.entries()) {
                if (ConfigLibrary.isLocalFileOrigin(entry.origin)) {
                    continue;
                }
                try {
                    String raw = library.raw(entry);
                    String sel =
                            (entry.selected == null || entry.selected.isEmpty())
                                    ? currentSelectedSite
                                    : entry.selected;
                    CloudSync.SubscriptionItem item =
                            CloudSync.SubscriptionItem.create(
                                    entry.name, entry.origin, raw, true, sel, entry.updated);
                    if (item != null) out.add(item);
                } catch (Exception e) {
                    AppLog.w("CloudSync", "collectPublicSubscriptionsFromDisk entry failed", e);
                }
            }
        } catch (Exception e) {
            AppLog.w("CloudSync", "collectPublicSubscriptionsFromDisk failed", e);
        }
        return out;
    }

    private static void persistMergedSubscriptionsToLibrary(
            File filesDir, List<CloudSync.SubscriptionItem> mergedSubs, String tombstonesJson) {
        if (filesDir == null || mergedSubs == null) return;
        try {
            ConfigLibrary library = new ConfigLibrary(filesDir);
            CloudSync.Tombstones tombs = CloudSync.Tombstones.read(tombstonesJson);
            Set<String> keepIds = new HashSet<>();
            for (CloudSync.SubscriptionItem sub : mergedSubs) {
                if (sub == null) continue;
                String raw = sub.rawContent == null ? "" : sub.rawContent.trim();
                String origin = sub.url == null ? "" : sub.url.trim();
                if (raw.isEmpty()) continue;
                try {
                    Cms.Config parsed = Cms.parseConfig(raw, origin);
                    String name =
                            sub.name == null
                                            || sub.name.isEmpty()
                                            || "我的订阅".equals(sub.name)
                                            || "备份订阅".equals(sub.name)
                                    ? SourceController.configName(parsed)
                                    : sub.name;
                    ConfigLibrary.Entry saved =
                            library.remember(raw, origin, name, sub.selectedSiteKey, sub.updatedAt);
                    keepIds.add(saved.id);
                } catch (Exception e) {
                    AppLog.w("CloudSync", "persistMergedSubscriptionsToLibrary item failed", e);
                }
            }
            for (ConfigLibrary.Entry existing : library.entries()) {
                if (ConfigLibrary.isLocalFileOrigin(existing.origin)) {
                    continue;
                }
                if (!keepIds.contains(existing.id)
                        && tombs.get("sub:" + existing.id) >= existing.updated) {
                    library.remove(existing.id);
                }
            }
        } catch (Exception e) {
            AppLog.w("CloudSync", "persistMergedSubscriptionsToLibrary failed", e);
        }
    }

    /**
     * Persists merged subscriptions into {@link ConfigLibrary} (fetching remote HTTP configs if
     * only a URL was present) and updates {@code a.config} on the UI thread when needed.
     */
    private static boolean applyMergedSubscriptions(
            final MainActivity a,
            List<CloudSync.SubscriptionItem> mergedSubs,
            String tombstonesJson)
            throws Exception {
        if (a == null || a.privateMode || a.configStore == null || mergedSubs == null) {
            return false;
        }
        ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
        CloudSync.Tombstones tombs = CloudSync.Tombstones.read(tombstonesJson);
        Set<String> keepIds = new HashSet<>();
        CloudSync.SubscriptionItem firstValid = null;
        String firstValidRaw = null;

        for (CloudSync.SubscriptionItem sub : mergedSubs) {
            if (sub == null) continue;
            String raw = sub.rawContent == null ? "" : sub.rawContent.trim();
            String origin = sub.url == null ? "" : sub.url.trim();
            if (raw.isEmpty() && Cms.isHttp(origin)) {
                try {
                    raw = SourceController.fetchImport(a, origin);
                    origin = SourceController.importOrigin(origin);
                } catch (Exception e) {
                    AppLog.w("CloudSync", "fetchImport for merged subscription failed", e);
                }
            }
            if (raw.isEmpty()) continue;
            try {
                Cms.Config parsed = Cms.parseConfig(raw, origin);
                String name =
                        sub.name == null
                                        || sub.name.isEmpty()
                                        || "我的订阅".equals(sub.name)
                                        || "备份订阅".equals(sub.name)
                                ? SourceController.configName(parsed)
                                : sub.name;
                ConfigLibrary.Entry saved =
                        library.remember(raw, origin, name, sub.selectedSiteKey, sub.updatedAt);
                keepIds.add(saved.id);
                if (firstValid == null && sub.enabled) {
                    firstValid = sub;
                    firstValidRaw = raw;
                }
            } catch (Exception e) {
                AppLog.w("CloudSync", "parse/remember merged subscription failed", e);
            }
        }

        boolean removedActive = false;
        String activeId = "";
        if (a.config != null && a.config.raw != null && !a.config.raw.isEmpty()) {
            try {
                activeId = ConfigLibrary.identity(a.configOrigin, a.config.raw);
            } catch (Exception e) {
                AppLog.w("CloudSync", "identity check for active subscription failed", e);
            }
        }
        try {
            for (ConfigLibrary.Entry existing : library.entries()) {
                if (ConfigLibrary.isLocalFileOrigin(existing.origin)) {
                    continue;
                }
                if (!keepIds.contains(existing.id)
                        && tombs.get("sub:" + existing.id) >= existing.updated) {
                    library.remove(existing.id);
                    if (existing.id.equals(activeId)) {
                        removedActive = true;
                    }
                }
            }
        } catch (Exception e) {
            AppLog.w("CloudSync", "pruning tombstoned subscriptions failed", e);
        }

        final boolean needActivateNew =
                (a.config == null && firstValid != null && firstValidRaw != null) || removedActive;
        if (!needActivateNew) {
            return !keepIds.isEmpty();
        }

        String targetRaw = firstValidRaw;
        String targetOrigin = firstValid != null ? firstValid.url : "";
        String targetSelected = firstValid != null ? firstValid.selectedSiteKey : "";
        if (targetRaw == null) {
            try {
                List<ConfigLibrary.Entry> remaining = library.entries();
                if (!remaining.isEmpty()) {
                    ConfigLibrary.Entry fallback = remaining.get(0);
                    targetRaw = library.raw(fallback);
                    targetOrigin = fallback.origin;
                    targetSelected = fallback.selected;
                }
            } catch (Exception e) {
                AppLog.w("CloudSync", "reading fallback library entry failed", e);
            }
        }

        final String finalRaw = targetRaw;
        final String finalOrigin = targetOrigin == null ? "" : targetOrigin;
        final String finalSelected = targetSelected == null ? "" : targetSelected;
        final boolean finalRemovedActive = removedActive;
        final Cms.Config parsedConfig;
        final String resolvedPickSite;
        if (finalRaw != null && !finalRaw.isEmpty()) {
            parsedConfig = Cms.parseConfig(finalRaw, finalOrigin);
            SourcePicker.applyEdits(a, parsedConfig, finalOrigin);
            String candidateSite = "";
            for (Cms.Site s : parsedConfig.sites) {
                if (SourceController.available(a, parsedConfig, s)) {
                    if (candidateSite.isEmpty()) candidateSite = s.key;
                    if (!finalSelected.isEmpty() && s.key.equals(finalSelected)) {
                        candidateSite = s.key;
                        break;
                    }
                }
            }
            resolvedPickSite = candidateSite;
            a.configStore.writeSequenced(
                    parsedConfig.raw,
                    new ConfigStore.PointerSnapshot(
                            finalOrigin,
                            resolvedPickSite.isEmpty() ? null : resolvedPickSite,
                            new SourceController.SavedState(parsedConfig, finalOrigin)));
        } else {
            parsedConfig = null;
            resolvedPickSite = "";
            if (finalRemovedActive) {
                a.configStore.deleteSequenced();
            }
        }
        CountDownLatch uiLatch = new CountDownLatch(1);
        final AtomicReference<Throwable> uiError = new AtomicReference<>();
        a.ui.post(
                () -> {
                    try {
                        if (a.isFinishing() || a.isDestroyed() || a.privateMode) return;
                        if (parsedConfig != null) {
                            a.closeEngines();
                            a.config = parsedConfig;
                            a.configOrigin = finalOrigin;
                            String syncedSubId =
                                    ConfigStore.subscriptionIdentity(finalOrigin, parsedConfig.raw);
                            SharedPreferences.Editor ed =
                                    a.prefs
                                            .edit()
                                            .putString(Prefs.ORIGIN, finalOrigin)
                                            .putString(Prefs.ACTIVE_SUBSCRIPTION_ID, syncedSubId);
                            if (!resolvedPickSite.isEmpty()) {
                                ed.putString(Prefs.SELECTED_SITE, resolvedPickSite);
                            } else {
                                ed.remove(Prefs.SELECTED_SITE);
                            }
                            ed.apply();
                        } else if (finalRemovedActive) {
                            a.closeEngines();
                            a.config = null;
                            a.configOrigin = "";
                            a.prefs
                                    .edit()
                                    .remove(Prefs.ORIGIN)
                                    .remove(Prefs.SELECTED_SITE)
                                    .remove(Prefs.ACTIVE_SUBSCRIPTION_ID)
                                    .apply();
                        }
                    } catch (Throwable t) {
                        uiError.set(t);
                    } finally {
                        uiLatch.countDown();
                    }
                });
        boolean completed = false;
        try {
            completed = uiLatch.await(15, TimeUnit.SECONDS);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new java.io.IOException("UI 主线程应用合并配置中断", e);
        }
        if (!completed) {
            throw new java.io.IOException("UI 主线程应用合并配置超时 (15s)");
        }
        if (uiError.get() != null) {
            throw new java.io.IOException(
                    "UI 主线程应用配置失败: " + uiError.get().getMessage(), uiError.get());
        }
        return true;
    }

    private static CloudSync.LocalStore buildPrefsStore(final SharedPreferences prefs) {
        return new CloudSync.LocalStore() {
            @Override
            public String readHistoryJson() {
                return prefs.getString(Prefs.WATCH_HISTORY, "[]");
            }

            @Override
            public String readFavoritesJson() {
                return prefs.getString(Prefs.FAVORITES, "[]");
            }

            @Override
            public String readTombstonesJson() {
                return prefs.getString(Prefs.SYNC_TOMBSTONES, "");
            }

            @Override
            public void writeMerged(
                    String historyJson,
                    String favoritesJson,
                    String tombstonesJson,
                    CloudSync.MergeResult result) {
                String currentRaw = prefs.getString(Prefs.WATCH_HISTORY, "[]");
                boolean rawMalformed = WatchHistory.isMalformed(currentRaw);
                boolean isHistCorrupt =
                        (WatchHistory.isCorrupted()
                                        || prefs.getBoolean(WatchHistory.CORRUPTED_PREF, false))
                                && rawMalformed;
                SharedPreferences.Editor ed = prefs.edit();
                if (!isHistCorrupt) {
                    WatchHistory.overwrite(
                            historyJson,
                            (json, corrupted) ->
                                    ed.putString(Prefs.WATCH_HISTORY, json)
                                            .putBoolean(WatchHistory.CORRUPTED_PREF, corrupted));
                }
                ed.putString(Prefs.FAVORITES, favoritesJson)
                        .putString(Prefs.SYNC_TOMBSTONES, tombstonesJson)
                        .commit();
            }
        };
    }

    private static void runOnMainSync(MainActivity a, Runnable task) throws java.io.IOException {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) {
            task.run();
            return;
        }
        CountDownLatch latch = new CountDownLatch(1);
        final AtomicReference<Throwable> mainError = new AtomicReference<>();
        a.ui.post(
                () -> {
                    try {
                        task.run();
                    } catch (Throwable t) {
                        mainError.set(t);
                    } finally {
                        latch.countDown();
                    }
                });
        try {
            if (!latch.await(15, TimeUnit.SECONDS)) {
                throw new java.io.IOException("主线程同步超时 (15s)");
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new java.io.IOException("主线程同步中断", e);
        }
        if (mainError.get() != null) {
            throw new java.io.IOException(
                    "主线程执行失败: " + mainError.get().getMessage(), mainError.get());
        }
    }

    private static CloudSync.MergeResult mergeAndPersistLocal(
            final MainActivity a, final String remoteJson, final long now) throws Exception {
        final boolean[] syncFlags = new boolean[] {true, true};
        runOnMainSync(
                a,
                () -> {
                    syncFlags[0] = isSyncSubscriptionsEnabled(a);
                    syncFlags[1] = isSyncHistoryEnabled(a);
                });
        final boolean syncSubs = syncFlags[0];
        final boolean syncHist = syncFlags[1];
        final List<CloudSync.SubscriptionItem> localSubs =
                syncSubs ? collectPublicSubscriptions(a) : null;
        final SharedPreferences prefs = a.prefs;
        CloudSync.MergeResult res =
                CloudSync.mergeSerial(
                        WatchHistory.STORAGE_EXECUTOR,
                        buildPrefsStore(prefs),
                        localSubs,
                        syncSubs,
                        syncHist,
                        remoteJson,
                        now);

        if (syncSubs && res.subscriptions != null && !a.isDestroyed() && !a.isFinishing()) {
            applyMergedSubscriptions(a, res.subscriptions, res.tombstonesJson);
        }
        return res;
    }

    private static String exportCurrentPayload(final MainActivity a, final long now)
            throws Exception {
        final boolean[] syncFlags = new boolean[] {true, true};
        runOnMainSync(
                a,
                () -> {
                    syncFlags[0] = isSyncSubscriptionsEnabled(a);
                    syncFlags[1] = isSyncHistoryEnabled(a);
                });
        final boolean syncSubs = syncFlags[0];
        final boolean syncHist = syncFlags[1];
        final List<CloudSync.SubscriptionItem> localSubs =
                syncSubs ? collectPublicSubscriptions(a) : null;
        final SharedPreferences prefs = a.prefs;
        final String[] snap =
                WatchHistory.callOnStorageExecutor(
                        () ->
                                new String[] {
                                    syncHist ? prefs.getString(Prefs.WATCH_HISTORY, "[]") : "[]",
                                    syncHist ? prefs.getString(Prefs.FAVORITES, "[]") : "[]",
                                    prefs.getString(Prefs.SYNC_TOMBSTONES, "")
                                });
        return CloudSync.exportPayload(snap[0], snap[1], snap[2], localSubs, syncSubs, now);
    }

    /** Sync handler mounted onto {@link ConfigTransferServer} for LAN peer-to-peer sync. */
    static ConfigTransferServer.SyncHandler lanSyncHandler(final MainActivity a) {
        return remotePayloadJson -> {
            if (a.privateMode) {
                throw new IllegalStateException("隐私空间不允许局域网同步");
            }
            long now = System.currentTimeMillis();
            if (remotePayloadJson == null) {
                return exportCurrentPayload(a, now);
            }
            CloudSync.MergeResult merged = mergeAndPersistLocal(a, remotePayloadJson, now);
            final String summary = formatCounts("局域网已合并", merged, isSyncSubscriptionsEnabled(a));
            a.ui.post(
                    () -> {
                        a.prefs
                                .edit()
                                .putLong(Prefs.SYNC_LAST_TIME, now)
                                .putString(Prefs.SYNC_LAST_STATUS, summary)
                                .apply();
                        if (!a.isFinishing()) {
                            a.toast(summary);
                            if (a.current != null && a.current.home && a.player == null) {
                                a.refresh();
                            }
                        }
                    });
            return merged.payloadJson;
        };
    }

    static ConfigTransferServer.BindHandler lanBindHandler(
            final MainActivity a, final Runnable onBound) {
        return (method, bindKey, requestBody) -> {
            if (a == null || a.privateMode || a.prefs == null) {
                throw new IOException("当前状态不支持 WebDAV 绑定");
            }
            final Context appCtx =
                    a.getApplicationContext() != null ? a.getApplicationContext() : a;
            if ("GET".equalsIgnoreCase(method)) {
                String url = a.prefs.getString(Prefs.WEBDAV_URL, "").trim();
                org.json.JSONObject out = new org.json.JSONObject();
                out.put("v", 1);
                out.put("type", "webdav_bind");
                if (isValidHttpUrl(url)) {
                    String user = a.prefs.getString(Prefs.WEBDAV_USER, "").trim();
                    final AtomicReference<String> passHolder = new AtomicReference<>("");
                    final CountDownLatch passLatch = new CountDownLatch(1);
                    CRED_EXEC.execute(
                            () -> {
                                try {
                                    String loaded = SecureStorage.getWebdavPass(appCtx);
                                    passHolder.set(loaded == null ? "" : loaded);
                                } finally {
                                    passLatch.countDown();
                                }
                            });
                    try {
                        passLatch.await(3, TimeUnit.SECONDS);
                    } catch (InterruptedException ignored) {
                        Thread.currentThread().interrupt();
                    }
                    String pass = passHolder.get();
                    out.put("mode", "config");
                    out.put("url", url);
                    out.put("username", user);
                    out.put("password", pass);
                    out.put("auto", isAutoEnabled(a));
                    out.put("syncSubs", isSyncSubscriptionsEnabled(a));
                    out.put("syncHistory", isSyncHistoryEnabled(a));
                } else {
                    out.put("mode", "unconfigured");
                }
                return WebdavBindCrypto.sealJson(bindKey, out);
            }
            if ("POST".equalsIgnoreCase(method)) {
                org.json.JSONObject req = WebdavBindCrypto.openJson(bindKey, requestBody);
                if (!"webdav_bind".equals(req.optString("type", ""))) {
                    throw new IOException("不支持的绑定载荷类型");
                }
                String url = req.optString("url", "").trim();
                if (!isValidHttpUrl(url)) {
                    throw new IOException("WebDAV 地址仅支持 HTTP/HTTPS");
                }
                String user = req.optString("username", "").trim();
                String pass = req.optString("password", "");
                boolean auto = req.optBoolean("auto", true);
                boolean syncSubs = req.optBoolean("syncSubs", true);
                boolean syncHist = req.optBoolean("syncHistory", true);
                applyBoundWebdavPrefs(a, appCtx, url, user, pass, auto, syncSubs, syncHist);
                mainHandler()
                        .post(
                                () -> {
                                    if (a.isDestroyed() || a.isFinishing()) return;
                                    a.toast("已通过局域网扫码自动绑定 WebDAV");
                                    if (onBound != null) onBound.run();
                                    if (auto) {
                                        runWebdavSync(a, true, onBound);
                                    }
                                });
                org.json.JSONObject ack = new org.json.JSONObject();
                ack.put("v", 1);
                ack.put("type", "webdav_bind_ack");
                ack.put("ok", true);
                ack.put("url", url);
                return WebdavBindCrypto.sealJson(bindKey, ack);
            }
            throw new IOException("Unsupported bind HTTP method");
        };
    }

    private static boolean isValidHttpUrl(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return false;
        try {
            CloudSync.resolveWebdavFileUrl(rawUrl);
            return true;
        } catch (Exception ignored) {
            return false;
        }
    }

    private static void applyBoundWebdavPrefs(
            MainActivity a,
            Context appCtx,
            String url,
            String user,
            String pass,
            boolean auto,
            boolean syncSubs,
            boolean syncHist) {
        RUNTIME.tracker.resetBackoff();
        a.prefs
                .edit()
                .putString(Prefs.WEBDAV_URL, url)
                .putString(Prefs.WEBDAV_USER, user)
                .putBoolean(Prefs.WEBDAV_AUTO, auto)
                .putBoolean(Prefs.WEBDAV_SYNC_SUBS, syncSubs)
                .putBoolean(PREF_WEBDAV_SYNC_HISTORY, syncHist)
                .apply();
        final String safePass = pass == null ? "" : pass;
        SYNC_EXEC.execute(
                () -> {
                    SecureStorage.setWebdavPass(appCtx, safePass);
                    SecureStorage.consumeReenterPasswordRequired(appCtx);
                });
    }

    private static String exchangeLanBindHttp(String url, String method, String jsonBody)
            throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
        conn.setInstanceFollowRedirects(false);
        conn.setConnectTimeout(8000);
        conn.setReadTimeout(8000);
        conn.setUseCaches(false);
        conn.setRequestMethod(method);
        conn.setRequestProperty("User-Agent", "MarcoMovie-Sync/2.0");
        conn.setRequestProperty("Accept", "application/json");
        try {
            if ("POST".equals(method)) {
                byte[] bytes = (jsonBody == null ? "" : jsonBody).getBytes(StandardCharsets.UTF_8);
                conn.setDoOutput(true);
                conn.setFixedLengthStreamingMode(bytes.length);
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                try (OutputStream out = conn.getOutputStream()) {
                    out.write(bytes);
                }
            }
            int code = conn.getResponseCode();
            if (code == 410) {
                throw new IOException("对方设备的二维码会话已过期，请刷新后重试");
            }
            if (code < 200 || code >= 300) {
                throw new IOException("WebDAV 绑定请求失败 (HTTP " + code + ")");
            }
            try (InputStream in = conn.getInputStream();
                    ByteArrayOutputStream bos = new ByteArrayOutputStream()) {
                byte[] buf = new byte[4096];
                int n;
                while ((n = in.read(buf)) != -1) {
                    if (bos.size() + n > 65536) {
                        throw new IOException("绑定响应超出大小限制");
                    }
                    bos.write(buf, 0, n);
                }
                return new String(bos.toByteArray(), StandardCharsets.UTF_8);
            }
        } finally {
            conn.disconnect();
        }
    }

    static void startScanToBindPeer(final MainActivity a, final Runnable onComplete) {
        if (a == null || a.privateMode) {
            if (a != null && a.privateMode) a.toast("隐私空间数据不参与 WebDAV 绑定或局域网同步");
            return;
        }
        MobileQrScannerDialog.show(
                a,
                rawText ->
                        runLanWebdavBindAndSync(
                                a,
                                rawText,
                                () -> {
                                    if (onComplete != null) onComplete.run();
                                    else a.refresh();
                                }));
    }

    static void runLanWebdavBindAndSync(
            final MainActivity a, final String rawInput, final Runnable onComplete) {
        final WebdavBindCrypto.ParsedBindTarget target =
                WebdavBindCrypto.parseBindQrInput(rawInput);
        if (target == null) {
            runLanPeerSync(a, rawInput, onComplete);
            return;
        }
        if (a == null || a.privateMode) {
            if (a != null && a.privateMode) a.toast("隐私空间数据不参与 WebDAV 绑定或局域网同步");
            return;
        }
        if (!IN_FLIGHT.compareAndSet(false, true)) {
            a.toast("正在同步中，请稍候…");
            return;
        }
        final Context appCtx = a.getApplicationContext() != null ? a.getApplicationContext() : a;
        final boolean syncSubs = isSyncSubscriptionsEnabled(a);
        a.toast("正在通过加密通道绑定 WebDAV 并同步…");
        SYNC_EXEC.execute(
                () -> {
                    boolean triggerFollowUpWebdavSync = false;
                    try {
                        String localUrl = a.prefs.getString(Prefs.WEBDAV_URL, "").trim();
                        String statusMsg;
                        if (isValidHttpUrl(localUrl)) {
                            String localUser = a.prefs.getString(Prefs.WEBDAV_USER, "").trim();
                            String localPass = SecureStorage.getWebdavPass(appCtx);
                            if (localPass == null) localPass = "";
                            org.json.JSONObject push = new org.json.JSONObject();
                            push.put("v", 1);
                            push.put("type", "webdav_bind");
                            push.put("mode", "push");
                            push.put("url", localUrl);
                            push.put("username", localUser);
                            push.put("password", localPass);
                            push.put("auto", isAutoEnabled(a));
                            push.put("syncSubs", isSyncSubscriptionsEnabled(a));
                            push.put("syncHistory", isSyncHistoryEnabled(a));
                            String reqEnv = WebdavBindCrypto.sealJson(target.key, push);
                            String ackEnv = exchangeLanBindHttp(target.bindUrl, "POST", reqEnv);
                            org.json.JSONObject ack = WebdavBindCrypto.openJson(target.key, ackEnv);
                            if (!ack.optBoolean("ok", false)) {
                                throw new IOException("对方拒绝了 WebDAV 绑定");
                            }
                            statusMsg = "已推送 WebDAV 配置到对方设备";
                        } else {
                            String getEnv = exchangeLanBindHttp(target.bindUrl, "GET", null);
                            org.json.JSONObject remote =
                                    WebdavBindCrypto.openJson(target.key, getEnv);
                            String mode = remote.optString("mode", "");
                            String remoteUrl = remote.optString("url", "").trim();
                            if ("config".equals(mode) && isValidHttpUrl(remoteUrl)) {
                                String remoteUser = remote.optString("username", "").trim();
                                String remotePass = remote.optString("password", "");
                                boolean auto = remote.optBoolean("auto", true);
                                boolean rSubs = remote.optBoolean("syncSubs", true);
                                boolean rHist = remote.optBoolean("syncHistory", true);
                                applyBoundWebdavPrefs(
                                        a,
                                        appCtx,
                                        remoteUrl,
                                        remoteUser,
                                        remotePass,
                                        auto,
                                        rSubs,
                                        rHist);
                                statusMsg = "已从对方设备导入并绑定 WebDAV";
                                triggerFollowUpWebdavSync = auto;
                            } else {
                                statusMsg = "对方未配置 WebDAV，已完成局域网同步";
                            }
                        }
                        final long now = System.currentTimeMillis();
                        final CloudSync.MergeResult r =
                                CloudSync.syncLanPeer(
                                        target.syncUrl,
                                        new CloudSync.LanPeerCallback() {
                                            @Override
                                            public String exportLocalPayload() throws Exception {
                                                return exportCurrentPayload(a, now);
                                            }

                                            @Override
                                            public CloudSync.MergeResult applyMergedPayload(
                                                    String remoteMergedPayloadJson)
                                                    throws Exception {
                                                return mergeAndPersistLocal(
                                                        a, remoteMergedPayloadJson, now);
                                            }
                                        });
                        final String okSummary = formatCounts(statusMsg, r, syncSubs);
                        final boolean doWebdavFollowUp = triggerFollowUpWebdavSync;
                        a.ui.post(
                                () -> {
                                    a.prefs
                                            .edit()
                                            .putLong(Prefs.SYNC_LAST_TIME, now)
                                            .putString(Prefs.SYNC_LAST_STATUS, okSummary)
                                            .apply();
                                    if (!a.isFinishing()) {
                                        a.toast(okSummary);
                                        if (onComplete != null) onComplete.run();
                                        if (doWebdavFollowUp) {
                                            mainHandler()
                                                    .post(() -> runWebdavSync(a, true, onComplete));
                                        }
                                    }
                                });
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "LAN WebDAV bind failed", e);
                        final String errMsg =
                                e.getMessage() == null
                                        ? e.getClass().getSimpleName()
                                        : e.getMessage();
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing()) {
                                        a.notice("局域网 WebDAV 绑定未完成：" + errMsg);
                                    }
                                });
                    } finally {
                        IN_FLIGHT.set(false);
                        if (PENDING_RESYNC.getAndSet(false)
                                && !a.isDestroyed()
                                && !a.isFinishing()
                                && !a.privateMode
                                && !a.switchingPrivacy) {
                            mainHandler().post(() -> scheduleAutoPush(a, true));
                        }
                    }
                });
    }

    private static String formatCounts(
            String prefix, CloudSync.MergeResult r, boolean includeSubs) {
        String base = prefix + " · 历史 " + r.historyCount + " / 收藏 " + r.favoriteCount;
        return includeSubs ? base + " / 订阅 " + r.subscriptionCount : base;
    }

    static void runWebdavSync(
            final MainActivity a, final boolean silent, final Runnable onComplete) {
        runWebdavSyncInternal(a, silent, null, onComplete, null);
    }

    private static void runWebdavSyncInternal(
            final MainActivity a,
            final boolean silent,
            final String explicitPass,
            final Runnable onComplete,
            final SyncResultListener resultListener) {
        if (a == null
                || a.isDestroyed()
                || a.isFinishing()
                || a.privateMode
                || a.switchingPrivacy
                || a.prefs == null) {
            if (!silent && a != null && !a.isDestroyed() && !a.isFinishing() && a.privateMode) {
                a.toast("隐私空间数据不参与网络同步");
            }
            if (resultListener != null) {
                resultListener.onDone(false, "当前状态无法执行同步");
            }
            return;
        }
        final String url = a.prefs.getString(Prefs.WEBDAV_URL, "").trim();
        final String user = a.prefs.getString(Prefs.WEBDAV_USER, "").trim();
        final boolean syncSubs = isSyncSubscriptionsEnabled(a);
        if (url.isEmpty()) {
            if (!silent) a.toast("请先填写 WebDAV 服务器地址");
            if (resultListener != null) {
                resultListener.onDone(false, "请先填写 WebDAV 服务器地址");
            }
            return;
        }
        if (!IN_FLIGHT.compareAndSet(false, true)) {
            PENDING_RESYNC.set(true);
            if (!silent) {
                if (onComplete != null) PENDING_COMPLETE_CALLBACKS.add(onComplete);
                if (resultListener != null) PENDING_RESULT_LISTENERS.add(resultListener);
                a.toast("正在排队同步中，完成后将自动刷新…");
            }
            return;
        }
        if (!silent && resultListener == null) a.toast("正在与 WebDAV 云端双向同步…");

        final Context appCtx = a.getApplicationContext() != null ? a.getApplicationContext() : a;
        final WeakReference<MainActivity> weakAct = new WeakReference<>(a);
        SYNC_EXEC.execute(
                () -> {
                    MainActivity act = weakAct.get();
                    if (act == null
                            || act.isDestroyed()
                            || act.isFinishing()
                            || act.privateMode
                            || act.switchingPrivacy) {
                        IN_FLIGHT.set(false);
                        notifyListeners(weakAct.get(), null, false, "页面已关闭，取消同步");
                        return;
                    }
                    try {
                        final String pass =
                                explicitPass != null
                                        ? explicitPass
                                        : SecureStorage.getWebdavPass(appCtx);
                        if (explicitPass == null
                                && SecureStorage.consumeReenterPasswordRequired(appCtx)) {
                            RUNTIME.tracker.onFailure(System.currentTimeMillis());
                            MainActivity reauthAct = weakAct.get();
                            if (reauthAct != null
                                    && !reauthAct.isDestroyed()
                                    && !reauthAct.isFinishing()) {
                                reauthAct.ui.post(
                                        () -> {
                                            if (reauthAct.isDestroyed()
                                                    || reauthAct.isFinishing()) {
                                                return;
                                            }
                                            reauthAct
                                                    .prefs
                                                    .edit()
                                                    .putString(
                                                            Prefs.SYNC_LAST_STATUS,
                                                            "失败: "
                                                                    + SecureStorage
                                                                            .REENTER_PASSWORD_MESSAGE)
                                                    .apply();
                                            if (!silent) {
                                                if (resultListener == null) {
                                                    reauthAct.notice(
                                                            SecureStorage.REENTER_PASSWORD_MESSAGE);
                                                }
                                            } else {
                                                reauthAct.toast(
                                                        SecureStorage.REENTER_PASSWORD_MESSAGE);
                                            }
                                        });
                            }
                            notifyListeners(
                                    reauthAct,
                                    resultListener,
                                    false,
                                    "失败: " + SecureStorage.REENTER_PASSWORD_MESSAGE);
                            return;
                        }
                        final long now = System.currentTimeMillis();
                        RUNTIME.tracker.onAttemptStart(now);
                        final AtomicReference<CloudSync.MergeResult> resultRef =
                                new AtomicReference<>();
                        CloudSync.syncWebdav(
                                url,
                                user,
                                pass,
                                remoteJson -> {
                                    MainActivity cur = weakAct.get();
                                    if (cur == null
                                            || cur.isDestroyed()
                                            || cur.isFinishing()
                                            || cur.privateMode
                                            || cur.switchingPrivacy) {
                                        throw new java.io.IOException("页面已销毁或切换空间，终止同步");
                                    }
                                    CloudSync.MergeResult res =
                                            mergeAndPersistLocal(cur, remoteJson, now);
                                    resultRef.set(res);
                                    return res;
                                });
                        final long doneMs = System.currentTimeMillis();
                        RUNTIME.tracker.onSuccess(doneMs);
                        final CloudSync.MergeResult r = resultRef.get();
                        final String okSummary = formatCounts("同步成功", r, syncSubs);
                        MainActivity currentAct = weakAct.get();
                        if (currentAct != null
                                && !currentAct.isDestroyed()
                                && !currentAct.isFinishing()) {
                            currentAct.ui.post(
                                    () -> {
                                        if (currentAct.isDestroyed() || currentAct.isFinishing()) {
                                            return;
                                        }
                                        currentAct
                                                .prefs
                                                .edit()
                                                .putLong(Prefs.SYNC_LAST_TIME, doneMs)
                                                .putString(Prefs.SYNC_LAST_STATUS, okSummary)
                                                .apply();
                                        if (!silent && !currentAct.isFinishing()) {
                                            currentAct.toast("云同步完成（" + okSummary + "）");
                                        }
                                        if (onComplete != null && (r.changed || !silent)) {
                                            onComplete.run();
                                        }
                                        if ((r.changed || !silent)
                                                && !currentAct.isTvDevice()
                                                && currentAct.player == null
                                                && currentAct.mobileShell != null
                                                && currentAct.current != null
                                                && currentAct.current.mobileHome
                                                        == currentAct.mobileShell
                                                && (MobileRootShell.activeTab
                                                                == MobileRootShell.TAB_HOME
                                                        || (onComplete == null
                                                                && MobileRootShell.activeTab
                                                                        == MobileRootShell
                                                                                .TAB_LIBRARY)
                                                        || (silent
                                                                && MobileRootShell.activeTab
                                                                        == MobileRootShell
                                                                                .TAB_SETTINGS))) {
                                            currentAct.mobileShell.switchTab(
                                                    MobileRootShell.activeTab);
                                        }
                                        List<Runnable> queuedCompletes =
                                                drainCallbacks(PENDING_COMPLETE_CALLBACKS);
                                        for (Runnable cb : queuedCompletes) cb.run();
                                    });
                        }
                        notifyListeners(currentAct, resultListener, true, okSummary);
                    } catch (Exception e) {
                        RUNTIME.tracker.onFailure(System.currentTimeMillis());
                        AppLog.w("CloudSync", "WebDAV sync failed", e);
                        final String errMsg =
                                e.getMessage() == null
                                        ? e.getClass().getSimpleName()
                                        : e.getMessage();
                        MainActivity currentAct = weakAct.get();
                        if (currentAct != null
                                && !currentAct.isDestroyed()
                                && !currentAct.isFinishing()) {
                            currentAct.ui.post(
                                    () -> {
                                        if (currentAct.isDestroyed() || currentAct.isFinishing()) {
                                            return;
                                        }
                                        currentAct
                                                .prefs
                                                .edit()
                                                .putString(Prefs.SYNC_LAST_STATUS, "失败: " + errMsg)
                                                .apply();
                                        if (!silent
                                                && !currentAct.isFinishing()
                                                && resultListener == null) {
                                            currentAct.notice("云同步未完成：" + errMsg);
                                        }
                                        drainCallbacks(PENDING_COMPLETE_CALLBACKS);
                                    });
                        }
                        notifyListeners(currentAct, resultListener, false, "失败: " + errMsg);
                    } finally {
                        IN_FLIGHT.set(false);
                        if (PENDING_RESYNC.getAndSet(false)) {
                            MainActivity nextAct = weakAct.get();
                            if (nextAct != null
                                    && !nextAct.isDestroyed()
                                    && !nextAct.isFinishing()
                                    && !nextAct.privateMode
                                    && !nextAct.switchingPrivacy) {
                                mainHandler().post(() -> scheduleAutoPush(nextAct, true));
                            }
                        }
                    }
                });
    }

    private static <T> List<T> drainCallbacks(List<T> list) {
        synchronized (list) {
            if (list.isEmpty()) return Collections.emptyList();
            List<T> copy = new ArrayList<>(list);
            list.clear();
            return copy;
        }
    }

    private static void notifyListeners(
            MainActivity act, SyncResultListener direct, boolean ok, String message) {
        final List<SyncResultListener> queued = drainCallbacks(PENDING_RESULT_LISTENERS);
        if (direct == null && queued.isEmpty()) return;
        Runnable notify =
                () -> {
                    if (direct != null) direct.onDone(ok, message);
                    for (SyncResultListener l : queued) l.onDone(ok, message);
                };
        if (act != null && !act.isDestroyed() && !act.isFinishing()) {
            act.ui.post(notify);
        } else {
            mainHandler().post(notify);
        }
    }

    static void runLanPeerSync(
            final MainActivity a, final String peerInput, final Runnable onComplete) {
        if (a == null || a.privateMode) {
            if (a != null && a.privateMode) a.toast("隐私空间数据不参与局域网同步");
            return;
        }
        if (!IN_FLIGHT.compareAndSet(false, true)) {
            a.toast("正在同步中，请稍候…");
            return;
        }
        final boolean syncSubs = isSyncSubscriptionsEnabled(a);
        a.toast("正在连接局域网设备双向同步…");
        SYNC_EXEC.execute(
                () -> {
                    try {
                        final long now = System.currentTimeMillis();
                        final CloudSync.MergeResult r =
                                CloudSync.syncLanPeer(
                                        peerInput,
                                        new CloudSync.LanPeerCallback() {
                                            @Override
                                            public String exportLocalPayload() throws Exception {
                                                return exportCurrentPayload(a, now);
                                            }

                                            @Override
                                            public CloudSync.MergeResult applyMergedPayload(
                                                    String remoteMergedPayloadJson)
                                                    throws Exception {
                                                return mergeAndPersistLocal(
                                                        a, remoteMergedPayloadJson, now);
                                            }
                                        });
                        final String okSummary = formatCounts("局域网同步成功", r, syncSubs);
                        a.ui.post(
                                () -> {
                                    a.prefs
                                            .edit()
                                            .putLong(Prefs.SYNC_LAST_TIME, now)
                                            .putString(Prefs.SYNC_LAST_STATUS, okSummary)
                                            .apply();
                                    if (!a.isFinishing()) {
                                        a.toast(okSummary);
                                        if (onComplete != null) onComplete.run();
                                    }
                                });
                    } catch (Exception e) {
                        AppLog.w("CloudSync", "LAN sync failed", e);
                        final String errMsg =
                                e.getMessage() == null
                                        ? e.getClass().getSimpleName()
                                        : e.getMessage();
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing()) {
                                        a.notice("局域网同步未完成：" + errMsg);
                                    }
                                });
                    } finally {
                        IN_FLIGHT.set(false);
                        if (PENDING_RESYNC.getAndSet(false)
                                && !a.isDestroyed()
                                && !a.isFinishing()
                                && !a.privateMode
                                && !a.switchingPrivacy) {
                            mainHandler().post(() -> scheduleAutoPush(a, true));
                        }
                    }
                });
    }

    /** Opens the Multi-Device Cloud & LAN Sync configuration dialog. */
    static void show(final MainActivity a, final Runnable onUpdated) {
        if (a.privateMode) {
            a.notice("隐私空间内的观看记录、收藏与订阅严格仅保存在本机，不会上传到 WebDAV 或通过局域网同步。");
            return;
        }
        final boolean tv = a.isTvDevice();
        final MobileTheme.Palette p = tv ? null : MobileTheme.of(a);

        LinearLayout panel = a.vertical();
        panel.setPadding(a.dp(tv ? 6 : 2), a.dp(4), a.dp(tv ? 6 : 2), a.dp(6));

        TextView intro =
                a.text(
                        "在手机、平板、电视、iPhone/iPad、Mac 与 Windows 电脑间自动同步观看进度、收藏与公开订阅源（兼容坚果云、Nextcloud、Alist、群晖等 WebDAV 及同局域网设备直连）。",
                        13,
                        tv ? MainActivity.MUTED : p.textSecondary);
        intro.setLineSpacing(a.dp(3), 1f);
        panel.addView(intro);
        a.gap(panel, 10);

        final TextView statusBadge =
                a.text("状态：" + statusSummary(a), 12.5f, tv ? 0xff5ac8fa : p.accent);
        statusBadge.setTypeface(null, Typeface.BOLD);
        Runnable applyBadgeHelper =
                () -> {
                    if (tv) return;
                    String lastSt = a.prefs.getString(Prefs.SYNC_LAST_STATUS, "");
                    int badgeTone =
                            lastSt.startsWith("失败")
                                    ? p.danger
                                    : (lastSt.startsWith("同步成功") ? 0xFF10B981 : p.accent);
                    statusBadge.setTextColor(badgeTone);
                    statusBadge.setPadding(a.dp(12), a.dp(8), a.dp(12), a.dp(8));
                    statusBadge.setBackground(
                            MobileTheme.outlinedBg(
                                    a,
                                    MobileTheme.withAlpha(badgeTone, p.isDark ? 0x22 : 0x14),
                                    MobileTheme.withAlpha(badgeTone, p.isDark ? 0x44 : 0x33),
                                    12));
                };
        applyBadgeHelper.run();
        panel.addView(statusBadge, new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 14);

        TextView secWebdav = a.text("一、WebDAV 自动云同步", 14, tv ? MainActivity.WHITE : p.textPrimary);
        secWebdav.setTypeface(null, Typeface.BOLD);
        panel.addView(secWebdav);
        a.gap(panel, 8);

        final EditText urlInput =
                styledInput(
                        a,
                        "WebDAV 地址（如 https://dav.jianguoyun.com/dav/）",
                        a.prefs.getString(Prefs.WEBDAV_URL, ""),
                        false);
        urlInput.setTag("cloud-sync-url");
        panel.addView(
                tv ? TvQrInputHelper.wrap(a, urlInput, "WebDAV 地址") : urlInput,
                new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 8);

        final EditText userInput =
                styledInput(
                        a,
                        "WebDAV 账号 / 用户名（无认证可留空）",
                        a.prefs.getString(Prefs.WEBDAV_USER, ""),
                        false);
        userInput.setTag("cloud-sync-user");
        panel.addView(
                tv ? TvQrInputHelper.wrap(a, userInput, "WebDAV 账号") : userInput,
                new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 8);

        final AtomicBoolean passLoaded = new AtomicBoolean(false);
        final AtomicBoolean passEditedByUser = new AtomicBoolean(false);
        final AtomicBoolean suppressPassWatcher = new AtomicBoolean(false);
        final EditText passInput = styledInput(a, "WebDAV 密码 / 应用专用密码", "", true);
        passInput.setTag("cloud-sync-pass");
        passInput.addTextChangedListener(
                new TextWatcher() {
                    @Override
                    public void beforeTextChanged(
                            CharSequence s, int start, int count, int after) {}

                    @Override
                    public void onTextChanged(CharSequence s, int start, int before, int count) {
                        if (!suppressPassWatcher.get()) {
                            passEditedByUser.set(true);
                        }
                    }

                    @Override
                    public void afterTextChanged(Editable s) {}
                });
        panel.addView(
                tv
                        ? TvQrInputHelper.wrap(a, passInput, "WebDAV 密码", false, true, false, null)
                        : passInput,
                new LinearLayout.LayoutParams(-1, -2));
        if (!tv) {
            a.gap(panel, 6);
            TextView jgyTip =
                    a.text(
                            "坚果云：填 https://dav.jianguoyun.com/dav/ 与「第三方应用管理」生成的应用密码（自动识别我的坚果云目录）",
                            11.5f,
                            p.textSecondary);
            jgyTip.setLineSpacing(a.dp(2), 1f);
            panel.addView(jgyTip, new LinearLayout.LayoutParams(-1, -2));
        }
        a.gap(panel, 10);

        final Context dialogAppCtx =
                a.getApplicationContext() != null ? a.getApplicationContext() : a;
        final WeakReference<MainActivity> dialogActRef = new WeakReference<>(a);
        CRED_EXEC.execute(
                () -> {
                    final String loadedPass = SecureStorage.getWebdavPass(dialogAppCtx);
                    final boolean reauth =
                            SecureStorage.consumeReenterPasswordRequired(dialogAppCtx);
                    MainActivity cur = dialogActRef.get();
                    if (cur == null || cur.isDestroyed() || cur.isFinishing()) return;
                    cur.ui.post(
                            () -> {
                                if (cur.isDestroyed() || cur.isFinishing()) return;
                                if (!passEditedByUser.get()
                                        && loadedPass != null
                                        && !loadedPass.isEmpty()) {
                                    suppressPassWatcher.set(true);
                                    try {
                                        passInput.setText(loadedPass);
                                        passInput.setSelection(loadedPass.length());
                                    } finally {
                                        suppressPassWatcher.set(false);
                                    }
                                }
                                passLoaded.set(true);
                                if (reauth) {
                                    cur.notice(SecureStorage.REENTER_PASSWORD_MESSAGE);
                                }
                            });
                });

        final boolean[] autoEnabled = {a.prefs.getBoolean(Prefs.WEBDAV_AUTO, true)};
        final boolean[] syncSubsEnabled = {a.prefs.getBoolean(Prefs.WEBDAV_SYNC_SUBS, true)};

        if (tv) {
            final CheckBox autoCheck = new CheckBox(a);
            autoCheck.setText("开启后台自动云同步（启动自动拉取，播放进度、收藏与订阅变更自动推送）");
            autoCheck.setTextColor(MainActivity.WHITE);
            autoCheck.setTextSize(13);
            autoCheck.setChecked(autoEnabled[0]);
            autoCheck.setOnCheckedChangeListener((btn, checked) -> autoEnabled[0] = checked);
            panel.addView(autoCheck, new LinearLayout.LayoutParams(-1, -2));

            final CheckBox subsCheck = new CheckBox(a);
            subsCheck.setTag("cloud-sync-subs-toggle");
            subsCheck.setText("同时同步我的订阅源配置（新设备一次同步即可拿到公开订阅源 + 进度 + 收藏，不含隐私空间）");
            subsCheck.setTextColor(MainActivity.WHITE);
            subsCheck.setTextSize(13);
            subsCheck.setChecked(syncSubsEnabled[0]);
            subsCheck.setOnCheckedChangeListener(
                    (btn, checked) -> {
                        syncSubsEnabled[0] = checked;
                        a.prefs.edit().putBoolean(Prefs.WEBDAV_SYNC_SUBS, checked).apply();
                    });
            panel.addView(subsCheck, new LinearLayout.LayoutParams(-1, -2));
        } else {
            android.view.View autoRow =
                    MobileSectionGroup.toggleRow(
                            a,
                            MobileIcons.IC_CLOUD_SYNC,
                            0xFF0EA5E9,
                            "后台自动云同步（进度与收藏变更自动推送）",
                            autoEnabled[0],
                            checked -> autoEnabled[0] = checked);
            android.view.View subsRow =
                    MobileSectionGroup.toggleRow(
                            a,
                            MobileIcons.IC_FOLDER,
                            0xFF10B981,
                            "同时同步公开订阅源配置（不含隐私空间）",
                            syncSubsEnabled[0],
                            checked -> {
                                syncSubsEnabled[0] = checked;
                                a.prefs.edit().putBoolean(Prefs.WEBDAV_SYNC_SUBS, checked).apply();
                            });
            subsRow.setTag("cloud-sync-subs-toggle");
            LinearLayout toggleGroup =
                    MobileSectionGroup.create(
                            a, null, null, java.util.Arrays.asList(autoRow, subsRow));
            panel.addView(toggleGroup, new LinearLayout.LayoutParams(-1, -2));
            final int[] intervals = {1, 5, 15, 30};
            TextView interval = a.text("", 14, MobileTheme.of(a).accent);
            interval.setPadding(a.dp(10), a.dp(12), a.dp(10), a.dp(12));
            Runnable updateInterval =
                    () ->
                            interval.setText(
                                    "播放进度推送间隔　"
                                            + a.prefs.getInt(Prefs.WEBDAV_INTERVAL_MINUTES, 5)
                                            + " 分钟　›");
            updateInterval.run();
            interval.setOnClickListener(
                    v -> {
                        String[] options = {"1 分钟", "5 分钟", "15 分钟", "30 分钟"};
                        int current = a.prefs.getInt(Prefs.WEBDAV_INTERVAL_MINUTES, 5);
                        int selected = java.util.Arrays.binarySearch(intervals, current);
                        new android.app.AlertDialog.Builder(a)
                                .setTitle("播放进度推送间隔")
                                .setSingleChoiceItems(
                                        options,
                                        selected,
                                        (dialog, which) -> {
                                            a.prefs
                                                    .edit()
                                                    .putInt(
                                                            Prefs.WEBDAV_INTERVAL_MINUTES,
                                                            intervals[which])
                                                    .apply();
                                            updateInterval.run();
                                            dialog.dismiss();
                                        })
                                .setNegativeButton("取消", null)
                                .show();
                    });
            panel.addView(interval);
            panel.addView(
                    a.text(
                            "启动时拉取。播放进度有变化时按所选间隔推送；收藏等即时变更会合并后尽快推送。",
                            12,
                            MobileTheme.of(a).textSecondary));
        }
        a.gap(panel, 12);

        final AppDialog[] holder = new AppDialog[1];
        final MobileBottomSheet.SheetHandle[] sheetHolder = new MobileBottomSheet.SheetHandle[1];
        final Runnable dismissActive =
                () -> {
                    if (holder[0] != null) holder[0].dismiss();
                    if (sheetHolder[0] != null) sheetHolder[0].dismiss();
                };
        final TextView[] mobileSyncBtnRef = new TextView[1];
        final TextView[] mobileTestBtnRef = new TextView[1];

        Runnable onTestConnection =
                () -> {
                    String u = urlInput.getText().toString().trim();
                    if (u.isEmpty()) {
                        a.toast("请先填写 WebDAV 地址");
                        return;
                    }
                    try {
                        CloudSync.resolveWebdavFileUrl(u);
                    } catch (Exception ex) {
                        a.toast(ex.getMessage());
                        return;
                    }
                    final String usr = userInput.getText().toString().trim();
                    final String pwd = passInput.getText().toString();
                    if (mobileTestBtnRef[0] != null) {
                        mobileTestBtnRef[0].setEnabled(false);
                        mobileTestBtnRef[0].setText("测试中…");
                    }
                    statusBadge.setText("状态：正在检测 WebDAV 连通性与写入目录…");
                    if (!tv) {
                        statusBadge.setTextColor(p.accent);
                        statusBadge.setBackground(
                                MobileTheme.outlinedBg(
                                        a,
                                        MobileTheme.withAlpha(p.accent, p.isDark ? 0x22 : 0x14),
                                        MobileTheme.withAlpha(p.accent, p.isDark ? 0x44 : 0x33),
                                        12));
                    }
                    a.worker.execute(
                            () -> {
                                try {
                                    String effectivePwd =
                                            (passLoaded.get() || passEditedByUser.get())
                                                    ? pwd
                                                    : SecureStorage.getWebdavPass(dialogAppCtx);
                                    String msg =
                                            CloudSync.testWebdavConnection(u, usr, effectivePwd);
                                    MainActivity cur = dialogActRef.get();
                                    if (cur == null || cur.isDestroyed() || cur.isFinishing())
                                        return;
                                    cur.ui.post(
                                            () -> {
                                                if (cur.isDestroyed() || cur.isFinishing()) return;
                                                if (mobileTestBtnRef[0] != null) {
                                                    mobileTestBtnRef[0].setEnabled(true);
                                                    mobileTestBtnRef[0].setText("测试连接");
                                                }
                                                statusBadge.setText("状态：" + msg);
                                                if (!tv) {
                                                    statusBadge.setTextColor(0xFF10B981);
                                                    statusBadge.setBackground(
                                                            MobileTheme.outlinedBg(
                                                                    a,
                                                                    MobileTheme.withAlpha(
                                                                            0xFF10B981,
                                                                            p.isDark ? 0x22 : 0x14),
                                                                    MobileTheme.withAlpha(
                                                                            0xFF10B981,
                                                                            p.isDark ? 0x44 : 0x33),
                                                                    12));
                                                }
                                            });
                                } catch (Exception ex) {
                                    final String err =
                                            ex.getMessage() == null
                                                    ? ex.getClass().getSimpleName()
                                                    : ex.getMessage();
                                    MainActivity cur = dialogActRef.get();
                                    if (cur == null || cur.isDestroyed() || cur.isFinishing())
                                        return;
                                    cur.ui.post(
                                            () -> {
                                                if (cur.isDestroyed() || cur.isFinishing()) return;
                                                if (mobileTestBtnRef[0] != null) {
                                                    mobileTestBtnRef[0].setEnabled(true);
                                                    mobileTestBtnRef[0].setText("测试连接");
                                                }
                                                statusBadge.setText("状态：连接异常 · " + err);
                                                if (!tv) {
                                                    statusBadge.setTextColor(p.danger);
                                                    statusBadge.setBackground(
                                                            MobileTheme.outlinedBg(
                                                                    a,
                                                                    MobileTheme.withAlpha(
                                                                            p.danger,
                                                                            p.isDark ? 0x22 : 0x14),
                                                                    MobileTheme.withAlpha(
                                                                            p.danger,
                                                                            p.isDark ? 0x44 : 0x33),
                                                                    12));
                                                }
                                            });
                                }
                            });
                };

        Runnable onSyncNow =
                () -> {
                    String u = urlInput.getText().toString().trim();
                    if (u.isEmpty()) {
                        a.toast("请先填写 WebDAV 地址");
                        return;
                    }
                    try {
                        CloudSync.resolveWebdavFileUrl(u);
                    } catch (Exception ex) {
                        a.toast(ex.getMessage());
                        return;
                    }
                    Runnable proceed =
                            () -> {
                                boolean useFieldPass = passLoaded.get() || passEditedByUser.get();
                                String explicitPwd =
                                        useFieldPass ? passInput.getText().toString() : null;
                                saveWebdavPrefs(
                                        a,
                                        urlInput,
                                        userInput,
                                        passInput,
                                        useFieldPass,
                                        false,
                                        autoEnabled[0],
                                        syncSubsEnabled[0]);
                                if (tv) {
                                    dismissActive.run();
                                    runWebdavSyncInternal(
                                            a,
                                            false,
                                            explicitPwd,
                                            () -> {
                                                if (onUpdated != null) onUpdated.run();
                                                else a.refresh();
                                            },
                                            null);
                                    return;
                                }
                                if (mobileSyncBtnRef[0] != null) {
                                    mobileSyncBtnRef[0].setEnabled(false);
                                    mobileSyncBtnRef[0].setText("正在连接并双向同步…");
                                }
                                statusBadge.setText("状态：正在连接 WebDAV 云端双向同步…");
                                statusBadge.setTextColor(p.accent);
                                statusBadge.setBackground(
                                        MobileTheme.outlinedBg(
                                                a,
                                                MobileTheme.withAlpha(
                                                        p.accent, p.isDark ? 0x22 : 0x14),
                                                MobileTheme.withAlpha(
                                                        p.accent, p.isDark ? 0x44 : 0x33),
                                                12));
                                runWebdavSyncInternal(
                                        a,
                                        false,
                                        explicitPwd,
                                        () -> {
                                            if (onUpdated != null) onUpdated.run();
                                            else a.refresh();
                                        },
                                        (ok, summaryOrError) -> {
                                            if (a.isDestroyed() || a.isFinishing()) return;
                                            if (mobileSyncBtnRef[0] != null) {
                                                mobileSyncBtnRef[0].setEnabled(true);
                                                mobileSyncBtnRef[0].setText("保存并立即 WebDAV 云同步");
                                            }
                                            statusBadge.setText("状态：" + statusSummary(a));
                                            int tone = ok ? 0xFF10B981 : p.danger;
                                            statusBadge.setTextColor(tone);
                                            statusBadge.setBackground(
                                                    MobileTheme.outlinedBg(
                                                            a,
                                                            MobileTheme.withAlpha(
                                                                    tone, p.isDark ? 0x22 : 0x14),
                                                            MobileTheme.withAlpha(
                                                                    tone, p.isDark ? 0x44 : 0x33),
                                                            12));
                                            if (!ok && onUpdated != null) {
                                                onUpdated.run();
                                            }
                                        });
                            };
                    if (isCleartextHttpWithPassword(u, passInput.getText().toString())) {
                        confirmCleartextHttpWarning(a, proceed);
                    } else {
                        proceed.run();
                    }
                };
        Runnable onSaveOnly =
                () -> {
                    Runnable proceed =
                            () -> {
                                saveWebdavPrefs(
                                        a,
                                        urlInput,
                                        userInput,
                                        passInput,
                                        passLoaded.get() || passEditedByUser.get(),
                                        true,
                                        autoEnabled[0],
                                        syncSubsEnabled[0]);
                                a.toast("已保存多端同步配置");
                                dismissActive.run();
                                if (autoEnabled[0] && isConfigured(a)) {
                                    scheduleAutoPush(a, true);
                                }
                                if (onUpdated != null) onUpdated.run();
                            };
                    if (isCleartextHttpWithPassword(
                            urlInput.getText().toString().trim(), passInput.getText().toString())) {
                        confirmCleartextHttpWarning(a, proceed);
                    } else {
                        proceed.run();
                    }
                };
        Runnable onClearCfg =
                () -> {
                    a.prefs
                            .edit()
                            .remove(Prefs.WEBDAV_URL)
                            .remove(Prefs.WEBDAV_USER)
                            .remove(Prefs.SYNC_LAST_STATUS)
                            .remove(Prefs.SYNC_LAST_TIME)
                            .apply();
                    CRED_EXEC.execute(() -> SecureStorage.clearWebdavPass(dialogAppCtx));
                    a.toast("已清除本机 WebDAV 云同步配置");
                    dismissActive.run();
                    if (onUpdated != null) onUpdated.run();
                };
        Runnable onOpenQr =
                () -> {
                    saveToggleOnly(a, autoEnabled[0], syncSubsEnabled[0]);
                    dismissActive.run();
                    if (a.phoneConfig != null) a.phoneConfig.close();
                    a.phoneConfig = new PhoneConfigDialog(a);
                    a.phoneConfig.showLanSyncReceiver(onUpdated != null ? onUpdated : a::refresh);
                };
        Runnable onConnectLan =
                () -> {
                    saveToggleOnly(a, autoEnabled[0], syncSubsEnabled[0]);
                    dismissActive.run();
                    showLanConnectDialog(a, onUpdated);
                };
        Runnable onScanBind =
                () -> {
                    saveToggleOnly(a, autoEnabled[0], syncSubsEnabled[0]);
                    dismissActive.run();
                    startScanToBindPeer(a, onUpdated);
                };

        if (!tv) {
            TextView syncBtn = buildMobileSyncButton(a, p, "保存并立即 WebDAV 云同步", true, onSyncNow);
            syncBtn.setTag("cloud-sync-webdav-now");
            mobileSyncBtnRef[0] = syncBtn;
            panel.addView(syncBtn, new LinearLayout.LayoutParams(-1, a.dp(44)));
            a.gap(panel, 8);

            LinearLayout subActions = a.row();
            TextView testBtn = buildMobileSyncButton(a, p, "测试连接", false, onTestConnection);
            testBtn.setTag("cloud-sync-test");
            mobileTestBtnRef[0] = testBtn;
            subActions.addView(testBtn, new LinearLayout.LayoutParams(0, a.dp(42), 1f));
            ViewSpacer.add(a, subActions, 8);
            TextView saveBtn = buildMobileSyncButton(a, p, "仅保存配置", false, onSaveOnly);
            saveBtn.setTag("cloud-sync-save");
            subActions.addView(saveBtn, new LinearLayout.LayoutParams(0, a.dp(42), 1f));
            if (isConfigured(a)) {
                ViewSpacer.add(a, subActions, 8);
                TextView clearBtn = buildMobileSyncButton(a, p, "清除配置", false, onClearCfg);
                clearBtn.setTag("cloud-sync-clear");
                clearBtn.setTextColor(p.danger);
                subActions.addView(clearBtn, new LinearLayout.LayoutParams(0, a.dp(42), 1f));
            }
            panel.addView(subActions, new LinearLayout.LayoutParams(-1, -2));

            a.gap(panel, 16);
            TextView secLan = a.text("二、局域网设备点对点双向同步（无需网盘账号）", 14, p.textPrimary);
            secLan.setTypeface(null, Typeface.BOLD);
            panel.addView(secLan);
            a.gap(panel, 6);

            TextView lanHint =
                    a.text(
                            "同一 Wi-Fi 下，一台设备打开「本机局域网接收码」，另一台设备点击「连接局域网其他设备」并输入该地址，即可一键双向合并观看进度、收藏与公开订阅源。",
                            12.5f,
                            p.textSecondary);
            lanHint.setLineSpacing(a.dp(3), 1f);
            panel.addView(lanHint);
            a.gap(panel, 10);

            TextView scanBindBtn =
                    buildMobileSyncButton(a, p, "扫码绑定电视 / 电脑 WebDAV", true, onScanBind);
            scanBindBtn.setTag("cloud-sync-lan-scan-bind");
            panel.addView(scanBindBtn, new LinearLayout.LayoutParams(-1, a.dp(44)));
            a.gap(panel, 8);

            TextView qrBtn = buildMobileSyncButton(a, p, "打开本机局域网接收码（二维码 5 分钟有效）", false, onOpenQr);
            qrBtn.setTag("cloud-sync-lan-receive");
            panel.addView(qrBtn, new LinearLayout.LayoutParams(-1, a.dp(42)));
            a.gap(panel, 8);

            TextView lanBtn = buildMobileSyncButton(a, p, "连接局域网其他设备并双向同步", false, onConnectLan);
            lanBtn.setTag("cloud-sync-lan-connect");
            panel.addView(lanBtn, new LinearLayout.LayoutParams(-1, a.dp(42)));

            sheetHolder[0] =
                    MobileBottomSheet.showHandle(
                            a, "多端网络同步", "WebDAV 自动云同步 · 局域网点对点互传", null, null, panel, true);
            activeDialogRef = new WeakReference<>(sheetHolder[0].dialog);
            activeDialogOwnerRef = new WeakReference<>(a);
            return;
        }

        Button syncNowBtn = a.button("保存并立即 WebDAV 云同步", "cloud-sync-webdav-now", onSyncNow);
        syncNowBtn.setBackground(a.bg(0xff0a84ff, 12));
        syncNowBtn.setTextColor(Color.WHITE);
        panel.addView(syncNowBtn, new LinearLayout.LayoutParams(-1, a.dp(44)));
        a.gap(panel, 8);

        LinearLayout subActions = a.row();
        Button saveOnlyBtn = a.navButton("仅保存配置", "cloud-sync-save", onSaveOnly);
        subActions.addView(saveOnlyBtn, new LinearLayout.LayoutParams(0, a.dp(40), 1f));
        if (isConfigured(a)) {
            ViewSpacer.add(a, subActions, 8);
            Button clearCfgBtn = a.navButton("清除云配置", "cloud-sync-clear", onClearCfg);
            subActions.addView(clearCfgBtn, new LinearLayout.LayoutParams(0, a.dp(40), 1f));
        }
        panel.addView(subActions, new LinearLayout.LayoutParams(-1, -2));

        a.gap(panel, 16);
        TextView secLan = a.text("二、局域网设备点对点双向同步（无需网盘账号）", 14, MainActivity.WHITE);
        secLan.setTypeface(null, Typeface.BOLD);
        panel.addView(secLan);
        a.gap(panel, 6);

        TextView lanHint =
                a.text(
                        "同一 Wi-Fi / 局域网下，一台设备打开「本机局域网接收码」，另一台设备点击「连接局域网其他设备」并输入该地址，即可一键双向合并观看进度、收藏与公开订阅源。",
                        12.5f,
                        MainActivity.MUTED);
        lanHint.setLineSpacing(a.dp(3), 1f);
        panel.addView(lanHint);
        a.gap(panel, 8);

        LinearLayout lanRow = a.vertical();
        Button scanBindBtn =
                a.navButton("📷 扫一扫绑定电视 / 电脑 WebDAV", "cloud-sync-lan-scan-bind", onScanBind);
        lanRow.addView(scanBindBtn, new LinearLayout.LayoutParams(-1, a.dp(42)));
        a.gap(lanRow, 8);

        Button openQrBtn =
                a.navButton("打开本机局域网接收码（二维码 5 分钟有效）", "cloud-sync-lan-receive", onOpenQr);
        lanRow.addView(openQrBtn, new LinearLayout.LayoutParams(-1, a.dp(42)));
        a.gap(lanRow, 8);

        Button connectLanBtn =
                a.navButton("连接局域网其他设备并双向同步", "cloud-sync-lan-connect", onConnectLan);
        lanRow.addView(connectLanBtn, new LinearLayout.LayoutParams(-1, a.dp(42)));
        panel.addView(lanRow, new LinearLayout.LayoutParams(-1, -2));

        AppDialog dialog =
                new AppDialog.Builder(a)
                        .setTitle("多端网络同步")
                        .setView(panel)
                        .setNegativeButton("关闭", null)
                        .create();
        holder[0] = dialog;
        activeDialogRef = new WeakReference<>(dialog);
        activeDialogOwnerRef = new WeakReference<>(a);
        dialog.show();
        a.ui.post(syncNowBtn::requestFocus);
    }

    private static TextView buildMobileSyncButton(
            MainActivity a,
            MobileTheme.Palette p,
            String label,
            boolean primary,
            Runnable onClick) {
        TextView btn = a.text(label, 14f, primary ? p.accentOnFill : p.textPrimary);
        btn.setTypeface(null, Typeface.BOLD);
        btn.setGravity(Gravity.CENTER);
        btn.setBackground(primary ? a.bg(p.accent, 14) : MobileTheme.subtleBg(a, 14));
        MobileMotion.bindPress(btn, 0.96f);
        btn.setOnClickListener(v -> onClick.run());
        return btn;
    }

    static void showLanConnectDialog(final MainActivity a, final Runnable onUpdated) {
        final boolean tv = a.isTvDevice();
        final MobileTheme.Palette p = tv ? null : MobileTheme.of(a);
        LinearLayout panel = a.vertical();
        panel.setPadding(a.dp(tv ? 6 : 2), a.dp(6), a.dp(tv ? 6 : 2), a.dp(4));

        TextView tip =
                a.text(
                        tv
                                ? "在另一台设备打开「多端网络同步 → 本机局域网接收码」，点击输入框右侧二维码图标即可用手机扫码发送对方地址："
                                : "在另一台设备打开「多端网络同步 → 本机局域网接收码」（或电视「手机扫码配置」），将该设备上显示的局域网地址输入或粘贴到下方：",
                        13,
                        tv ? MainActivity.MUTED : p.textSecondary);
        tip.setLineSpacing(a.dp(3), 1f);
        panel.addView(tip);
        a.gap(panel, 10);

        final EditText peerInput = styledInput(a, "http://…/configure/…", "", false);
        peerInput.setTag("lan-sync-peer-input");
        panel.addView(
                tv ? TvQrInputHelper.wrap(a, peerInput, "对方局域网同步地址") : peerInput,
                new LinearLayout.LayoutParams(-1, -2));

        final MobileBottomSheet.SheetHandle[] hRef = new MobileBottomSheet.SheetHandle[1];
        if (!tv) {
            a.gap(panel, 10);
            TextView scanQrBtn =
                    buildMobileSyncButton(
                            a,
                            p,
                            "扫一扫电视 / 电脑二维码绑定",
                            true,
                            () -> {
                                if (hRef[0] != null) hRef[0].dismiss();
                                startScanToBindPeer(a, onUpdated);
                            });
            scanQrBtn.setTag("lan-sync-scan-qr");
            panel.addView(scanQrBtn, new LinearLayout.LayoutParams(-1, a.dp(44)));
            a.gap(panel, 8);
            TextView pasteBtn =
                    buildMobileSyncButton(
                            a,
                            p,
                            "从剪贴板粘贴对方局域网地址",
                            false,
                            () -> {
                                ClipboardManager cm =
                                        (ClipboardManager)
                                                a.getSystemService(Context.CLIPBOARD_SERVICE);
                                if (cm != null && cm.hasPrimaryClip()) {
                                    ClipData clip = cm.getPrimaryClip();
                                    if (clip != null
                                            && clip.getItemCount() > 0
                                            && clip.getItemAt(0).getText() != null) {
                                        String txt = clip.getItemAt(0).getText().toString().trim();
                                        peerInput.setText(txt);
                                        peerInput.setSelection(txt.length());
                                    }
                                }
                            });
            panel.addView(pasteBtn, new LinearLayout.LayoutParams(-1, a.dp(42)));
            a.gap(panel, 8);

            Runnable onSubmit =
                    () -> {
                        String raw = peerInput.getText().toString().trim();
                        if (raw.isEmpty()) {
                            a.toast("请输入对方设备的局域网同步地址");
                            return;
                        }
                        if (hRef[0] != null) hRef[0].dismiss();
                        runLanWebdavBindAndSync(
                                a,
                                raw,
                                () -> {
                                    if (onUpdated != null) onUpdated.run();
                                    else a.refresh();
                                });
                    };
            panel.addView(
                    buildMobileSyncButton(a, p, "立即双向同步 / 绑定 WebDAV", false, onSubmit),
                    new LinearLayout.LayoutParams(-1, a.dp(44)));
            hRef[0] =
                    MobileBottomSheet.showHandle(
                            a, "连接局域网其他设备", "免网盘直连合并进度、收藏与公开订阅源", null, null, panel, true);
            activeDialogRef = new WeakReference<>(hRef[0].dialog);
            activeDialogOwnerRef = new WeakReference<>(a);
            return;
        }

        AppDialog lanDialog =
                new AppDialog.Builder(a)
                        .setTitle("连接局域网其他设备")
                        .setView(panel)
                        .setNegativeButton("取消", null)
                        .setPositiveButton(
                                "立即双向同步",
                                (d, w) -> {
                                    String raw = peerInput.getText().toString().trim();
                                    if (raw.isEmpty()) {
                                        a.toast("请输入对方设备的局域网同步地址");
                                        return;
                                    }
                                    runLanWebdavBindAndSync(
                                            a,
                                            raw,
                                            () -> {
                                                if (onUpdated != null) onUpdated.run();
                                                else a.refresh();
                                            });
                                })
                        .create();
        activeDialogRef = new WeakReference<>(lanDialog);
        activeDialogOwnerRef = new WeakReference<>(a);
        lanDialog.show();
    }

    private static void saveToggleOnly(MainActivity a, boolean autoEnabled, boolean syncSubs) {
        a.prefs
                .edit()
                .putBoolean(Prefs.WEBDAV_AUTO, autoEnabled)
                .putBoolean(Prefs.WEBDAV_SYNC_SUBS, syncSubs)
                .apply();
    }

    static boolean isCleartextHttpWithPassword(String url, String password) {
        return url != null
                && url.trim().toLowerCase(Locale.ROOT).startsWith("http://")
                && password != null
                && !password.isEmpty();
    }

    private static void confirmCleartextHttpWarning(MainActivity a, Runnable onConfirm) {
        if (!a.isTvDevice()) {
            MobileBottomSheet.showConfirm(
                    a,
                    "明文传输风险提示",
                    "您配置的 WebDAV 服务使用未加密的 HTTP 协议（http://），账号与应用密码将以明文在网络中传输，建议使用 HTTPS。是否继续保存？",
                    "继续保存",
                    true,
                    onConfirm);
            return;
        }
        new AppDialog.Builder(a)
                .setTitle("明文传输风险提示")
                .setMessage(
                        "您配置的 WebDAV 服务使用未加密的 HTTP 协议（http://），账号与应用密码将以明文在网络中传输，可能存在凭据泄露风险。建议使用 HTTPS 协议。\n\n是否确认继续保存？")
                .setPositiveButton("继续保存", (dialog, which) -> onConfirm.run())
                .setNegativeButton("取消", null)
                .show();
    }

    private static void saveWebdavPrefs(
            MainActivity a,
            EditText urlInput,
            EditText userInput,
            EditText passInput,
            boolean shouldPersistPass,
            boolean notifyReauth,
            boolean autoEnabled,
            boolean syncSubs) {
        final String pass = passInput.getText().toString();
        RUNTIME.tracker.resetBackoff();
        a.prefs
                .edit()
                .putString(Prefs.WEBDAV_URL, urlInput.getText().toString().trim())
                .putString(Prefs.WEBDAV_USER, userInput.getText().toString().trim())
                .putBoolean(Prefs.WEBDAV_AUTO, autoEnabled)
                .putBoolean(Prefs.WEBDAV_SYNC_SUBS, syncSubs)
                .apply();
        if (shouldPersistPass) {
            final Context appCtx =
                    a.getApplicationContext() != null ? a.getApplicationContext() : a;
            final WeakReference<MainActivity> weakAct = new WeakReference<>(a);
            CRED_EXEC.execute(
                    () -> {
                        SecureStorage.setWebdavPass(appCtx, pass);
                        if (notifyReauth && SecureStorage.consumeReenterPasswordRequired(appCtx)) {
                            MainActivity cur = weakAct.get();
                            if (cur != null && !cur.isDestroyed() && !cur.isFinishing()) {
                                cur.ui.post(
                                        () -> {
                                            if (!cur.isDestroyed() && !cur.isFinishing()) {
                                                cur.notice(SecureStorage.REENTER_PASSWORD_MESSAGE);
                                            }
                                        });
                            }
                        }
                    });
        }
    }

    private static EditText styledInput(
            MainActivity a, String hint, String value, boolean password) {
        boolean tv = a.isTvDevice();
        MobileTheme.Palette p = tv ? null : MobileTheme.of(a);
        EditText input = new EditText(a);
        input.setHint(hint);
        input.setHintTextColor(tv ? 0xff6b7280 : p.textTertiary);
        input.setTextColor(tv ? MainActivity.WHITE : p.textPrimary);
        input.setTextSize(13.5f);
        input.setSingleLine(true);
        if (password) {
            input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        } else {
            input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        }
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        input.setBackground(tv ? a.bg(0xff1e2428, 10) : MobileTheme.subtleBg(a, 12));
        if (value != null && !value.isEmpty()) {
            input.setText(value);
            input.setSelection(value.length());
        }
        return input;
    }

    private static final class ViewSpacer {
        static void add(MainActivity a, LinearLayout row, int dpWidth) {
            android.view.View v = new android.view.View(a);
            row.addView(v, new LinearLayout.LayoutParams(a.dp(dpWidth), 1));
        }
    }
}
