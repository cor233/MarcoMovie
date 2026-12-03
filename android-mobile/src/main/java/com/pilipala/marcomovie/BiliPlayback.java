package com.pilipala.marcomovie;

import android.content.Intent;
import android.net.Uri;
import java.net.URI;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Identifies Bilibili playback independently of the personal cloud-drive providers. */
final class BiliPlayback {
    private static final Pattern LABEL =
            Pattern.compile(
                    "哔哩|嗶哩|哔站|嗶站|小破站|[bｂＢ]\\s*站|bilibili|(?:^|[^a-z])bili(?:$|[^a-z]|login|cookie)|^csp_bili",
                    Pattern.CASE_INSENSITIVE);
    private static final Pattern AID_CID = Pattern.compile("([1-9][0-9]{0,16})_([1-9][0-9]{0,16})");
    private static final Pattern VIDEO = Pattern.compile("(?i)(BV[0-9a-z]{10}|av[0-9]+)(?:/)?");
    private static final Pattern SEASON = Pattern.compile("(?i)(ep|ss)[0-9]+");
    private static final Pattern PART = Pattern.compile("(?:^|&)p=([1-9][0-9]{0,4})(?:&|$)");

    static boolean label(String text) {
        return text != null && LABEL.matcher(text).find();
    }

    // Only construct public watch links. Never hand an arbitrary source URL to the login page.
    static String watchUrl(String value) {
        if (value == null || value.length() > 4096) return "";
        String raw = value.trim();
        if (raw.regionMatches(true, 0, "push://", 0, 7)) raw = raw.substring(7);
        if (VIDEO.matcher(raw).matches()) return "https://www.bilibili.com/video/" + raw;
        if (SEASON.matcher(raw).matches()) return "https://www.bilibili.com/bangumi/play/" + raw;
        try {
            URI uri = URI.create(raw);
            if (!"https".equalsIgnoreCase(uri.getScheme())
                    && !"http".equalsIgnoreCase(uri.getScheme())) return "";
            if (uri.getUserInfo() != null || uri.getPort() != -1 || uri.getHost() == null)
                return "";
            String host = uri.getHost().toLowerCase(Locale.ROOT);
            String path = uri.getRawPath();
            if ("b23.tv".equals(host) && path.matches("/[0-9a-zA-Z]+/?"))
                return "https://b23.tv" + path;
            if (!("www.bilibili.com".equals(host)
                    || "m.bilibili.com".equals(host)
                    || "bilibili.com".equals(host))) return "";
            if (path.startsWith("/video/") && VIDEO.matcher(path.substring(7)).matches()) {
                Matcher part = PART.matcher(uri.getRawQuery() == null ? "" : uri.getRawQuery());
                return "https://www.bilibili.com"
                        + path
                        + (part.find() ? "?p=" + part.group(1) : "");
            }
            if (path.startsWith("/bangumi/play/")
                    && SEASON.matcher(path.substring(14).replaceFirst("/$", "")).matches())
                return "https://www.bilibili.com" + path;
        } catch (IllegalArgumentException ignored) {
        }
        return "";
    }

    static boolean matches(Cms.Site site, Cms.Line line, Cms.Episode episode) {
        String id = episode == null ? "" : episode.url;
        if (!watchUrl(id).isEmpty()) return true;
        boolean markedLine =
                line != null && (label(line.name) || label(line.rawName()) || label(line.lineId()));
        boolean markedSite =
                site != null
                        && (label(site.name)
                                || label(site.key)
                                || (site.api != null
                                        && site.api.startsWith("csp_")
                                        && label(site.api)));
        if (!markedLine && !markedSite) return false;
        if (id != null) {
            String payload = id.regionMatches(true, 0, "push://", 0, 7) ? id.substring(7) : id;
            if (!NetdiskStore.detectDriveKeyFromEpisodeUrl(payload).isEmpty()
                    || NetdiskStore.isExtendedNetdiskShareHost(payload)) return false;
        }
        return markedLine
                || line == null
                || (NetdiskStore.detectLineDriveKey(line).isEmpty()
                        && !NetdiskStore.isExtendedNetdiskLine(line));
    }

    static boolean removesAccount(String text) {
        if (text == null) return false;
        String value = text.toLowerCase(Locale.ROOT);
        return value.contains("退出")
                || value.contains("注销")
                || value.contains("解绑")
                || value.contains("解除绑定")
                || value.contains("清除")
                || value.contains("重置")
                || value.contains("清空")
                || value.contains("删除")
                || value.contains("移除")
                || value.contains("logout")
                || value.contains("signout")
                || value.contains("unbind")
                || value.contains("clear")
                || value.contains("reset");
    }

    static boolean hasSessionMarker(String cookie) {
        if (cookie == null) return false;
        for (String field : cookie.split(";")) {
            String item = field.trim();
            if (!item.regionMatches(true, 0, "SESSDATA=", 0, 9)) continue;
            String value = item.substring(9).trim();
            if (!value.isEmpty()
                    && !"null".equalsIgnoreCase(value)
                    && !"undefined".equalsIgnoreCase(value)
                    && !"0".equals(value)
                    && !value.contains(" ")) return true;
        }
        return false;
    }

    static boolean requiresLogin(String message) {
        if (message == null) return false;
        String msg = message.toLowerCase(Locale.ROOT).replace("登陆", "登录").replace("登入", "登录");
        return msg.contains("未登录")
                || msg.contains("请登录")
                || msg.contains("请先登录")
                || msg.contains("需要登录")
                || msg.contains("账号过期")
                || msg.contains("登录失效")
                || msg.contains("重新登录")
                || msg.contains("not logged in")
                || msg.contains("login required");
    }

    static boolean authError(Cms.Site site, Cms.Line line, Cms.Episode ep, String msg) {
        return requiresLogin(msg) && (matches(site, line, ep) || label(msg));
    }

    static void offer(
            MainActivity a,
            Cms.Site site,
            Cms.Episode ep,
            boolean denied,
            Runnable resume,
            Runnable guest,
            Runnable cancel) {
        Cms.Site center = configCenter(a, site);
        String canonical = watchUrl(ep.url);
        Matcher ids = AID_CID.matcher(ep.url == null ? "" : ep.url);
        String watch =
                canonical.isEmpty() && ids.matches()
                        ? "https://player.bilibili.com/player.html?aid="
                                + ids.group(1)
                                + "&cid="
                                + ids.group(2)
                        : canonical;
        AppDialog.Builder chooser =
                new AppDialog.Builder(a)
                        .wrapChoices()
                        .setTitle("哔哩哔哩账号")
                        .setMessage(
                                denied
                                        ? "当前片源要求登录后播放，可登录后重试本集。"
                                        : "当前选择了哔哩哔哩线路。可以先登录，公开内容也可以直接试看。");
        java.util.List<String> labels = new java.util.ArrayList<>();
        java.util.List<Runnable> actions = new java.util.ArrayList<>();
        if (center != null || watch.isEmpty()) {
            labels.add(center == null ? "配置片源的 B 站账号" : "登录哔哩哔哩 · " + center.name);
            actions.add(() -> AccountPanel.openBiliSourceAccount(a, center, resume));
        }
        if (!watch.isEmpty()) {
            labels.add("在哔哩哔哩官网登录并观看本集");
            actions.add(
                    () -> {
                        cancel.run();
                        openOfficial(a, watch);
                    });
            if (center == null) {
                labels.add("为应用内播放配置片源账号");
                actions.add(() -> AccountPanel.openBiliSourceAccount(a, null, resume));
            }
        }
        if (!denied) {
            labels.add("先试看");
            actions.add(guest);
        }
        chooser.setItems(labels.toArray(new String[0]), (dialog, index) -> actions.get(index).run())
                .setNegativeButton("取消", (dialog, which) -> cancel.run())
                .setOnCancelListener(dialog -> cancel.run())
                .show();
    }

    static Cms.Site configCenter(MainActivity a, Cms.Site site) {
        Cms.Config owner = site != null && site.ownerConfig != null ? site.ownerConfig : a.config;
        if (owner == null) return null;
        String group = site == null ? "" : SourcePicker.siteGroup(site);
        for (Cms.Site center : AccountPanel.collectConfigCenterSites(owner.sites, group, "")) {
            if (center.ownerConfig != null && center.ownerConfig != owner) continue;
            if (site != null && site.sourceOrigin != null && !site.sourceOrigin.isEmpty()) {
                if (!site.sourceOrigin.equals(center.sourceOrigin)) continue;
            } else if (!group.equals(SourcePicker.siteGroup(center))) continue;
            return center;
        }
        return null;
    }

    static void openOfficial(MainActivity a, String watch) {
        // The provider handles credentials in the user's browser. Only a canonical watch URL
        // returns.
        Uri login =
                Uri.parse("https://passport.bilibili.com/login")
                        .buildUpon()
                        .appendQueryParameter("gourl", watch)
                        .build();
        try {
            a.startActivity(new Intent(Intent.ACTION_VIEW, login));
        } catch (android.content.ActivityNotFoundException ex) {
            a.toast("设备上没有可以打开哔哩哔哩登录页的浏览器");
        }
    }

    private BiliPlayback() {}
}
