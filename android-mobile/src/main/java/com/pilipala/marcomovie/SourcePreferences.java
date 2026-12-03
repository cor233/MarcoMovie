package com.pilipala.marcomovie;

import java.util.ArrayList;
import java.util.List;

/** Explicit defaults remain separate from a one-time manual source switch. */
final class SourcePreferences {
    static String identity(Cms.Site site) {
        String baseApi =
                site.originalApi != null && !site.originalApi.isEmpty()
                        ? site.originalApi
                        : site.api;
        return site.key + "\n" + baseApi;
    }

    static boolean isPreferred(MainActivity a, Cms.Site site) {
        String pref = a.prefs.getString(Prefs.PREFERRED_SITE, "");
        if (pref.isEmpty()) return false;
        return pref.equals(identity(site)) || pref.equals(site.key + "\n" + site.api);
    }

    static void restoreDefault(MainActivity a) {
        if (a.config == null) return;
        for (Cms.Site site : a.config.sites) {
            if (isPreferred(a, site) && a.available(site)) {
                a.prefs.edit().putString(Prefs.SELECTED_SITE, site.key).apply();
                return;
            }
        }
    }

    static void choose(MainActivity a) {
        if (a.config == null) return;
        List<Cms.Site> sites = new ArrayList<>();
        for (Cms.Site site : a.config.sites) if (a.available(site)) sites.add(site);
        String[] names = new String[sites.size() + 1];
        names[0] = "跟随上次选择";
        String curPref = a.prefs.getString(Prefs.PREFERRED_SITE, "");
        int selected = 0;
        for (int i = 0; i < sites.size(); i++) {
            boolean pref = isPreferred(a, sites.get(i));
            if (pref || (!curPref.isEmpty() && curPref.equals(identity(sites.get(i))))) {
                selected = i + 1;
            }
            names[i + 1] = (pref ? "★ " : "") + sites.get(i).name;
        }
        if (!a.isTvDevice()) {
            MobileBottomSheet.showPicker(
                    a,
                    "默认偏好源",
                    "启动或恢复时优先进入指定的偏好片源",
                    names,
                    selected,
                    index -> {
                        a.prefs
                                .edit()
                                .putString(
                                        Prefs.PREFERRED_SITE,
                                        index == 0 ? "" : identity(sites.get(index - 1)))
                                .apply();
                        a.toast(index == 0 ? "已取消默认偏好源" : "已保存默认偏好源");
                    });
            return;
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("默认偏好源")
                .setItems(
                        names,
                        (d, index) -> {
                            a.prefs
                                    .edit()
                                    .putString(
                                            Prefs.PREFERRED_SITE,
                                            index == 0 ? "" : identity(sites.get(index - 1)))
                                    .apply();
                            a.toast(index == 0 ? "已取消默认偏好源" : "已保存默认偏好源");
                            SourcePicker.show(a);
                        })
                .show();
    }

    static int lineIndex(MainActivity a, Cms.Video video) {
        return lineIndex(a, null, video);
    }

    static int lineIndex(MainActivity a, Cms.Site site, Cms.Video video) {
        if (video == null || video.lines == null || video.lines.isEmpty()) return 0;
        org.json.JSONObject siteRule =
                (a != null && site != null) ? PlaybackLineRules.loadRuleForSite(a, site) : null;
        String globalPref =
                (a != null && a.prefs != null) ? a.prefs.getString(Prefs.PREFERRED_LINE, "") : "";
        return resolveDefaultLineIndex(video.lines, siteRule, globalPref);
    }

    /**
     * Pure-JVM default line selector: (1) explicit per-site default set via {@link
     * PlaybackLineRules#setPreferred} (works even after manual per-site reordering), (2) explicit
     * global preferred line, (3) first non-empty line (already ordered by per-site manual order and
     * global {@link NetdiskStore} drive priority).
     */
    static int resolveDefaultLineIndex(
            List<Cms.Line> lines, org.json.JSONObject siteRule, String globalPreferredLine) {
        if (lines == null || lines.isEmpty()) return 0;
        int sitePrefIdx = PlaybackLineRules.preferredLineIndex(lines, siteRule);
        if (sitePrefIdx >= 0) return sitePrefIdx;
        if (globalPreferredLine != null && !globalPreferredLine.trim().isEmpty()) {
            for (int i = 0; i < lines.size(); i++) {
                Cms.Line l = lines.get(i);
                if (l != null
                        && !l.episodes.isEmpty()
                        && PlaybackLineRules.matchesLine(l, globalPreferredLine)) {
                    return i;
                }
            }
        }
        for (int i = 0; i < lines.size(); i++) {
            Cms.Line l = lines.get(i);
            if (l != null && !l.episodes.isEmpty()) return i;
        }
        return 0;
    }

    static List<Cms.Site> prioritized(MainActivity a, List<Cms.Site> sites) {
        List<Cms.Site> ordered = new ArrayList<>();
        for (Cms.Site site : sites) if (isPreferred(a, site)) ordered.add(site);
        for (Cms.Site site : sites) if (!isPreferred(a, site)) ordered.add(site);
        return ordered;
    }

    static void chooseLine(MainActivity a, Cms.Video video) {
        String[] names = new String[video.lines.size() + 1];
        names[0] = "自动选择";
        String preferred = a.prefs.getString(Prefs.PREFERRED_LINE, "");
        for (int i = 0; i < video.lines.size(); i++) {
            Cms.Line line = video.lines.get(i);
            names[i + 1] = (PlaybackLineRules.matchesLine(line, preferred) ? "★ " : "") + line.name;
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("默认播放线路")
                .setItems(
                        names,
                        (d, index) -> {
                            a.prefs
                                    .edit()
                                    .putString(
                                            Prefs.PREFERRED_LINE,
                                            index == 0 ? "" : video.lines.get(index - 1).rawName())
                                    .apply();
                            a.toast("已保存，下次打开影片时优先选择；观看记录仍优先续播");
                        })
                .show();
    }
}
