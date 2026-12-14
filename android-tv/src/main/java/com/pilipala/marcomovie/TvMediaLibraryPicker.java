package com.pilipala.marcomovie;

import com.pilipala.emby.EmbyLibrary;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;

/** TV library entry points independent of the currently enabled subscription. */
final class TvMediaLibraryPicker {
    private TvMediaLibraryPicker() {}

    static void chooseView(MainActivity a) {
        if (a.privateMode) return;
        new AppDialog.Builder(a)
                .setTitle("片库视图")
                .setItems(
                        new String[] {"媒体库", "订阅片源"},
                        (d, i) -> {
                            if (i == 0) show(a);
                            else SourcePicker.showManageSubscriptions(a);
                        })
                .setNegativeButton("返回", null)
                .show();
    }

    static List<Cms.Site> embySites(List<Cms.Site> activeSites, Set<String> localAccountKeys) {
        LinkedHashMap<String, Cms.Site> sites = new LinkedHashMap<>();
        for (Cms.Site site : activeSites) {
            if (site != null && accountReference(site.api) && !sites.containsKey(site.api)) {
                sites.put(site.api, site);
            }
        }
        int unnamed = 0;
        for (String api : new TreeSet<>(localAccountKeys)) {
            if (!accountReference(api) || sites.containsKey(api)) continue;
            String id = api.substring(EmbyLibrary.PREFIX.length());
            Cms.Site site = new Cms.Site();
            site.key = "emby_" + id;
            site.api = api;
            site.type = 1;
            site.name = "Emby 媒体库 " + (++unnamed);
            sites.put(api, site);
        }
        return new ArrayList<>(sites.values());
    }

    private static boolean accountReference(String api) {
        return api != null
                && api.startsWith(EmbyLibrary.PREFIX)
                && api.length() > EmbyLibrary.PREFIX.length();
    }

    static void show(MainActivity a) {
        if (a.privateMode) return;
        List<String> labels = new ArrayList<>();
        List<Runnable> actions = new ArrayList<>();
        Set<String> localKeys = a.getSharedPreferences("emby.accounts", 0).getAll().keySet();
        List<Cms.Site> current = a.config == null ? Collections.emptyList() : a.config.sites;
        for (Cms.Site site : embySites(current, localKeys)) {
            boolean connected = localKeys.contains(site.api);
            String name = site.name == null || site.name.trim().isEmpty() ? "Emby 媒体库" : site.name;
            labels.add(connected ? name : name + " · 需在电视登录");
            actions.add(connected ? () -> browse(a, site, "", name) : () -> EmbyEngine.connect(a));
        }
        Set<String> mounts = new java.util.HashSet<>();
        for (AlistEngine.MountConfig mount : AlistAccounts.list(a)) {
            Cms.Site site = new Cms.Site();
            site.api = mount.apiUri();
            mounts.add(site.api);
            site.key = mount.siteKey();
            site.type = 4;
            site.name = "AList · " + mount.name;
            labels.add(site.name);
            actions.add(() -> browse(a, site, mount.rootPath, site.name));
        }
        for (Cms.Site site : current) {
            if (site != null
                    && site.api != null
                    && site.api.startsWith(AlistEngine.PREFIX)
                    && mounts.add(site.api)) {
                String name = site.name == null || site.name.trim().isEmpty() ? "AList" : site.name;
                labels.add(name + " · 需在电视挂载");
                actions.add(() -> AlistAccounts.openManager(a));
            }
        }
        labels.add("本地与移动硬盘");
        actions.add(
                () ->
                        a.open(
                                new MainActivity.Screen(() -> new TvLocalDriveScreen(a).show()),
                                true));
        labels.add("连接 Emby（在此电视登录）");
        actions.add(() -> EmbyEngine.connect(a));
        labels.add("管理 AList 网盘");
        actions.add(() -> AlistAccounts.openManager(a));
        labels.add("切换到订阅片源");
        actions.add(() -> SourcePicker.showManageSubscriptions(a));
        new AppDialog.Builder(a)
                .setTitle("媒体库")
                .wrapChoices()
                .setItems(labels.toArray(new String[0]), (d, i) -> actions.get(i).run())
                .setNegativeButton("返回", null)
                .show();
    }

    private static void browse(MainActivity a, Cms.Site site, String root, String title) {
        a.open(new MainActivity.Screen(() -> a.videos(site, root, title, 1, null)), true);
    }
}
