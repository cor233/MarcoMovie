package com.pilipala.marcomovie;

import android.Manifest;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/** Read-only fallback for TV firmware without a document picker. */
final class LocalConfigBrowser {
    static final int REQUEST_READ = 1452;
    private static volatile boolean pendingLiveOnly = false;

    static void open(MainActivity a) {
        open(a, false);
    }

    static void open(MainActivity a, boolean liveOnly) {
        pendingLiveOnly = liveOnly;
        if (Build.VERSION.SDK_INT >= 23
                && a.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE)
                        != PackageManager.PERMISSION_GRANTED) {
            a.requestPermissions(
                    new String[] {Manifest.permission.READ_EXTERNAL_STORAGE}, REQUEST_READ);
            return;
        }
        List<File> roots = new ArrayList<>();
        List<String> labels = new ArrayList<>();
        File downloads =
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS);
        if (downloads != null) {
            roots.add(downloads);
            labels.add("下载目录");
        }
        File extStorage = Environment.getExternalStorageDirectory();
        if (extStorage != null && !roots.contains(extStorage)) {
            roots.add(extStorage);
            labels.add("内部存储");
        }
        File[] dirs = a.getExternalFilesDirs(null);
        if (dirs != null)
            for (File dir : dirs) {
                if (dir == null) continue;
                String full = dir.getAbsolutePath();
                int cut = full.indexOf("/Android/data/");
                if (cut > 0) {
                    File volume = new File(full.substring(0, cut));
                    if (!roots.contains(volume)) {
                        roots.add(volume);
                        labels.add("外部存储 / U盘 · " + volume.getName());
                    }
                }
                if (!roots.contains(dir)) {
                    roots.add(dir);
                    labels.add("应用专属目录 · " + dir.getName());
                }
            }
        String dialogTitle = liveOnly ? "选择本地直播源文件的位置" : "选择配置文件的位置";
        String altLabel = liveOnly ? "扫码 / 网址导入" : "手机扫码";
        new AppDialog.Builder(a)
                .setTitle(dialogTitle)
                .setItems(
                        labels.toArray(new String[0]),
                        (d, which) -> folder(a, roots.get(which), roots.get(which), liveOnly))
                .setNegativeButton(
                        altLabel,
                        (d, w) -> {
                            if (liveOnly) SourceController.showLiveImportDialog(a);
                            else a.importDialog();
                        })
                .show();
    }

    static void resumeAfterPermission(MainActivity a, boolean granted) {
        boolean liveOnly = pendingLiveOnly;
        if (granted) {
            open(a, liveOnly);
        } else if (liveOnly) {
            a.toast("未获得存储读取权限，可改用手机扫码或输入网址导入直播源");
            SourceController.showLiveImportDialog(a);
        } else {
            a.importDialog();
        }
    }

    static boolean supported(String name) {
        return supported(name, false);
    }

    static boolean supported(String name, boolean liveOnly) {
        if (name == null) return false;
        String s = name.toLowerCase(Locale.ROOT);
        if (liveOnly) {
            return s.endsWith(".m3u")
                    || s.endsWith(".m3u8")
                    || s.endsWith(".txt")
                    || s.endsWith(".json");
        }
        return s.endsWith(".json")
                || s.endsWith(".txt")
                || s.endsWith(".zip")
                || s.endsWith(".m3u")
                || s.endsWith(".m3u8")
                || s.endsWith(".py")
                || s.endsWith(".js")
                || s.endsWith(".mjs");
    }

    private static void folder(MainActivity a, File root, File current, boolean liveOnly) {
        int generation = a.generation;
        a.worker.execute(
                () -> {
                    List<File> entries = new ArrayList<>();
                    try {
                        File[] list = current.listFiles();
                        String prefix = root.getCanonicalPath() + File.separator;
                        if (list != null)
                            for (File f : list) {
                                if (!f.isHidden()
                                        && (f.isDirectory()
                                                || (f.isFile() && supported(f.getName(), liveOnly)))
                                        && f.getCanonicalPath().startsWith(prefix)) entries.add(f);
                            }
                        Collections.sort(
                                entries,
                                (x, y) ->
                                        x.isDirectory() == y.isDirectory()
                                                ? x.getName().compareToIgnoreCase(y.getName())
                                                : x.isDirectory() ? -1 : 1);
                    } catch (IOException | SecurityException unavailable) {
                        entries.clear();
                    }
                    a.ui.post(
                            () -> {
                                if (a.isFinishing() || generation != a.generation) return;
                                page(a, root, current, entries, 0, liveOnly);
                            });
                });
    }

    private static void page(
            MainActivity a,
            File root,
            File current,
            List<File> entries,
            int start,
            boolean liveOnly) {
        int end = Math.min(start + 32, entries.size());
        List<String> labels = new ArrayList<>();
        labels.add(current.equals(root) ? "返回存储位置" : "上一级目录");
        for (int i = start; i < end; i++) {
            File f = entries.get(i);
            labels.add(f.getName() + (f.isDirectory() ? "/" : ""));
        }
        int prev = start > 0 ? labels.size() : -1;
        if (prev >= 0) labels.add("上一页");
        int next = end < entries.size() ? labels.size() : -1;
        if (next >= 0) labels.add("下一页");
        String emptyTitle = liveOnly ? "此目录没有可读取的直播源文件 (M3U/TXT/JSON)" : "此目录没有可读取的配置文件";
        String title = entries.isEmpty() ? emptyTitle : current.getName();
        String altLabel = liveOnly ? "扫码 / 网址导入" : "手机扫码";
        AppDialog.Builder picker =
                new AppDialog.Builder(a)
                        .setTitle(title)
                        .setItems(
                                labels.toArray(new String[0]),
                                (d, w) -> {
                                    if (w == 0) {
                                        if (current.equals(root)) open(a, liveOnly);
                                        else folder(a, root, current.getParentFile(), liveOnly);
                                    } else if (w == prev)
                                        page(a, root, current, entries, start - 32, liveOnly);
                                    else if (w == next)
                                        page(a, root, current, entries, end, liveOnly);
                                    else {
                                        File selected = entries.get(start + w - 1);
                                        if (selected.isDirectory())
                                            folder(a, root, selected, liveOnly);
                                        else
                                            TvLocalSourceImporter.importUris(
                                                    a,
                                                    Collections.singletonList(
                                                            Uri.fromFile(selected)),
                                                    liveOnly);
                                    }
                                })
                        .setNegativeButton(
                                altLabel,
                                (d, w) -> {
                                    if (liveOnly) SourceController.showLiveImportDialog(a);
                                    else a.importDialog();
                                });
        if (!liveOnly) {
            List<File> files = new ArrayList<>();
            for (File f : entries) if (f.isFile()) files.add(f);
            if (!files.isEmpty()) picker.setNeutralButton("批量选择", (d, w) -> chooseFiles(a, files));
        }
        picker.show();
    }

    private static void chooseFiles(MainActivity a, List<File> files) {
        List<String> names = new ArrayList<>();
        for (File file : files) names.add(file.getName());
        android.widget.ListView list = new android.widget.ListView(a);
        list.setLayoutParams(
                new android.widget.LinearLayout.LayoutParams(
                        -1, Math.min(a.dp(240), Math.max(a.dp(80), a.windowHeight() / 3))));
        list.setChoiceMode(android.widget.ListView.CHOICE_MODE_MULTIPLE);
        list.setAdapter(
                new android.widget.ArrayAdapter<>(
                        a, android.R.layout.simple_list_item_multiple_choice, names));
        new AppDialog.Builder(a)
                .setTitle("选择要添加的本地文件")
                .setView(list)
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "添加所选",
                        (dialog, which) -> {
                            List<Uri> uris = new ArrayList<>();
                            for (int i = 0; i < files.size(); i++)
                                if (list.isItemChecked(i)) uris.add(Uri.fromFile(files.get(i)));
                            if (uris.isEmpty()) a.toast("未选择文件");
                            else TvLocalSourceImporter.importUris(a, uris, false);
                        })
                .show();
    }

    private LocalConfigBrowser() {}
}
