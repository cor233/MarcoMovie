// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.DialogInterface;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.pilipala.marcomovie.hud.PlayerHudPrefs;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Wide TV QR modal hosting the All-in-One LAN Mobile Web Admin Console ({@link
 * TvRemoteConfigServer}). Keeps screen awake during configuration and applies every phone edit
 * directly to the TV state with live activity feedback.
 */
final class TvRemoteConfigDialog {
    private TvRemoteConfigDialog() {}

    static void show(final MainActivity a, final Runnable onDone) {
        if (a == null || a.isFinishing()) return;
        final String ip;
        try {
            ip = PhoneConfigDialog.lanAddress();
        } catch (Exception err) {
            a.toast("未检测到局域网 IP，请确保电视已连接 Wi-Fi 或网线");
            return;
        }
        if (ip == null || ip.trim().isEmpty()) {
            a.toast("未检测到局域网 IP，请确保电视已连接 Wi-Fi 或网线");
            return;
        }

        final AtomicBoolean changed = new AtomicBoolean(false);
        final AtomicBoolean needsRecreate = new AtomicBoolean(false);
        final TextView[] statusRef = new TextView[1];

        final Runnable markChanged = () -> changed.set(true);
        final MainActivity.Done<String> pushStatus =
                msg -> {
                    markChanged.run();
                    if (a.ui != null) {
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing() && statusRef[0] != null) {
                                        statusRef[0].setText("✓ " + msg);
                                        statusRef[0].setTextColor(0xff6ee7b7);
                                    }
                                });
                    }
                };

        final TvRemoteConfigServer server;
        try {
            server =
                    new TvRemoteConfigServer(ip, new TvAdminDelegate(a, needsRecreate, pushStatus));
        } catch (Exception err) {
            a.toast("无法启动局域网全能配置服务：" + a.message(err));
            return;
        }

        final String url = server.url();
        int qrSize = Math.min(a.dp(176), Math.max(a.dp(132), Math.round(a.windowHeight() * 0.30f)));
        Bitmap qrBmp = null;
        try {
            qrBmp = TvQrInputHelper.renderQrBitmap(url, qrSize);
        } catch (Throwable ignored) {
        }

        LinearLayout panel = a.row();
        panel.setTag("tv-remote-config-panel");
        panel.setClipChildren(false);
        panel.setClipToPadding(false);
        panel.setGravity(Gravity.CENTER_VERTICAL);
        panel.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

        LinearLayout leftCol = a.vertical();
        leftCol.setGravity(Gravity.CENTER_HORIZONTAL);
        FrameLayout qrFrame = new FrameLayout(a);
        GradientDrawable quiet = new GradientDrawable();
        quiet.setColor(Color.WHITE);
        quiet.setCornerRadius(a.dp(12));
        qrFrame.setBackground(quiet);
        int qPad = a.dp(8);
        qrFrame.setPadding(qPad, qPad, qPad, qPad);
        ImageView qrImg = new ImageView(a);
        qrImg.setTag("tv-remote-config-qr");
        qrImg.setContentDescription("手机扫码全能配置二维码");
        if (qrBmp != null) qrImg.setImageBitmap(qrBmp);
        qrFrame.addView(qrImg, new FrameLayout.LayoutParams(qrSize, qrSize));
        leftCol.addView(qrFrame, new LinearLayout.LayoutParams(-2, -2));

        TextView ttlCap = a.text("有效 15 分钟 · 关闭即停止服务", 11.5f, MainActivity.MUTED);
        ttlCap.setGravity(Gravity.CENTER);
        ttlCap.setPadding(0, a.dp(6), 0, 0);
        leftCol.addView(ttlCap);
        LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(-2, -2);
        leftLp.rightMargin = a.dp(20);
        panel.addView(leftCol, leftLp);

        LinearLayout rightCol = a.vertical();
        rightCol.setClipChildren(false);
        rightCol.setClipToPadding(false);

        TextView headline = a.text("同一局域网手机浏览器扫码，一站配置电视全部内容", 14.5f, MainActivity.WHITE);
        headline.setTypeface(null, Typeface.BOLD);
        rightCol.addView(headline);
        a.gap(rightCol, 6);

        TextView features =
                a.text(
                        "• 顶部导航栏：自由显示/隐藏板块、排序、改名与切换布局\n"
                                + "• 多仓管理：批量粘贴导入仓库、启停/刷新/切换子仓库\n"
                                + "• 源管理：搜索筛选、切换当前源、置顶/改分组/编辑/删改恢复\n"
                                + "• 一键核验与清理：并发检测全源耗时、清理失效源与电视缓存\n"
                                + "• 全部电视设置：TMDB Key、播放解码、弹幕字幕、外观与云同步",
                        12.5f,
                        0xffcbd6e6);
        features.setLineSpacing(a.dp(3), 1.05f);
        rightCol.addView(features);
        a.gap(rightCol, 10);

        TextView urlTv = a.text(url, 12f, 0xff7dd3fc);
        urlTv.setTag("tv-remote-config-url");
        urlTv.setSingleLine(true);
        urlTv.setEllipsize(TextUtils.TruncateAt.MIDDLE);
        urlTv.setPadding(a.dp(12), a.dp(8), a.dp(12), a.dp(8));
        urlTv.setBackground(TvV17Surface.rounded(0x28000000, a.dp(10), 0x2cffffff, 1));
        rightCol.addView(urlTv, new LinearLayout.LayoutParams(-1, -2));
        a.gap(rightCol, 8);

        TextView statusTv = a.text("等待手机扫码连接…", 12.5f, 0xff93c5fd);
        statusTv.setTag("tv-remote-config-status");
        statusRef[0] = statusTv;
        rightCol.addView(statusTv);

        panel.addView(rightCol, new LinearLayout.LayoutParams(0, -2, 1f));

        final AppDialog dialog =
                new AppDialog.Builder(a)
                        .setTitle("手机扫码全能配置")
                        .setWide(true)
                        .setView(panel)
                        .setNeutralButton(
                                "本地一键核验", (d, w) -> TvSourceHealthTools.showVerifyDialog(a, onDone))
                        .setPositiveButton("刷新二维码", (d, w) -> show(a, onDone))
                        .setNegativeButton("完成", null)
                        .setDefaultFocusButton(DialogInterface.BUTTON_NEGATIVE)
                        .create();

        final Runnable expiry =
                () -> {
                    if (dialog.isShowing()) {
                        dialog.dismiss();
                        a.toast("全能配置二维码已过期，可重新打开");
                    }
                };
        dialog.setOnDismissListener(
                d -> {
                    if (a.ui != null) a.ui.removeCallbacks(expiry);
                    server.close();
                    releaseKeepScreenOn(a, dialog);
                    if (needsRecreate.get()) {
                        a.recreate();
                    } else if (changed.get()) {
                        if (onDone != null) onDone.run();
                        else a.refresh();
                    }
                });
        dialog.show();
        acquireKeepScreenOn(a, dialog);
        if (dialog.getButton(DialogInterface.BUTTON_NEGATIVE) != null) {
            dialog.getButton(DialogInterface.BUTTON_NEGATIVE).requestFocus();
        }
        if (a.ui != null) a.ui.postDelayed(expiry, TvRemoteConfigServer.TTL_MS);
    }

    private static void acquireKeepScreenOn(MainActivity a, AppDialog dialog) {
        try {
            if (dialog != null && dialog.getWindow() != null) {
                dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
            if (a != null && a.getWindow() != null) {
                a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
        } catch (Throwable ignored) {
        }
    }

    private static void releaseKeepScreenOn(MainActivity a, AppDialog dialog) {
        try {
            if (dialog != null && dialog.getWindow() != null) {
                dialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
            if (a != null && a.player == null && a.getWindow() != null) {
                a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
        } catch (Throwable ignored) {
        }
    }

    private static final class TvAdminDelegate implements TvRemoteConfigServer.AdminDelegate {
        private final MainActivity a;
        private final AtomicBoolean needsRecreate;
        private final MainActivity.Done<String> pushStatus;

        TvAdminDelegate(
                MainActivity a, AtomicBoolean needsRecreate, MainActivity.Done<String> pushStatus) {
            this.a = a;
            this.needsRecreate = needsRecreate;
            this.pushStatus = pushStatus;
        }

        private interface UiTask {
            void run() throws Exception;
        }

        private void runOnUiSync(final UiTask task) throws Exception {
            if (a.ui == null) {
                task.run();
                return;
            }
            final CountDownLatch latch = new CountDownLatch(1);
            final AtomicReference<Throwable> err = new AtomicReference<>();
            a.ui.post(
                    () -> {
                        try {
                            if (!a.isFinishing()) task.run();
                        } catch (Throwable t) {
                            err.set(t);
                        } finally {
                            latch.countDown();
                        }
                    });
            if (!latch.await(12, TimeUnit.SECONDS)) {
                throw new Exception("电视响应超时");
            }
            if (err.get() != null) {
                Throwable t = err.get();
                throw t instanceof Exception ? (Exception) t : new Exception(t);
            }
        }

        private JSONObject okMsg(String message) throws Exception {
            return new JSONObject().put("ok", true).put("message", message);
        }

        @Override
        public JSONObject buildStateJson() throws Exception {
            JSONObject root = new JSONObject();
            root.put("version", UpdateManager.installedVersion(a));
            String selectedKey = a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "";
            String currentSiteName = "";
            if (a.config != null && a.config.sites != null) {
                for (Cms.Site s : a.config.sites) {
                    if (s != null && selectedKey.equals(s.key)) {
                        currentSiteName = s.name;
                        break;
                    }
                }
            }
            root.put("currentSiteKey", selectedKey);
            root.put("currentSiteName", currentSiteName);

            // 1. Navigation
            JSONObject nav = new JSONObject();
            nav.put("mode", a.useLeftDock() ? 1 : 0);
            JSONObject navRaw = new JSONObject(TvNavConfig.toJson(TvNavConfig.load(a)));
            nav.put("items", navRaw.optJSONArray("items"));
            root.put("nav", nav);

            // 2. Subscriptions & Depots
            JSONArray subsArr = new JSONArray();
            if (a.multiSourceStore != null && a.configStore != null && !a.privateMode) {
                ConfigLibrary lib = new ConfigLibrary(a.configStore.directory);
                String activeRaw = a.config != null && a.config.raw != null ? a.config.raw : "";
                String activeOrigin = a.configOrigin == null ? "" : a.configOrigin;
                TvMultiSourceStore.State st =
                        a.multiSourceStore.ensureMigrated(
                                lib, activeRaw, activeOrigin, selectedKey);
                for (TvMultiSourceStore.SubscriptionRecord r : st.subscriptions) {
                    JSONObject o = new JSONObject();
                    o.put("id", r.id);
                    o.put("name", r.name);
                    o.put("origin", r.origin == null ? "" : r.origin);
                    o.put("http", r.origin != null && Cms.isHttp(r.origin));
                    o.put("enabled", r.enabled);
                    o.put("current", r.enabled && r.id.equals(st.currentSubscriptionId));
                    o.put("totalSiteCount", r.totalSiteCount);
                    o.put("loadedSiteCount", r.loadedSiteCount);
                    o.put("lastError", r.lastError == null ? "" : r.lastError);
                    subsArr.put(o);
                }
            }
            root.put("subs", subsArr);

            JSONArray depotsArr = new JSONArray();
            if (a.config != null && a.config.depots != null) {
                for (int i = 0; i < a.config.depots.length(); i++) {
                    JSONObject d = a.config.depots.optJSONObject(i);
                    if (d == null) continue;
                    String dUrl = d.optString("url", "");
                    JSONObject out = new JSONObject();
                    out.put("name", d.optString("name", "子仓库 " + (i + 1)));
                    out.put("url", dUrl);
                    out.put("active", !dUrl.isEmpty() && dUrl.equals(a.config.origin));
                    depotsArr.put(out);
                }
            }
            root.put("depots", depotsArr);

            // 3. Sites & removed sites
            JSONArray sitesArr = new JSONArray();
            if (a.config != null && a.config.sites != null) {
                java.util.Set<String> overriddenIds = SourcePicker.overriddenSiteIds(a, a.config);
                for (Cms.Site s : a.config.sites) {
                    if (s == null) continue;
                    boolean avail = a.available(s);
                    String sid = s.siteId();
                    JSONObject o = new JSONObject();
                    o.put("key", s.key == null ? "" : s.key);
                    o.put("siteId", sid);
                    o.put("name", s.name == null ? "" : s.name);
                    o.put("group", SourcePicker.siteGroup(s));
                    o.put("api", s.api == null ? "" : s.api);
                    o.put("playUrl", s.playUrl == null ? "" : s.playUrl);
                    o.put("ext", s.ext == null ? "" : String.valueOf(s.ext));
                    o.put("searchable", s.searchable);
                    o.put("available", avail);
                    o.put("current", selectedKey.equals(s.key));
                    o.put("preferred", avail && SourcePreferences.isPreferred(a, s));
                    o.put(
                            "overridden",
                            overriddenIds.contains(sid)
                                    || (s.key != null && overriddenIds.contains(s.key)));
                    sitesArr.put(o);
                }
            }
            root.put("sites", sitesArr);

            JSONArray removedArr = new JSONArray();
            for (String[] pair : SourcePicker.listRemovedSitesProgrammatic(a)) {
                removedArr.put(new JSONObject().put("id", pair[0]).put("name", pair[1]));
            }
            root.put("removedSites", removedArr);

            // 4. Verify & Cache
            root.put("verify", TvSourceHealthTools.snapshot().toJson());
            root.put("cache", TvCacheManager.measure(a).toJson());
            root.put("cachePolicy", TvCacheManager.policyToJson(a));

            // 5. All TV Settings
            root.put("settings", buildSettingsJson());
            return root;
        }

        private static int safeInt(Map<String, ?> all, String key, int def) {
            if (all == null || key == null) return def;
            Object v = all.get(key);
            if (v instanceof Number) return ((Number) v).intValue();
            if (v instanceof String) {
                try {
                    return Integer.parseInt(((String) v).trim());
                } catch (Exception ignored) {
                }
            }
            return def;
        }

        private static boolean safeBool(Map<String, ?> all, String key, boolean def) {
            if (all == null || key == null) return def;
            Object v = all.get(key);
            if (v instanceof Boolean) return ((Boolean) v).booleanValue();
            if (v instanceof String) {
                String s = ((String) v).trim().toLowerCase(java.util.Locale.ROOT);
                if ("true".equals(s) || "1".equals(s)) return true;
                if ("false".equals(s) || "0".equals(s)) return false;
            }
            if (v instanceof Number) return ((Number) v).intValue() != 0;
            return def;
        }

        private static String safeStr(Map<String, ?> all, String key, String def) {
            if (all == null || key == null) return def;
            Object v = all.get(key);
            return v == null ? def : String.valueOf(v);
        }

        private JSONObject buildSettingsJson() throws Exception {
            JSONObject s = new JSONObject();
            Map<String, ?> all =
                    a.prefs != null ? a.prefs.getAll() : java.util.Collections.emptyMap();
            // Sources & Live
            s.put("subscription_auto_update", safeBool(all, Prefs.SUBSCRIPTION_AUTO_UPDATE, true));
            s.put("search_threads", safeInt(all, Prefs.SEARCH_THREADS, 6));
            s.put("search_timeout", safeInt(all, Prefs.SEARCH_TIMEOUT, 20));
            s.put("native_python_enabled", safeBool(all, Prefs.NATIVE_PYTHON_ENABLED, true));
            s.put("webview_js_fallback", safeBool(all, Prefs.WEBVIEW_JS_FALLBACK, true));
            s.put("experimental_csp", safeBool(all, Prefs.EXPERIMENTAL_CSP, true));
            s.put("only_allow_https_plugins", safeBool(all, Prefs.ONLY_ALLOW_HTTPS_PLUGINS, false));
            s.put("live_epg_url", safeStr(all, Prefs.LIVE_EPG_URL, ""));
            s.put("live_udpxy_url", safeStr(all, Prefs.LIVE_UDPXY_URL, ""));
            s.put("live_high_quality", safeBool(all, Prefs.LIVE_HIGH_QUALITY, true));
            s.put("live_merge_sources", safeBool(all, Prefs.LIVE_MERGE_SOURCES, true));
            // TMDB
            s.put("tmdb_api_key", TvTmdbArtworkClient.getApiKey(a));
            s.put("tmdb_api_proxy", TvTmdbArtworkClient.getApiProxy(a));
            s.put("tmdb_image_proxy", TvTmdbArtworkClient.getImageProxy(a));
            // Playback
            s.put("auto_next", safeBool(all, Prefs.AUTO_NEXT, true));
            s.put("aspect", safeInt(all, Prefs.ASPECT, 0));
            s.put("player_skip_countdown", PlayerHudPrefs.isSkipCountdownEnabled(a));
            s.put("repeat_mode", safeInt(all, Prefs.REPEAT_MODE, 0));
            s.put("audio_effect", safeInt(all, Prefs.AUDIO_EFFECT, 0));
            s.put("loudness_boost", safeInt(all, Prefs.LOUDNESS_BOOST, 0));
            s.put("picture_effect", safeInt(all, Prefs.PICTURE_EFFECT, 0));
            s.put("player_engine", safeInt(all, Prefs.PLAYER_ENGINE, 0));
            s.put("decoder_mode", safeInt(all, Prefs.DECODER_MODE, 0));
            s.put("video_output", safeInt(all, Prefs.VIDEO_OUTPUT, 0));
            s.put("tunneled_playback", safeBool(all, Prefs.TUNNELED_PLAYBACK, false));
            s.put("hdr_tone_mapping", safeBool(all, Prefs.HDR_TONE_MAPPING, true));
            s.put("anime4k_enabled", safeBool(all, Prefs.ANIME4K_ENABLED, false));
            s.put("hls_proxy_enabled", safeBool(all, Prefs.HLS_PROXY_ENABLED, true));
            s.put("hls_ad_strip", safeBool(all, Prefs.HLS_AD_STRIP, false));
            s.put("media_cache_mb", safeInt(all, Prefs.MEDIA_CACHE_MB, 256));
            s.put("buffer_seconds", safeInt(all, Prefs.BUFFER_SECONDS, 30));
            s.put("software_audio", safeBool(all, Prefs.SOFTWARE_AUDIO, false));
            s.put("prefer_aac", safeBool(all, Prefs.PREFER_AAC, false));
            // Subtitle & Danmu
            s.put("danmaku_default", safeBool(all, Prefs.DANMAKU_DEFAULT, true));
            DanmuSettingsPanel.DanmuConfig dm = DanmuSettingsPanel.loadConfig(a, true);
            s.put("danmu_enabled", dm.enabled);
            s.put("danmu_server_urls", dm.serverUrls);
            s.put("danmu_display_area", String.valueOf(dm.displayArea));
            s.put("danmu_font_size", Math.round(dm.fontSizeSp));
            s.put("danmu_opacity", String.valueOf(dm.opacity));
            s.put("danmu_max_rows", dm.maxRows);
            s.put("danmu_show_scroll", dm.showScroll);
            s.put("danmu_show_top", dm.showTop);
            s.put("danmu_show_bottom", dm.showBottom);
            s.put("subtitle_size", Prefs.clampSubtitleSize(safeInt(all, Prefs.SUBTITLE_SIZE, 45)));
            s.put(
                    "subtitle_bottom",
                    Prefs.clampSubtitleBottom(safeInt(all, Prefs.SUBTITLE_BOTTOM, 24)));
            s.put(
                    "subtitle_style",
                    Prefs.clampSubtitleStyle(safeInt(all, Prefs.SUBTITLE_STYLE, 0)));
            s.put("audio_track_preference", safeInt(all, Prefs.AUDIO_TRACK_PREFERENCE, 0));
            // Appearance & Remote
            s.put("tv_bg_mode", HomeAmbient.effectiveBgMode(a));
            s.put("tv_glow_preset", Prefs.clampGlowPreset(safeInt(all, Prefs.TV_GLOW_PRESET, 0)));
            s.put("tv_ambient_percent", safeInt(all, Prefs.TV_AMBIENT_PERCENT, 80));
            s.put("tv_player_style", safeInt(all, Prefs.TV_PLAYER_STYLE, 0));
            s.put(
                    "ui_scale_percent",
                    TvLayoutPolicy.percent(safeInt(all, Prefs.UI_SCALE_PERCENT, 100)));
            s.put(
                    "nav_scale_percent",
                    Prefs.clampNavScale(safeInt(all, Prefs.NAV_SCALE_PERCENT, 100)));
            s.put("home_columns", safeInt(all, Prefs.HOME_COLUMNS, 5));
            s.put("tv_glass_tier", TvGlassTier.clampPref(safeInt(all, Prefs.TV_GLASS_TIER, 0)));
            s.put("tv_focus_sound", safeBool(all, Prefs.TV_FOCUS_SOUND, true));
            s.put("reduced_transparency", safeBool(all, Prefs.REDUCED_TRANSPARENCY, false));
            s.put("startup_animation", safeBool(all, Prefs.STARTUP_ANIMATION, true));
            s.put("reduced", safeBool(all, Prefs.REDUCED, false));
            s.put("tv_player_top_right_hud", safeBool(all, Prefs.TV_PLAYER_TOP_RIGHT_HUD, true));
            s.put("player_slim_progress", PlayerHudPrefs.isSlimProgressEnabled(a));
            s.put("player_start_spec_hud", PlayerHudPrefs.isStartSpecHudEnabled(a));
            // Cache Policy & Cloud Sync & Updates
            s.put("cache_auto_mode", TvCacheManager.getAutoMode(a));
            s.put("cache_limit_mb", TvCacheManager.getCacheLimitMb(a));
            s.put("webdav_url", safeStr(all, Prefs.WEBDAV_URL, ""));
            s.put("webdav_user", safeStr(all, Prefs.WEBDAV_USER, ""));
            s.put("webdav_auto", safeBool(all, Prefs.WEBDAV_AUTO, false));
            s.put("webdav_sync_subs", safeBool(all, Prefs.WEBDAV_SYNC_SUBS, true));
            s.put("update_mode", UpdateManager.get(a).mode());
            return s;
        }

        @Override
        public JSONObject handleNavAction(JSONObject body) throws Exception {
            if (body.optBoolean("reset", false)) {
                runOnUiSync(
                        () -> {
                            TvNavConfig.reset(a);
                            a.prefs
                                    .edit()
                                    .putInt(Prefs.TV_NAVIGATION_MODE, 0)
                                    .putInt(Prefs.TV_DOCK_POSITION, 1)
                                    .apply();
                        });
                pushStatus.accept("已恢复默认导航栏配置");
                return okMsg("已恢复默认导航栏 ✓");
            }
            final int mode = body.optInt("mode", a.useLeftDock() ? 1 : 0) == 1 ? 1 : 0;
            final List<TvNavConfig.Module> parsed =
                    body.has("items")
                            ? TvNavConfig.parseJson(body.toString())
                            : TvNavConfig.load(a);
            runOnUiSync(
                    () -> {
                        TvNavConfig.save(a, parsed);
                        SharedPreferences.Editor ed = a.prefs.edit();
                        if (mode == 0) {
                            ed.putInt(Prefs.TV_NAVIGATION_MODE, 0)
                                    .putInt(Prefs.TV_DOCK_POSITION, 1);
                        } else {
                            ed.putInt(Prefs.TV_NAVIGATION_MODE, 1);
                        }
                        ed.apply();
                    });
            int visibleCount = TvNavConfig.visibleModules(parsed).size();
            pushStatus.accept("已同步导航栏（显示 " + visibleCount + " 个板块）");
            return okMsg("导航栏已保存到电视（显示 " + visibleCount + " 个板块）✓");
        }

        @Override
        public JSONObject handleSubsAction(JSONObject body) throws Exception {
            String action = body.optString("action", "").trim();
            if ("import".equals(action)) {
                String urls = body.optString("urls", "").trim();
                boolean append = body.optBoolean("append", true);
                List<SubscriptionManager.ImportSpec> specs =
                        SubscriptionManager.parseImportSpecsStrict(urls);
                final SubscriptionManager.MergedResult merged =
                        SourceController.fetchAndMergeImportSpecs(a, specs, append);
                runOnUiSync(() -> a.saveConfig(merged.config, merged.origin));
                String msg =
                        "已导入 "
                                + merged.sourceCount
                                + " 个源（共 "
                                + merged.config.sites.size()
                                + " 条线路）";
                pushStatus.accept(msg);
                return okMsg(msg);
            }
            if ("refreshAll".equals(action)) {
                runOnUiSync(() -> SourceController.runDailyAutoUpdateIfNeeded(a, true));
                pushStatus.accept("已触发刷新全部在线订阅源");
                return okMsg("正在后台刷新全部在线订阅源…");
            }
            if ("switchDepot".equals(action)) {
                int idx = body.optInt("index", -1);
                if (a.config == null
                        || a.config.depots == null
                        || idx < 0
                        || idx >= a.config.depots.length()) {
                    throw new Exception("子仓库索引无效");
                }
                JSONObject rowObj = a.config.depots.optJSONObject(idx);
                if (rowObj == null) throw new Exception("子仓库数据无效");
                final String url = rowObj.optString("url", "").trim();
                final String dName = rowObj.optString("name", url);
                final String rowSubId = rowObj.optString("_subId", "");
                final String rowWarehouseRoot =
                        !rowObj.optString("_warehouseRoot", "").isEmpty()
                                ? rowObj.optString("_warehouseRoot", "")
                                : (a.config.warehouse == null ? "" : a.config.warehouse);
                Cms.Config selected = Cms.parseConfig(SourceController.fetchImport(a, url), url);
                if (a.multiSourceStore != null
                        && a.configStore != null
                        && !a.privateMode
                        && a.multiSourceStore.readState().initialized) {
                    ConfigLibrary lib = new ConfigLibrary(a.configStore.directory);
                    a.multiSourceStore.switchSubscriptionDepot(
                            lib, rowSubId, rowWarehouseRoot, selected, System.currentTimeMillis());
                    final TvMultiSourceStore.EffectiveBuild built =
                            a.multiSourceStore.buildEffectiveConfig(
                                    lib,
                                    a.prefs.getString(Prefs.PREFERRED_SITE, ""),
                                    (cfg, st) -> SourceController.available(a, cfg, st));
                    runOnUiSync(
                            () ->
                                    a.applyMultiSourceEffectiveBuild(
                                            built, false, 0, 0, "已切换子仓库：" + dName));
                } else {
                    Cms.Config previous = a.config;
                    String combined =
                            com.pilipala.source.Warehouse.retainDirectory(
                                    selected.raw,
                                    selected.origin,
                                    previous != null ? previous.raw : "{}",
                                    raw -> new JSONObject(Cms.withoutComments(raw)));
                    final Cms.Config ready = Cms.parseConfig(combined, selected.origin);
                    runOnUiSync(() -> a.saveConfig(ready, selected.origin));
                }
                pushStatus.accept("已切换子仓库：" + dName);
                return okMsg("已切换子仓库：" + dName);
            }
            if (a.multiSourceStore == null || a.configStore == null || a.privateMode) {
                throw new Exception("当前模式暂不支持多仓管理");
            }
            final TvMultiSourceStore store = a.multiSourceStore;
            final ConfigLibrary lib = new ConfigLibrary(a.configStore.directory);
            final String subId = body.optString("id", "").trim();
            if (subId.isEmpty()) throw new Exception("缺少订阅 ID");
            if ("toggle".equals(action)) {
                boolean enabled = body.optBoolean("enabled", true);
                store.setSubscriptionEnabled(subId, enabled);
                applyMultiSourceBuild(store, lib, enabled ? "已启用订阅" : "已停用订阅");
                return okMsg(enabled ? "已启用订阅 ✓" : "已停用订阅 ✓");
            }
            if ("setCurrent".equals(action)) {
                TvMultiSourceStore.SubscriptionRecord rec = store.readState().findById(subId);
                if (rec == null) throw new Exception("未找到该订阅");
                List<Cms.Site> sites = store.listSitesInSubscription(lib, rec);
                Cms.Site pick = null;
                for (Cms.Site s : sites) {
                    if (s != null && !rec.disabledSiteKeys.contains(s.key)) {
                        pick = s;
                        break;
                    }
                }
                if (pick == null) throw new Exception("该订阅内暂无可用线路");
                String stableKey = TvMultiSourceStore.stableSiteKey(rec.id, pick.key);
                store.setCurrentSite(stableKey, rec.id, pick.key);
                applyMultiSourceBuild(store, lib, "当前浏览已切换为「" + rec.name + "」");
                return okMsg("当前浏览已切换为「" + rec.name + "」");
            }
            if ("rename".equals(action)) {
                String name = body.optString("name", "").trim();
                if (name.isEmpty()) throw new Exception("名称不能为空");
                store.renameSubscription(lib, subId, name);
                applyMultiSourceBuild(store, lib, "已重命名订阅为「" + name + "」");
                return okMsg("已重命名为「" + name + "」");
            }
            if ("refresh".equals(action)) {
                boolean updated =
                        store.refreshSingleSubscription(
                                lib,
                                subId,
                                url -> SourceController.fetchImport(a, url),
                                System.currentTimeMillis());
                applyMultiSourceBuild(store, lib, updated ? "已刷新订阅" : "订阅已是最新");
                return okMsg(updated ? "已刷新订阅 ✓" : "订阅已是最新 ✓");
            }
            if ("delete".equals(action)) {
                store.deleteSubscription(lib, subId);
                applyMultiSourceBuild(store, lib, "已删除订阅");
                return okMsg("已删除订阅 ✓");
            }
            throw new Exception("未知的多仓操作：" + action);
        }

        private void applyMultiSourceBuild(TvMultiSourceStore store, ConfigLibrary lib, String msg)
                throws Exception {
            final TvMultiSourceStore.EffectiveBuild built =
                    store.buildEffectiveConfig(
                            lib,
                            a.prefs.getString(Prefs.PREFERRED_SITE, ""),
                            (cfg, st) -> SourceController.available(a, cfg, st));
            runOnUiSync(
                    () -> {
                        SourcePicker.invalidatePickerCache();
                        a.applyMultiSourceEffectiveBuild(built, false, 0, 0, msg);
                    });
            pushStatus.accept(msg);
        }

        @Override
        public JSONObject handleSitesAction(JSONObject body) throws Exception {
            String action = body.optString("action", "").trim();
            if ("select".equals(action)) {
                final String key = body.optString("key", "").trim();
                final AtomicBoolean ok = new AtomicBoolean(false);
                runOnUiSync(() -> ok.set(SourcePicker.selectSiteProgrammatic(a, key)));
                if (!ok.get()) throw new Exception("该线路暂不可用或不存在");
                pushStatus.accept("已切换当前片源");
                return okMsg("已切换当前片源 ✓");
            }
            if ("prefer".equals(action)) {
                final String key = body.optString("key", "").trim();
                final AtomicBoolean nowPref = new AtomicBoolean(false);
                runOnUiSync(
                        () -> nowPref.set(SourcePicker.togglePreferredSiteProgrammatic(a, key)));
                String msg = nowPref.get() ? "已设为默认偏好源" : "已取消默认偏好源";
                pushStatus.accept(msg);
                return okMsg(msg);
            }
            if ("move".equals(action)) {
                final String key = body.optString("key", "").trim();
                final String dir = body.optString("direction", "top").trim();
                final AtomicBoolean ok = new AtomicBoolean(false);
                runOnUiSync(() -> ok.set(SourcePicker.moveSiteProgrammatic(a, key, dir)));
                if (!ok.get()) throw new Exception("调整顺序失败");
                pushStatus.accept("已调整片源顺序");
                return okMsg("已更新片源顺序 ✓");
            }
            if ("edit".equals(action)) {
                final String key = body.optString("key", "").trim();
                final String name = body.optString("name", "").trim();
                final String group = body.optString("group", "").trim();
                final String api = body.optString("api", "").trim();
                final String playUrl = body.optString("playUrl", "").trim();
                final String ext = body.optString("ext", "");
                final boolean searchable = body.optBoolean("searchable", true);
                final AtomicBoolean ok = new AtomicBoolean(false);
                runOnUiSync(
                        () ->
                                ok.set(
                                        SourcePicker.editSiteProgrammatic(
                                                a,
                                                key,
                                                name,
                                                group,
                                                api,
                                                playUrl,
                                                ext,
                                                searchable)));
                if (!ok.get()) throw new Exception("线路名称与接口地址不能为空");
                pushStatus.accept("已修改线路「" + name + "」");
                return okMsg("已保存线路修改 ✓");
            }
            if ("delete".equals(action)) {
                JSONArray keysArr = body.optJSONArray("keys");
                final List<String> keys = new ArrayList<>();
                if (keysArr != null) {
                    for (int i = 0; i < keysArr.length(); i++) {
                        String k = keysArr.optString(i, "").trim();
                        if (!k.isEmpty()) keys.add(k);
                    }
                }
                final int[] removed = {0};
                runOnUiSync(() -> removed[0] = SourcePicker.removeSitesProgrammatic(a, keys));
                pushStatus.accept("已删除 " + removed[0] + " 条线路");
                return okMsg("已删除 " + removed[0] + " 条线路 ✓");
            }
            if ("restore".equals(action)) {
                final String id = body.optString("id", "").trim();
                final int[] restored = {0};
                runOnUiSync(() -> restored[0] = SourcePicker.restoreSitesProgrammatic(a, id));
                pushStatus.accept("已恢复 " + restored[0] + " 条线路");
                return okMsg("已恢复 " + restored[0] + " 条线路 ✓");
            }
            throw new Exception("未知的源管理操作：" + action);
        }

        @Override
        public JSONObject handleVerifyAction(JSONObject body) throws Exception {
            String action = body.optString("action", "start").trim();
            if ("cancel".equals(action)) {
                TvSourceHealthTools.cancelVerify();
                pushStatus.accept("已停止线路核验");
                return new JSONObject()
                        .put("ok", true)
                        .put("data", TvSourceHealthTools.snapshot().toJson());
            }
            TvSourceHealthTools.VerifySnapshot snap = TvSourceHealthTools.startVerify(a, null);
            pushStatus.accept("手机端已启动一键核验（共 " + snap.total + " 条）");
            return new JSONObject().put("ok", true).put("data", snap.toJson());
        }

        @Override
        public JSONObject getVerifyStatusJson() {
            return TvSourceHealthTools.snapshot().toJson();
        }

        @Override
        public JSONObject handleCleanAction(JSONObject body) throws Exception {
            String action = body.optString("action", "").trim();
            if ("failedSites".equals(action)) {
                final boolean includeEmpty = body.optBoolean("includeEmpty", false);
                final boolean includeUnsupported = body.optBoolean("includeUnsupported", true);
                final AtomicReference<TvSourceHealthTools.CleanResult> res =
                        new AtomicReference<>();
                runOnUiSync(
                        () ->
                                res.set(
                                        TvSourceHealthTools.cleanFailedSites(
                                                a, includeEmpty, includeUnsupported)));
                pushStatus.accept(res.get().message);
                return okMsg(res.get().message);
            }
            if ("caches".equals(action)) {
                String category = body.optString("category", TvCacheManager.CATEGORY_ALL);
                TvCacheManager.CleanOutcome res = TvCacheManager.cleanManual(a, category);
                pushStatus.accept(res.message);
                return okMsg(res.message);
            }
            if ("cachePolicy".equals(action)) {
                if (body.has("autoMode")) {
                    TvCacheManager.setAutoMode(
                            a, body.optInt("autoMode", TvCacheManager.DEFAULT_AUTO_MODE));
                }
                if (body.has("limitMb")) {
                    TvCacheManager.setCacheLimitMb(
                            a, body.optInt("limitMb", TvCacheManager.DEFAULT_LIMIT_MB));
                }
                String msg =
                        "已保存缓存策略："
                                + TvCacheManager.autoModeLabel(TvCacheManager.getAutoMode(a))
                                + " · 上限 "
                                + TvCacheManager.limitLabel(TvCacheManager.getCacheLimitMb(a));
                if (TvCacheManager.getCacheLimitMb(a) > 0) {
                    TvCacheManager.CleanOutcome trim = TvCacheManager.enforceLimitNow(a);
                    if (trim.freedBytes > 0L) {
                        msg = msg + "（" + trim.message + "）";
                    }
                }
                pushStatus.accept(msg);
                return okMsg(msg);
            }
            if ("searchHistory".equals(action)) {
                runOnUiSync(() -> a.prefs.edit().remove(Prefs.GLOBAL_SEARCH_HISTORY).apply());
                pushStatus.accept("已清空搜索记录");
                return okMsg("已清空全站搜索记录 ✓");
            }
            if ("resetSettings".equals(action)) {
                runOnUiSync(
                        () -> {
                            SharedPreferences.Editor ed = a.prefs.edit();
                            for (String key : Prefs.KEYS) ed.remove(key);
                            ed.remove(Prefs.TV_PLAYER_TOOLBAR_ORDER);
                            ed.remove(Prefs.TV_SETTINGS_LAST_CATEGORY);
                            ed.apply();
                            SettingsScreen.resetTvNavigationMemory();
                            TvNavConfig.reset(a);
                            a.reduced = false;
                            needsRecreate.set(true);
                        });
                pushStatus.accept("已恢复默认设置（关闭弹窗生效）");
                return okMsg("已恢复默认播放与外观设置 ✓");
            }
            throw new Exception("未知的清理操作：" + action);
        }

        @Override
        public JSONObject handleSettingsSave(final JSONObject body) throws Exception {
            final int prevUiScale = a.prefs.getInt(Prefs.UI_SCALE_PERCENT, 100);
            final AtomicBoolean closeEnginesNeeded = new AtomicBoolean(false);
            runOnUiSync(
                    () -> {
                        SharedPreferences.Editor ed = a.prefs.edit();
                        // Booleans
                        putBoolIfHas(
                                body,
                                ed,
                                "subscription_auto_update",
                                Prefs.SUBSCRIPTION_AUTO_UPDATE);
                        if (body.has("native_python_enabled")) {
                            ed.putBoolean(
                                    Prefs.NATIVE_PYTHON_ENABLED,
                                    body.optBoolean("native_python_enabled", true));
                            closeEnginesNeeded.set(true);
                        }
                        if (body.has("webview_js_fallback")) {
                            ed.putBoolean(
                                    Prefs.WEBVIEW_JS_FALLBACK,
                                    body.optBoolean("webview_js_fallback", true));
                            closeEnginesNeeded.set(true);
                        }
                        if (body.has("experimental_csp")) {
                            ed.putBoolean(
                                    Prefs.EXPERIMENTAL_CSP,
                                    body.optBoolean("experimental_csp", true));
                            closeEnginesNeeded.set(true);
                        }
                        if (body.has("only_allow_https_plugins")) {
                            ed.putBoolean(
                                    Prefs.ONLY_ALLOW_HTTPS_PLUGINS,
                                    body.optBoolean("only_allow_https_plugins", false));
                            closeEnginesNeeded.set(true);
                        }
                        putBoolIfHas(body, ed, "live_high_quality", Prefs.LIVE_HIGH_QUALITY);
                        putBoolIfHas(body, ed, "live_merge_sources", Prefs.LIVE_MERGE_SOURCES);
                        putBoolIfHas(body, ed, "auto_next", Prefs.AUTO_NEXT);
                        putBoolIfHas(body, ed, "tunneled_playback", Prefs.TUNNELED_PLAYBACK);
                        putBoolIfHas(body, ed, "hdr_tone_mapping", Prefs.HDR_TONE_MAPPING);
                        putBoolIfHas(body, ed, "anime4k_enabled", Prefs.ANIME4K_ENABLED);
                        putBoolIfHas(body, ed, "hls_proxy_enabled", Prefs.HLS_PROXY_ENABLED);
                        putBoolIfHas(body, ed, "hls_ad_strip", Prefs.HLS_AD_STRIP);
                        putBoolIfHas(body, ed, "software_audio", Prefs.SOFTWARE_AUDIO);
                        putBoolIfHas(body, ed, "prefer_aac", Prefs.PREFER_AAC);
                        putBoolIfHas(body, ed, "danmaku_default", Prefs.DANMAKU_DEFAULT);
                        putBoolIfHas(body, ed, "tv_focus_sound", Prefs.TV_FOCUS_SOUND);
                        putBoolIfHas(body, ed, "reduced_transparency", Prefs.REDUCED_TRANSPARENCY);
                        putBoolIfHas(body, ed, "startup_animation", Prefs.STARTUP_ANIMATION);
                        putBoolIfHas(body, ed, "reduced", Prefs.REDUCED);
                        putBoolIfHas(
                                body, ed, "tv_player_top_right_hud", Prefs.TV_PLAYER_TOP_RIGHT_HUD);
                        putBoolIfHas(body, ed, "webdav_auto", Prefs.WEBDAV_AUTO);
                        putBoolIfHas(body, ed, "webdav_sync_subs", Prefs.WEBDAV_SYNC_SUBS);

                        // Ints (clamped safely)
                        if (body.has("search_threads")) {
                            int v = Math.max(2, Math.min(6, body.optInt("search_threads", 6)));
                            ed.putInt(Prefs.SEARCH_THREADS, v);
                        }
                        if (body.has("search_timeout")) {
                            ed.putInt(
                                    Prefs.SEARCH_TIMEOUT,
                                    Prefs.clampSearchTimeoutSeconds(
                                            body.optInt("search_timeout", 20)));
                        }
                        putIntRange(body, ed, "aspect", Prefs.ASPECT, 0, 4, 0);
                        putIntRange(body, ed, "repeat_mode", Prefs.REPEAT_MODE, 0, 2, 0);
                        putIntRange(body, ed, "audio_effect", Prefs.AUDIO_EFFECT, 0, 3, 0);
                        putIntRange(body, ed, "loudness_boost", Prefs.LOUDNESS_BOOST, 0, 12, 0);
                        putIntRange(body, ed, "picture_effect", Prefs.PICTURE_EFFECT, 0, 3, 0);
                        putIntRange(body, ed, "player_engine", Prefs.PLAYER_ENGINE, 0, 3, 0);
                        putIntRange(body, ed, "decoder_mode", Prefs.DECODER_MODE, 0, 2, 0);
                        putIntRange(body, ed, "video_output", Prefs.VIDEO_OUTPUT, 0, 1, 0);
                        putIntRange(body, ed, "media_cache_mb", Prefs.MEDIA_CACHE_MB, 0, 1024, 256);
                        putIntRange(body, ed, "buffer_seconds", Prefs.BUFFER_SECONDS, 10, 90, 30);
                        if (body.has("subtitle_size")) {
                            ed.putInt(
                                    Prefs.SUBTITLE_SIZE,
                                    Prefs.clampSubtitleSize(body.optInt("subtitle_size", 45)));
                        }
                        if (body.has("subtitle_bottom")) {
                            ed.putInt(
                                    Prefs.SUBTITLE_BOTTOM,
                                    Prefs.clampSubtitleBottom(body.optInt("subtitle_bottom", 24)));
                        }
                        if (body.has("subtitle_style")) {
                            ed.putInt(
                                    Prefs.SUBTITLE_STYLE,
                                    Prefs.clampSubtitleStyle(body.optInt("subtitle_style", 0)));
                        }
                        putIntRange(
                                body,
                                ed,
                                "audio_track_preference",
                                Prefs.AUDIO_TRACK_PREFERENCE,
                                0,
                                2,
                                0);
                        if (body.has("tv_bg_mode")) {
                            ed.putInt(
                                    Prefs.TV_BG_MODE,
                                    Prefs.clampBgMode(body.optInt("tv_bg_mode", 0)));
                        }
                        if (body.has("tv_glow_preset")) {
                            ed.putInt(
                                    Prefs.TV_GLOW_PRESET,
                                    Prefs.clampGlowPreset(body.optInt("tv_glow_preset", 0)));
                        }
                        putIntRange(
                                body,
                                ed,
                                "tv_ambient_percent",
                                Prefs.TV_AMBIENT_PERCENT,
                                0,
                                100,
                                80);
                        putIntRange(body, ed, "tv_player_style", Prefs.TV_PLAYER_STYLE, 0, 1, 0);
                        if (body.has("ui_scale_percent")) {
                            int nextScale =
                                    TvLayoutPolicy.percent(body.optInt("ui_scale_percent", 100));
                            ed.putInt(Prefs.UI_SCALE_PERCENT, nextScale);
                            if (nextScale != prevUiScale) needsRecreate.set(true);
                        }
                        if (body.has("nav_scale_percent")) {
                            ed.putInt(
                                    Prefs.NAV_SCALE_PERCENT,
                                    Prefs.clampNavScale(body.optInt("nav_scale_percent", 100)));
                        }
                        putIntRange(body, ed, "home_columns", Prefs.HOME_COLUMNS, 5, 8, 5);
                        if (body.has("tv_glass_tier")) {
                            ed.putInt(
                                    Prefs.TV_GLASS_TIER,
                                    TvGlassTier.clampPref(body.optInt("tv_glass_tier", 0)));
                        }

                        // Strings
                        if (body.has("live_epg_url")) {
                            ed.putString(
                                    Prefs.LIVE_EPG_URL, body.optString("live_epg_url", "").trim());
                        }
                        if (body.has("live_udpxy_url")) {
                            ed.putString(
                                    Prefs.LIVE_UDPXY_URL,
                                    body.optString("live_udpxy_url", "").trim());
                        }
                        if (body.has("webdav_url")) {
                            ed.putString(Prefs.WEBDAV_URL, body.optString("webdav_url", "").trim());
                        }
                        if (body.has("webdav_user")) {
                            ed.putString(
                                    Prefs.WEBDAV_USER, body.optString("webdav_user", "").trim());
                        }
                        if (body.has("webdav_pass")) {
                            String pw = body.optString("webdav_pass", "");
                            if (!pw.isEmpty()) ed.putString(Prefs.WEBDAV_PASS, pw);
                        }
                        ed.apply();

                        // Dedicated stores: PlayerHudPrefs, TMDB, Danmu, UpdateManager
                        if (body.has("player_skip_countdown")) {
                            PlayerHudPrefs.setSkipCountdownEnabled(
                                    a, body.optBoolean("player_skip_countdown", true));
                        }
                        if (body.has("player_slim_progress")) {
                            PlayerHudPrefs.setSlimProgressEnabled(
                                    a, body.optBoolean("player_slim_progress", true));
                        }
                        if (body.has("player_start_spec_hud")) {
                            PlayerHudPrefs.setStartSpecHudEnabled(
                                    a, body.optBoolean("player_start_spec_hud", true));
                        }
                        if (body.has("tmdb_api_key")
                                || body.has("tmdb_api_proxy")
                                || body.has("tmdb_image_proxy")) {
                            TvTmdbArtworkClient.saveConfig(
                                    a,
                                    body.has("tmdb_api_key")
                                            ? body.optString("tmdb_api_key", "")
                                            : TvTmdbArtworkClient.getApiKey(a),
                                    body.has("tmdb_api_proxy")
                                            ? body.optString("tmdb_api_proxy", "")
                                            : TvTmdbArtworkClient.getApiProxy(a),
                                    body.has("tmdb_image_proxy")
                                            ? body.optString("tmdb_image_proxy", "")
                                            : TvTmdbArtworkClient.getImageProxy(a));
                        }
                        if (body.has("danmu_enabled")
                                || body.has("danmu_server_urls")
                                || body.has("danmu_display_area")
                                || body.has("danmu_font_size")
                                || body.has("danmu_opacity")
                                || body.has("danmu_max_rows")
                                || body.has("danmu_show_scroll")
                                || body.has("danmu_show_top")
                                || body.has("danmu_show_bottom")) {
                            DanmuSettingsPanel.DanmuConfig curDm =
                                    DanmuSettingsPanel.loadConfig(a, true);
                            DanmuSettingsPanel.DanmuConfig.Builder b = curDm.toBuilder();
                            if (body.has("danmu_enabled"))
                                b.enabled = body.optBoolean("danmu_enabled", b.enabled);
                            if (body.has("danmu_server_urls"))
                                b.serverUrls = body.optString("danmu_server_urls", "").trim();
                            if (body.has("danmu_display_area")) {
                                try {
                                    b.displayArea =
                                            Float.parseFloat(
                                                    body.optString(
                                                            "danmu_display_area",
                                                            String.valueOf(b.displayArea)));
                                } catch (NumberFormatException ignored) {
                                }
                            }
                            if (body.has("danmu_font_size"))
                                b.fontSizeSp =
                                        (float) body.optDouble("danmu_font_size", b.fontSizeSp);
                            if (body.has("danmu_opacity")) {
                                try {
                                    b.opacity =
                                            Float.parseFloat(
                                                    body.optString(
                                                            "danmu_opacity",
                                                            String.valueOf(b.opacity)));
                                } catch (NumberFormatException ignored) {
                                }
                            }
                            if (body.has("danmu_max_rows"))
                                b.maxRows = body.optInt("danmu_max_rows", b.maxRows);
                            if (body.has("danmu_show_scroll"))
                                b.showScroll = body.optBoolean("danmu_show_scroll", b.showScroll);
                            if (body.has("danmu_show_top"))
                                b.showTop = body.optBoolean("danmu_show_top", b.showTop);
                            if (body.has("danmu_show_bottom"))
                                b.showBottom = body.optBoolean("danmu_show_bottom", b.showBottom);
                            DanmuSettingsPanel.saveConfig(a, b.build());
                        }
                        if (body.has("cache_auto_mode")) {
                            TvCacheManager.setAutoMode(
                                    a,
                                    body.optInt(
                                            "cache_auto_mode", TvCacheManager.DEFAULT_AUTO_MODE));
                        }
                        if (body.has("cache_limit_mb")) {
                            TvCacheManager.setCacheLimitMb(
                                    a,
                                    body.optInt("cache_limit_mb", TvCacheManager.DEFAULT_LIMIT_MB));
                        }
                        if (body.has("update_mode")) {
                            String m = body.optString("update_mode", "notify").trim();
                            if ("notify".equals(m) || "download".equals(m) || "off".equals(m)) {
                                UpdateManager.get(a).setMode(m);
                            }
                        }

                        a.reduced = a.prefs.getBoolean(Prefs.REDUCED, false);
                        if (a.root != null) {
                            com.pilipala.glass.GlassworkSurface.invalidateBackdrop(a.root);
                        }
                        if (closeEnginesNeeded.get()) {
                            a.closeEngines();
                        }
                    });
            if (body.has("cache_limit_mb") && TvCacheManager.getCacheLimitMb(a) > 0) {
                TvCacheManager.enforceLimitNow(a);
            }
            String msg = needsRecreate.get() ? "全部设置已保存（界面大小将在关闭弹窗后重新载入生效）" : "全部电视设置已实时保存 ✓";
            pushStatus.accept("已同步全部电视设置");
            return okMsg(msg);
        }

        private static void putBoolIfHas(
                JSONObject body, SharedPreferences.Editor ed, String jsonKey, String prefKey) {
            if (body.has(jsonKey)) {
                ed.putBoolean(prefKey, body.optBoolean(jsonKey, false));
            }
        }

        private static void putIntRange(
                JSONObject body,
                SharedPreferences.Editor ed,
                String jsonKey,
                String prefKey,
                int min,
                int max,
                int def) {
            if (body.has(jsonKey)) {
                int v = Math.max(min, Math.min(max, body.optInt(jsonKey, def)));
                ed.putInt(prefKey, v);
            }
        }

        @Override
        public JSONObject handleTmdbTest(JSONObject body) throws Exception {
            String key = body.optString("apiKey", "").trim();
            String proxy = body.optString("apiProxy", "").trim();
            boolean connected = TvTmdbArtworkClient.testConnectivity(key, proxy);
            return new JSONObject()
                    .put("ok", true)
                    .put("connected", connected)
                    .put("detail", TvTmdbArtworkClient.getLastProbeError());
        }
    }
}
