package com.pilipala.marcomovie;

import android.content.ClipData;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.OpenableColumns;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.util.LinkedHashSet;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;

/** Imports each selected document independently, then rebuilds the public TV catalog once. */
final class TvLocalSourceImporter {
    private final MainActivity activity;
    private final ConfigStore scope;
    private final File filesDir;
    private final TvMultiSourceStore store;
    private final ConfigLibrary library;
    private final Cms.Config initialConfig;
    private final String initialOrigin;
    private boolean addedSubscription;

    TvLocalSourceImporter(MainActivity activity) {
        this.activity = activity;
        scope = activity.configStore;
        filesDir = activity.getFilesDir();
        initialConfig = activity.config;
        initialOrigin = activity.configOrigin;
        store = activity.isTvDevice() && !activity.privateMode ? activity.multiSourceStore : null;
        library = store == null ? null : new ConfigLibrary(scope.directory);
    }

    static void importSelection(MainActivity a, Intent intent, boolean preferLive) {
        LinkedHashSet<Uri> documents = new LinkedHashSet<>();
        ClipData selected = intent.getClipData();
        if (selected != null) {
            for (int i = 0; i < selected.getItemCount(); i++) {
                Uri uri = selected.getItemAt(i).getUri();
                if (uri != null) documents.add(uri);
            }
        }
        if (intent.getData() != null) documents.add(intent.getData());
        importUris(a, documents, preferLive);
    }

    static void importUris(
            MainActivity a, java.util.Collection<Uri> documents, boolean preferLive) {
        if (documents.isEmpty()) return;
        TvLocalSourceImporter batch = new TvLocalSourceImporter(a);
        a.toast("正在导入 " + documents.size() + " 个本地文件…");
        a.worker.execute(
                () -> {
                    int accepted = 0;
                    StringBuilder errors = new StringBuilder();
                    for (Uri uri : documents) {
                        if (!batch.active()) return;
                        String name = batch.displayName(uri);
                        try {
                            byte[] bytes;
                            try (InputStream in = a.getContentResolver().openInputStream(uri)) {
                                bytes = readDocument(in);
                            }
                            batch.add(
                                    name,
                                    bytes,
                                    Cms.localImportOrigin(uri.getScheme(), uri.toString()),
                                    preferLive);
                            accepted++;
                        } catch (Exception e) {
                            errors.append("\n").append(name).append("：").append(a.message(e));
                        }
                    }
                    try {
                        batch.refresh();
                    } catch (Exception e) {
                        errors.append("\n片源列表刷新失败：").append(a.message(e));
                    }
                    String summary = "已导入 " + accepted + "/" + documents.size() + " 个本地文件";
                    a.ui.post(
                            () -> {
                                if (!batch.active()) return;
                                if (errors.length() > 0) a.notice(summary + errors);
                                else a.toast(summary);
                            });
                });
    }

    private String displayName(Uri uri) {
        try (Cursor c =
                activity.getContentResolver()
                        .query(
                                uri,
                                new String[] {OpenableColumns.DISPLAY_NAME},
                                null,
                                null,
                                null)) {
            if (c != null && c.moveToFirst()) {
                String name = c.getString(0);
                if (name != null && !name.trim().isEmpty()) return name.trim();
            }
        } catch (RuntimeException ignored) {
        }
        String fallback = uri.getLastPathSegment();
        return fallback == null || fallback.isEmpty() ? "imported" : new File(fallback).getName();
    }

    private static byte[] readDocument(InputStream in) throws IOException {
        if (in == null) throw new IOException("文件无法打开");
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[16384];
        for (int n; (n = in.read(buffer)) != -1; ) {
            if (out.size() + n > LocalSourcePackage.MAX_DOCUMENT_BYTES)
                throw new IOException("文件超过 28 MB");
            out.write(buffer, 0, n);
        }
        return out.toByteArray();
    }

    boolean active() {
        return !activity.isFinishing()
                && !activity.isDestroyed()
                && !activity.switchingPrivacy
                && scope == activity.configStore;
    }

    private void checkActive() throws IOException {
        if (!active()) throw new IOException("导入已关闭");
    }

    void add(String name, byte[] bytes, String origin, boolean preferLive) throws Exception {
        checkActive();
        LocalSourcePackage source =
                LocalSourcePackage.fromDocument(
                        filesDir, name, bytes, origin, preferLive, this::checkActive);
        checkActive();
        if (source.liveChannels > 0) {
            onUi(
                    () ->
                            SourceController.upsertCustomLiveSource(
                                    activity,
                                    name + " (" + source.liveChannels + "台)",
                                    source.origin));
        } else if (store != null) {
            if (!store.readState().initialized) {
                store.ensureMigrated(
                        library,
                        initialConfig == null ? "" : initialConfig.raw,
                        initialOrigin,
                        activity.prefs.getString(Prefs.SELECTED_SITE, ""));
            }
            store.importSubscriptionAtomic(
                    library,
                    source.config.raw,
                    source.origin,
                    name,
                    true,
                    false,
                    System.currentTimeMillis());
            addedSubscription = true;
        } else {
            onUi(
                    () ->
                            SourceController.mergeOrSaveConfig(
                                    activity, source.config, source.origin, true));
        }
    }

    void refresh() throws Exception {
        if (addedSubscription) {
            TvMultiSourceStore.EffectiveBuild built =
                    store.buildEffectiveConfig(
                            library,
                            activity.prefs.getString(Prefs.PREFERRED_SITE, ""),
                            (cfg, site) -> SourceController.available(activity, cfg, site));
            onUi(() -> activity.applyMultiSourceEffectiveBuild(built, false, 0, 0, null));
        } else {
            onUi(() -> activity.refresh());
        }
    }

    private interface UiAction {
        void run() throws Exception;
    }

    private void onUi(UiAction action) throws Exception {
        FutureTask<Void> applied =
                new FutureTask<>(
                        () -> {
                            if (!active()) throw new IOException("导入已关闭");
                            action.run();
                            return null;
                        });
        if (!activity.ui.post(applied)) throw new IOException("导入已关闭");
        try {
            applied.get();
        } catch (ExecutionException e) {
            if (e.getCause() instanceof Exception) throw (Exception) e.getCause();
            throw e;
        }
    }
}
