package com.pilipala.marcomovie;

import android.app.Dialog;
import android.content.SharedPreferences;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Environment;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.view.animation.DecelerateInterpolator;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.util.List;
import java.util.Locale;

/**
 * Unified netdisk login & QR credential center.
 *
 * <p>On Android phones/tablets, opens a full-screen iOS secondary page ("我的云盘") aligned 1:1 with
 * {@code flutter/lib/ui/netdisk_sheet.dart} (obsidian-slate palette, priority banner card, and 4
 * two-tier cloud drive cards for 夸父 / 优汐 / 嘟嘟 / 阿狸). Keeps the anchored D-pad menu on Android TV.
 */
final class AccountPanel {
    private static final int ICON_CLOUD = 1;
    private static final int ICON_QR = 2;
    private static final int ICON_ARROWS_UD = 3;
    private static final int ICON_REFRESH = 4;
    private static final int ICON_PENCIL = 5;
    private static final int ICON_SORT = 6;
    private static final int ICON_CATPAW = 7;

    private static final String PREF_LOGIN_PREFIX = "netdisk_obs_login_";
    private static final String PREF_ENABLED_PREFIX = "netdisk_obs_enabled_";

    private static Runnable activePageRefresh;

    private static final class DriveSpec {
        final String key;
        final String tvAlias;
        final String providerName;
        final String lineSubtitle;
        final String panConfigCode;
        final String wexConfigCode;

        DriveSpec(
                String key,
                String tvAlias,
                String providerName,
                String lineSubtitle,
                String panConfigCode,
                String wexConfigCode) {
            this.key = key;
            this.tvAlias = tvAlias;
            this.providerName = providerName;
            this.lineSubtitle = lineSubtitle;
            this.panConfigCode = panConfigCode;
            this.wexConfigCode = wexConfigCode;
        }
    }

    private static final DriveSpec[] DRIVES = {
        new DriveSpec("quark", "我的夸父", "夸克网盘", "对应线路：夸父智1 / 夸克4K", "quark", "quarkcookie"),
        new DriveSpec("uc", "我的优汐", "UC网盘", "对应线路：优汐智1 / UC4K", "uccookie", "ucpancookie"),
        new DriveSpec("baidu", "我的嘟嘟", "百度网盘", "对应线路：嘟嘟无限2 / 百度原画", "baidu", "baidupanlogin"),
        new DriveSpec("ali", "我的阿狸", "阿里云盘", "对应线路：阿狸原画 / 阿里4K", "LoginShow", "aliyuntoken")
    };

    private static final DriveSpec BILI =
            new DriveSpec("bili", "哔哩哔哩", "B站", "B站 Cookie", "bili", "bili");

    private static final DriveSpec[] EXTENDED_DRIVES = {
        new DriveSpec("115", "115网盘", "115网盘", "115 Cookie / 扫码", "pan115", "115pancookie"),
        new DriveSpec("guangya", "光鸭盘", "光鸭盘", "光鸭盘授权", "guangya", "LoginShow"),
        new DriveSpec("pikpak", "PikPak", "PikPak", "PikPak 授权", "LoginShow", "LoginShow"),
        new DriveSpec("189", "天翼云盘", "天翼189", "天翼 Cookie / 账号", "pan189", "tianyilogin"),
        new DriveSpec("139", "移动云盘", "移动139", "移动云盘 Cookie", "pan139", "ydyuncookie"),
        new DriveSpec(
                "123", "123云盘", "123网盘", "123云盘 Cookie / Token", "pan123manual", "pan123login"),
        new DriveSpec("thunder", "迅雷云盘", "迅雷网盘", "迅雷 Cookie / 账号", "thunder", "panxunleiuser"),
        BILI
    };

    private AccountPanel() {}

    static boolean isLikelyConfigCenterSite(Cms.Site site) {
        if (site == null) return false;
        if (SourceController.isDedicatedConfigSite(site)) return true;
        String api = site.api == null ? "" : site.api.toLowerCase(Locale.ROOT);
        String key = site.key == null ? "" : site.key.toLowerCase(Locale.ROOT);
        String name = site.name == null ? "" : site.name;
        return api.contains("mydrive")
                || key.contains("mydrive")
                || api.contains("configcenter")
                || api.contains("localconfig")
                || api.contains("panconfig")
                || api.contains("wexconfig")
                || api.contains("wexokconfig")
                || key.contains("configcenter")
                || key.contains("panconfig")
                || key.contains("wexconfig")
                || name.contains("我的云盘")
                || name.contains("我的网盘")
                || name.contains("我的┃网盘")
                || name.contains("配置中心");
    }

    /**
     * Collects all compatible Config Center sites across single or merged multi-source configs,
     * prioritizing: (1) explicitly selected Config Center key, (2) Config Center in the active
     * site's group, and (3) all other Config Centers in subscription order.
     */
    static java.util.List<Cms.Site> collectConfigCenterSites(
            java.util.List<Cms.Site> sites, String activeGroup, String preferredKey) {
        java.util.List<Cms.Site> primary = new java.util.ArrayList<Cms.Site>();
        java.util.List<Cms.Site> fallback = new java.util.ArrayList<Cms.Site>();
        if (sites == null || sites.isEmpty()) return primary;
        for (Cms.Site site : sites) {
            if (site == null) continue;
            if (isLikelyConfigCenterSite(site)) {
                primary.add(site);
            } else {
                String api = site.api == null ? "" : site.api.toLowerCase(Locale.ROOT);
                String name = site.name == null ? "" : site.name;
                if (api.contains("wogg")
                        || api.contains("mogg")
                        || name.contains("玩偶")
                        || name.contains("木偶")) {
                    fallback.add(site);
                }
            }
        }
        java.util.List<Cms.Site> candidates = primary.isEmpty() ? fallback : primary;
        if (candidates.size() <= 1) return candidates;
        java.util.List<Cms.Site> ordered = new java.util.ArrayList<Cms.Site>(candidates.size());
        java.util.Set<String> added = new java.util.HashSet<String>();
        String cleanPref = preferredKey == null ? "" : preferredKey.trim();
        String cleanGroup = activeGroup == null ? "" : activeGroup.trim();
        if (!cleanPref.isEmpty()) {
            for (Cms.Site s : candidates) {
                if (cleanPref.equals(s.key) && added.add(s.key)) {
                    ordered.add(s);
                }
            }
        }
        if (!cleanGroup.isEmpty()) {
            for (Cms.Site s : candidates) {
                if (cleanGroup.equals(SourcePicker.siteGroup(s)) && added.add(s.key)) {
                    ordered.add(s);
                }
            }
        }
        for (Cms.Site s : candidates) {
            if (added.add(s.key)) ordered.add(s);
        }
        return ordered;
    }

    static java.util.List<Cms.Site> findAllConfigCenterSites(MainActivity a) {
        if (a == null || a.config == null) return java.util.Collections.emptyList();
        String activeGroup = "";
        String selectedKey = a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "";
        if (!selectedKey.isEmpty()) {
            for (Cms.Site s : a.config.sites) {
                if (s != null && selectedKey.equals(s.key)) {
                    activeGroup = SourcePicker.siteGroup(s);
                    break;
                }
            }
        }
        String preferredCenter =
                a.prefs != null ? a.prefs.getString(Prefs.ACCOUNT_CONFIG_CENTER_KEY, "") : "";
        return collectConfigCenterSites(a.config.sites, activeGroup, preferredCenter);
    }

    static Cms.Site findConfigCenterSite(MainActivity a) {
        java.util.List<Cms.Site> all = findAllConfigCenterSites(a);
        return all.isEmpty() ? null : all.get(0);
    }

    private static String configScopePrefix(MainActivity a) {
        Cms.Site site = findConfigCenterSite(a);
        String origin = a != null && a.configOrigin != null ? a.configOrigin : "";
        String siteId = site != null && site.key != null ? site.key : "";
        String raw = origin + "|" + siteId;
        return Integer.toHexString(raw.hashCode()) + "_";
    }

    static boolean isAvailable(MainActivity a) {
        if (a != null && !a.isTvDevice()) return true;
        return findConfigCenterSite(a) != null || CatPawSettings.available(a);
    }

    static void refreshActivePage() {
        MainActivity a = MainActivity.activeActivity;
        Runnable refresh = activePageRefresh;
        if (a != null && refresh != null) {
            a.ui.post(refresh);
        }
    }

    static void recordObservedSpiderRow(MainActivity a, String accountLabel, String statusLabel) {
        if (a == null || a.prefs == null || accountLabel == null) return;
        String key = null;
        if (BiliPlayback.label(accountLabel)) {
            key = "bili";
        } else if (accountLabel.contains("夸父") || accountLabel.contains("夸克")) {
            key = "quark";
        } else if (accountLabel.contains("优汐")
                || accountLabel.toUpperCase(Locale.ROOT).contains("UC")) {
            key = "uc";
        } else if (accountLabel.contains("嘟嘟") || accountLabel.contains("百度")) {
            key = "baidu";
        } else if (accountLabel.contains("阿狸") || accountLabel.contains("阿里")) {
            key = "ali";
        }
        if (key == null) return;

        boolean loggedIn =
                accountLabel.contains("已登录")
                        || accountLabel.contains("已绑定")
                        || accountLabel.contains("已配置");
        boolean explicitlyLoggedOut = accountLabel.contains("未登录") || accountLabel.contains("未绑定");
        if (!loggedIn && !explicitlyLoggedOut) return;

        boolean enabled =
                statusLabel != null && (statusLabel.contains("启用中") || statusLabel.contains("已启用"));

        int nextLogin = loggedIn ? 1 : 0;
        int nextEnabled = enabled ? 1 : 0;
        String scopedLoginKey = PREF_LOGIN_PREFIX + configScopePrefix(a) + key;
        String scopedEnabledKey = PREF_ENABLED_PREFIX + configScopePrefix(a) + key;
        int prevLogin = a.prefs.getInt(scopedLoginKey, -1);
        int prevEnabled = a.prefs.getInt(scopedEnabledKey, -1);
        if (prevLogin != nextLogin || prevEnabled != nextEnabled) {
            SharedPreferences.Editor ed = a.prefs.edit();
            ed.putInt(scopedLoginKey, nextLogin);
            ed.putInt(scopedEnabledKey, nextEnabled);
            ed.apply();
            Runnable refresh = activePageRefresh;
            if (refresh != null) {
                a.ui.post(refresh);
            }
        }
    }

    static boolean isDriveLoggedIn(MainActivity a, String driveKey) {
        if (a == null || driveKey == null) return false;
        if (NetdiskStore.isLoggedIn(a, driveKey)) return true;
        boolean bili = "bili".equals(driveKey);
        if (bili
                ? BiliPlayback.hasSessionMarker(NetdiskCookieSync.getDriveCredential(a, driveKey))
                : NetdiskCookieSync.hasExtendedVaultCredential(a, driveKey)) return true;
        if (a.prefs != null) {
            int obs = a.prefs.getInt(PREF_LOGIN_PREFIX + configScopePrefix(a) + driveKey, -1);
            if (obs >= 0) return obs == 1;
        }
        return hasNonEmptyCookieFile(a, driveKey);
    }

    static boolean isDriveEnabled(MainActivity a, String driveKey) {
        if (a == null || a.prefs == null || driveKey == null) return false;
        return a.prefs.getInt(PREF_ENABLED_PREFIX + configScopePrefix(a) + driveKey, 0) == 1;
    }

    static int loggedDriveCount(MainActivity a) {
        int count = 0;
        for (DriveSpec d : DRIVES) {
            if (isDriveLoggedIn(a, d.key)) count++;
        }
        return count;
    }

    private static boolean hasAccountFile(File file, String key) {
        if (!file.isFile() || file.length() <= 8) return false;
        return !"bili".equals(key)
                || BiliPlayback.hasSessionMarker(NetdiskCookieSync.readTextFile(file, 16384));
    }

    private static boolean hasNonEmptyCookieFile(MainActivity a, String driveKey) {
        try {
            File[] roots = {
                a.getCacheDir(),
                a.getFilesDir(),
                a.getExternalCacheDir(),
                a.getExternalFilesDir(null),
                new File(Environment.getExternalStorageDirectory(), "TV")
            };
            String[] names;
            switch (driveKey) {
                case "quark":
                    names =
                            new String[] {
                                "quark.txt", ".quark", "quark_cookie.txt", "quark_cookie"
                            };
                    break;
                case "uc":
                    names =
                            new String[] {
                                "uc.txt", ".uc", "uc_cookie.txt", "uc_cookie", "uc_token.txt"
                            };
                    break;
                case "baidu":
                    names =
                            new String[] {
                                "baidu.txt", ".baidu", "bd_cookie.txt", "baidu_cookie.txt"
                            };
                    break;
                case "ali":
                    names =
                            new String[] {
                                "ali.txt",
                                ".ali",
                                "aliyundrive.txt",
                                "ali_token.txt",
                                "token.txt",
                                "alipan.txt"
                            };
                    break;
                case "bili":
                    names = new String[] {"bili.txt", "bili_cookie.txt", "bilibili.txt"};
                    break;
                case "115":
                    names = new String[] {"115.txt", "115_cookie.txt", "pan115.txt"};
                    break;
                case "189":
                    names = new String[] {"189.txt", "tianyi.txt", "cloud189.txt"};
                    break;
                case "139":
                    names = new String[] {"139.txt", "ydyun.txt", "yun139.txt"};
                    break;
                case "123":
                    names = new String[] {"123.txt", "pan123.txt"};
                    break;
                default:
                    return false;
            }
            for (File root : roots) {
                if (root == null || !root.isDirectory()) continue;
                for (String name : names) {
                    File f = new File(root, name);
                    if (hasAccountFile(f, driveKey)) return true;
                    File tvSub = new File(new File(root, "TV"), name);
                    if (hasAccountFile(tvSub, driveKey)) return true;
                }
            }
        } catch (Throwable ignored) {
        }
        return false;
    }

    /** Builds the iOS-matched top-bar Liquid Glass netdisk pill for {@link MobileShell}. */
    static View buildHeaderCapsule(final MainActivity a, final Runnable onTap) {
        boolean unconfigured = a.config == null;
        int logged = unconfigured ? 0 : loggedDriveCount(a);
        LinearLayout pill = a.row();
        pill.setTag("home-netdisk-button");
        pill.setGravity(Gravity.CENTER);
        pill.setPadding(a.dp(10), a.dp(6), a.dp(11), a.dp(6));
        if (logged > 0) {
            GradientDrawable tinted = new GradientDrawable();
            tinted.setShape(GradientDrawable.RECTANGLE);
            tinted.setCornerRadius(a.dp(999));
            tinted.setColor(0x38165b33);
            tinted.setStroke(Math.max(1, a.dp(0.8f)), 0x6630d158);
            pill.setBackground(tinted);
        } else {
            a.glass(pill, 999);
        }

        if (!unconfigured) {
            VectorGlyphView icon =
                    new VectorGlyphView(
                            a,
                            logged > 0 ? ICON_CLOUD : ICON_QR,
                            logged > 0 ? 0xff30d158 : 0xff5ac8fa);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
            ilp.rightMargin = a.dp(4);
            pill.addView(icon, ilp);
        }

        TextView label = a.text(unconfigured ? "＋配置" : "网盘", 12.5f, Color.WHITE);
        label.setTypeface(null, Typeface.BOLD);
        label.setSingleLine(true);
        pill.addView(label);

        MobileDetailScreen.bindTouchFeedback(pill);
        pill.setOnClickListener(v -> onTap.run());
        return pill;
    }

    static void show(MainActivity a) {
        show(a, null);
    }

    static void show(MainActivity a, View anchor) {
        if (a == null) return;
        if (a.isTvDevice()) {
            showTvDialog(a, anchor);
            return;
        }
        // Pull-only sync on entry so opening the page NEVER overwrites existing config files.
        final Cms.Config snap = a.config;
        a.worker.execute(
                () -> {
                    ConfigCenterBridge.syncAll(a, snap, true, false, false);
                    refreshActivePage();
                });
        String backLabel =
                (a.current != null && a.current.home && MobileShell.activeTab == 4) ? "设置" : "返回";
        if (a.current != null && "mobile-netdisk-page".equals(a.current.focus)) {
            renderMobileCloudDrivePage(a, backLabel);
            return;
        }
        MainActivity.Screen page =
                new MainActivity.Screen(() -> renderMobileCloudDrivePage(a, backLabel));
        page.focus = "mobile-netdisk-page";
        a.open(page, true);
    }

    private static void showTvDialog(final MainActivity a, final View anchor) {
        final Dialog dialog = new Dialog(a);
        a.accountDialog = dialog;
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        if (dialog.getWindow() != null) {
            dialog.getWindow().getDecorView().setTag("app-dialog");
        }
        final java.util.List<Cms.Site> allConfigCenters = findAllConfigCenterSites(a);
        final Cms.Site configSite = allConfigCenters.isEmpty() ? null : allConfigCenters.get(0);
        LinearLayout panel = a.vertical();
        panel.setTag("account-panel");
        panel.setPadding(a.dp(24), a.dp(20), a.dp(24), a.dp(16));
        GradientDrawable cardBg =
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {0xf724242b, 0xfa15161b});
        cardBg.setCornerRadius(a.dp(24));
        cardBg.setStroke(Math.max(1, a.dp(0.9f)), 0x34ffffff);
        panel.setBackground(cardBg);

        // Header row: title + storage permission pill
        LinearLayout headRow = a.row();
        headRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout titleCol = a.vertical();
        TextView heading = a.text("网盘与账号", 22, MainActivity.WHITE);
        heading.setTypeface(null, Typeface.BOLD);
        titleCol.addView(heading);
        String subtitleText =
                configSite != null
                        ? ("当前绑定配置中心：["
                                + SourcePicker.siteGroup(configSite)
                                + "] "
                                + configSite.name
                                + " · 点击直接扫码，长按切换启用")
                        : "当前订阅未内置配置中心 · 可在下方挂载 AList 或切换到含配置中心的订阅源";
        TextView note = a.text(subtitleText, 12.5f, MainActivity.MUTED);
        note.setSingleLine(true);
        note.setEllipsize(TextUtils.TruncateAt.END);
        note.setPadding(0, a.dp(2), 0, 0);
        titleCol.addView(note);
        headRow.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

        final boolean permOk = a.hasFullStoragePermission() || a.hasLegacyStorageWritePermission();
        final android.widget.Button permBtn =
                a.button(
                        permOk ? "✓ 存储权限已就绪" : "⚠ 未开启存储权限 · 去授权",
                        "account-storage-permission",
                        () -> {
                            dialog.dismiss();
                            if (Build.VERSION.SDK_INT >= 30) {
                                a.openTvStoragePermissionSettings();
                            } else {
                                a.requestRuntimeStoragePermission(() -> show(a, anchor));
                            }
                        });
        UiCompat.setDefaultFocusHighlightEnabled(permBtn, false);
        permBtn.setTextSize(12f);
        permBtn.setSingleLine(true);
        permBtn.setPadding(a.dp(12), 0, a.dp(12), 0);
        permBtn.setMinHeight(a.dp(34));
        permBtn.setMinimumHeight(a.dp(34));
        int permNormalBg = permOk ? 0x2e30d158 : 0x38ff453a;
        int permNormalFg = permOk ? 0xff4ade80 : 0xffff8a80;
        permBtn.setBackground(a.bg(permNormalBg, 999));
        permBtn.setTextColor(permNormalFg);
        permBtn.setOnFocusChangeListener(
                (v, f) ->
                        FocusMotion.style(
                                a,
                                permBtn,
                                f,
                                permNormalBg,
                                MainActivity.WHITE,
                                999,
                                permNormalFg,
                                MainActivity.DARK,
                                false,
                                1.02f));
        LinearLayout.LayoutParams permLp = new LinearLayout.LayoutParams(-2, a.dp(34));
        permLp.leftMargin = a.dp(12);
        headRow.addView(permBtn, permLp);
        panel.addView(headRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 14);

        // Scrollable content body
        LinearLayout body = a.vertical();
        body.setClipChildren(false);
        body.setClipToPadding(false);
        body.setPadding(a.dp(2), a.dp(2), a.dp(2), a.dp(2));

        // 2x2 Drive Cards Grid
        for (int rowIdx = 0; rowIdx < DRIVES.length; rowIdx += 2) {
            LinearLayout gridRow = a.row();
            gridRow.setClipChildren(false);
            for (int col = 0; col < 2; col++) {
                int idx = rowIdx + col;
                if (idx >= DRIVES.length) break;
                final DriveSpec drive = DRIVES[idx];
                final boolean loggedIn = isDriveLoggedIn(a, drive.key);
                final boolean enabled = isDriveEnabled(a, drive.key);
                String stateBadge =
                        loggedIn ? (enabled ? "已登录 · 启用中 · 点击重新扫码" : "已登录 · 点击扫码") : "未登录 · 点击直接扫码";
                final android.widget.Button driveCard =
                        a.button(
                                drive.tvAlias + "  (" + drive.providerName + ")\n" + stateBadge,
                                "account-drive:" + drive.key,
                                () -> {
                                    dialog.dismiss();
                                    a.ensureStoragePermissionForNetdisk(
                                            () ->
                                                    dispatchDriveLoginAction(
                                                            a, configSite, drive, false));
                                });
                driveCard.setOnLongClickListener(
                        v -> {
                            dialog.dismiss();
                            a.ensureStoragePermissionForNetdisk(
                                    () -> dispatchDriveLoginAction(a, configSite, drive, true));
                            return true;
                        });
                UiCompat.setDefaultFocusHighlightEnabled(driveCard, false);
                driveCard.setSingleLine(false);
                driveCard.setMaxLines(2);
                driveCard.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
                driveCard.setTextSize(13.5f);
                driveCard.setLineSpacing(a.dp(3), 1f);
                driveCard.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
                int cardNormal = loggedIn ? 0x2630d158 : 0x18ffffff;
                int cardFg = loggedIn ? 0xffe8fff0 : MainActivity.WHITE;
                driveCard.setBackground(a.bg(cardNormal, 16));
                driveCard.setTextColor(cardFg);
                driveCard.setOnFocusChangeListener(
                        (v, f) ->
                                FocusMotion.style(
                                        a,
                                        driveCard,
                                        f,
                                        cardNormal,
                                        MainActivity.WHITE,
                                        16,
                                        cardFg,
                                        MainActivity.DARK,
                                        false,
                                        1.015f));
                LinearLayout.LayoutParams dLp = new LinearLayout.LayoutParams(0, a.dp(62), 1f);
                if (col == 0) dLp.rightMargin = a.dp(10);
                dLp.bottomMargin = a.dp(10);
                gridRow.addView(driveCard, dLp);
            }
            body.addView(gridRow, new LinearLayout.LayoutParams(-1, -2));
        }

        // Utility Action Row (3 equal-weight compact pills; redundant intermediate LoginShow page
        // removed because clicking any drive card above launches QR login directly)
        String[] labels = {"Cookie 凭据", "网盘优先顺序", "网盘搜索顺序"};
        String[] actions = {"pushCkShow", "panSortShow", "panSourceSortShow"};
        LinearLayout actRow = a.row();
        actRow.setClipChildren(false);
        actRow.setWeightSum(labels.length);
        for (int c = 0; c < labels.length; c++) {
            final String action = actions[c];
            final android.widget.Button item =
                    a.button(
                            labels[c],
                            "account-action:" + action,
                            () -> {
                                dialog.dismiss();
                                a.ensureStoragePermissionForNetdisk(
                                        () -> {
                                            PluginDialogStyler.clearDirectDriveForward();
                                            PluginDialogStyler.watch(a);
                                            new SettingsScreen(a).accountAction(action, configSite);
                                        });
                            });
            UiCompat.setDefaultFocusHighlightEnabled(item, false);
            item.setMinWidth(0);
            item.setMinimumWidth(0);
            item.setSingleLine(true);
            item.setEllipsize(TextUtils.TruncateAt.END);
            item.setTextSize(13.5f);
            item.setPadding(a.dp(10), 0, a.dp(10), 0);
            item.setBackground(a.bg(0x1effffff, 14));
            item.setOnFocusChangeListener(
                    (v, f) ->
                            FocusMotion.style(
                                    a,
                                    item,
                                    f,
                                    0x1effffff,
                                    MainActivity.WHITE,
                                    14,
                                    MainActivity.WHITE,
                                    MainActivity.DARK,
                                    false,
                                    1.015f));
            LinearLayout.LayoutParams aLp = new LinearLayout.LayoutParams(0, a.dp(42), 1f);
            if (c + 1 < labels.length) aLp.rightMargin = a.dp(10);
            aLp.bottomMargin = a.dp(8);
            actRow.addView(item, aLp);
        }
        body.addView(actRow, new LinearLayout.LayoutParams(-1, -2));

        // Config Center Compatibility Row: extended drives + open full Config Center + switcher
        if (configSite != null) {
            LinearLayout compatRow = a.row();
            compatRow.setClipChildren(false);
            boolean hasMultipleCenters = allConfigCenters.size() > 1;
            int compatCols = hasMultipleCenters ? 3 : 2;
            compatRow.setWeightSum(compatCols);

            final android.widget.Button moreDrivesBtn =
                    a.button(
                            "更多网盘 (115/天翼…)",
                            "account-action:more-drives",
                            () -> {
                                dialog.dismiss();
                                showExtendedDrivesPicker(a, configSite, anchor);
                            });
            styleTvCompatPill(a, moreDrivesBtn, 0x1effffff, MainActivity.WHITE);
            LinearLayout.LayoutParams mdLp = new LinearLayout.LayoutParams(0, a.dp(40), 1f);
            mdLp.rightMargin = a.dp(10);
            mdLp.bottomMargin = a.dp(8);
            compatRow.addView(moreDrivesBtn, mdLp);

            final android.widget.Button openCenterBtn =
                    a.button(
                            "打开当前配置中心",
                            "account-action:open-config-center",
                            () -> {
                                dialog.dismiss();
                                new SettingsScreen(a).openConfigSiteHome(configSite);
                            });
            styleTvCompatPill(a, openCenterBtn, 0x1effffff, MainActivity.WHITE);
            LinearLayout.LayoutParams ocLp = new LinearLayout.LayoutParams(0, a.dp(40), 1f);
            if (hasMultipleCenters) ocLp.rightMargin = a.dp(10);
            ocLp.bottomMargin = a.dp(8);
            compatRow.addView(openCenterBtn, ocLp);

            if (hasMultipleCenters) {
                final android.widget.Button switchCenterBtn =
                        a.button(
                                "切换配置中心 (" + allConfigCenters.size() + ")",
                                "account-action:switch-config-center",
                                () -> {
                                    dialog.dismiss();
                                    showConfigCenterSwitcher(
                                            a, allConfigCenters, configSite, anchor);
                                });
                styleTvCompatPill(a, switchCenterBtn, 0x265ac8fa, 0xffd8f3ff);
                LinearLayout.LayoutParams scLp = new LinearLayout.LayoutParams(0, a.dp(40), 1f);
                scLp.bottomMargin = a.dp(8);
                compatRow.addView(switchCenterBtn, scLp);
            }
            body.addView(compatRow, new LinearLayout.LayoutParams(-1, -2));
        }

        final android.widget.Button alistBtn =
                a.button(
                        "挂载 AList 网盘 / 媒体库  ·  " + AlistAccounts.list(a).size() + " 个已挂载",
                        "account-action:alist",
                        () -> {
                            dialog.dismiss();
                            AlistAccounts.openManager(a);
                        });
        UiCompat.setDefaultFocusHighlightEnabled(alistBtn, false);
        alistBtn.setSingleLine(true);
        alistBtn.setEllipsize(TextUtils.TruncateAt.END);
        alistBtn.setTextSize(13.5f);
        alistBtn.setBackground(a.bg(0x240a84ff, 14));
        alistBtn.setTextColor(0xffcce6ff);
        alistBtn.setOnFocusChangeListener(
                (v, f) ->
                        FocusMotion.style(
                                a,
                                alistBtn,
                                f,
                                0x240a84ff,
                                MainActivity.WHITE,
                                14,
                                0xffcce6ff,
                                MainActivity.DARK,
                                false,
                                1.015f));
        LinearLayout.LayoutParams alistLp = new LinearLayout.LayoutParams(-1, a.dp(42));
        alistLp.bottomMargin = a.dp(8);
        body.addView(alistBtn, alistLp);

        if (CatPawSettings.available(a)) {
            final android.widget.Button catItem =
                    a.button(
                            "CatPaw 本机配置",
                            "account-action:catpaw",
                            () -> {
                                dialog.dismiss();
                                CatPawSettings.choose(a);
                            });
            catItem.setBackground(a.bg(0x1effffff, 14));
            catItem.setOnFocusChangeListener(
                    (v, f) ->
                            FocusMotion.style(
                                    a,
                                    catItem,
                                    f,
                                    0x1effffff,
                                    MainActivity.WHITE,
                                    14,
                                    MainActivity.WHITE,
                                    MainActivity.DARK,
                                    false,
                                    1.015f));
            catItem.setTextSize(14f);
            LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(-1, a.dp(44));
            size.bottomMargin = a.dp(8);
            body.addView(catItem, size);
        }

        ScrollView scroller = new TvScrollView(a);
        scroller.setVerticalScrollBarEnabled(false);
        scroller.addView(body, new ScrollView.LayoutParams(-1, -2));
        int panelW = Math.min(a.dp(660), a.windowWidth() - a.dp(72));
        int maxBodyH = Math.max(a.dp(160), a.windowHeight() - a.dp(186));
        body.measure(
                View.MeasureSpec.makeMeasureSpec(panelW - a.dp(48), View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        panel.addView(
                scroller,
                new LinearLayout.LayoutParams(-1, Math.min(maxBodyH, body.getMeasuredHeight())));

        a.gap(panel, 8);
        LinearLayout footer = a.row();
        footer.setGravity(Gravity.RIGHT);
        android.widget.Button close = a.navButton("完成", "account-close", dialog::dismiss);
        footer.addView(close, new LinearLayout.LayoutParams(a.dp(120), a.dp(40)));
        panel.addView(footer, new LinearLayout.LayoutParams(-1, -2));

        dialog.setContentView(panel);
        dialog.setOnDismissListener(
                d -> {
                    a.accountDialog = null;
                    if (anchor != null && anchor.isAttachedToWindow()) anchor.requestFocus();
                });
        dialog.show();
        final Window window = dialog.getWindow();
        if (window != null) {
            window.getDecorView().setTag("app-dialog");
            window.getDecorView().setMinimumWidth(0);
            window.setBackgroundDrawableResource(android.R.color.transparent);
            window.setLayout(panelW, WindowManager.LayoutParams.WRAP_CONTENT);
            window.setGravity(Gravity.CENTER);
            WindowManager.LayoutParams lp = window.getAttributes();
            lp.dimAmount = .58f;
            window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            window.setAttributes(lp);
        }
        panel.post(
                () -> {
                    if (!a.reduced) {
                        panel.setScaleX(.95f);
                        panel.setScaleY(.95f);
                        panel.setAlpha(0);
                        panel.animate()
                                .scaleX(1)
                                .scaleY(1)
                                .alpha(1)
                                .setDuration(160)
                                .setInterpolator(new DecelerateInterpolator())
                                .start();
                    }
                    View first =
                            permOk
                                    ? panel.findViewWithTag("account-drive:quark")
                                    : panel.findViewWithTag("account-storage-permission");
                    if (first != null) first.requestFocus();
                });
    }

    private static void styleTvCompatPill(
            MainActivity a, android.widget.Button item, int normalBg, int normalFg) {
        UiCompat.setDefaultFocusHighlightEnabled(item, false);
        item.setMinWidth(0);
        item.setMinimumWidth(0);
        item.setSingleLine(true);
        item.setEllipsize(TextUtils.TruncateAt.END);
        item.setTextSize(13f);
        item.setPadding(a.dp(10), 0, a.dp(10), 0);
        item.setBackground(a.bg(normalBg, 14));
        item.setTextColor(normalFg);
        item.setOnFocusChangeListener(
                (v, f) ->
                        FocusMotion.style(
                                a,
                                item,
                                f,
                                normalBg,
                                MainActivity.WHITE,
                                14,
                                normalFg,
                                MainActivity.DARK,
                                false,
                                1.015f));
    }

    private static void showExtendedDrivesPicker(
            final MainActivity a, final Cms.Site configSite, final View anchor) {
        String[] labels = new String[EXTENDED_DRIVES.length + 1];
        for (int i = 0; i < EXTENDED_DRIVES.length; i++) {
            DriveSpec d = EXTENDED_DRIVES[i];
            boolean logged = isDriveLoggedIn(a, d.key);
            labels[i] = d.tvAlias + " · " + (logged ? "已检测凭据" : d.lineSubtitle);
        }
        labels[EXTENDED_DRIVES.length] = "打开完整配置中心 (" + configSite.name + ")";
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("更多网盘 · " + configSite.name)
                .setItems(
                        labels,
                        (d, idx) -> {
                            if (idx == EXTENDED_DRIVES.length) {
                                new SettingsScreen(a).openConfigSiteHome(configSite);
                            } else if (idx >= 0 && idx < EXTENDED_DRIVES.length) {
                                final DriveSpec chosen = EXTENDED_DRIVES[idx];
                                a.ensureStoragePermissionForNetdisk(
                                        () ->
                                                dispatchDriveLoginAction(
                                                        a, configSite, chosen, false));
                            }
                        })
                .setNegativeButton("返回", (d, w) -> show(a, anchor))
                .show();
    }

    private static void showConfigCenterSwitcher(
            final MainActivity a,
            final java.util.List<Cms.Site> centers,
            final Cms.Site activeCenter,
            final View anchor) {
        String[] labels = new String[centers.size()];
        int checked = 0;
        for (int i = 0; i < centers.size(); i++) {
            Cms.Site c = centers.get(i);
            labels[i] = "[" + SourcePicker.siteGroup(c) + "] " + c.name;
            if (activeCenter != null && activeCenter.key.equals(c.key)) checked = i;
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("切换当前绑定的配置中心")
                .setSingleChoiceItems(
                        labels,
                        checked,
                        (d, idx) -> {
                            d.dismiss();
                            Cms.Site picked = centers.get(idx);
                            if (a.prefs != null) {
                                a.prefs
                                        .edit()
                                        .putString(Prefs.ACCOUNT_CONFIG_CENTER_KEY, picked.key)
                                        .apply();
                            }
                            a.toast("已绑定配置中心：" + picked.name);
                            show(a, anchor);
                        })
                .setNegativeButton("返回", (d, w) -> show(a, anchor))
                .show();
    }

    private static void runSafeAccountAction(final MainActivity a, final String action) {
        a.ensureStoragePermissionForNetdisk(
                () -> {
                    try {
                        CspEngine.syncAllPluginActivities(a);
                        PluginDialogStyler.clearDirectDriveForward();
                        PluginDialogStyler.watch(a);
                        new SettingsScreen(a).accountAction(action, findConfigCenterSite(a));
                    } catch (Throwable t) {
                        AppLog.w("AccountPanel", "accountAction failed: " + action, t);
                        a.notice(a.message(t));
                    }
                });
    }

    /**
     * Resolves the direct per-drive QR login route for a given config center site without stopping
     * at the old intermediate multi-drive dialog.
     */
    static String resolveDirectDriveRoute(Cms.Site configSite, String driveKey) {
        DriveSpec matched = null;
        if (driveKey != null) {
            String clean = driveKey.trim();
            for (DriveSpec d : DRIVES) {
                if (d.key.equalsIgnoreCase(clean)) {
                    matched = d;
                    break;
                }
            }
            if (matched == null) {
                for (DriveSpec d : EXTENDED_DRIVES) {
                    if (d.key.equalsIgnoreCase(clean)) {
                        matched = d;
                        break;
                    }
                }
            }
        }
        if (matched == null) return "forward:LoginShow";
        if (configSite == null) return "forward:LoginShow";
        String api = configSite.api == null ? "" : configSite.api.toLowerCase(Locale.ROOT);
        String key = configSite.key == null ? "" : configSite.key.toLowerCase(Locale.ROOT);
        if (api.contains("panconfig") || key.contains("panconfig")) {
            if (!"LoginShow".equals(matched.panConfigCode)) {
                return "direct:" + matched.panConfigCode;
            }
            return "dynamic:" + matched.key;
        }
        if (api.contains("wexconfig")
                || api.contains("wexokconfig")
                || key.contains("wexconfig")
                || key.contains("wexokconfig")) {
            return "LoginShow".equals(matched.wexConfigCode)
                    ? "dynamic:" + matched.key
                    : "direct:" + matched.wexConfigCode;
        }
        if (api.contains("mydrive") || key.contains("mydrive")) {
            return "forward:LoginShow";
        }
        return "dynamic:" + matched.key;
    }

    private static void dispatchDriveLoginAction(
            final MainActivity a, final Cms.Site configSite, final DriveSpec drive) {
        dispatchDriveLoginAction(a, configSite, drive, false);
    }

    private static void dispatchDriveLoginAction(
            final MainActivity a,
            final Cms.Site configSite,
            final DriveSpec drive,
            final boolean toggleEnableOnly) {
        a.ensureStoragePermissionForNetdisk(
                () -> {
                    try {
                        CspEngine.syncAllPluginActivities(a);
                        DriveAppHandoff.expectPluginQr(a, toggleEnableOnly ? "" : drive.key);
                        String route = resolveDirectDriveRoute(configSite, drive.key);
                        if (toggleEnableOnly
                                && configSite != null
                                && route.startsWith("direct:")
                                && (configSite.api != null
                                                && (configSite
                                                                .api
                                                                .toLowerCase(Locale.ROOT)
                                                                .contains("wexconfig")
                                                        || configSite
                                                                .api
                                                                .toLowerCase(Locale.ROOT)
                                                                .contains("wexokconfig"))
                                        || (configSite.key != null
                                                && configSite
                                                        .key
                                                        .toLowerCase(Locale.ROOT)
                                                        .contains("wexconfig")))) {
                            PluginDialogStyler.clearDirectDriveForward();
                            PluginDialogStyler.watch(a);
                            a.sourceAction(configSite, "pankaiguan");
                            return;
                        }
                        if (!toggleEnableOnly
                                && configSite != null
                                && route.startsWith("direct:")) {
                            PluginDialogStyler.clearDirectDriveForward();
                            PluginDialogStyler.watch(a);
                            a.sourceAction(configSite, route.substring("direct:".length()));
                            return;
                        }
                        if (configSite != null && route.startsWith("dynamic:")) {
                            PluginDialogStyler.watch(a);
                            new SettingsScreen(a)
                                    .openDirectDriveConfigAction(
                                            configSite, drive.key, toggleEnableOnly);
                            return;
                        }
                        // MyDrive / LoginShow spiders: transparently auto-forward past the
                        // intermediate multi-drive dialog straight to this drive's QR login dialog.
                        PluginDialogStyler.armDirectDriveForward(a, drive.key, toggleEnableOnly);
                        if (configSite != null) {
                            a.sourceAction(configSite, "LoginShow");
                        } else {
                            new SettingsScreen(a).accountAction("LoginShow");
                        }
                    } catch (Throwable t) {
                        PluginDialogStyler.clearDirectDriveForward();
                        AppLog.w(
                                "AccountPanel", "dispatchDriveLoginAction failed: " + drive.key, t);
                        a.notice(a.message(t));
                    }
                });
    }

    /**
     * Renders the full-screen iOS secondary page "我的云盘" matching {@code IosSettingsScaffold} +
     * {@code _NetdiskAccountSheet} in {@code flutter/lib/ui/netdisk_sheet.dart}.
     */
    private static void renderMobileCloudDrivePage(final MainActivity a, final String backLabel) {
        a.applyMobileSystemBars(false);

        final Cms.Site configSite = findConfigCenterSite(a);
        final boolean hasCatPaw = CatPawSettings.available(a);
        final LinearLayout bannerHolder = a.vertical();
        final LinearLayout drivesHolder = a.vertical();
        final LinearLayout extendedHolder = a.vertical();
        final Runnable[] refreshRef = new Runnable[1];

        FrameLayout pageRoot =
                new MainActivity.GlassFreezeFrameLayout(a, a.glassFreezeController) {
                    @Override
                    public void onWindowFocusChanged(boolean hasWindowFocus) {
                        super.onWindowFocusChanged(hasWindowFocus);
                        if (hasWindowFocus && refreshRef[0] != null) {
                            refreshRef[0].run();
                        }
                    }

                    @Override
                    protected void onDetachedFromWindow() {
                        super.onDetachedFromWindow();
                        activePageRefresh = null;
                    }
                };
        pageRoot.setTag("netdisk-account-sheet");
        final MobileTheme.Palette p = MobileTheme.of(a);
        pageRoot.setBackgroundColor(p.bgCanvas);
        a.applyMobileSystemBars(false, false);
        a.root = pageRoot;
        a.setContentView(pageRoot);

        refreshRef[0] =
                () -> {
                    if (!drivesHolder.isAttachedToWindow()) return;
                    bannerHolder.removeAllViews();
                    bannerHolder.addView(buildPriorityOrderBanner(a, configSite, refreshRef[0]));
                    populateDriveCards(a, drivesHolder, configSite);
                    populateExtendedDriveSection(a, extendedHolder, configSite);
                };
        activePageRefresh = refreshRef[0];

        LinearLayout outerCol = a.vertical();
        pageRoot.addView(outerCol, new FrameLayout.LayoutParams(-1, -1));

        // 1. Unified Mobile Navigation Header (< 返回 / 我的云盘)
        LinearLayout topNav = a.row();
        topNav.setGravity(Gravity.CENTER_VERTICAL);
        int topInset = Math.max(a.dp(16), a.statusBarHeight());
        topNav.setPadding(a.dp(16), topInset + a.dp(8), a.dp(16), a.dp(12));

        FrameLayout backBtn = new FrameLayout(a);
        backBtn.setTag("netdisk-back");
        backBtn.setBackground(MobileTheme.cardBg(a, 999));
        backBtn.addView(
                MobileIcons.create(a, MobileIcons.IC_BACK, 18f, p.textPrimary),
                new FrameLayout.LayoutParams(a.dp(18), a.dp(18), Gravity.CENTER));
        MobileMotion.bindPress(backBtn, 0.92f);
        backBtn.setOnClickListener(v -> a.onBackPressed());
        LinearLayout.LayoutParams backLp = new LinearLayout.LayoutParams(a.dp(38), a.dp(38));
        backLp.rightMargin = a.dp(12);
        topNav.addView(backBtn, backLp);

        LinearLayout titleStack = a.vertical();
        TextView crumb = a.text(backLabel, 11.5f, p.textSecondary);
        crumb.setOnClickListener(v -> a.onBackPressed());
        titleStack.addView(crumb);

        TextView pageTitle = a.text("我的云盘", 22f, p.textPrimary);
        pageTitle.setTypeface(null, Typeface.BOLD);
        titleStack.addView(pageTitle);
        topNav.addView(titleStack, new LinearLayout.LayoutParams(0, -2, 1f));
        outerCol.addView(topNav, new LinearLayout.LayoutParams(-1, -2));

        // 2. Scrollable Body
        ScrollView sv = new ScrollView(a);
        sv.setVerticalScrollBarEnabled(false);
        sv.setClipToPadding(false);
        a.scroll = sv;

        LinearLayout body = a.vertical();
        body.setPadding(a.dp(16), a.dp(4), a.dp(16), a.navigationBarHeight() + a.dp(32));
        sv.addView(body, new ScrollView.LayoutParams(-1, -2));
        outerCol.addView(sv, new LinearLayout.LayoutParams(-1, 0, 1f));

        // Card A: Priority Order Banner (always visible on mobile, backed by NetdiskStore)
        bannerHolder.addView(buildPriorityOrderBanner(a, configSite, refreshRef[0]));
        body.addView(bannerHolder, new LinearLayout.LayoutParams(-1, -2));
        a.gap(body, 14);

        // Card Group B: 4 Core Drive Cards
        populateDriveCards(a, drivesHolder, configSite);
        body.addView(drivesHolder, new LinearLayout.LayoutParams(-1, -2));
        a.gap(body, 6);

        // Extended provider accounts and subscription authorization.
        populateExtendedDriveSection(a, extendedHolder, configSite);
        body.addView(extendedHolder, new LinearLayout.LayoutParams(-1, -2));
        a.gap(body, 14);

        // Card Group D: Secondary Grouped Settings Card
        body.addView(buildSecondarySettingsCard(a, configSite, hasCatPaw));

        if (!MobileMotion.isReduced(a)) {
            outerCol.setTranslationX(a.dp(22));
            outerCol.setAlpha(0.4f);
            outerCol.animate()
                    .translationX(0f)
                    .alpha(1f)
                    .setDuration(MotionTokens.DURATION_FAST_MS)
                    .setInterpolator(MotionTokens.createDecelerateInterpolator())
                    .start();
        }
    }

    private static View buildPriorityOrderBanner(
            final MainActivity a, final Cms.Site configSite, final Runnable onRefresh) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout banner = a.vertical();
        banner.setPadding(a.dp(15), a.dp(13), a.dp(15), a.dp(13));
        banner.setBackground(MobileTheme.cardBg(a, 16));

        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);

        FrameLayout iconCircle = new FrameLayout(a);
        GradientDrawable circle = new GradientDrawable();
        circle.setShape(GradientDrawable.OVAL);
        circle.setColor(p.accent);
        iconCircle.setBackground(circle);
        iconCircle.addView(
                new VectorGlyphView(a, ICON_ARROWS_UD, p.accentOnFill),
                new FrameLayout.LayoutParams(a.dp(12), a.dp(12), Gravity.CENTER));
        LinearLayout.LayoutParams icLp = new LinearLayout.LayoutParams(a.dp(22), a.dp(22));
        icLp.rightMargin = a.dp(8);
        row.addView(iconCircle, icLp);

        TextView orderTv =
                a.text(
                        NetdiskStore.formatOrderBanner(NetdiskStore.getOrder(a)),
                        13.5f,
                        p.textPrimary);
        orderTv.setTypeface(null, Typeface.BOLD);
        orderTv.setSingleLine(true);
        orderTv.setEllipsize(TextUtils.TruncateAt.END);
        row.addView(orderTv, new LinearLayout.LayoutParams(0, -2, 1f));

        View switchBtn =
                buildIosCapsuleButton(
                        a,
                        ICON_SORT,
                        "切换盘序",
                        false,
                        true,
                        () -> PersonalNetdiskBrowser.showDriveOrderSheet(a, onRefresh));
        LinearLayout.LayoutParams sLp = new LinearLayout.LayoutParams(-2, a.dp(30));
        sLp.leftMargin = a.dp(8);
        row.addView(switchBtn, sLp);
        banner.addView(row, new LinearLayout.LayoutParams(-1, -2));

        TextView hint = a.text("线路默认按以上盘序拉取；已登录账号可一键穿透同步至所有订阅与多仓", 11.5f, p.textSecondary);
        hint.setLineSpacing(a.dp(2), 1f);
        hint.setPadding(0, a.dp(6), 0, a.dp(10));
        banner.addView(hint, new LinearLayout.LayoutParams(-1, -2));

        int readyCount = NetdiskCookieSync.countConfiguredDrives(a);
        String syncLabel =
                readyCount > 0 ? ("一键同步到所有订阅源（含多仓）· " + readyCount + " 盘就绪") : "一键同步到所有订阅源（含多仓）";
        final LinearLayout syncAllBtn = a.row();
        syncAllBtn.setTag("netdisk-sync-all-sources");
        syncAllBtn.setGravity(Gravity.CENTER);
        syncAllBtn.setPadding(a.dp(12), a.dp(9), a.dp(12), a.dp(9));
        syncAllBtn.setBackground(a.bg(p.accent, 12));
        VectorGlyphView syncIc = new VectorGlyphView(a, ICON_REFRESH, p.accentOnFill);
        LinearLayout.LayoutParams silp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
        silp.rightMargin = a.dp(6);
        syncAllBtn.addView(syncIc, silp);
        final TextView syncTv = a.text(syncLabel, 13f, p.accentOnFill);
        syncTv.setTypeface(null, Typeface.BOLD);
        syncTv.setSingleLine(true);
        syncTv.setEllipsize(TextUtils.TruncateAt.END);
        syncAllBtn.addView(syncTv, new LinearLayout.LayoutParams(-2, -2));
        MobileMotion.bindPress(syncAllBtn, 0.97f);
        final boolean[] syncing = {false};
        syncAllBtn.setOnClickListener(
                v -> {
                    if (syncing[0]) return;
                    syncing[0] = true;
                    syncTv.setText("正在穿透同步所有订阅与多仓…");
                    syncAllBtn.setAlpha(0.72f);
                    NetdiskCookieSync.syncAllSourcesAsync(
                            a,
                            true,
                            report -> {
                                syncing[0] = false;
                                if (!syncAllBtn.isAttachedToWindow()) return;
                                syncAllBtn.setAlpha(1f);
                                if (report == null) {
                                    syncTv.setText(syncLabel);
                                    a.toast("同步失败，请稍后重试");
                                    return;
                                }
                                if (report.driveCount <= 0) {
                                    syncTv.setText("一键同步到所有订阅源（含多仓）");
                                    a.toast("暂无已配置网盘 Cookie，请先登录或填写凭据");
                                } else if (report.siteCount == 0) {
                                    syncTv.setText(syncLabel);
                                    a.toast("账号已保存在本机，导入片源后可再同步");
                                } else {
                                    syncTv.setText(
                                            "一键同步到所有订阅源（含多仓）· " + report.driveCount + " 盘就绪");
                                    String msg =
                                            "已同步 "
                                                    + report.driveCount
                                                    + " 个网盘至 "
                                                    + report.subscriptionCount
                                                    + " 个订阅"
                                                    + (report.depotCount > 0
                                                            ? ("、" + report.depotCount + " 个多仓子源")
                                                            : "")
                                                    + "（共 "
                                                    + report.siteCount
                                                    + " 个站点）";
                                    a.toast(msg);
                                }
                            });
                });
        banner.addView(syncAllBtn, new LinearLayout.LayoutParams(-1, -2));
        return banner;
    }

    private static void populateDriveCards(
            final MainActivity a, final LinearLayout container, final Cms.Site configSite) {
        container.removeAllViews();
        java.util.List<String> order = NetdiskStore.getOrder(a);
        java.util.List<DriveSpec> orderedDrives = new java.util.ArrayList<>(DRIVES.length);
        for (String key : order) {
            for (DriveSpec spec : DRIVES) {
                if (spec.key.equals(key) && !orderedDrives.contains(spec)) {
                    orderedDrives.add(spec);
                }
            }
        }
        for (DriveSpec spec : DRIVES) {
            if (!orderedDrives.contains(spec)) orderedDrives.add(spec);
        }
        for (DriveSpec drive : orderedDrives) {
            addDriveCard(a, container, configSite, drive);
        }
    }

    private static void addDriveCard(
            MainActivity a, LinearLayout container, Cms.Site configSite, DriveSpec drive) {
        LinearLayout.LayoutParams layout = new LinearLayout.LayoutParams(-1, -2);
        layout.bottomMargin = a.dp(10);
        container.addView(buildIosDriveTile(a, configSite, drive), layout);
    }

    private static View buildIosDriveTile(
            final MainActivity a, final Cms.Site configSite, final DriveSpec drive) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        final boolean loggedIn = isDriveLoggedIn(a, drive.key);
        final boolean core = NetdiskCookieSync.isCoreDrive(drive.key);
        final boolean nativeQr = core || ExtendedQrLogin.supports(drive.key);
        final String title = core ? drive.providerName : drive.tvAlias;

        LinearLayout tile = a.vertical();
        tile.setTag("netdisk-tile-" + drive.key);
        tile.setPadding(a.dp(14), a.dp(13), a.dp(14), a.dp(12));
        tile.setBackground(
                MobileTheme.outlinedBg(
                        a,
                        p.bgCard,
                        loggedIn
                                ? MobileTheme.withAlpha(p.success, p.isDark ? 0x70 : 0x55)
                                : p.hairline,
                        16));

        // Upper Row: 40x40 rounded-11dp icon + title/provider/lines + status pill
        LinearLayout topRow = a.row();
        topRow.setGravity(Gravity.CENTER_VERTICAL);

        int iconAccent = loggedIn ? p.success : p.accent;
        FrameLayout iconBox = new FrameLayout(a);
        GradientDrawable iconBg = new GradientDrawable();
        iconBg.setShape(GradientDrawable.RECTANGLE);
        iconBg.setCornerRadius(a.dp(11));
        iconBg.setColor(MobileTheme.withAlpha(iconAccent, p.isDark ? 0x2E : 0x1A));
        iconBox.setBackground(iconBg);
        iconBox.addView(
                new VectorGlyphView(a, loggedIn ? ICON_CLOUD : ICON_QR, iconAccent),
                new FrameLayout.LayoutParams(a.dp(20), a.dp(20), Gravity.CENTER));
        LinearLayout.LayoutParams ibLp = new LinearLayout.LayoutParams(a.dp(40), a.dp(40));
        ibLp.rightMargin = a.dp(12);
        topRow.addView(iconBox, ibLp);

        LinearLayout infoCol = a.vertical();
        LinearLayout nameRow = a.row();
        nameRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView aliasTv = a.text(title, 15.5f, p.textPrimary);
        aliasTv.setTypeface(null, Typeface.BOLD);
        aliasTv.setSingleLine(true);
        aliasTv.setEllipsize(TextUtils.TruncateAt.END);
        nameRow.addView(aliasTv);
        infoCol.addView(nameRow);

        String tileSub;
        if (core) {
            tileSub = loggedIn ? "可打开我的文件或同步片源" : "支持扫码授权或手动填写凭据";
        } else if (loggedIn) {
            tileSub = "管理凭据或重新同步至片源";
        } else {
            tileSub = nativeQr ? "支持扫码或本机 App 授权" : configSite != null ? "通过订阅插件授权" : "支持手动填写凭据";
        }
        TextView lineTv = a.text(tileSub, 11.5f, p.textSecondary);
        lineTv.setSingleLine(true);
        lineTv.setEllipsize(TextUtils.TruncateAt.END);
        lineTv.setPadding(0, a.dp(3), 0, 0);
        infoCol.addView(lineTv);
        topRow.addView(infoCol, new LinearLayout.LayoutParams(0, -2, 1f));

        String badgeText = core ? (loggedIn ? "已登录" : "未登录") : (loggedIn ? "已配置" : "未配置");
        TextView statusPill = a.text(badgeText, 11f, loggedIn ? p.success : p.textSecondary);
        statusPill.setTypeface(null, Typeface.BOLD);
        statusPill.setSingleLine(true);
        statusPill.setPadding(a.dp(9), a.dp(3.5f), a.dp(9), a.dp(3.5f));
        statusPill.setBackground(
                MobileTheme.outlinedBg(
                        a,
                        loggedIn
                                ? MobileTheme.withAlpha(p.success, p.isDark ? 0x2B : 0x1A)
                                : p.bgSubtle,
                        loggedIn
                                ? MobileTheme.withAlpha(p.success, p.isDark ? 0x66 : 0x45)
                                : p.hairline,
                        999));
        LinearLayout.LayoutParams spLp = new LinearLayout.LayoutParams(-2, -2);
        spLp.leftMargin = a.dp(8);
        topRow.addView(statusPill, spLp);

        if (loggedIn) {
            TextView logoutBtn = a.text("退出", 11.5f, p.danger);
            logoutBtn.setTypeface(null, Typeface.BOLD);
            logoutBtn.setPadding(a.dp(8), a.dp(4), a.dp(2), a.dp(4));
            logoutBtn.setOnClickListener(
                    v ->
                            MobileBottomSheet.showConfirm(
                                    a,
                                    "退出" + title + "？",
                                    "将从本机及所有已同步的订阅源中清除该网盘登录凭据。",
                                    "退出登录",
                                    true,
                                    () ->
                                            NetdiskCookieSync.purgeDriveCredentialsEverywhere(
                                                    a,
                                                    drive.key,
                                                    AccountPanel::refreshActivePage)));
            topRow.addView(logoutBtn, new LinearLayout.LayoutParams(-2, -2));
        }

        tile.addView(topRow, new LinearLayout.LayoutParams(-1, -2));

        // 0.5dp Hairline Divider
        View divider = new View(a);
        divider.setBackgroundColor(p.hairline);
        LinearLayout.LayoutParams divLp =
                new LinearLayout.LayoutParams(-1, MobileTheme.hairlinePx(a));
        divLp.topMargin = a.dp(10);
        divLp.bottomMargin = a.dp(10);
        tile.addView(divider, divLp);

        LinearLayout actionRow = a.row();
        actionRow.setGravity(Gravity.CENTER_VERTICAL);

        boolean canAuthorize = nativeQr || configSite != null;
        if (canAuthorize) {
            String scanLabel = nativeQr ? (loggedIn ? "重新扫码并同步" : "扫码并同步") : "订阅插件授权";
            View scanBtn =
                    buildIosCapsuleButton(
                            a,
                            ICON_QR,
                            scanLabel,
                            !loggedIn,
                            false,
                            () -> {
                                if (nativeQr) {
                                    PersonalNetdiskBrowser.showQrLoginSheet(
                                            a, drive.key, true, AccountPanel::refreshActivePage);
                                } else {
                                    loginWithSubscription(
                                            a, configSite, drive, AccountPanel::refreshActivePage);
                                }
                            });
            LinearLayout.LayoutParams left = new LinearLayout.LayoutParams(0, a.dp(36), 1f);
            left.rightMargin = a.dp(8);
            actionRow.addView(scanBtn, left);
        }

        boolean canBrowse = core && loggedIn;
        String secondaryLabel = canBrowse ? "我的文件" : loggedIn ? "管理凭据" : "手动填写凭据";
        View secondaryBtn =
                buildIosCapsuleButton(
                        a,
                        canBrowse ? ICON_CLOUD : ICON_PENCIL,
                        secondaryLabel,
                        canBrowse || !canAuthorize,
                        false,
                        () -> {
                            if (canBrowse) {
                                PersonalNetdiskBrowser.openDriveFiles(a, drive.key);
                            } else if (core) {
                                PersonalNetdiskBrowser.showManualCredentialSheet(
                                        a, drive.key, AccountPanel::refreshActivePage);
                            } else {
                                showMobileExtendedDriveSheet(a, drive, configSite);
                            }
                        });
        actionRow.addView(secondaryBtn, new LinearLayout.LayoutParams(0, a.dp(36), 1f));

        tile.addView(actionRow, new LinearLayout.LayoutParams(-1, -2));
        return tile;
    }

    private static View buildIosCapsuleButton(
            MainActivity a,
            int iconKind,
            String label,
            boolean primary,
            boolean compact,
            Runnable onClick) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout btn = a.row();
        btn.setGravity(Gravity.CENTER);
        btn.setPadding(
                a.dp(compact ? 10 : 12),
                a.dp(compact ? 4 : 6),
                a.dp(compact ? 10 : 12),
                a.dp(compact ? 4 : 6));

        if (primary) {
            btn.setBackground(a.bg(p.accent, 999));
        } else {
            btn.setBackground(MobileTheme.subtleBg(a, 999));
        }

        int fg = primary ? p.accentOnFill : p.textPrimary;
        VectorGlyphView glyph = new VectorGlyphView(a, iconKind, fg);
        LinearLayout.LayoutParams glp =
                new LinearLayout.LayoutParams(a.dp(compact ? 12 : 14), a.dp(compact ? 12 : 14));
        glp.rightMargin = a.dp(5);
        btn.addView(glyph, glp);

        TextView tv = a.text(label, compact ? 11.5f : 12.5f, fg);
        tv.setTypeface(null, Typeface.BOLD);
        tv.setSingleLine(true);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        btn.addView(tv);

        MobileMotion.bindPress(btn, 0.96f);
        btn.setOnClickListener(v -> onClick.run());
        return btn;
    }

    private static void populateExtendedDriveSection(
            final MainActivity a, final LinearLayout container, final Cms.Site configSite) {
        container.removeAllViews();
        final MobileTheme.Palette p = MobileTheme.of(a);

        TextView secHeader = a.text("扩展网盘", 12.5f, p.textSecondary);
        secHeader.setTypeface(null, Typeface.BOLD);
        secHeader.setPadding(a.dp(6), a.dp(4), a.dp(6), a.dp(8));
        container.addView(secHeader);

        for (DriveSpec drive : EXTENDED_DRIVES) {
            addDriveCard(a, container, configSite, drive);
        }
    }

    static void openBiliSourceAccount(MainActivity a, Cms.Site center, Runnable retry) {
        showMobileExtendedDriveSheet(a, BILI, center, retry);
    }

    private static void loginWithSubscription(
            MainActivity a, Cms.Site center, DriveSpec drive, Runnable afterSave) {
        a.worker.execute(
                () -> {
                    String before =
                            NetdiskCookieSync.sha256(
                                    NetdiskCookieSync.readPluginAccount(a, drive.key));
                    a.ui.post(
                            () -> {
                                if (a.isFinishing() || a.isDestroyed()) return;
                                MobileBottomSheet.showConfirm(
                                        a,
                                        drive.tvAlias + " · 订阅授权",
                                        "在插件里完成登录后，点下方按钮将此次授权同步至使用该网盘的线路。",
                                        "完成登录并同步",
                                        false,
                                        () -> syncPluginLogin(a, drive, before, afterSave));
                                dispatchDriveLoginAction(a, center, drive, false);
                            });
                });
    }

    private static void syncPluginLogin(
            MainActivity a, DriveSpec drive, String before, Runnable afterSave) {
        a.worker.execute(
                () -> {
                    String value = NetdiskCookieSync.readPluginAccount(a, drive.key);
                    a.ui.post(
                            () -> {
                                if (a.isFinishing() || a.isDestroyed()) return;
                                if (value.isEmpty()
                                        || NetdiskCookieSync.sha256(value).equals(before)) {
                                    a.toast("未检测到插件写入新的授权，部分插件仅在当前片源内保存登录");
                                    if (afterSave != null) afterSave.run();
                                    return;
                                }
                                boolean saved =
                                        NetdiskCookieSync.saveDirectExtendedCredential(
                                                a,
                                                drive.key,
                                                value,
                                                report ->
                                                        accountSyncFinished(
                                                                a,
                                                                drive.tvAlias,
                                                                report,
                                                                afterSave));
                                if (!saved) a.toast("插件返回的授权格式无法识别");
                            });
                });
    }

    static void accountSyncFinished(
            MainActivity a,
            String name,
            NetdiskCookieSync.FullSyncReport report,
            Runnable afterSave) {
        if (report == null || report.driveCount == 0) {
            a.toast("授权已保存，可在云盘中心重新同步");
        } else if (report.siteCount == 0) {
            a.toast("账号已保存在本机，导入片源后可再同步");
        } else {
            a.toast(name + " 已同步");
            if (afterSave != null) afterSave.run();
        }
    }

    private static void showMobileExtendedDriveSheet(
            final MainActivity a, final DriveSpec drive, final Cms.Site configSite) {
        showMobileExtendedDriveSheet(a, drive, configSite, null);
    }

    private static void showMobileExtendedDriveSheet(
            final MainActivity a,
            final DriveSpec drive,
            final Cms.Site configSite,
            final Runnable afterSave) {
        if (a == null || a.isFinishing() || drive == null) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final String currentVal = NetdiskCookieSync.getDriveCredential(a, drive.key);
        final boolean hasCurrent = !currentVal.isEmpty();

        LinearLayout body = a.vertical();
        body.setTag("mobile-extended-drive-sheet-" + drive.key);

        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        boolean nativeQr = ExtendedQrLogin.supports(drive.key);
        if (nativeQr || configSite != null) {
            TextView login =
                    a.text(nativeQr ? "扫码登录 / 本机 App 授权" : "通过订阅插件登录", 14.5f, p.accentOnFill);
            login.setGravity(Gravity.CENTER);
            login.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(12));
            login.setBackground(a.bg(p.accent, 14));
            login.setOnClickListener(
                    v -> {
                        if (handleRef[0] != null) handleRef[0].dismiss();
                        if (nativeQr) {
                            PersonalNetdiskBrowser.showQrLoginSheet(a, drive.key, afterSave);
                        } else {
                            loginWithSubscription(a, configSite, drive, afterSave);
                        }
                    });
            body.addView(login, new LinearLayout.LayoutParams(-1, -2));
            a.gap(body, 12);
        }
        TextView hint =
                a.text(
                        (nativeQr
                                        ? ""
                                        : configSite == null
                                                ? subscriptionLoginHint(drive.key)
                                                : "插件显示登录码后，可扫码，或点二维码尝试在本机 App 确认。")
                                + "手动保存后会将该账号同步给已识别的订阅配置中心。",
                        12.5f,
                        p.textSecondary);
        hint.setLineSpacing(a.dp(3), 1f);
        body.addView(hint, new LinearLayout.LayoutParams(-1, -2));
        a.gap(body, 12);

        final EditText input = new EditText(a);
        input.setInputType(
                android.text.InputType.TYPE_CLASS_TEXT
                        | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        input.setHint(
                hasCurrent
                        ? "已有凭据，留空可重新同步"
                        : NetdiskCookieSync.credentialFieldHintForDrive(drive.key));
        input.setTextSize(13.5f);
        input.setTextColor(p.textPrimary);
        input.setHintTextColor(p.textTertiary);
        input.setMinLines(3);
        input.setMaxLines(6);
        input.setGravity(Gravity.TOP | Gravity.START);
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        input.setBackground(MobileTheme.outlinedBg(a, p.bgSubtle, p.hairline, 12));
        body.addView(input, new LinearLayout.LayoutParams(-1, -2));
        a.gap(body, 14);

        TextView saveBtn = a.text("保存并同步全部订阅源", 14.5f, p.accentOnFill);
        saveBtn.setTypeface(null, Typeface.BOLD);
        saveBtn.setGravity(Gravity.CENTER);
        saveBtn.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(12));
        saveBtn.setBackground(a.bg(p.accent, 14));
        MobileMotion.bindPress(saveBtn, 0.97f);
        saveBtn.setOnClickListener(
                v -> {
                    String raw = input.getText() == null ? "" : input.getText().toString().trim();
                    if (raw.isEmpty() && hasCurrent) raw = currentVal;
                    if (!NetdiskCookieSync.saveDirectExtendedCredential(
                            a,
                            drive.key,
                            raw,
                            report -> accountSyncFinished(a, drive.tvAlias, report, afterSave))) {
                        a.toast("凭据格式无效，请粘贴完整的 Cookie 或 Token");
                        return;
                    }
                    if (handleRef[0] != null) handleRef[0].dismiss();
                    a.toast(drive.tvAlias + " 已保存，正在同步");
                    refreshActivePage();
                });
        body.addView(saveBtn, new LinearLayout.LayoutParams(-1, -2));

        if (nativeQr && configSite != null) {
            a.gap(body, 8);
            TextView pluginBtn = a.text("调用当前订阅插件扫码", 13.5f, p.textPrimary);
            pluginBtn.setTypeface(null, Typeface.BOLD);
            pluginBtn.setGravity(Gravity.CENTER);
            pluginBtn.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
            pluginBtn.setBackground(MobileTheme.subtleBg(a, 14));
            MobileMotion.bindPress(pluginBtn, 0.97f);
            pluginBtn.setOnClickListener(
                    v -> {
                        if (handleRef[0] != null) handleRef[0].dismiss();
                        loginWithSubscription(a, configSite, drive, afterSave);
                    });
            body.addView(pluginBtn, new LinearLayout.LayoutParams(-1, -2));
        }

        if (hasCurrent) {
            a.gap(body, 8);
            TextView clearBtn = a.text("清除该网盘凭据", 13.5f, p.danger);
            clearBtn.setTypeface(null, Typeface.BOLD);
            clearBtn.setGravity(Gravity.CENTER);
            clearBtn.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
            clearBtn.setBackground(
                    MobileTheme.outlinedBg(
                            a,
                            MobileTheme.withAlpha(p.danger, p.isDark ? 0x24 : 0x12),
                            MobileTheme.withAlpha(p.danger, 0x55),
                            14));
            MobileMotion.bindPress(clearBtn, 0.97f);
            clearBtn.setOnClickListener(
                    v -> {
                        if (handleRef[0] != null) handleRef[0].dismiss();
                        NetdiskCookieSync.purgeDriveCredentialsEverywhere(
                                a, drive.key, AccountPanel::refreshActivePage);
                    });
            body.addView(clearBtn, new LinearLayout.LayoutParams(-1, -2));
        }

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a, drive.tvAlias, drive.lineSubtitle, null, null, body, true);
    }

    private static String subscriptionLoginHint(String key) {
        switch (key) {
            case "guangya":
                return "光鸭盘独立扫码需要平台分配应用标识和签名服务。可导入支持光鸭盘的订阅，使用插件扫码。";
            case "pikpak":
                return "PikPak 尚未为本应用开通设备授权。可使用支持 PikPak 的订阅登录。";
            default:
                return "可导入带有该网盘登录功能的订阅，通过配置中心授权。";
        }
    }

    static void showMobileConfigCenterSheet(final MainActivity a) {
        if (a == null || a.isFinishing()) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final List<Cms.Site> centers = findAllConfigCenterSites(a);
        if (centers.isEmpty()) {
            a.toast("当前订阅未检测到配置中心站点");
            return;
        }
        final Cms.Site[] activeRef = {centers.get(0)};
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];

        LinearLayout root = a.vertical();
        root.setTag("mobile-config-center-sheet");

        final LinearLayout contentHost = a.vertical();
        final Runnable[] renderBody = new Runnable[1];

        if (centers.size() > 1) {
            HorizontalScrollView hScroll = new HorizontalScrollView(a);
            hScroll.setHorizontalScrollBarEnabled(false);
            final LinearLayout tabRow = a.row();
            tabRow.setGravity(Gravity.CENTER_VERTICAL);
            final Runnable[] refreshTabs = new Runnable[1];
            refreshTabs[0] =
                    () -> {
                        tabRow.removeAllViews();
                        for (int i = 0; i < centers.size(); i++) {
                            final Cms.Site site = centers.get(i);
                            boolean selected =
                                    activeRef[0] != null && site.key.equals(activeRef[0].key);
                            TextView pill =
                                    a.text(
                                            site.name,
                                            12.5f,
                                            selected ? p.accentOnFill : p.textPrimary);
                            pill.setTypeface(null, Typeface.BOLD);
                            pill.setSingleLine(true);
                            pill.setPadding(a.dp(12), a.dp(7), a.dp(12), a.dp(7));
                            pill.setBackground(
                                    selected ? a.bg(p.accent, 999) : MobileTheme.subtleBg(a, 999));
                            pill.setOnClickListener(
                                    v -> {
                                        activeRef[0] = site;
                                        if (a.prefs != null) {
                                            a.prefs
                                                    .edit()
                                                    .putString(
                                                            Prefs.ACCOUNT_CONFIG_CENTER_KEY,
                                                            site.key)
                                                    .apply();
                                        }
                                        refreshTabs[0].run();
                                        renderBody[0].run();
                                    });
                            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, -2);
                            plp.rightMargin = a.dp(8);
                            tabRow.addView(pill, plp);
                        }
                    };
            refreshTabs[0].run();
            hScroll.addView(tabRow);
            LinearLayout.LayoutParams hslp = new LinearLayout.LayoutParams(-1, -2);
            hslp.bottomMargin = a.dp(12);
            root.addView(hScroll, hslp);
        }

        renderBody[0] =
                () -> {
                    contentHost.removeAllViews();
                    final Cms.Site targetSite = activeRef[0];
                    String apiLower =
                            targetSite != null && targetSite.api != null
                                    ? targetSite.api.toLowerCase(Locale.ROOT)
                                    : "";

                    // Section 1: Native Drive & Order Management
                    LinearLayout mainCard = a.vertical();
                    mainCard.setBackground(MobileTheme.cardBg(a, 16));
                    mainCard.addView(
                            buildGroupedRow(
                                    a,
                                    ICON_SORT,
                                    p.accent,
                                    "多网盘优先顺序",
                                    NetdiskStore.formatOrderBanner(NetdiskStore.getOrder(a)),
                                    () -> {
                                        if (handleRef[0] != null) handleRef[0].dismiss();
                                        PersonalNetdiskBrowser.showDriveOrderSheet(
                                                a, AccountPanel::refreshActivePage);
                                    }));
                    mainCard.addView(buildGroupedDivider(a));
                    mainCard.addView(
                            buildGroupedRow(
                                    a,
                                    ICON_REFRESH,
                                    0xff10b981,
                                    "同步 Cookie 至全部订阅源与多仓",
                                    "当前已就绪 " + NetdiskCookieSync.countConfiguredDrives(a) + " 个网盘",
                                    () -> {
                                        if (handleRef[0] != null) handleRef[0].dismiss();
                                        NetdiskCookieSync.syncAllSourcesAsync(
                                                a,
                                                true,
                                                report -> {
                                                    if (report != null
                                                            && report.driveCount > 0
                                                            && report.siteCount == 0) {
                                                        a.toast("账号已保存在本机，导入片源后可再同步");
                                                    } else if (report != null
                                                            && report.driveCount > 0) {
                                                        a.toast(
                                                                "已同步 "
                                                                        + report.driveCount
                                                                        + " 个网盘至 "
                                                                        + report.subscriptionCount
                                                                        + " 个订阅 / "
                                                                        + report.depotCount
                                                                        + " 个多仓");
                                                    } else {
                                                        a.toast("暂无已配置网盘 Cookie");
                                                    }
                                                });
                                    }));
                    contentHost.addView(mainCard, new LinearLayout.LayoutParams(-1, -2));
                    a.gap(contentHost, 12);

                    // Section 2: Extended Drives (native MobileBottomSheet)
                    TextView extHead = a.text("扩展网盘配置", 12f, p.textSecondary);
                    extHead.setTypeface(null, Typeface.BOLD);
                    extHead.setPadding(a.dp(4), 0, a.dp(4), a.dp(6));
                    contentHost.addView(extHead);
                    LinearLayout extCard = a.vertical();
                    extCard.setBackground(MobileTheme.cardBg(a, 16));
                    for (int i = 0; i < EXTENDED_DRIVES.length; i++) {
                        final DriveSpec d = EXTENDED_DRIVES[i];
                        if (i > 0) extCard.addView(buildGroupedDivider(a));
                        boolean ok = isDriveLoggedIn(a, d.key);
                        extCard.addView(
                                buildGroupedRow(
                                        a,
                                        ICON_CLOUD,
                                        ok ? p.success : p.textSecondary,
                                        d.tvAlias,
                                        ok ? "已配置 · 点击编辑或同步" : "未配置",
                                        () -> {
                                            if (handleRef[0] != null) handleRef[0].dismiss();
                                            showMobileExtendedDriveSheet(a, d, targetSite);
                                        }));
                    }
                    contentHost.addView(extCard, new LinearLayout.LayoutParams(-1, -2));
                    a.gap(contentHost, 12);

                    // Section 3: Plugin-specific actions (Native MobileBottomSheet, no TV Home
                    // hijack)
                    LinearLayout extraCard = a.vertical();
                    extraCard.setBackground(MobileTheme.cardBg(a, 16));
                    extraCard.addView(
                            buildGroupedRow(
                                    a,
                                    ICON_PENCIL,
                                    0xff8b5cf6,
                                    "全局弹幕样式与过滤",
                                    "使用移动端原生弹幕配置面板",
                                    () -> {
                                        if (handleRef[0] != null) handleRef[0].dismiss();
                                        DanmuSettingsPanel.showDialog(a, false, null);
                                    }));
                    if (apiLower.contains("panconfig")
                            || apiLower.contains("wexconfig")
                            || apiLower.contains("wexokconfig")) {
                        final String clearCode =
                                apiLower.contains("panconfig") ? "clear" : "clearpan";
                        extraCard.addView(buildGroupedDivider(a));
                        extraCard.addView(
                                buildGroupedRow(
                                        a,
                                        ICON_REFRESH,
                                        0xfff59e0b,
                                        "清理配置中心插件缓存",
                                        "清理当前订阅插件产生的临时网盘缓存",
                                        () -> {
                                            if (handleRef[0] != null) handleRef[0].dismiss();
                                            try {
                                                CspEngine.syncAllPluginActivities(a);
                                                PluginDialogStyler.watch(a);
                                                a.sourceAction(targetSite, clearCode);
                                            } catch (Throwable t) {
                                                a.toast("清理缓存失败：" + a.message(t));
                                            }
                                        }));
                    }
                    contentHost.addView(extraCard, new LinearLayout.LayoutParams(-1, -2));
                };

        renderBody[0].run();
        root.addView(contentHost, new LinearLayout.LayoutParams(-1, -2));

        String subtitle =
                activeRef[0] != null ? ("当前站点：" + activeRef[0].name + "（原生移动端面板）") : "原生移动端配置中心";
        handleRef[0] = MobileBottomSheet.showHandle(a, "订阅配置中心", subtitle, null, null, root, true);
    }

    private static View buildSecondarySettingsCard(
            final MainActivity a, final Cms.Site configSite, final boolean hasCatPaw) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout section = a.vertical();

        TextView secHeader = a.text("更多网盘与检索设置", 12.5f, p.textSecondary);
        secHeader.setTypeface(null, Typeface.BOLD);
        secHeader.setPadding(a.dp(6), a.dp(2), a.dp(6), a.dp(8));
        section.addView(secHeader);

        LinearLayout card = a.vertical();
        card.setBackground(MobileTheme.cardBg(a, 16));

        boolean addedAny = false;
        card.addView(
                buildGroupedRow(
                        a,
                        ICON_PENCIL,
                        p.accent,
                        "手动填写 Cookie / Token 与盘序",
                        "无需存储权限，直接写入本机并同步已识别配置中心",
                        () ->
                                PersonalNetdiskBrowser.showManualCredentialSheet(
                                        a, "", AccountPanel::refreshActivePage)));
        addedAny = true;

        card.addView(buildGroupedDivider(a));
        card.addView(
                buildGroupedRow(
                        a,
                        ICON_QR,
                        0xff10b981,
                        "本机网页 / 同 Wi-Fi 扫码配置",
                        "在本机浏览器或另一台同 Wi-Fi 设备打开网页提交网盘凭据",
                        () ->
                                PersonalNetdiskBrowser.showConfigWebServerSheet(
                                        a, AccountPanel::refreshActivePage)));

        if (configSite != null) {
            card.addView(buildGroupedDivider(a));
            card.addView(
                    buildGroupedRow(
                            a,
                            ICON_SORT,
                            0xff8b5cf6,
                            "网盘搜索结果排序",
                            "自定义多网盘线路展示先后顺序",
                            () ->
                                    PersonalNetdiskBrowser.showDriveOrderSheet(
                                            a, AccountPanel::refreshActivePage)));

            card.addView(buildGroupedDivider(a));
            card.addView(
                    buildGroupedRow(
                            a,
                            ICON_CLOUD,
                            p.accent,
                            "订阅内置配置中心面板",
                            "原生查看并管理当前订阅的配置中心与扩展功能",
                            () -> showMobileConfigCenterSheet(a)));
        }

        if (hasCatPaw) {
            if (addedAny) card.addView(buildGroupedDivider(a));
            card.addView(
                    buildGroupedRow(
                            a,
                            ICON_CATPAW,
                            0xff14b8a6,
                            "CatPaw 本机服务配置",
                            "打开内嵌 CatPaw 控制台配置代理与云盘账号",
                            () -> CatPawSettings.choose(a)));
            addedAny = true;
        }

        if (addedAny) card.addView(buildGroupedDivider(a));
        card.addView(
                buildGroupedRow(
                        a,
                        ICON_CLOUD,
                        0xff0ea5e9,
                        "挂载 AList 网盘 / 媒体库",
                        AlistAccounts.statusSummary(a),
                        () -> AlistAccounts.openManager(a)));

        card.addView(buildGroupedDivider(a));
        card.addView(
                buildGroupedRow(
                        a,
                        ICON_CLOUD,
                        0xff6366f1,
                        "挂载 Emby 私人媒体库",
                        MobileEmbyAccounts.statusSummary(a),
                        () -> EmbyEngine.openManager(a)));

        section.addView(card, new LinearLayout.LayoutParams(-1, -2));
        return section;
    }

    private static View buildGroupedDivider(MainActivity a) {
        MobileTheme.Palette p = MobileTheme.of(a);
        FrameLayout wrap = new FrameLayout(a);
        wrap.setPadding(a.dp(58), 0, a.dp(14), 0);
        View line = new View(a);
        line.setBackgroundColor(p.hairline);
        wrap.addView(line, new FrameLayout.LayoutParams(-1, MobileTheme.hairlinePx(a)));
        return wrap;
    }

    private static View buildGroupedRow(
            MainActivity a,
            int iconKind,
            int accentColor,
            String title,
            String subtitle,
            Runnable onClick) {
        MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(12));

        FrameLayout badge = new FrameLayout(a);
        GradientDrawable badgeBg = new GradientDrawable();
        badgeBg.setShape(GradientDrawable.RECTANGLE);
        badgeBg.setCornerRadius(a.dp(9));
        badgeBg.setColor(MobileTheme.withAlpha(accentColor, p.isDark ? 0x2E : 0x1A));
        badge.setBackground(badgeBg);
        badge.addView(
                new VectorGlyphView(a, iconKind, accentColor),
                new FrameLayout.LayoutParams(a.dp(17), a.dp(17), Gravity.CENTER));
        LinearLayout.LayoutParams badgeLp = new LinearLayout.LayoutParams(a.dp(32), a.dp(32));
        badgeLp.rightMargin = a.dp(12);
        row.addView(badge, badgeLp);

        LinearLayout textCol = a.vertical();
        TextView t = a.text(title, 14.5f, p.textPrimary);
        t.setTypeface(null, Typeface.BOLD);
        t.setSingleLine(true);
        t.setEllipsize(TextUtils.TruncateAt.END);
        textCol.addView(t);

        TextView s = a.text(subtitle, 11.5f, p.textSecondary);
        s.setSingleLine(true);
        s.setEllipsize(TextUtils.TruncateAt.END);
        s.setPadding(0, a.dp(2), 0, 0);
        textCol.addView(s);
        row.addView(textCol, new LinearLayout.LayoutParams(0, -2, 1f));

        MobileIcons.IconView chev =
                MobileIcons.create(a, MobileIcons.IC_CHEVRON_RIGHT, 14f, p.textTertiary);
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
        clp.leftMargin = a.dp(8);
        row.addView(chev, clp);

        MobileSectionGroup.bindPressHighlight(row, p.bgPressed);
        row.setOnClickListener(v -> onClick.run());
        return row;
    }

    private static void bindPressScale(View view) {
        if (Build.VERSION.SDK_INT >= 21) {
            view.setStateListAnimator(null);
        }
        view.setOnTouchListener(
                (v, ev) -> {
                    int act = ev.getActionMasked();
                    if (act == MotionEvent.ACTION_DOWN) {
                        v.animate().scaleX(0.97f).scaleY(0.97f).setDuration(90).start();
                    } else if (act == MotionEvent.ACTION_UP || act == MotionEvent.ACTION_CANCEL) {
                        v.animate().scaleX(1f).scaleY(1f).setDuration(130).start();
                    }
                    return false;
                });
    }

    private static final class VectorGlyphView extends View {
        private final int kind;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Path path = new Path();
        private final RectF rect = new RectF();

        VectorGlyphView(MainActivity a, int kind, int color) {
            super(a);
            this.kind = kind;
            paint.setColor(color);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(Math.max(1.8f, a.dp(1.6f)));
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);
        }

        @Override
        protected void onDraw(Canvas c) {
            float w = getWidth();
            float h = getHeight();
            if (w <= 0 || h <= 0) return;
            path.reset();
            switch (kind) {
                case ICON_CLOUD:
                    {
                        rect.set(w * 0.14f, h * 0.36f, w * 0.86f, h * 0.78f);
                        c.drawRoundRect(rect, w * 0.22f, w * 0.22f, paint);
                        rect.set(w * 0.28f, h * 0.20f, w * 0.68f, h * 0.58f);
                        c.drawArc(rect, 195f, 160f, false, paint);
                        break;
                    }
                case ICON_QR:
                    {
                        float s = w * 0.28f;
                        rect.set(w * 0.14f, h * 0.14f, w * 0.14f + s, h * 0.14f + s);
                        c.drawRoundRect(rect, w * 0.06f, w * 0.06f, paint);
                        rect.set(w * 0.86f - s, h * 0.14f, w * 0.86f, h * 0.14f + s);
                        c.drawRoundRect(rect, w * 0.06f, w * 0.06f, paint);
                        rect.set(w * 0.14f, h * 0.86f - s, w * 0.14f + s, h * 0.86f);
                        c.drawRoundRect(rect, w * 0.06f, w * 0.06f, paint);
                        c.drawLine(w * 0.58f, h * 0.58f, w * 0.84f, h * 0.58f, paint);
                        c.drawLine(w * 0.58f, h * 0.72f, w * 0.58f, h * 0.86f, paint);
                        c.drawLine(w * 0.74f, h * 0.72f, w * 0.86f, h * 0.86f, paint);
                        break;
                    }
                case ICON_ARROWS_UD:
                    {
                        c.drawLine(w * 0.34f, h * 0.22f, w * 0.34f, h * 0.78f, paint);
                        c.drawLine(w * 0.20f, h * 0.38f, w * 0.34f, h * 0.22f, paint);
                        c.drawLine(w * 0.48f, h * 0.38f, w * 0.34f, h * 0.22f, paint);
                        c.drawLine(w * 0.66f, h * 0.22f, w * 0.66f, h * 0.78f, paint);
                        c.drawLine(w * 0.52f, h * 0.62f, w * 0.66f, h * 0.78f, paint);
                        c.drawLine(w * 0.80f, h * 0.62f, w * 0.66f, h * 0.78f, paint);
                        break;
                    }
                case ICON_REFRESH:
                    {
                        rect.set(w * 0.18f, h * 0.18f, w * 0.82f, h * 0.82f);
                        c.drawArc(rect, -40f, 285f, false, paint);
                        c.drawLine(w * 0.62f, h * 0.16f, w * 0.82f, h * 0.24f, paint);
                        c.drawLine(w * 0.76f, h * 0.42f, w * 0.82f, h * 0.24f, paint);
                        break;
                    }
                case ICON_PENCIL:
                    {
                        path.moveTo(w * 0.20f, h * 0.80f);
                        path.lineTo(w * 0.26f, h * 0.60f);
                        path.lineTo(w * 0.68f, h * 0.18f);
                        path.lineTo(w * 0.82f, h * 0.32f);
                        path.lineTo(w * 0.40f, h * 0.74f);
                        path.close();
                        c.drawPath(path, paint);
                        break;
                    }
                case ICON_SORT:
                    {
                        c.drawLine(w * 0.16f, h * 0.26f, w * 0.84f, h * 0.26f, paint);
                        c.drawLine(w * 0.16f, h * 0.52f, w * 0.64f, h * 0.52f, paint);
                        c.drawLine(w * 0.16f, h * 0.78f, w * 0.44f, h * 0.78f, paint);
                        break;
                    }
                default:
                    {
                        c.drawCircle(w * 0.5f, h * 0.5f, w * 0.34f, paint);
                        c.drawCircle(w * 0.5f, h * 0.5f, w * 0.10f, paint);
                        break;
                    }
            }
        }
    }
}
