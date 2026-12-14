package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Color;
import android.graphics.Typeface;
import android.view.*;
import android.widget.*;

/** The source chooser stays above the current screen and never creates a second navigation page. */
final class SourcePicker {
    static final String DEFAULT_GROUP = "默认分组";

    private static String profile(String origin) {
        return "source-picker:" + (origin == null ? "" : origin);
    }

    private static String profile(String origin, String raw) {
        if (origin != null && !origin.trim().isEmpty()) {
            return profile(origin.trim());
        }
        if (raw != null && !raw.isEmpty()) {
            return "source-picker:local:" + NetdiskStore.sha256Hex("local:" + raw).substring(0, 16);
        }
        return profile("");
    }

    static String siteGroup(Cms.Site site) {
        if (site == null || site.group == null || site.group.trim().isEmpty()) {
            return DEFAULT_GROUP;
        }
        return site.group.trim();
    }

    static void applySiteOverride(Cms.Site site, org.json.JSONObject ov) {
        if (site == null || ov == null) return;
        if (ov.has("name")) {
            String n = ov.optString("name", "").trim();
            if (!n.isEmpty()) site.name = n;
        }
        if (ov.has("group")) {
            String g = ov.optString("group", "").trim();
            if (!g.isEmpty()) site.group = g;
        }
        if (ov.has("api")) {
            String nextApi = ov.optString("api", "").trim();
            if (!nextApi.isEmpty()) {
                site.api = nextApi;
                String lower = nextApi.toLowerCase(java.util.Locale.ROOT);
                if ((lower.startsWith("http://") || lower.startsWith("https://"))
                        && !lower.endsWith(".js")
                        && !lower.endsWith(".mjs")
                        && !lower.endsWith(".py")
                        && !lower.endsWith(".jar")
                        && site.type != 0
                        && site.type != 1
                        && site.type != 4) {
                    site.type = lower.contains("xml") ? 0 : 1;
                }
            }
        }
        if (ov.has("playUrl")) {
            site.playUrl = ov.optString("playUrl", "").trim();
            site.requiresParser = !site.playUrl.isEmpty();
        }
        if (ov.has("ext")) {
            String extStr = ov.optString("ext", "");
            String trimmed = extStr.trim();
            if (trimmed.startsWith("{") && trimmed.endsWith("}")) {
                try {
                    site.ext = new org.json.JSONObject(trimmed);
                } catch (org.json.JSONException ignored) {
                    site.ext = extStr;
                }
            } else {
                site.ext = extStr;
            }
            site.extTooLarge = extStr.length() > Cms.Site.MAX_EXT_SIZE;
        }
        if (ov.has("searchable")) {
            site.searchable = ov.optBoolean("searchable", site.searchable);
        }
    }

    static void applyEditsToConfig(Cms.Config config, org.json.JSONObject saved) {
        if (config == null || saved == null) return;
        org.json.JSONObject overrides = saved.optJSONObject("overrides");
        org.json.JSONArray order = saved.optJSONArray("order"),
                removed = saved.optJSONArray("removed");
        java.util.Map<String, Cms.Site> byKey = new java.util.LinkedHashMap<>();
        for (Cms.Site site : config.sites) {
            String id = site.siteId();
            if (overrides != null) {
                org.json.JSONObject ov = overrides.optJSONObject(id);
                if (ov == null && !id.equals(site.key)) ov = overrides.optJSONObject(site.key);
                if (ov != null) applySiteOverride(site, ov);
            }
            byKey.put(id, site);
        }
        if (removed != null) {
            for (int i = 0; i < removed.length(); i++) {
                byKey.remove(removed.optString(i));
            }
        }
        config.sites.clear();
        if (order != null) {
            for (int i = 0; i < order.length(); i++) {
                Cms.Site site = byKey.remove(order.optString(i));
                if (site != null) config.sites.add(site);
            }
        }
        config.sites.addAll(byKey.values());
    }

    static void applyEdits(MainActivity a, Cms.Config config, String origin) {
        String legacyProfile = profile(origin);
        if (!config.origin.isEmpty()) origin = config.origin;
        String currentProfile = profile(origin, config.raw);
        if (!currentProfile.equals(legacyProfile)
                && !a.prefs.contains(currentProfile)
                && a.prefs.contains(legacyProfile)) {
            String old = a.prefs.getString(legacyProfile, "{}");
            a.prefs.edit().putString(currentProfile, old).remove(legacyProfile).apply();
        }
        try {
            org.json.JSONObject saved =
                    new org.json.JSONObject(a.prefs.getString(currentProfile, "{}"));
            applyEditsToConfig(config, saved);
        } catch (org.json.JSONException ignored) {
            /* Keep the imported order. */
        }
    }

    private static String activeProfileKey(MainActivity a, Cms.Config config) {
        String origin =
                (config != null && !config.origin.isEmpty()) ? config.origin : a.configOrigin;
        return profile(origin, config != null ? config.raw : "");
    }

    private static org.json.JSONObject loadSavedProfile(MainActivity a, Cms.Config config) {
        try {
            return new org.json.JSONObject(a.prefs.getString(activeProfileKey(a, config), "{}"));
        } catch (org.json.JSONException ignored) {
            return new org.json.JSONObject();
        }
    }

    private static boolean hasSiteOverride(MainActivity a, Cms.Config config, Cms.Site site) {
        org.json.JSONObject overrides = loadSavedProfile(a, config).optJSONObject("overrides");
        return overrides != null && (overrides.has(site.siteId()) || overrides.has(site.key));
    }

    private static java.util.List<String> collectGroups(Cms.Config config, boolean includePresets) {
        java.util.List<String> groups = new java.util.ArrayList<>();
        groups.add(DEFAULT_GROUP);
        if (config != null) {
            for (Cms.Site s : config.sites) {
                String g = siteGroup(s);
                if (!groups.contains(g)) groups.add(g);
            }
        }
        if (includePresets) {
            for (String preset : new String[] {"常用秒播", "4K网盘", "备用线路"}) {
                if (!groups.contains(preset)) groups.add(preset);
            }
        }
        return groups;
    }

    private static void reloadAndReopen(MainActivity a, Cms.Config config, String reopenGroup) {
        String origin =
                (config != null && !config.origin.isEmpty()) ? config.origin : a.configOrigin;
        if (config != null && config.raw != null && !config.raw.isEmpty()) {
            try {
                Cms.Config fresh = Cms.parseConfig(config.raw, origin);
                applyEdits(a, fresh, origin);
                a.closeEngines();
                a.config = fresh;
                ensureValidSelectedSite(a, fresh);
                a.back.clear();
                a.open(new MainActivity.Screen(a::home), false);
                if (reopenGroup != null) show(a, reopenGroup);
                return;
            } catch (Exception ignored) {
            }
        }
        a.closeEngines();
        if (a.config != null) ensureValidSelectedSite(a, a.config);
        a.back.clear();
        a.open(new MainActivity.Screen(a::home), false);
        if (reopenGroup != null) show(a, reopenGroup);
    }

    private static void ensureValidSelectedSite(MainActivity a, Cms.Config cfg) {
        String sel = a.prefs.getString(Prefs.SELECTED_SITE, "");
        for (Cms.Site s : cfg.sites) {
            if (s.key.equals(sel) && a.available(s)) return;
        }
        android.content.SharedPreferences.Editor ed = a.prefs.edit().remove(Prefs.SELECTED_SITE);
        for (Cms.Site s : cfg.sites) {
            if (a.available(s)) {
                ed.putString(Prefs.SELECTED_SITE, s.key);
                break;
            }
        }
        ed.apply();
    }

    static void manage(MainActivity a) {
        if (!a.isTvDevice()) {
            showMobileBatchManageSheet(a, null);
            return;
        }
        Cms.Config config = a.config;
        if (config == null) {
            a.notice("暂无可管理的线路");
            return;
        }
        org.json.JSONObject saved = loadSavedProfile(a, config);
        org.json.JSONArray removedArr = saved.optJSONArray("removed");
        final int removedCount = removedArr != null ? removedArr.length() : 0;
        if (config.sites.isEmpty() && removedCount == 0) {
            a.notice("暂无可管理的线路");
            return;
        }
        java.util.List<String> labels = new java.util.ArrayList<>();
        final int actionBatchGroup = config.sites.isEmpty() ? -1 : labels.size();
        if (!config.sites.isEmpty()) labels.add("▸ 批量移动线路到分组…");
        final int actionBatchDelete = config.sites.isEmpty() ? -1 : labels.size();
        if (!config.sites.isEmpty()) labels.add("▸ 批量删除多条线路…");
        final int actionRestore = removedCount > 0 ? labels.size() : -1;
        if (removedCount > 0) labels.add("↺ 恢复已删除的线路（" + removedCount + " 条）");
        final int headerCount = labels.size();
        for (int i = 0; i < config.sites.size(); i++) {
            Cms.Site s = config.sites.get(i);
            labels.add("[" + siteGroup(s) + "] " + s.name);
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("管理线路")
                .setItems(
                        labels.toArray(new String[0]),
                        (d, index) -> {
                            if (index == actionBatchGroup) {
                                showBatchGroupDialog(a, config);
                            } else if (index == actionBatchDelete) {
                                showBatchDeleteDialog(a, config);
                            } else if (index == actionRestore) {
                                showRestoreRemovedDialog(a, config);
                            } else if (index >= headerCount) {
                                Cms.Site site = config.sites.get(index - headerCount);
                                showSiteActionMenu(a, config, site, null);
                            }
                        })
                .setNegativeButton("返回", (d, w) -> show(a))
                .show();
    }

    static void showSiteActionMenu(
            MainActivity a, Cms.Config config, Cms.Site site, String returnGroup) {
        if (a.config != config) return;
        if (!a.isTvDevice()) {
            showAnchoredSiteBubble(a, config, site, null, null);
            return;
        }
        int index = config.sites.indexOf(site);
        boolean avail = a.available(site);
        boolean isPref = avail && SourcePreferences.isPreferred(a, site);
        boolean overridden = hasSiteOverride(a, config, site);
        java.util.List<String> items = new java.util.ArrayList<>();
        java.util.List<String> codes = new java.util.ArrayList<>();
        items.add("修改分组（当前：" + siteGroup(site) + "）");
        codes.add("group");
        items.add("编辑线路信息");
        codes.add("edit");
        if (avail) {
            items.add(isPref ? "取消默认偏好源" : "设为默认偏好源");
            codes.add("pref");
        }
        if (overridden) {
            items.add("恢复原始配置");
            codes.add("reset");
        }
        if (index >= 0) {
            items.add("移到首位");
            codes.add("top");
            items.add("上移");
            codes.add("up");
            items.add("下移");
            codes.add("down");
        }
        items.add("删除这条线路");
        codes.add("delete");

        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle(site.name)
                .setItems(
                        items.toArray(new String[0]),
                        (action, choice) -> {
                            String code = codes.get(choice);
                            if ("group".equals(code)) {
                                showGroupPickerDialog(
                                        a,
                                        config,
                                        java.util.Collections.singletonList(site),
                                        returnGroup);
                            } else if ("edit".equals(code)) {
                                showEditSiteDialog(a, config, site, returnGroup);
                            } else if ("pref".equals(code)) {
                                a.prefs
                                        .edit()
                                        .putString(
                                                Prefs.PREFERRED_SITE,
                                                isPref ? "" : SourcePreferences.identity(site))
                                        .apply();
                                a.toast(isPref ? "已取消默认偏好源" : "已设为默认偏好源");
                                if (returnGroup != null) show(a, returnGroup);
                                else manage(a);
                            } else if ("reset".equals(code)) {
                                clearSiteOverride(a, config, site, returnGroup);
                            } else if ("top".equals(code)) {
                                edit(a, config, site, 0, returnGroup);
                            } else if ("up".equals(code)) {
                                edit(a, config, site, Math.max(0, index - 1), returnGroup);
                            } else if ("down".equals(code)) {
                                edit(
                                        a,
                                        config,
                                        site,
                                        Math.min(config.sites.size() - 1, index + 1),
                                        returnGroup);
                            } else if ("delete".equals(code)) {
                                new AppDialog.Builder(a)
                                        .wrapChoices()
                                        .setTitle("删除「" + site.name + "」？")
                                        .setMessage("删除后该线路不会在刷新订阅时重现；可在「管理线路 → 恢复已删除的线路」中找回。")
                                        .setNegativeButton(
                                                "取消",
                                                (c, w) -> {
                                                    if (returnGroup != null) show(a, returnGroup);
                                                    else manage(a);
                                                })
                                        .setPositiveButton(
                                                "删除",
                                                (ok, which) ->
                                                        edit(a, config, site, -1, returnGroup))
                                        .show();
                            }
                        })
                .setNegativeButton(
                        "返回",
                        (d, w) -> {
                            if (returnGroup != null) show(a, returnGroup);
                            else manage(a);
                        })
                .show();
    }

    private static void showGroupPickerDialog(
            MainActivity a,
            Cms.Config config,
            java.util.List<Cms.Site> targetSites,
            String returnGroup) {
        if (targetSites == null || targetSites.isEmpty()) return;
        java.util.List<String> groups = collectGroups(config, true);
        String[] labels = new String[groups.size() + 1];
        for (int i = 0; i < groups.size(); i++) labels[i] = groups.get(i);
        labels[groups.size()] = "+ 新建自定义分组…";
        String title =
                targetSites.size() == 1
                        ? "修改分组 · " + targetSites.get(0).name
                        : "批量移动 " + targetSites.size() + " 条线路到分组";
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle(title)
                .setItems(
                        labels,
                        (d, idx) -> {
                            if (idx < groups.size()) {
                                saveBatchGroupOverride(
                                        a, config, targetSites, groups.get(idx), returnGroup);
                            } else {
                                showCustomGroupInputDialog(a, config, targetSites, returnGroup);
                            }
                        })
                .setNegativeButton(
                        "取消",
                        (d, w) -> {
                            if (returnGroup != null) show(a, returnGroup);
                            else manage(a);
                        })
                .show();
    }

    private static void showCustomGroupInputDialog(
            MainActivity a,
            Cms.Config config,
            java.util.List<Cms.Site> targetSites,
            String returnGroup) {
        LinearLayout box = a.vertical();
        box.setPadding(a.dp(18), a.dp(10), a.dp(18), a.dp(6));
        EditText input = new EditText(a);
        input.setSingleLine(true);
        input.setHint("输入新分组名称（如：主力秒播）");
        input.setTextColor(Color.WHITE);
        input.setHintTextColor(0xff8e8e93);
        input.setBackground(a.bg(0x33ffffff, 10));
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        box.addView(TvQrInputHelper.wrap(a, input, "新分组名称"), new LinearLayout.LayoutParams(-1, -2));
        new AppDialog.Builder(a)
                .setTitle("新建分组")
                .setView(box)
                .setNegativeButton(
                        "取消", (d, w) -> showGroupPickerDialog(a, config, targetSites, returnGroup))
                .setPositiveButton(
                        "确定",
                        (d, w) -> {
                            String g = input.getText().toString().trim();
                            if (g.isEmpty()) {
                                a.notice("分组名称不能为空");
                                return;
                            }
                            saveBatchGroupOverride(a, config, targetSites, g, returnGroup);
                        })
                .show();
    }

    private static void saveBatchGroupOverride(
            MainActivity a,
            Cms.Config config,
            java.util.List<Cms.Site> targetSites,
            String newGroup,
            String returnGroup) {
        if (a.config != config) return;
        String clean = newGroup == null ? "" : newGroup.trim();
        if (clean.isEmpty()) return;
        try {
            String key = activeProfileKey(a, config);
            org.json.JSONObject saved = loadSavedProfile(a, config);
            org.json.JSONObject overrides = saved.optJSONObject("overrides");
            if (overrides == null) overrides = new org.json.JSONObject();
            for (Cms.Site s : targetSites) {
                String id = s.siteId();
                org.json.JSONObject ov = overrides.optJSONObject(id);
                if (ov == null) ov = new org.json.JSONObject();
                ov.put("group", clean);
                overrides.put(id, ov);
                s.group = clean;
            }
            saved.put("overrides", overrides);
            a.prefs.edit().putString(key, saved.toString()).apply();
            a.toast("已移至分组：" + clean);
            if (returnGroup != null) show(a, clean);
            else manage(a);
        } catch (org.json.JSONException e) {
            a.notice("分组未能保存");
        }
    }

    private static void clearSiteOverride(
            MainActivity a, Cms.Config config, Cms.Site site, String returnGroup) {
        if (a.config != config) return;
        String key = activeProfileKey(a, config);
        org.json.JSONObject saved = loadSavedProfile(a, config);
        org.json.JSONObject overrides = saved.optJSONObject("overrides");
        if (overrides != null) {
            overrides.remove(site.siteId());
            overrides.remove(site.key);
        }
        a.prefs.edit().putString(key, saved.toString()).apply();
        a.toast("已恢复原始线路配置");
        reloadAndReopen(a, config, returnGroup != null ? returnGroup : "全部");
    }

    private static void showEditSiteDialog(
            MainActivity a, Cms.Config config, Cms.Site site, String returnGroup) {
        if (a.config != config) return;
        ScrollView scroll = new TvScrollView(a);
        LinearLayout form = a.vertical();
        form.setPadding(a.dp(18), a.dp(8), a.dp(18), a.dp(8));
        scroll.addView(form);

        EditText nameInput = addLabeledInput(a, form, "线路名称", site.name, "输入线路显示名称");
        EditText groupInput = addLabeledInput(a, form, "所属分组", siteGroup(site), DEFAULT_GROUP);
        HorizontalScrollView grpScroll = new HorizontalScrollView(a);
        grpScroll.setHorizontalScrollBarEnabled(false);
        LinearLayout grpRow = a.row();
        grpScroll.addView(grpRow);
        for (String g : collectGroups(config, true)) {
            Button chip =
                    a.button(
                            g,
                            null,
                            () -> {
                                groupInput.setText(g);
                                groupInput.setSelection(g.length());
                            });
            chip.setTextSize(11.5f);
            chip.setPadding(a.dp(10), a.dp(2), a.dp(10), a.dp(2));
            chip.setMinHeight(a.dp(28));
            chip.setMinimumHeight(a.dp(28));
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-2, a.dp(28));
            clp.setMargins(0, a.dp(4), a.dp(6), a.dp(4));
            grpRow.addView(chip, clp);
        }
        form.addView(grpScroll, new LinearLayout.LayoutParams(-1, -2));

        EditText apiInput =
                addLabeledInput(a, form, "接口地址 / Spider API", site.api, "https://… 或 csp_…");
        EditText playUrlInput =
                addLabeledInput(
                        a,
                        form,
                        "解析地址 PlayUrl（可选）",
                        site.playUrl == null ? "" : site.playUrl,
                        "留空使用直连或全局解析");
        String extInitial = site.ext == null ? "" : String.valueOf(site.ext);
        EditText extInput =
                addLabeledInput(a, form, "扩展参数 Ext（可选）", extInitial, "自定义扩展参数或规则地址", true);

        final boolean[] searchableVal = {site.searchable};
        if (a.isTvDevice()) {
            CheckBox searchableCheck = new CheckBox(a);
            searchableCheck.setText("允许参与全站聚合搜索");
            searchableCheck.setTextColor(Color.WHITE);
            searchableCheck.setChecked(site.searchable);
            searchableCheck.setOnCheckedChangeListener((b, c) -> searchableVal[0] = c);
            LinearLayout.LayoutParams chkLp = new LinearLayout.LayoutParams(-1, -2);
            chkLp.topMargin = a.dp(8);
            form.addView(searchableCheck, chkLp);
        } else {
            LinearLayout swRow = a.row();
            swRow.setGravity(Gravity.CENTER_VERTICAL);
            swRow.setPadding(a.dp(4), a.dp(10), a.dp(4), a.dp(10));
            TextView swLabel = a.text("允许参与全站聚合搜索", 14f, Color.WHITE);
            swRow.addView(swLabel, new LinearLayout.LayoutParams(0, -2, 1f));
            final UiWidgets.IosSwitchView iosSw = new UiWidgets.IosSwitchView(a, searchableVal[0]);
            iosSw.setForceDarkSurface(true);
            swRow.addView(iosSw, new LinearLayout.LayoutParams(a.dp(48), a.dp(28)));
            swRow.setOnClickListener(
                    v -> {
                        searchableVal[0] = !searchableVal[0];
                        iosSw.setChecked(searchableVal[0], !MobileMotion.isReduced(a));
                    });
            LinearLayout.LayoutParams chkLp = new LinearLayout.LayoutParams(-1, -2);
            chkLp.topMargin = a.dp(8);
            form.addView(swRow, chkLp);
        }

        AppDialog.Builder builder =
                new AppDialog.Builder(a)
                        .setTitle("编辑线路 · " + site.name)
                        .setView(scroll)
                        .setNegativeButton(
                                "取消",
                                (d, w) -> {
                                    if (returnGroup != null) show(a, returnGroup);
                                    else manage(a);
                                })
                        .setPositiveButton(
                                "保存修改",
                                (d, w) -> {
                                    String newName = nameInput.getText().toString().trim();
                                    String newGroup = groupInput.getText().toString().trim();
                                    if (newGroup.isEmpty()) newGroup = DEFAULT_GROUP;
                                    String newApi = apiInput.getText().toString().trim();
                                    String newPlayUrl = playUrlInput.getText().toString().trim();
                                    String newExt = extInput.getText().toString();
                                    boolean newSearchable = searchableVal[0];
                                    if (newName.isEmpty() || newApi.isEmpty()) {
                                        a.notice("线路名称与接口地址不能为空");
                                        return;
                                    }
                                    try {
                                        String key = activeProfileKey(a, config);
                                        org.json.JSONObject saved = loadSavedProfile(a, config);
                                        org.json.JSONObject overrides =
                                                saved.optJSONObject("overrides");
                                        if (overrides == null)
                                            overrides = new org.json.JSONObject();
                                        org.json.JSONObject ov = new org.json.JSONObject();
                                        ov.put("name", newName);
                                        ov.put("group", newGroup);
                                        ov.put("api", newApi);
                                        ov.put("playUrl", newPlayUrl);
                                        ov.put("ext", newExt);
                                        ov.put("searchable", newSearchable);
                                        overrides.put(site.siteId(), ov);
                                        saved.put("overrides", overrides);
                                        a.prefs.edit().putString(key, saved.toString()).apply();
                                        applySiteOverride(site, ov);
                                        synchronized (a) {
                                            SourceEngine old = a.engines.remove(site.key);
                                            if (old != null) {
                                                a.worker.execute(
                                                        () -> {
                                                            try {
                                                                old.close();
                                                            } catch (Exception ignored) {
                                                            }
                                                        });
                                            }
                                        }
                                        a.toast("已保存线路修改");
                                        reloadAndReopen(
                                                a,
                                                config,
                                                returnGroup != null ? returnGroup : null);
                                        if (returnGroup == null) manage(a);
                                    } catch (org.json.JSONException e) {
                                        a.notice("无法保存线路修改");
                                    }
                                });
        if (hasSiteOverride(a, config, site)) {
            builder.setNeutralButton(
                    "恢复原始", (d, w) -> clearSiteOverride(a, config, site, returnGroup));
        }
        builder.show();
    }

    private static EditText addLabeledInput(
            MainActivity a, LinearLayout parent, String label, String value, String hint) {
        return addLabeledInput(a, parent, label, value, hint, false);
    }

    private static EditText addLabeledInput(
            MainActivity a,
            LinearLayout parent,
            String label,
            String value,
            String hint,
            boolean multiline) {
        TextView tv = a.text(label, 12, MainActivity.MUTED);
        tv.setPadding(0, a.dp(8), 0, a.dp(4));
        parent.addView(tv);
        EditText input = new EditText(a);
        if (multiline) {
            input.setSingleLine(false);
            input.setMaxLines(3);
        } else {
            input.setSingleLine(true);
        }
        input.setText(value == null ? "" : value);
        input.setHint(hint);
        input.setTextColor(Color.WHITE);
        input.setHintTextColor(0xff8e8e93);
        input.setTextSize(13.5f);
        input.setBackground(a.bg(0x2effffff, 10));
        input.setPadding(a.dp(12), a.dp(8), a.dp(12), a.dp(8));
        parent.addView(
                TvQrInputHelper.wrap(a, input, label, multiline, false, false, null),
                new LinearLayout.LayoutParams(-1, -2));
        return input;
    }

    private static View buildMultiSelectListView(
            MainActivity a, String[] labels, boolean[] checked) {
        LinearLayout listBox = a.vertical();
        Button[] rowButtons = new Button[labels.length];
        LinearLayout quickOps = new LinearLayout(a);
        quickOps.setOrientation(LinearLayout.HORIZONTAL);
        Button selectAll =
                a.button(
                        "全选",
                        "batch-select-all",
                        () -> {
                            for (int i = 0; i < checked.length; i++) {
                                checked[i] = true;
                                if (rowButtons[i] != null) {
                                    rowButtons[i].setText("☑  " + labels[i]);
                                }
                            }
                        });
        Button clearAll =
                a.button(
                        "清空",
                        "batch-clear-all",
                        () -> {
                            for (int i = 0; i < checked.length; i++) {
                                checked[i] = false;
                                if (rowButtons[i] != null) {
                                    rowButtons[i].setText("☐  " + labels[i]);
                                }
                            }
                        });
        LinearLayout.LayoutParams qlp1 = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        qlp1.rightMargin = a.dp(8);
        quickOps.addView(selectAll, qlp1);
        quickOps.addView(clearAll, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
        listBox.addView(quickOps, new LinearLayout.LayoutParams(-1, -2));
        a.gap(listBox, 8);
        for (int i = 0; i < labels.length; i++) {
            final int idx = i;
            final Button itemBtn =
                    a.button(
                            (checked[idx] ? "☑  " : "☐  ") + labels[idx],
                            "batch-option:" + idx,
                            null);
            itemBtn.setOnClickListener(
                    v -> {
                        checked[idx] = !checked[idx];
                        itemBtn.setText((checked[idx] ? "☑  " : "☐  ") + labels[idx]);
                    });
            itemBtn.setGravity(Gravity.CENTER_VERTICAL | Gravity.START);
            itemBtn.setPadding(a.dp(14), a.dp(8), a.dp(14), a.dp(8));
            itemBtn.setTextSize(14f);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(44));
            lp.bottomMargin = a.dp(6);
            rowButtons[idx] = itemBtn;
            listBox.addView(itemBtn, lp);
        }
        return listBox;
    }

    private static void showBatchGroupDialog(MainActivity a, Cms.Config config) {
        showBatchGroupDialog(a, config, null);
    }

    private static void showBatchGroupDialog(
            MainActivity a, Cms.Config config, String returnGroup) {
        if (config.sites.isEmpty()) return;
        String[] labels = new String[config.sites.size()];
        final boolean[] checked = new boolean[config.sites.size()];
        for (int i = 0; i < config.sites.size(); i++) {
            Cms.Site s = config.sites.get(i);
            labels[i] = "[" + siteGroup(s) + "] " + s.name;
        }
        new AppDialog.Builder(a)
                .setTitle("勾选要分组的线路")
                .setView(buildMultiSelectListView(a, labels, checked))
                .setNegativeButton(
                        "取消",
                        (d, w) -> {
                            if (returnGroup != null) show(a, returnGroup);
                            else manage(a);
                        })
                .setPositiveButton(
                        "选择分组",
                        (d, w) -> {
                            java.util.List<Cms.Site> chosen = new java.util.ArrayList<>();
                            for (int i = 0; i < checked.length; i++) {
                                if (checked[i]) chosen.add(config.sites.get(i));
                            }
                            if (chosen.isEmpty()) {
                                a.notice("请至少勾选一条线路");
                                return;
                            }
                            showGroupPickerDialog(a, config, chosen, returnGroup);
                        })
                .show();
    }

    private static void showBatchDeleteDialog(MainActivity a, Cms.Config config) {
        if (config.sites.isEmpty()) return;
        String[] labels = new String[config.sites.size()];
        final boolean[] checked = new boolean[config.sites.size()];
        for (int i = 0; i < config.sites.size(); i++) {
            Cms.Site s = config.sites.get(i);
            labels[i] = "[" + siteGroup(s) + "] " + s.name;
        }
        new AppDialog.Builder(a)
                .setTitle("勾选要删除的线路")
                .setView(buildMultiSelectListView(a, labels, checked))
                .setNegativeButton("取消", (d, w) -> manage(a))
                .setPositiveButton(
                        "删除所选",
                        (d, w) -> {
                            java.util.List<Cms.Site> chosen = new java.util.ArrayList<>();
                            for (int i = 0; i < checked.length; i++) {
                                if (checked[i]) chosen.add(config.sites.get(i));
                            }
                            if (chosen.isEmpty()) {
                                a.notice("请至少勾选一条线路");
                                return;
                            }
                            removeSitesBatch(a, config, chosen);
                        })
                .show();
    }

    private static void removeSitesBatch(
            MainActivity a, Cms.Config config, java.util.List<Cms.Site> toRemove) {
        if (a.config != config || toRemove.isEmpty()) return;
        try {
            String key = activeProfileKey(a, config);
            org.json.JSONObject saved = loadSavedProfile(a, config);
            org.json.JSONArray hidden = saved.optJSONArray("removed");
            if (hidden == null) hidden = new org.json.JSONArray();
            java.util.Set<String> hiddenSet = new java.util.LinkedHashSet<>();
            for (int i = 0; i < hidden.length(); i++) hiddenSet.add(hidden.optString(i));
            GlobalSearchScreen.invalidateContext(a);
            for (Cms.Site s : toRemove) {
                hiddenSet.add(s.siteId());
                config.sites.remove(s);
            }
            org.json.JSONArray nextHidden = new org.json.JSONArray();
            for (String id : hiddenSet) nextHidden.put(id);
            saved.put("removed", nextHidden);
            org.json.JSONArray order = new org.json.JSONArray();
            for (Cms.Site s : config.sites) order.put(s.siteId());
            saved.put("order", order);
            a.prefs.edit().putString(key, saved.toString()).apply();
            ensureValidSelectedSite(a, config);
            a.back.clear();
            a.open(new MainActivity.Screen(a::home), false);
            a.toast("已删除 " + toRemove.size() + " 条线路");
            manage(a);
        } catch (org.json.JSONException e) {
            a.notice("无法保存删除操作");
        }
    }

    private static void showRestoreRemovedDialog(MainActivity a, Cms.Config config) {
        org.json.JSONObject saved = loadSavedProfile(a, config);
        org.json.JSONArray removed = saved.optJSONArray("removed");
        if (removed == null || removed.length() == 0) {
            a.notice("没有已删除的线路");
            return;
        }
        java.util.Map<String, String> nameById = new java.util.LinkedHashMap<>();
        if (config.raw != null && !config.raw.isEmpty()) {
            try {
                String origin = !config.origin.isEmpty() ? config.origin : a.configOrigin;
                Cms.Config rawParsed = Cms.parseConfig(config.raw, origin);
                for (Cms.Site s : rawParsed.sites) nameById.put(s.siteId(), s.name);
            } catch (Exception ignored) {
            }
        }
        final java.util.List<String> ids = new java.util.ArrayList<>();
        for (int i = 0; i < removed.length(); i++) {
            String id = removed.optString(i);
            if (!id.isEmpty()) ids.add(id);
        }
        String[] labels = new String[ids.size() + 1];
        labels[0] = "↺ 全部恢复（共 " + ids.size() + " 条）";
        for (int i = 0; i < ids.size(); i++) {
            String id = ids.get(i);
            String title = nameById.containsKey(id) ? nameById.get(id) : id;
            labels[i + 1] = "恢复 · " + title;
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("恢复已删除的线路")
                .setItems(
                        labels,
                        (d, idx) -> {
                            String key = activeProfileKey(a, config);
                            if (idx == 0) {
                                saved.remove("removed");
                            } else {
                                String restoreId = ids.get(idx - 1);
                                org.json.JSONArray next = new org.json.JSONArray();
                                for (String id : ids) {
                                    if (!id.equals(restoreId)) next.put(id);
                                }
                                try {
                                    saved.put("removed", next);
                                } catch (org.json.JSONException ignored) {
                                }
                            }
                            a.prefs.edit().putString(key, saved.toString()).apply();
                            a.toast("已恢复线路");
                            reloadAndReopen(a, config, "全部");
                        })
                .setNegativeButton("返回", (d, w) -> manage(a))
                .show();
    }

    private static void edit(
            MainActivity a, Cms.Config config, Cms.Site site, int target, String reopenGroup) {
        if (a.config != config) return;
        try {
            String key = activeProfileKey(a, config);
            org.json.JSONObject saved = loadSavedProfile(a, config);
            java.util.List<Cms.Site> sites = new java.util.ArrayList<>(config.sites);
            sites.remove(site);
            if (target >= 0) sites.add(target, site);
            else {
                org.json.JSONArray hidden = saved.optJSONArray("removed");
                if (hidden == null) hidden = new org.json.JSONArray();
                saved.put("removed", hidden.put(site.siteId()));
            }
            org.json.JSONArray order = new org.json.JSONArray();
            for (Cms.Site s : sites) order.put(s.siteId());
            saved.put("order", order);
            android.content.SharedPreferences.Editor editor =
                    a.prefs.edit().putString(key, saved.toString());
            if (target < 0 && site.key.equals(a.prefs.getString(Prefs.SELECTED_SITE, ""))) {
                editor.remove(Prefs.SELECTED_SITE);
                for (Cms.Site s : sites)
                    if (a.available(s)) {
                        editor.putString(Prefs.SELECTED_SITE, s.key);
                        break;
                    }
            }
            editor.apply();
            GlobalSearchScreen.invalidateContext(a);
            config.sites.clear();
            config.sites.addAll(sites);
            a.back.clear();
            a.open(new MainActivity.Screen(a::home), false);
            if (reopenGroup != null) show(a, reopenGroup);
            else manage(a);
        } catch (org.json.JSONException e) {
            a.notice("无法保存线路顺序");
        }
    }

    static void commitSelectedSiteForCrashGuard(MainActivity a, String siteKey) {
        if (a == null || a.prefs == null) return;
        a.prefs
                .edit()
                .putString(Prefs.SELECTED_SITE, siteKey)
                .putString(Prefs.LOADING_SITE, siteKey)
                .putString(Prefs.RECOVERED_SKIP_SITE, "")
                .commit();
    }

    static void show(MainActivity a) {
        show(a, "全部");
    }

    static void show(MainActivity a, String requestedGroup) {
        if (a.config == null) {
            if (!a.isTvDevice()) UiWidgets.showMobileImportDialog(a);
            else a.importDialog();
            return;
        }
        if (!a.isTvDevice()) {
            showMobileFullSourceSheet(a, requestedGroup);
            return;
        }
        View anchor = a.getCurrentFocus();
        Dialog dialog = new Dialog(a);
        a.sourceDialog = dialog;
        dialog.setOnDismissListener(
                d -> {
                    if (a.sourceDialog == dialog) a.sourceDialog = null;
                    if (anchor != null && anchor.isAttachedToWindow()) anchor.requestFocus();
                });
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        boolean tv = a.isTvDevice();
        LinearLayout panel = a.vertical();
        panel.setTag("source-picker");
        panel.setPadding(
                a.dp(tv ? 22 : 16), a.dp(tv ? 18 : 16), a.dp(tv ? 22 : 16), a.dp(tv ? 16 : 14));
        a.glass(panel, 22);

        LinearLayout headerRow = a.row();
        headerRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout titleCol = a.vertical();
        LinearLayout titleBadgeRow = a.row();
        titleBadgeRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView title = a.text("选择片源", tv ? 22 : 19, MainActivity.WHITE);
        title.setTypeface(null, Typeface.BOLD);
        titleBadgeRow.addView(title);
        int supported = 0;
        for (Cms.Site s : a.config.sites) if (a.available(s)) supported++;
        TextView count =
                a.text("可用 " + supported + " / 共 " + a.config.sites.size(), 11.5f, 0xff9ca3af);
        count.setPadding(a.dp(8), a.dp(2), a.dp(8), a.dp(2));
        count.setBackground(a.bg(0x22ffffff, 999));
        LinearLayout.LayoutParams countLp = new LinearLayout.LayoutParams(-2, -2);
        countLp.leftMargin = a.dp(8);
        titleBadgeRow.addView(count, countLp);
        titleCol.addView(titleBadgeRow);
        TextView hint =
                a.text(
                        tv ? "确认键切换 · 菜单键/长按可分组、编辑或删除单条线路" : "点击切换 · 长按线路可分组、编辑或删除单条线路",
                        12,
                        MainActivity.MUTED);
        hint.setPadding(0, a.dp(2), 0, 0);
        titleCol.addView(hint);
        headerRow.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

        boolean hasExtraTopActions = a.config.depots.length() > 0 || CatPawSettings.available(a);
        Button prefBtn =
                a.navButton(
                        "默认偏好源",
                        "source-preferred",
                        () -> {
                            dialog.dismiss();
                            SourcePreferences.choose(a);
                        });
        prefBtn.setTextSize(12.5f);
        prefBtn.setPadding(a.dp(12), a.dp(4), a.dp(12), a.dp(4));
        prefBtn.setMinHeight(a.dp(34));
        prefBtn.setMinimumHeight(a.dp(34));
        if (!hasExtraTopActions) {
            headerRow.addView(prefBtn, new LinearLayout.LayoutParams(-2, a.dp(34)));
        }
        panel.addView(headerRow, new LinearLayout.LayoutParams(-1, -2));

        if (hasExtraTopActions) {
            a.gap(panel, 8);
            LinearLayout topActions = a.row();
            if (a.config.depots.length() > 0) {
                Button depotBtn =
                        a.navButton(
                                "切换子仓库",
                                "warehouse-switch",
                                () -> {
                                    dialog.dismiss();
                                    showWarehouses(a);
                                });
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, a.dp(34), 1);
                lp.rightMargin = a.dp(6);
                topActions.addView(depotBtn, lp);
            }
            LinearLayout.LayoutParams prefLp = new LinearLayout.LayoutParams(0, a.dp(34), 1);
            if (CatPawSettings.available(a)) prefLp.rightMargin = a.dp(6);
            topActions.addView(prefBtn, prefLp);
            if (CatPawSettings.available(a)) {
                Button catBtn =
                        a.navButton(
                                "CatPaw 配置",
                                "catpaw-settings",
                                () -> {
                                    dialog.dismiss();
                                    CatPawSettings.choose(a);
                                });
                topActions.addView(catBtn, new LinearLayout.LayoutParams(0, a.dp(34), 1));
            }
            panel.addView(topActions, new LinearLayout.LayoutParams(-1, -2));
        }

        java.util.List<String> filterGroups = new java.util.ArrayList<>();
        java.util.Map<String, Integer> groupCounts = new java.util.LinkedHashMap<>();
        filterGroups.add("全部");
        groupCounts.put("全部", a.config.sites.size());
        for (Cms.Site s : a.config.sites) {
            String g = siteGroup(s);
            if (!filterGroups.contains(g)) filterGroups.add(g);
            Integer prev = groupCounts.get(g);
            groupCounts.put(g, (prev == null ? 0 : prev) + 1);
        }
        final String activeGroup =
                (requestedGroup != null && filterGroups.contains(requestedGroup))
                        ? requestedGroup
                        : "全部";

        if (!a.config.sites.isEmpty()) {
            a.gap(panel, 6);
            HorizontalScrollView grpScroll = new HorizontalScrollView(a);
            grpScroll.setHorizontalScrollBarEnabled(false);
            LinearLayout grpRow = a.row();
            grpRow.setGravity(Gravity.CENTER_VERTICAL);
            grpScroll.addView(grpRow);
            for (String g : filterGroups) {
                boolean active = g.equals(activeGroup);
                int c = groupCounts.containsKey(g) ? groupCounts.get(g) : 0;
                Button pill =
                        a.button(
                                g + " " + c,
                                "source-group:" + g,
                                () -> {
                                    if (!g.equals(activeGroup)) {
                                        dialog.dismiss();
                                        show(a, g);
                                    }
                                });
                pill.setTextSize(12f);
                pill.setPadding(a.dp(12), a.dp(4), a.dp(12), a.dp(4));
                pill.setMinHeight(a.dp(30));
                pill.setMinimumHeight(a.dp(30));
                Runnable stylePill =
                        () ->
                                FocusMotion.style(
                                        a,
                                        pill,
                                        pill.hasFocus(),
                                        active ? 0xff0a84ff : 0xff262932,
                                        MainActivity.WHITE,
                                        999,
                                        MainActivity.WHITE,
                                        MainActivity.DARK,
                                        false,
                                        1.02f);
                pill.setOnFocusChangeListener((v, f) -> stylePill.run());
                stylePill.run();
                LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, a.dp(30));
                plp.rightMargin = a.dp(6);
                grpRow.addView(pill, plp);
            }
            Button batchGrpBtn =
                    a.button(
                            "+ 批量分组",
                            "source-batch-group",
                            () -> {
                                dialog.dismiss();
                                showBatchGroupDialog(a, a.config, activeGroup);
                            });
            batchGrpBtn.setTextSize(12f);
            batchGrpBtn.setPadding(a.dp(12), a.dp(4), a.dp(12), a.dp(4));
            batchGrpBtn.setMinHeight(a.dp(30));
            batchGrpBtn.setMinimumHeight(a.dp(30));
            Runnable styleBatch =
                    () ->
                            FocusMotion.style(
                                    a,
                                    batchGrpBtn,
                                    batchGrpBtn.hasFocus(),
                                    0xff262932,
                                    MainActivity.WHITE,
                                    999,
                                    0xff7dd3fc,
                                    MainActivity.DARK,
                                    false,
                                    1.02f);
            batchGrpBtn.setOnFocusChangeListener((v, f) -> styleBatch.run());
            styleBatch.run();
            grpRow.addView(batchGrpBtn, new LinearLayout.LayoutParams(-2, a.dp(30)));
            panel.addView(grpScroll, new LinearLayout.LayoutParams(-1, -2));
        }

        a.gap(panel, 8);
        ScrollView scrolling = new TvScrollView(a);
        scrolling.setVerticalScrollBarEnabled(false);
        LinearLayout grid = a.vertical();
        grid.setPadding(a.dp(2), a.dp(2), a.dp(2), a.dp(2));
        scrolling.addView(grid);
        FrameLayout viewport =
                new FrameLayout(a) {
                    @Override
                    protected void dispatchDraw(android.graphics.Canvas c) {
                        int save = c.save();
                        c.clipRect(0, 0, getWidth(), getHeight());
                        super.dispatchDraw(c);
                        c.restoreToCount(save);
                    }
                };
        viewport.setTag("scroll-viewport-clip");
        viewport.setClipChildren(true);
        viewport.setClipToPadding(true);
        viewport.addView(scrolling, new FrameLayout.LayoutParams(-1, -1));
        int defaultViewportH = a.dp(tv ? 310 : 350);
        panel.addView(viewport, new LinearLayout.LayoutParams(-1, defaultViewportH));
        String selected = a.prefs.getString(Prefs.SELECTED_SITE, "");
        Button selectedButton = null;
        LinearLayout row = null;
        float fontScale = a.getResources().getConfiguration().fontScale;
        float density = Math.max(1f, a.getResources().getDisplayMetrics().density);
        int marginH = tv ? a.dp(48) : a.dp(20);
        int panelWidth = Math.min(a.dp(740), Math.max(a.dp(280), a.windowWidth() - marginH));
        float windowWidthDp = a.windowWidth() / density;
        float availWidthDp = SourcePickerLayout.computeFullPickerContentWidthDp(windowWidthDp, tv);
        int columns = SourcePickerLayout.resolveFullPickerColumns(availWidthDp, fontScale, tv);
        int index = 0;
        for (Cms.Site site : a.config.sites) {
            if (!"全部".equals(activeGroup) && !siteGroup(site).equals(activeGroup)) {
                continue;
            }
            if (index % columns == 0) {
                row = a.row();
                row.setClipChildren(false);
                grid.addView(row);
            }
            boolean current = site.key.equals(selected);
            if (!tv) {
                final boolean avail = a.available(site);
                final boolean pref = avail && SourcePreferences.isPreferred(a, site);
                LinearLayout card =
                        SourcePickerLayout.buildMobileSourceCard(
                                a,
                                site,
                                current,
                                pref,
                                avail,
                                () -> {
                                    if (site.api.startsWith("catpaw://")
                                            && android.net.Uri.parse(site.api)
                                                    .getPath()
                                                    .equals("/api/baseset")) {
                                        dialog.dismiss();
                                        CatPawSettings.open(a, site);
                                        return;
                                    }
                                    if (!avail) {
                                        dialog.dismiss();
                                        showSiteActionMenu(a, a.config, site, activeGroup);
                                        return;
                                    }
                                    commitSelectedSiteForCrashGuard(a, site.key);
                                    dialog.dismiss();
                                    a.back.clear();
                                    a.open(new MainActivity.Screen(a::home), false);
                                },
                                avail
                                        ? () -> {
                                            a.prefs
                                                    .edit()
                                                    .putString(
                                                            Prefs.PREFERRED_SITE,
                                                            pref
                                                                    ? ""
                                                                    : SourcePreferences.identity(
                                                                            site))
                                                    .apply();
                                            a.toast(pref ? "已取消常用片源" : "已设为常用片源");
                                            dialog.dismiss();
                                            show(a, activeGroup);
                                        }
                                        : null,
                                () -> {
                                    dialog.dismiss();
                                    showSiteActionMenu(a, a.config, site, activeGroup);
                                });
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1f);
                lp.setMargins(a.dp(4), a.dp(4), a.dp(4), a.dp(4));
                row.addView(card, lp);
                index++;
                continue;
            }
            Button button =
                    a.button(
                            (current ? "✓ " : "")
                                    + (SourcePreferences.isPreferred(a, site) ? "★ " : "")
                                    + site.name,
                            "source-choice:" + site.key,
                            () -> {
                                if (site.api.startsWith("catpaw://")
                                        && android.net.Uri.parse(site.api)
                                                .getPath()
                                                .equals("/api/baseset")) {
                                    dialog.dismiss();
                                    CatPawSettings.open(a, site);
                                    return;
                                }
                                if (!a.available(site)) {
                                    new AppDialog.Builder(a)
                                            .wrapChoices()
                                            .setTitle(site.name)
                                            .setMessage(site.limitation())
                                            .setPositiveButton("知道了", null)
                                            .setNeutralButton(
                                                    "编辑线路",
                                                    (d2, w2) -> {
                                                        dialog.dismiss();
                                                        showEditSiteDialog(
                                                                a, a.config, site, activeGroup);
                                                    })
                                            .setNegativeButton(
                                                    "删除线路",
                                                    (d2, w2) -> {
                                                        dialog.dismiss();
                                                        new AppDialog.Builder(a)
                                                                .wrapChoices()
                                                                .setTitle("删除「" + site.name + "」？")
                                                                .setNegativeButton(
                                                                        "取消",
                                                                        (c, w3) ->
                                                                                show(
                                                                                        a,
                                                                                        activeGroup))
                                                                .setPositiveButton(
                                                                        "删除",
                                                                        (ok, w3) ->
                                                                                edit(
                                                                                        a,
                                                                                        a.config,
                                                                                        site,
                                                                                        -1,
                                                                                        activeGroup))
                                                                .show();
                                                    })
                                            .show();
                                    return;
                                }
                                commitSelectedSiteForCrashGuard(a, site.key);
                                dialog.dismiss();
                                a.back.clear();
                                a.open(new MainActivity.Screen(a::home), false);
                            });
            button.setOnLongClickListener(
                    v -> {
                        dialog.dismiss();
                        showSiteActionMenu(a, a.config, site, activeGroup);
                        return true;
                    });
            button.setOnKeyListener(
                    (v, keyCode, ev) -> {
                        if (keyCode == KeyEvent.KEYCODE_MENU
                                && ev.getAction() == KeyEvent.ACTION_DOWN
                                && ev.getRepeatCount() == 0) {
                            dialog.dismiss();
                            showSiteActionMenu(a, a.config, site, activeGroup);
                            return true;
                        }
                        return false;
                    });
            button.setTextSize(tv ? 13.5f : 12.8f);
            button.setSingleLine(false);
            button.setMaxLines(2);
            button.setEllipsize(android.text.TextUtils.TruncateAt.END);
            button.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
            int cellH = a.dp(tv ? 44 : 40);
            button.setMinHeight(cellH);
            button.setMinimumHeight(cellH);
            button.setPadding(a.dp(10), a.dp(6), a.dp(10), a.dp(6));
            boolean enabled = a.available(site);
            button.setSelected(current);
            Runnable paint =
                    () -> {
                        boolean focused = button.hasFocus();
                        FocusMotion.style(
                                a,
                                button,
                                focused,
                                current ? 0xff2b384e : 0xff22252a,
                                MainActivity.WHITE,
                                11,
                                enabled
                                        ? (current ? 0xff7dd3fc : MainActivity.WHITE)
                                        : MainActivity.MUTED,
                                MainActivity.DARK,
                                false,
                                1.02f);
                    };
            button.setOnFocusChangeListener((v, f) -> paint.run());
            paint.run();
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1);
            lp.setMargins(a.dp(3), a.dp(3), a.dp(3), a.dp(3));
            row.addView(button, lp);
            if (current) selectedButton = button;
            index++;
        }
        if (row != null)
            while (index++ % columns != 0) {
                LinearLayout.LayoutParams blankLp = new LinearLayout.LayoutParams(0, 1, 1);
                blankLp.setMargins(a.dp(3), a.dp(3), a.dp(3), a.dp(3));
                row.addView(new View(a), blankLp);
            }
        a.gap(panel, 8);
        LinearLayout footer = a.row();
        a.addButton(
                footer,
                a.navButton(
                        "已添加源",
                        "source-library",
                        () -> {
                            dialog.dismiss();
                            showSavedConfigs(a);
                        }));
        a.addButton(
                footer,
                a.navButton(
                        "管理线路",
                        "source-manage",
                        () -> {
                            dialog.dismiss();
                            manage(a);
                        }));
        a.addButton(
                footer,
                a.navButton(
                        tv ? "添加新源" : "更新配置",
                        "source-update",
                        () -> {
                            dialog.dismiss();
                            a.importDialog();
                        }));
        a.addButton(footer, a.navButton("完成", "source-close", dialog::dismiss));
        for (int i = 0; i < footer.getChildCount(); i++) {
            View control = footer.getChildAt(i);
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, a.dp(38), 1);
            params.setMargins(a.dp(3), a.dp(2), a.dp(3), a.dp(2));
            control.setLayoutParams(params);
            if (control instanceof TextView) {
                ((TextView) control).setSingleLine(true);
                ((TextView) control).setEllipsize(android.text.TextUtils.TruncateAt.END);
                ((TextView) control).setTextSize(13);
                control.setPadding(a.dp(8), 0, a.dp(8), 0);
            }
        }
        panel.addView(footer, new LinearLayout.LayoutParams(-1, -2));
        int maxHeight = Math.max(a.dp(180), a.windowHeight() - a.dp(tv ? 32 : 84));
        panel.measure(
                View.MeasureSpec.makeMeasureSpec(panelWidth, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        int controlsHeight = panel.getMeasuredHeight() - defaultViewportH;
        viewport.setLayoutParams(
                new LinearLayout.LayoutParams(
                        -1,
                        Math.max(
                                a.dp(96),
                                Math.min(a.dp(tv ? 360 : 410), maxHeight - controlsHeight))));
        panel.measure(
                View.MeasureSpec.makeMeasureSpec(panelWidth, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        if (panel.getMeasuredHeight() > maxHeight) {
            ScrollView outer = new TvScrollView(a);
            outer.addView(panel);
            dialog.setContentView(outer, new ViewGroup.LayoutParams(panelWidth, maxHeight));
        } else dialog.setContentView(panel);
        Window window = dialog.getWindow();
        if (window != null) {
            window.setBackgroundDrawableResource(android.R.color.transparent);
            window.setLayout(panelWidth, -2);
            window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            WindowManager.LayoutParams params = window.getAttributes();
            params.gravity = Gravity.CENTER;
            params.dimAmount = .65f;
            window.setAttributes(params);
        }
        Button focus = selectedButton;
        dialog.setOnShowListener(
                d -> {
                    if (focus != null) focus.requestFocus();
                    else if (grid.getChildCount() > 0)
                        ((LinearLayout) grid.getChildAt(0)).getChildAt(0).requestFocus();
                });
        dialog.show();
        if (window != null) window.setLayout(panelWidth, -2);
    }

    static void showSavedConfigs(MainActivity a) {
        if (!a.isTvDevice()) {
            showMobileDepotCardsSheet(a, 1);
            return;
        }
        Cms.Config previous = a.config;
        ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
        String previousOrigin = a.configOrigin;
        String previousSelection = a.prefs.getString(Prefs.SELECTED_SITE, "");
        a.worker.execute(
                () -> {
                    try {
                        library.rememberIfAbsent(
                                previous.raw,
                                previousOrigin,
                                SourceController.configName(previous),
                                previousSelection);
                        java.util.List<ConfigLibrary.Entry> entries = library.entries();
                        String active = ConfigLibrary.identity(previousOrigin, previous.raw);
                        String[] names = new String[entries.size()];
                        int selected = -1;
                        final java.util.List<ConfigLibrary.Entry> mergeable =
                                new java.util.ArrayList<>();
                        for (int i = 0; i < names.length; i++) {
                            ConfigLibrary.Entry entry = entries.get(i);
                            String stamp = SourceController.formatShortTimestamp(entry.updated);
                            names[i] =
                                    entry.name
                                            + "（订阅 "
                                            + (i + 1)
                                            + (stamp.isEmpty() ? "" : " · 更新 " + stamp)
                                            + "）";
                            if (entry.id.equals(active)) selected = i;
                            if (!SubscriptionManager.isMergedOrigin(entry.origin)) {
                                mergeable.add(entry);
                            }
                        }
                        final int checked = selected;
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing() || a.config != previous) return;
                                    AppDialog.Builder builder =
                                            new AppDialog.Builder(a)
                                                    .wrapChoices()
                                                    .setTitle("已添加源 · " + entries.size() + " 个订阅")
                                                    .setSingleChoiceItems(
                                                            names,
                                                            checked,
                                                            (dialog, index) -> {
                                                                dialog.dismiss();
                                                                ConfigLibrary.Entry entry =
                                                                        entries.get(index);
                                                                if (entry.id.equals(active)) {
                                                                    show(a);
                                                                    return;
                                                                }
                                                                a.worker.execute(
                                                                        () -> {
                                                                            try {
                                                                                Cms.Config saved =
                                                                                        Cms
                                                                                                .parseConfig(
                                                                                                        library
                                                                                                                .raw(
                                                                                                                        entry),
                                                                                                        entry.origin);
                                                                                a.ui.post(
                                                                                        () -> {
                                                                                            if (a
                                                                                                            .isFinishing()
                                                                                                    || a.config
                                                                                                            != previous)
                                                                                                return;
                                                                                            try {
                                                                                                saveSelectedConfig(
                                                                                                        a,
                                                                                                        saved,
                                                                                                        entry.origin);
                                                                                            } catch (
                                                                                                    Exception
                                                                                                            error) {
                                                                                                a
                                                                                                        .notice(
                                                                                                                "订阅切换失败，已保留当前片源");
                                                                                            }
                                                                                        });
                                                                            } catch (
                                                                                    Exception
                                                                                            error) {
                                                                                a.ui.post(
                                                                                        () ->
                                                                                                a
                                                                                                        .notice(
                                                                                                                "无法读取这份订阅，已保留当前片源"));
                                                                            }
                                                                        });
                                                            })
                                                    .setNegativeButton("关闭", null)
                                                    .setPositiveButton(
                                                            "立即刷新订阅",
                                                            (dialog, which) ->
                                                                    SourceController
                                                                            .runDailyAutoUpdateIfNeeded(
                                                                                    a, true));
                                    if (mergeable.size() >= 2) {
                                        builder.setNeutralButton(
                                                "多源合并 / 删除",
                                                (dialog, which) ->
                                                        showSavedConfigsActionsDialog(
                                                                a, library, entries, mergeable,
                                                                active));
                                    } else if (entries.size() > 1) {
                                        builder.setNeutralButton(
                                                "删除订阅",
                                                (dialog, which) ->
                                                        showDeleteSavedConfigDialog(
                                                                a, library, entries, active));
                                    }
                                    builder.show();
                                });
                    } catch (Exception error) {
                        a.ui.post(() -> a.notice("无法读取已添加源，原订阅文件已保留"));
                    }
                });
    }

    private static void showSavedConfigsActionsDialog(
            final MainActivity a,
            final ConfigLibrary library,
            final java.util.List<ConfigLibrary.Entry> entries,
            final java.util.List<ConfigLibrary.Entry> mergeable,
            final String activeId) {
        String[] actions =
                new String[] {
                    "合并多个已添加源并自动分组（" + mergeable.size() + " 个可选）", "立即刷新全部在线订阅源", "删除不再使用的订阅源"
                };
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("订阅源管理")
                .setItems(
                        actions,
                        (d, idx) -> {
                            if (idx == 0) {
                                showMergeSavedConfigsDialog(a, mergeable);
                            } else if (idx == 1) {
                                SourceController.runDailyAutoUpdateIfNeeded(a, true);
                            } else {
                                showDeleteSavedConfigDialog(a, library, entries, activeId);
                            }
                        })
                .setNegativeButton("返回", (d, w) -> showSavedConfigs(a))
                .show();
    }

    private static void showMergeSavedConfigsDialog(
            final MainActivity a, final java.util.List<ConfigLibrary.Entry> mergeable) {
        String[] labels = new String[mergeable.size()];
        final boolean[] checked = new boolean[mergeable.size()];
        for (int i = 0; i < mergeable.size(); i++) {
            labels[i] = mergeable.get(i).name;
            checked[i] = true;
        }
        new AppDialog.Builder(a)
                .setTitle("勾选要合并自动分组的订阅源")
                .setView(buildMultiSelectListView(a, labels, checked))
                .setNegativeButton("返回", (d, w) -> showSavedConfigs(a))
                .setPositiveButton(
                        "合并并自动分组",
                        (d, w) -> {
                            java.util.List<ConfigLibrary.Entry> chosen =
                                    new java.util.ArrayList<>();
                            for (int i = 0; i < checked.length; i++) {
                                if (checked[i]) chosen.add(mergeable.get(i));
                            }
                            if (chosen.size() < 2) {
                                a.notice("请至少勾选 2 个订阅源进行合并分组");
                                return;
                            }
                            SourceController.mergeSavedSubscriptions(a, chosen);
                        })
                .show();
    }

    private static void showDeleteSavedConfigDialog(
            final MainActivity a,
            final ConfigLibrary library,
            final java.util.List<ConfigLibrary.Entry> entries,
            final String activeId) {
        final java.util.List<ConfigLibrary.Entry> deletable = new java.util.ArrayList<>();
        for (ConfigLibrary.Entry e : entries) {
            if (!e.id.equals(activeId)) {
                deletable.add(e);
            }
        }
        if (deletable.isEmpty()) {
            a.notice("请先切换到其他订阅源，再删除当前订阅。");
            return;
        }
        String[] labels = new String[deletable.size()];
        for (int i = 0; i < deletable.size(); i++) {
            labels[i] = "删除 · " + deletable.get(i).name;
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("选择要移除的订阅源")
                .setItems(
                        labels,
                        (d, idx) -> {
                            final ConfigLibrary.Entry target = deletable.get(idx);
                            a.worker.execute(
                                    () -> {
                                        try {
                                            library.remove(target.id);
                                            CloudSyncDialog.onSubscriptionDeleted(a, target.id);
                                            a.ui.post(
                                                    () -> {
                                                        a.toast("已移除订阅：" + target.name);
                                                        showSavedConfigs(a);
                                                    });
                                        } catch (Exception err) {
                                            a.ui.post(() -> a.notice("删除订阅失败：" + err.getMessage()));
                                        }
                                    });
                        })
                .setNegativeButton("返回", (d, w) -> showSavedConfigs(a))
                .show();
    }

    private static void saveSelectedConfig(MainActivity a, Cms.Config saved, String origin)
            throws Exception {
        SourceController.saveConfig(a, saved, origin, () -> show(a));
    }

    static void showWarehouses(MainActivity a) {
        if (!a.isTvDevice()) {
            showMobileDepotCardsSheet(a, 0);
            return;
        }
        Cms.Config previous = a.config;
        org.json.JSONArray rows = previous.depots;
        boolean canMergeAll = rows.length() >= 2;
        String[] names = new String[rows.length() + (canMergeAll ? 1 : 0)];
        if (canMergeAll) {
            names[0] = "勾选多个子仓库合并并自动分组…";
        }
        for (int i = 0; i < rows.length(); i++) {
            names[i + (canMergeAll ? 1 : 0)] = rows.optJSONObject(i).optString("name");
        }
        new AppDialog.Builder(a)
                .wrapChoices()
                .setTitle("切换子仓库")
                .setItems(
                        names,
                        (dialog, index) -> {
                            if (canMergeAll && index == 0) {
                                showMergeWarehousesDialog(a, rows);
                                return;
                            }
                            int rowIdx = index - (canMergeAll ? 1 : 0);
                            String url = rows.optJSONObject(rowIdx).optString("url");
                            final long importSeq = SourceController.beginConfigImport(a);
                            final boolean snapshotPrivate = a.privateMode;
                            a.toast("正在读取子仓库…");
                            a.worker.execute(
                                    () -> {
                                        try {
                                            Cms.Config selected =
                                                    Cms.parseConfig(
                                                            SourceController.fetchImport(a, url),
                                                            url);
                                            String combined =
                                                    com.pilipala.source.Warehouse.retainDirectory(
                                                            selected.raw,
                                                            selected.origin,
                                                            previous.raw,
                                                            raw ->
                                                                    new org.json.JSONObject(
                                                                            Cms.withoutComments(
                                                                                    raw)));
                                            Cms.Config ready =
                                                    Cms.parseConfig(combined, selected.origin);
                                            a.ui.post(
                                                    () -> {
                                                        if (a.isFinishing()
                                                                || a.isDestroyed()
                                                                || a.switchingPrivacy
                                                                || a.privateMode != snapshotPrivate
                                                                || a.config != previous
                                                                || !SourceController
                                                                        .isCurrentConfigImport(
                                                                                a, importSeq)) {
                                                            return;
                                                        }
                                                        try {
                                                            SourceController.saveConfig(
                                                                    a, ready, ready.origin);
                                                        } catch (Exception e) {
                                                            a.notice("子仓库保存失败，请重试");
                                                        }
                                                    });
                                        } catch (Exception e) {
                                            a.ui.post(
                                                    () -> {
                                                        if (!a.isFinishing()
                                                                && SourceController
                                                                        .isCurrentConfigImport(
                                                                                a, importSeq))
                                                            a.notice("子仓库读取失败，已保留原线路");
                                                    });
                                        }
                                    });
                        })
                .show();
    }

    private static void showMergeWarehousesDialog(
            final MainActivity a, final org.json.JSONArray rows) {
        int count = Math.min(SubscriptionManager.MAX_BATCH_SOURCES, rows.length());
        String[] labels = new String[count];
        final boolean[] checked = new boolean[count];
        for (int i = 0; i < count; i++) {
            org.json.JSONObject r = rows.optJSONObject(i);
            labels[i] = r == null ? ("子仓库 " + (i + 1)) : r.optString("name", "子仓库 " + (i + 1));
            checked[i] = i < 4;
        }
        new AppDialog.Builder(a)
                .setTitle("勾选要合并自动分组的子仓库")
                .setView(buildMultiSelectListView(a, labels, checked))
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "合并并自动分组",
                        (d, w) -> {
                            final java.util.List<SubscriptionManager.ImportSpec> specs =
                                    new java.util.ArrayList<>();
                            for (int i = 0; i < count; i++) {
                                if (!checked[i]) continue;
                                org.json.JSONObject r = rows.optJSONObject(i);
                                if (r == null) continue;
                                String u = r.optString("url", "").trim();
                                String n = r.optString("name", "").trim();
                                if (Cms.isHttp(u)) {
                                    specs.add(new SubscriptionManager.ImportSpec(n, u));
                                }
                            }
                            if (specs.size() < 2) {
                                a.notice("请至少勾选 2 个子仓库");
                                return;
                            }
                            final long importSeq = SourceController.beginConfigImport(a);
                            final boolean snapshotPrivate = a.privateMode;
                            a.toast("正在读取 " + specs.size() + " 个子仓库并自动分组…");
                            a.worker.execute(
                                    () -> {
                                        try {
                                            final SubscriptionManager.MergedResult merged =
                                                    SourceController.fetchAndMergeImportSpecs(
                                                            a, specs, false);
                                            a.ui.post(
                                                    () -> {
                                                        if (a.isFinishing()
                                                                || a.isDestroyed()
                                                                || a.switchingPrivacy
                                                                || a.privateMode != snapshotPrivate
                                                                || !SourceController
                                                                        .isCurrentConfigImport(
                                                                                a, importSeq)) {
                                                            return;
                                                        }
                                                        try {
                                                            SourceController.saveConfig(
                                                                    a,
                                                                    merged.config,
                                                                    merged.origin);
                                                            a.toast(
                                                                    "已合并 "
                                                                            + merged.sourceCount
                                                                            + " 个子仓库并自动分组");
                                                            show(a);
                                                        } catch (Exception e) {
                                                            a.notice("合并子仓库保存失败：" + a.message(e));
                                                        }
                                                    });
                                        } catch (Exception e) {
                                            a.ui.post(
                                                    () -> {
                                                        if (!a.isFinishing()
                                                                && SourceController
                                                                        .isCurrentConfigImport(
                                                                                a, importSeq)) {
                                                            a.notice("子仓库合并失败：" + a.message(e));
                                                        }
                                                    });
                                        }
                                    });
                        })
                .show();
    }

    // =========================================================================
    // MOBILE NATIVE BOTTOM SHEETS & ANCHORED BUBBLE POPOVER (Items 9 & 10)
    // =========================================================================
    private static boolean mutateSiteOrderOrRemoveInPlace(
            MainActivity a, Cms.Config config, Cms.Site site, int target) {
        if (a == null || a.config != config || site == null) return false;
        try {
            String key = activeProfileKey(a, config);
            org.json.JSONObject saved = loadSavedProfile(a, config);
            java.util.List<Cms.Site> sites = new java.util.ArrayList<>(config.sites);
            sites.remove(site);
            if (target >= 0) {
                sites.add(Math.max(0, Math.min(sites.size(), target)), site);
            } else {
                org.json.JSONArray hidden = saved.optJSONArray("removed");
                if (hidden == null) hidden = new org.json.JSONArray();
                saved.put("removed", hidden.put(site.siteId()));
            }
            org.json.JSONArray order = new org.json.JSONArray();
            for (Cms.Site s : sites) order.put(s.siteId());
            saved.put("order", order);
            android.content.SharedPreferences.Editor editor =
                    a.prefs.edit().putString(key, saved.toString());
            if (target < 0 && site.key.equals(a.prefs.getString(Prefs.SELECTED_SITE, ""))) {
                editor.remove(Prefs.SELECTED_SITE);
                for (Cms.Site s : sites) {
                    if (a.available(s)) {
                        editor.putString(Prefs.SELECTED_SITE, s.key);
                        break;
                    }
                }
            }
            editor.apply();
            GlobalSearchScreen.invalidateContext(a);
            config.sites.clear();
            config.sites.addAll(sites);
            return true;
        } catch (org.json.JSONException e) {
            a.notice("无法保存线路操作");
            return false;
        }
    }

    private static void saveBatchGroupOverrideInPlace(
            MainActivity a,
            Cms.Config config,
            java.util.List<Cms.Site> targetSites,
            String newGroup,
            Runnable onParentMutated) {
        if (a == null || a.config != config || targetSites == null || targetSites.isEmpty()) return;
        String clean = newGroup == null ? "" : newGroup.trim();
        if (clean.isEmpty()) return;
        try {
            String key = activeProfileKey(a, config);
            org.json.JSONObject saved = loadSavedProfile(a, config);
            org.json.JSONObject overrides = saved.optJSONObject("overrides");
            if (overrides == null) overrides = new org.json.JSONObject();
            for (Cms.Site s : targetSites) {
                String id = s.siteId();
                org.json.JSONObject ov = overrides.optJSONObject(id);
                if (ov == null) ov = new org.json.JSONObject();
                ov.put("group", clean);
                overrides.put(id, ov);
                s.group = clean;
            }
            saved.put("overrides", overrides);
            a.prefs.edit().putString(key, saved.toString()).apply();
            a.toast("已移至分组：" + clean);
            if (onParentMutated != null) onParentMutated.run();
        } catch (org.json.JSONException e) {
            a.notice("分组未能保存");
        }
    }

    private static void restoreSiteOverrideInPlace(
            MainActivity a, Cms.Config config, Cms.Site site, Runnable onParentMutated) {
        if (a == null || a.config != config || site == null) return;
        String key = activeProfileKey(a, config);
        org.json.JSONObject saved = loadSavedProfile(a, config);
        org.json.JSONObject overrides = saved.optJSONObject("overrides");
        if (overrides != null) {
            overrides.remove(site.siteId());
            overrides.remove(site.key);
        }
        a.prefs.edit().putString(key, saved.toString()).apply();
        if (config.raw != null && !config.raw.isEmpty()) {
            try {
                String origin = !config.origin.isEmpty() ? config.origin : a.configOrigin;
                Cms.Config rawParsed = Cms.parseConfig(config.raw, origin);
                for (Cms.Site orig : rawParsed.sites) {
                    if (orig.siteId().equals(site.siteId()) || orig.key.equals(site.key)) {
                        site.name = orig.name;
                        site.group = orig.group;
                        site.api = orig.api;
                        site.playUrl = orig.playUrl;
                        site.ext = orig.ext;
                        site.extTooLarge = orig.extTooLarge;
                        site.searchable = orig.searchable;
                        site.requiresParser = orig.requiresParser;
                        break;
                    }
                }
            } catch (Exception ignored) {
            }
        }
        synchronized (a) {
            SourceEngine old = a.engines.remove(site.key);
            if (old != null) {
                a.worker.execute(
                        () -> {
                            try {
                                old.close();
                            } catch (Exception ignored) {
                            }
                        });
            }
        }
        a.toast("已恢复原始线路配置");
        if (onParentMutated != null) onParentMutated.run();
    }

    /**
     * Floating anchored popover bubble extending from the card's {@code ...} button while keeping
     * the parent "切换片源" bottom sheet completely visible and resident underneath. System Back /
     * scrim tap dismisses ONLY this bubble without navigating to any secondary management dialog.
     */
    static void showAnchoredSiteBubble(
            final MainActivity a,
            final Cms.Config config,
            final Cms.Site site,
            final View anchorView,
            final Runnable onParentMutated) {
        if (a == null
                || a.isFinishing()
                || (android.os.Build.VERSION.SDK_INT >= 17 && a.isDestroyed())
                || a.config != config
                || site == null) {
            return;
        }
        final MobileTheme.Palette p = MobileTheme.of(a);
        final Dialog bubbleDialog = new Dialog(a);
        bubbleDialog.requestWindowFeature(Window.FEATURE_NO_TITLE);

        FrameLayout overlay = new FrameLayout(a);
        overlay.setTag(MobileBottomSheet.DRAWER_TAG);
        overlay.setBackgroundColor(Color.TRANSPARENT);
        overlay.setOnClickListener(v -> bubbleDialog.dismiss());

        LinearLayout bubble = a.vertical();
        bubble.setTag("source-more-bubble");
        bubble.setClickable(true);
        bubble.setPadding(a.dp(12), a.dp(11), a.dp(12), a.dp(10));
        android.graphics.drawable.GradientDrawable bg = a.bg(p.bgCard, 16);
        bg.setStroke(a.dp(1), p.hairline);
        bubble.setBackground(bg);
        UiCompat.setElevation(bubble, a.dp(14));

        // Compact header
        LinearLayout headRow = a.row();
        headRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView nameTv = a.text(site.name, 13.5f, p.textPrimary);
        nameTv.setTypeface(null, Typeface.BOLD);
        nameTv.setSingleLine(true);
        nameTv.setEllipsize(android.text.TextUtils.TruncateAt.END);
        headRow.addView(nameTv, new LinearLayout.LayoutParams(0, -2, 1f));

        TextView grpBadge = a.text(siteGroup(site), 10f, p.accent);
        grpBadge.setTypeface(null, Typeface.BOLD);
        grpBadge.setSingleLine(true);
        grpBadge.setPadding(a.dp(7), a.dp(2), a.dp(7), a.dp(2));
        grpBadge.setBackground(a.bg(p.accentSoft, 999));
        LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(-2, -2);
        glp.leftMargin = a.dp(6);
        headRow.addView(grpBadge, glp);
        bubble.addView(headRow, new LinearLayout.LayoutParams(-1, -2));

        // Inline 3-pill order controls: 置顶 / 上移 / 下移
        final int index = config.sites.indexOf(site);
        if (index >= 0) {
            a.gap(bubble, 8);
            LinearLayout orderRow = a.row();
            String[] oLabels = {"置顶", "上移", "下移"};
            int[] oTargets = {
                0, Math.max(0, index - 1), Math.min(config.sites.size() - 1, index + 1)
            };
            for (int i = 0; i < 3; i++) {
                final int targetIdx = oTargets[i];
                TextView pill = a.text(oLabels[i], 11.5f, p.textPrimary);
                pill.setTypeface(null, Typeface.BOLD);
                pill.setGravity(Gravity.CENTER);
                pill.setPadding(0, a.dp(6), 0, a.dp(6));
                pill.setBackground(MobileTheme.subtleBg(a, 10));
                MobileMotion.bindPress(pill, 0.93f);
                pill.setOnClickListener(
                        v -> {
                            bubbleDialog.dismiss();
                            if (mutateSiteOrderOrRemoveInPlace(a, config, site, targetIdx)
                                    && onParentMutated != null) {
                                onParentMutated.run();
                            }
                        });
                LinearLayout.LayoutParams olp = new LinearLayout.LayoutParams(0, -2, 1f);
                if (i < 2) olp.rightMargin = a.dp(6);
                orderRow.addView(pill, olp);
            }
            bubble.addView(orderRow, new LinearLayout.LayoutParams(-1, -2));
        }

        a.gap(bubble, 6);
        View div = new View(a);
        div.setBackgroundColor(p.hairline);
        bubble.addView(div, new LinearLayout.LayoutParams(-1, MobileTheme.hairlinePx(a)));
        a.gap(bubble, 4);

        final boolean avail = a.available(site);
        final boolean isPref = avail && SourcePreferences.isPreferred(a, site);
        if (avail) {
            bubble.addView(
                    buildBubbleActionRow(
                            a,
                            p,
                            MobileIcons.IC_STAR,
                            isPref ? 0xFFF59E0B : p.textSecondary,
                            isPref ? "取消常用片源" : "设为常用片源",
                            p.textPrimary,
                            () -> {
                                bubbleDialog.dismiss();
                                a.prefs
                                        .edit()
                                        .putString(
                                                Prefs.PREFERRED_SITE,
                                                isPref ? "" : SourcePreferences.identity(site))
                                        .apply();
                                a.toast(isPref ? "已取消常用片源" : "已设为常用片源");
                                if (onParentMutated != null) onParentMutated.run();
                            }));
        }

        bubble.addView(
                buildBubbleActionRow(
                        a,
                        p,
                        MobileIcons.IC_FOLDER,
                        p.accent,
                        "修改所属分组",
                        p.textPrimary,
                        () -> {
                            bubbleDialog.dismiss();
                            showMobileGroupSheet(
                                    a,
                                    config,
                                    java.util.Collections.singletonList(site),
                                    onParentMutated);
                        }));

        bubble.addView(
                buildBubbleActionRow(
                        a,
                        p,
                        MobileIcons.IC_EDIT,
                        p.accent,
                        "编辑线路信息",
                        p.textPrimary,
                        () -> {
                            bubbleDialog.dismiss();
                            showMobileEditSiteSheet(a, config, site, onParentMutated);
                        }));

        if (hasSiteOverride(a, config, site)) {
            bubble.addView(
                    buildBubbleActionRow(
                            a,
                            p,
                            MobileIcons.IC_REFRESH,
                            p.textSecondary,
                            "恢复原始配置",
                            p.textPrimary,
                            () -> {
                                bubbleDialog.dismiss();
                                restoreSiteOverrideInPlace(a, config, site, onParentMutated);
                            }));
        }

        bubble.addView(
                buildBubbleActionRow(
                        a,
                        p,
                        MobileIcons.IC_TRASH,
                        p.danger,
                        "删除这条线路",
                        p.danger,
                        () -> {
                            bubbleDialog.dismiss();
                            MobileBottomSheet.showConfirm(
                                    a,
                                    "删除「" + site.name + "」？",
                                    "删除后不会在刷新订阅时重现；可在「批量整理 → 恢复已删」找回。",
                                    "删除线路",
                                    true,
                                    () -> {
                                        if (mutateSiteOrderOrRemoveInPlace(a, config, site, -1)
                                                && onParentMutated != null) {
                                            onParentMutated.run();
                                        }
                                    });
                        }));

        int bubbleW = Math.min(a.dp(224), Math.max(a.dp(188), a.windowWidth() - a.dp(32)));
        bubble.measure(
                View.MeasureSpec.makeMeasureSpec(bubbleW, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        int bubbleH = bubble.getMeasuredHeight();
        int winW = Math.max(bubbleW + a.dp(24), a.windowWidth());
        int winH = Math.max(bubbleH + a.dp(24), a.windowHeight());
        int[] loc = new int[2];
        int anchorW = a.dp(32);
        int anchorH = a.dp(32);
        if (anchorView != null && UiCompat.isAttached(anchorView)) {
            anchorView.getLocationOnScreen(loc);
            anchorW = Math.max(a.dp(24), anchorView.getWidth());
            anchorH = Math.max(a.dp(24), anchorView.getHeight());
        } else {
            loc[0] = (winW - anchorW) / 2;
            loc[1] = (winH - bubbleH) / 2;
        }
        final int[] placed =
                SourcePickerLayout.computeAnchoredBubblePosition(
                        winW,
                        winH,
                        0,
                        a.statusBarHeight(),
                        0,
                        a.navigationBarHeight(),
                        loc[0],
                        loc[1],
                        anchorW,
                        anchorH,
                        bubbleW,
                        bubbleH,
                        a.dp(12));

        FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(bubbleW, -2);
        blp.leftMargin = placed[0];
        blp.topMargin = placed[1];
        overlay.addView(bubble, blp);

        bubbleDialog.setContentView(
                overlay,
                new ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        Window w = bubbleDialog.getWindow();
        if (w != null) {
            w.setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(Color.TRANSPARENT));
            w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setLayout(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.MATCH_PARENT);
            View decor = w.getDecorView();
            if (decor != null) {
                decor.setTag(MobileBottomSheet.DRAWER_TAG);
                decor.setPadding(0, 0, 0, 0);
            }
        }
        bubbleDialog.show();
        if (!MobileMotion.isReduced(a)) {
            bubble.setPivotX(placed[2]);
            bubble.setPivotY(placed[3]);
            bubble.setScaleX(0.90f);
            bubble.setScaleY(0.90f);
            bubble.setAlpha(0f);
            bubble.animate()
                    .scaleX(1f)
                    .scaleY(1f)
                    .alpha(1f)
                    .setDuration(150L)
                    .setInterpolator(MotionTokens.createStandardInterpolator())
                    .start();
        }
    }

    private static LinearLayout buildBubbleActionRow(
            MainActivity a,
            MobileTheme.Palette p,
            int icon,
            int iconTint,
            String label,
            int labelColor,
            Runnable onTap) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(a.dp(8), a.dp(9), a.dp(8), a.dp(9));
        MobileSectionGroup.bindPressHighlight(row, p.bgPressed);

        MobileIcons.IconView iv = MobileIcons.create(a, icon, 15f, iconTint);
        LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(a.dp(15), a.dp(15));
        ilp.rightMargin = a.dp(9);
        row.addView(iv, ilp);

        TextView tv = a.text(label, 13f, labelColor);
        tv.setSingleLine(true);
        tv.setEllipsize(android.text.TextUtils.TruncateAt.END);
        row.addView(tv, new LinearLayout.LayoutParams(0, -2, 1f));

        row.setOnClickListener(
                v -> {
                    if (onTap != null) onTap.run();
                });
        return row;
    }

    private static void showMobileGroupSheet(
            final MainActivity a,
            final Cms.Config config,
            final java.util.List<Cms.Site> targetSites,
            final Runnable onParentMutated) {
        if (a == null || a.config != config || targetSites == null || targetSites.isEmpty()) return;
        final java.util.List<String> groups = collectGroups(config, true);
        String[] labels = new String[groups.size() + 1];
        for (int i = 0; i < groups.size(); i++) labels[i] = groups.get(i);
        labels[groups.size()] = "+ 新建自定义分组…";
        int curSel = 0;
        String curG = siteGroup(targetSites.get(0));
        for (int i = 0; i < groups.size(); i++) {
            if (curG.equals(groups.get(i))) {
                curSel = i;
                break;
            }
        }
        String title =
                targetSites.size() == 1
                        ? "修改分组 · " + targetSites.get(0).name
                        : "批量移动 " + targetSites.size() + " 条线路到分组";
        MobileBottomSheet.showPicker(
                a,
                title,
                null,
                labels,
                curSel,
                idx -> {
                    if (idx < groups.size()) {
                        saveBatchGroupOverrideInPlace(
                                a, config, targetSites, groups.get(idx), onParentMutated);
                    } else {
                        showMobileCustomGroupInputSheet(a, config, targetSites, onParentMutated);
                    }
                });
    }

    private static void showMobileCustomGroupInputSheet(
            final MainActivity a,
            final Cms.Config config,
            final java.util.List<Cms.Site> targetSites,
            final Runnable onParentMutated) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        LinearLayout box = a.vertical();
        box.setPadding(0, a.dp(4), 0, a.dp(6));

        EditText input = new EditText(a);
        input.setSingleLine(true);
        input.setHint("输入新分组名称（如：主力秒播）");
        input.setTextColor(p.textPrimary);
        input.setHintTextColor(p.textTertiary);
        input.setTextSize(14f);
        input.setBackground(MobileTheme.subtleBg(a, 12));
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        box.addView(input, new LinearLayout.LayoutParams(-1, -2));
        a.gap(box, 12);

        TextView saveBtn = a.text("保存到该分组", 14f, p.accentOnFill);
        saveBtn.setTypeface(null, Typeface.BOLD);
        saveBtn.setGravity(Gravity.CENTER);
        saveBtn.setPadding(0, a.dp(11), 0, a.dp(11));
        saveBtn.setBackground(MobileTheme.accentPillBg(a, 12));
        MobileMotion.bindPress(saveBtn, 0.96f);
        saveBtn.setOnClickListener(
                v -> {
                    String g = input.getText().toString().trim();
                    if (g.isEmpty()) {
                        MobileMotion.shakeInvalid(input);
                        a.toast("分组名称不能为空");
                        return;
                    }
                    if (handleRef[0] != null) handleRef[0].dismiss();
                    saveBatchGroupOverrideInPlace(a, config, targetSites, g, onParentMutated);
                });
        box.addView(saveBtn, new LinearLayout.LayoutParams(-1, -2));

        handleRef[0] = MobileBottomSheet.showHandle(a, "新建自定义分组", null, null, null, box, false);
    }

    private static void showMobileEditSiteSheet(
            final MainActivity a,
            final Cms.Config config,
            final Cms.Site site,
            final Runnable onParentMutated) {
        if (a == null || a.config != config || site == null) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        LinearLayout form = a.vertical();
        form.setPadding(0, a.dp(2), 0, a.dp(6));

        final EditText nameInput =
                addMobileFormInput(a, p, form, "线路名称", site.name, "输入线路显示名称", false);
        final EditText groupInput =
                addMobileFormInput(a, p, form, "所属分组", siteGroup(site), DEFAULT_GROUP, false);

        HorizontalScrollView grpScroll = new HorizontalScrollView(a);
        grpScroll.setHorizontalScrollBarEnabled(false);
        LinearLayout grpRow = a.row();
        grpRow.setPadding(0, a.dp(6), 0, a.dp(4));
        for (final String g : collectGroups(config, true)) {
            TextView chip = a.text(g, 11.5f, p.textSecondary);
            chip.setPadding(a.dp(10), a.dp(4), a.dp(10), a.dp(4));
            chip.setBackground(MobileTheme.subtleBg(a, 999));
            MobileMotion.bindPress(chip, 0.94f);
            chip.setOnClickListener(
                    v -> {
                        groupInput.setText(g);
                        groupInput.setSelection(g.length());
                    });
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-2, -2);
            clp.rightMargin = a.dp(6);
            grpRow.addView(chip, clp);
        }
        grpScroll.addView(grpRow);
        form.addView(grpScroll, new LinearLayout.LayoutParams(-1, -2));

        final EditText apiInput =
                addMobileFormInput(a, p, form, "接口地址 / Spider API", site.api, "https://…", false);
        final EditText playUrlInput =
                addMobileFormInput(
                        a,
                        p,
                        form,
                        "解析地址 PlayUrl（可选）",
                        site.playUrl == null ? "" : site.playUrl,
                        "留空使用直连",
                        false);
        String extInitial = site.ext == null ? "" : String.valueOf(site.ext);
        final EditText extInput =
                addMobileFormInput(a, p, form, "扩展参数 Ext（可选）", extInitial, "自定义参数", true);

        final boolean[] searchableFlag = {site.searchable};
        LinearLayout searchToggleRow =
                MobileSectionGroup.toggleRow(
                        a,
                        MobileIcons.IC_SEARCH,
                        0xFF10B981,
                        "允许参与全站聚合搜索",
                        searchableFlag[0],
                        checked -> searchableFlag[0] = checked);
        a.gap(form, 6);
        form.addView(searchToggleRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(form, 12);

        TextView saveBtn = a.text("保存线路修改", 14f, p.accentOnFill);
        saveBtn.setTypeface(null, Typeface.BOLD);
        saveBtn.setGravity(Gravity.CENTER);
        saveBtn.setPadding(0, a.dp(11), 0, a.dp(11));
        saveBtn.setBackground(MobileTheme.accentPillBg(a, 12));
        MobileMotion.bindPress(saveBtn, 0.96f);
        saveBtn.setOnClickListener(
                v -> {
                    String newName = nameInput.getText().toString().trim();
                    String newGroup = groupInput.getText().toString().trim();
                    if (newGroup.isEmpty()) newGroup = DEFAULT_GROUP;
                    String newApi = apiInput.getText().toString().trim();
                    String newPlayUrl = playUrlInput.getText().toString().trim();
                    String newExt = extInput.getText().toString();
                    if (newName.isEmpty() || newApi.isEmpty()) {
                        MobileMotion.shakeInvalid(nameInput);
                        a.toast("线路名称与接口地址不能为空");
                        return;
                    }
                    try {
                        String key = activeProfileKey(a, config);
                        org.json.JSONObject saved = loadSavedProfile(a, config);
                        org.json.JSONObject overrides = saved.optJSONObject("overrides");
                        if (overrides == null) overrides = new org.json.JSONObject();
                        org.json.JSONObject ov = new org.json.JSONObject();
                        ov.put("name", newName);
                        ov.put("group", newGroup);
                        ov.put("api", newApi);
                        ov.put("playUrl", newPlayUrl);
                        ov.put("ext", newExt);
                        ov.put("searchable", searchableFlag[0]);
                        overrides.put(site.siteId(), ov);
                        saved.put("overrides", overrides);
                        a.prefs.edit().putString(key, saved.toString()).apply();
                        applySiteOverride(site, ov);
                        synchronized (a) {
                            SourceEngine old = a.engines.remove(site.key);
                            if (old != null) {
                                a.worker.execute(
                                        () -> {
                                            try {
                                                old.close();
                                            } catch (Exception ignored) {
                                            }
                                        });
                            }
                        }
                        if (handleRef[0] != null) handleRef[0].dismiss();
                        a.toast("已保存线路修改");
                        if (onParentMutated != null) onParentMutated.run();
                    } catch (org.json.JSONException e) {
                        a.notice("无法保存线路修改");
                    }
                });
        form.addView(saveBtn, new LinearLayout.LayoutParams(-1, -2));

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a, "编辑线路 · " + site.name, "修改仅保存在本机并立即生效", null, null, form, true);
    }

    private static EditText addMobileFormInput(
            MainActivity a,
            MobileTheme.Palette p,
            LinearLayout parent,
            String label,
            String value,
            String hint,
            boolean multiline) {
        TextView tv = a.text(label, 12f, p.textSecondary);
        tv.setTypeface(null, Typeface.BOLD);
        tv.setPadding(0, a.dp(8), 0, a.dp(4));
        parent.addView(tv);
        EditText input = new EditText(a);
        if (multiline) {
            input.setSingleLine(false);
            input.setMaxLines(3);
        } else {
            input.setSingleLine(true);
        }
        input.setText(value == null ? "" : value);
        input.setHint(hint);
        input.setTextColor(p.textPrimary);
        input.setHintTextColor(p.textTertiary);
        input.setTextSize(13.5f);
        input.setBackground(MobileTheme.subtleBg(a, 12));
        input.setPadding(a.dp(12), a.dp(9), a.dp(12), a.dp(9));
        parent.addView(input, new LinearLayout.LayoutParams(-1, -2));
        return input;
    }

    /**
     * Full-featured Mobile Bottom Sheet source picker with group chips, responsive grid, resident
     * inline star + anchored {@code ...} bubble popover, and strictly 1-to-1 footer actions.
     */
    static void showMobileFullSourceSheet(final MainActivity a, String requestedGroup) {
        if (a == null || a.isFinishing()) return;
        if (a.config == null) {
            UiWidgets.showMobileImportDialog(a);
            return;
        }
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        final String[] activeGroup = {
            (requestedGroup == null || requestedGroup.trim().isEmpty()) ? "全部" : requestedGroup
        };

        LinearLayout content = a.vertical();
        content.setPadding(0, a.dp(2), 0, a.dp(6));

        HorizontalScrollView groupScroll = new HorizontalScrollView(a);
        groupScroll.setHorizontalScrollBarEnabled(false);
        final LinearLayout groupRow = a.row();
        groupScroll.addView(groupRow);
        LinearLayout.LayoutParams gLp = new LinearLayout.LayoutParams(-1, -2);
        gLp.bottomMargin = a.dp(10);
        content.addView(groupScroll, gLp);

        final LinearLayout gridHost = a.vertical();
        content.addView(gridHost, new LinearLayout.LayoutParams(-1, -2));

        final Runnable[] rebuildAll = new Runnable[1];
        rebuildAll[0] =
                () -> {
                    groupRow.removeAllViews();
                    gridHost.removeAllViews();

                    java.util.List<String> filterGroups = new java.util.ArrayList<>();
                    filterGroups.add("全部");
                    filterGroups.add("★ 常用");
                    for (String g : collectGroups(a.config, false)) {
                        if (!filterGroups.contains(g)) filterGroups.add(g);
                    }
                    if (!filterGroups.contains(activeGroup[0])) {
                        activeGroup[0] = "全部";
                    }
                    for (int i = 0; i < filterGroups.size(); i++) {
                        final String grp = filterGroups.get(i);
                        boolean sel = grp.equals(activeGroup[0]);
                        TextView chip = a.text(grp, 12f, sel ? p.accentOnFill : p.textSecondary);
                        chip.setTypeface(null, sel ? Typeface.BOLD : Typeface.NORMAL);
                        chip.setSingleLine(true);
                        chip.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
                        chip.setBackground(
                                sel
                                        ? MobileTheme.accentPillBg(a, 999)
                                        : MobileTheme.subtleBg(a, 999));
                        MobileMotion.bindPress(chip, 0.94f);
                        chip.setOnClickListener(
                                v -> {
                                    activeGroup[0] = grp;
                                    rebuildAll[0].run();
                                });
                        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-2, -2);
                        if (i + 1 < filterGroups.size()) clp.rightMargin = a.dp(6);
                        groupRow.addView(chip, clp);
                    }

                    java.util.List<Cms.Site> shown = new java.util.ArrayList<>();
                    String selectedKey = a.prefs.getString(Prefs.SELECTED_SITE, "");
                    for (Cms.Site s : a.config.sites) {
                        if (s == null) continue;
                        if ("全部".equals(activeGroup[0])) {
                            shown.add(s);
                        } else if ("★ 常用".equals(activeGroup[0])) {
                            if (SourcePreferences.isPreferred(a, s)) shown.add(s);
                        } else if (activeGroup[0].equals(siteGroup(s))) {
                            shown.add(s);
                        }
                    }
                    if (shown.isEmpty()) {
                        TextView empty = a.text("该分组暂无片源线路", 13f, p.textSecondary);
                        empty.setPadding(a.dp(4), a.dp(16), a.dp(4), a.dp(16));
                        gridHost.addView(empty);
                        return;
                    }

                    float density = Math.max(1f, a.getResources().getDisplayMetrics().density);
                    float fontScale = a.getResources().getConfiguration().fontScale;
                    float availWidthDp =
                            SourcePickerLayout.computeQuickSwitchContentWidthDp(
                                    a.windowWidth() / density, a.isPortrait());
                    int cols =
                            SourcePickerLayout.resolveColumns(
                                    availWidthDp,
                                    fontScale,
                                    a.isPortrait() ? 2 : 3,
                                    SourcePickerLayout.QUICK_SWITCH_MIN_CARD_DP,
                                    SourcePickerLayout.DEFAULT_GAP_DP);
                    int gapPx = a.dp(8);
                    LinearLayout row = null;
                    int colIdx = 0;
                    for (final Cms.Site s : shown) {
                        if (row == null || colIdx == cols) {
                            row = a.row();
                            row.setBaselineAligned(false);
                            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                            rlp.bottomMargin = gapPx;
                            gridHost.addView(row, rlp);
                            colIdx = 0;
                        }
                        final boolean avail = a.available(s);
                        final boolean isCur = s.key.equals(selectedKey);
                        final boolean isPref = avail && SourcePreferences.isPreferred(a, s);
                        LinearLayout card =
                                SourcePickerLayout.buildMobileSourceCard(
                                        a,
                                        s,
                                        isCur,
                                        isPref,
                                        avail,
                                        () -> {
                                            if (!avail) {
                                                a.notice(s.limitation());
                                                return;
                                            }
                                            commitSelectedSiteForCrashGuard(a, s.key);
                                            if (handleRef[0] != null) handleRef[0].dismiss();
                                            a.back.clear();
                                            a.open(new MainActivity.Screen(a::home), false);
                                        },
                                        () -> {
                                            a.prefs
                                                    .edit()
                                                    .putString(
                                                            Prefs.PREFERRED_SITE,
                                                            isPref
                                                                    ? ""
                                                                    : SourcePreferences.identity(s))
                                                    .apply();
                                            a.toast(isPref ? "已取消常用片源" : "已设为常用片源");
                                            rebuildAll[0].run();
                                        },
                                        anchorView ->
                                                showAnchoredSiteBubble(
                                                        a, a.config, s, anchorView, rebuildAll[0]));
                        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
                        if (colIdx + 1 < cols) clp.rightMargin = gapPx;
                        row.addView(card, clp);
                        colIdx++;
                    }
                    if (row != null && colIdx > 0 && colIdx < cols) {
                        for (int pad = colIdx; pad < cols; pad++) {
                            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, 1, 1f);
                            if (pad + 1 < cols) plp.rightMargin = gapPx;
                            row.addView(new View(a), plp);
                        }
                    }
                };
        rebuildAll[0].run();

        final boolean hasDepots = a.config.depots != null && a.config.depots.length() > 1;
        LinearLayout footer = a.row();
        footer.setPadding(0, a.dp(6), 0, 0);

        TextView batchBtn = a.text("批量整理", 12.5f, p.textPrimary);
        batchBtn.setTypeface(null, Typeface.BOLD);
        batchBtn.setGravity(Gravity.CENTER);
        batchBtn.setBackground(MobileTheme.subtleBg(a, 999));
        MobileMotion.bindPress(batchBtn, 0.95f);
        batchBtn.setOnClickListener(v -> showMobileBatchManageSheet(a, rebuildAll[0]));
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        blp.rightMargin = a.dp(8);
        footer.addView(batchBtn, blp);

        TextView depotBtn = a.text("多仓 / 订阅", 12.5f, p.accentOnFill);
        depotBtn.setTypeface(null, Typeface.BOLD);
        depotBtn.setGravity(Gravity.CENTER);
        depotBtn.setBackground(MobileTheme.accentPillBg(a, 999));
        MobileMotion.bindPress(depotBtn, 0.95f);
        depotBtn.setOnClickListener(
                v -> {
                    if (handleRef[0] != null) handleRef[0].dismiss();
                    showMobileDepotCardsSheet(a, hasDepots ? 0 : 1);
                });
        footer.addView(depotBtn, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
        content.addView(footer, new LinearLayout.LayoutParams(-1, -2));

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a, "全部片源与分组", "按分组筛选 · 点击右侧按钮可气泡管理线路", null, null, content, true);
    }

    /** Clean Mobile Bottom Sheet for batch move group, batch delete, and restoring deleted routes. */
    static void showMobileBatchManageSheet(final MainActivity a, final Runnable onParentMutated) {
        if (a == null || a.isFinishing()) return;
        final Cms.Config config = a.config;
        if (config == null) {
            a.notice("暂无可整理的线路");
            return;
        }
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        final java.util.Set<String> selectedIds = new java.util.LinkedHashSet<>();

        LinearLayout content = a.vertical();
        content.setPadding(0, a.dp(2), 0, a.dp(6));

        final LinearLayout listHost = a.vertical();
        content.addView(listHost, new LinearLayout.LayoutParams(-1, -2));

        final Runnable[] rebuild = new Runnable[1];
        rebuild[0] =
                () -> {
                    listHost.removeAllViews();
                    if (config.sites.isEmpty()) {
                        TextView emp = a.text("当前暂无活跃线路", 13f, p.textSecondary);
                        emp.setPadding(a.dp(4), a.dp(14), a.dp(4), a.dp(14));
                        listHost.addView(emp);
                        return;
                    }
                    int cols = 2;
                    int gap = a.dp(8);
                    LinearLayout row = null;
                    int colIdx = 0;
                    for (final Cms.Site s : config.sites) {
                        if (s == null) continue;
                        final String sid = s.siteId();
                        final boolean checked = selectedIds.contains(sid);
                        if (row == null || colIdx >= cols) {
                            row = a.row();
                            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                            rlp.bottomMargin = gap;
                            listHost.addView(row, rlp);
                            colIdx = 0;
                        }
                        LinearLayout card = a.row();
                        card.setGravity(Gravity.CENTER_VERTICAL);
                        card.setPadding(a.dp(10), a.dp(9), a.dp(10), a.dp(9));
                        android.graphics.drawable.GradientDrawable bg =
                                a.bg(
                                        checked
                                                ? MobileTheme.withAlpha(
                                                        p.accent, p.isDark ? 0x2E : 0x1A)
                                                : p.bgSubtle,
                                        12);
                        bg.setStroke(
                                checked ? a.dp(1.2f) : MobileTheme.hairlinePx(a),
                                checked ? p.accent : p.hairline);
                        card.setBackground(bg);

                        LinearLayout tc = a.vertical();
                        TextView nt = a.text(s.name, 12.5f, checked ? p.accent : p.textPrimary);
                        nt.setTypeface(null, Typeface.BOLD);
                        nt.setSingleLine(true);
                        nt.setEllipsize(android.text.TextUtils.TruncateAt.END);
                        tc.addView(nt);
                        TextView gt = a.text(siteGroup(s), 10.5f, p.textSecondary);
                        gt.setSingleLine(true);
                        tc.addView(gt);
                        card.addView(tc, new LinearLayout.LayoutParams(0, -2, 1f));

                        MobileIcons.IconView chk =
                                MobileIcons.create(
                                        a,
                                        MobileIcons.IC_CHECK,
                                        14f,
                                        checked
                                                ? p.accent
                                                : MobileTheme.withAlpha(p.textTertiary, 0x55));
                        LinearLayout.LayoutParams clp =
                                new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
                        clp.leftMargin = a.dp(6);
                        card.addView(chk, clp);

                        MobileMotion.bindPress(card, 0.96f);
                        card.setOnClickListener(
                                v -> {
                                    if (checked) selectedIds.remove(sid);
                                    else selectedIds.add(sid);
                                    rebuild[0].run();
                                });
                        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(0, -2, 1f);
                        if (colIdx + 1 < cols) cardLp.rightMargin = gap;
                        row.addView(card, cardLp);
                        colIdx++;
                    }
                    if (row != null && colIdx > 0 && colIdx < cols) {
                        row.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));
                    }
                };
        rebuild[0].run();

        org.json.JSONObject savedProf = loadSavedProfile(a, config);
        org.json.JSONArray removedArr = savedProf.optJSONArray("removed");
        final int removedCount = removedArr != null ? removedArr.length() : 0;

        LinearLayout footer = a.row();
        footer.setPadding(0, a.dp(6), 0, 0);

        TextView moveBtn = a.text("批量改分组", 12f, p.textPrimary);
        moveBtn.setTypeface(null, Typeface.BOLD);
        moveBtn.setGravity(Gravity.CENTER);
        moveBtn.setBackground(MobileTheme.subtleBg(a, 999));
        MobileMotion.bindPress(moveBtn, 0.95f);
        moveBtn.setOnClickListener(
                v -> {
                    java.util.List<Cms.Site> chosen = new java.util.ArrayList<>();
                    for (Cms.Site s : config.sites) {
                        if (s != null && selectedIds.contains(s.siteId())) chosen.add(s);
                    }
                    if (chosen.isEmpty()) {
                        a.toast("请先点选要移动分组的线路");
                        return;
                    }
                    showMobileGroupSheet(
                            a,
                            config,
                            chosen,
                            () -> {
                                selectedIds.clear();
                                rebuild[0].run();
                                if (onParentMutated != null) onParentMutated.run();
                            });
                });
        LinearLayout.LayoutParams mLp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        mLp.rightMargin = a.dp(6);
        footer.addView(moveBtn, mLp);

        TextView delBtn = a.text("批量删除", 12f, 0xFFFFFFFF);
        delBtn.setTypeface(null, Typeface.BOLD);
        delBtn.setGravity(Gravity.CENTER);
        delBtn.setBackground(a.bg(p.danger, 999));
        MobileMotion.bindPress(delBtn, 0.95f);
        delBtn.setOnClickListener(
                v -> {
                    final java.util.List<Cms.Site> chosen = new java.util.ArrayList<>();
                    for (Cms.Site s : config.sites) {
                        if (s != null && selectedIds.contains(s.siteId())) chosen.add(s);
                    }
                    if (chosen.isEmpty()) {
                        a.toast("请先点选要删除的线路");
                        return;
                    }
                    MobileBottomSheet.showConfirm(
                            a,
                            "删除所选 " + chosen.size() + " 条线路？",
                            "删除后可随时在此页点击「恢复已删」找回。",
                            "确认删除",
                            true,
                            () -> {
                                for (Cms.Site remSite : chosen) {
                                    mutateSiteOrderOrRemoveInPlace(a, config, remSite, -1);
                                }
                                selectedIds.clear();
                                rebuild[0].run();
                                if (onParentMutated != null) onParentMutated.run();
                            });
                });
        LinearLayout.LayoutParams dLp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        if (removedCount > 0) dLp.rightMargin = a.dp(6);
        footer.addView(delBtn, dLp);

        if (removedCount > 0) {
            TextView restoreBtn = a.text("恢复已删(" + removedCount + ")", 12f, p.accentOnFill);
            restoreBtn.setTypeface(null, Typeface.BOLD);
            restoreBtn.setGravity(Gravity.CENTER);
            restoreBtn.setBackground(MobileTheme.accentPillBg(a, 999));
            MobileMotion.bindPress(restoreBtn, 0.95f);
            restoreBtn.setOnClickListener(
                    v -> {
                        if (handleRef[0] != null) handleRef[0].dismiss();
                        showMobileRestoreRemovedSheet(a, config, onParentMutated);
                    });
            footer.addView(restoreBtn, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
        }
        content.addView(footer, new LinearLayout.LayoutParams(-1, -2));

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a, "批量整理线路", "点选卡片即可多选批量改分组或删除", null, null, content, true);
    }

    private static void showMobileRestoreRemovedSheet(
            final MainActivity a, final Cms.Config config, final Runnable onParentMutated) {
        org.json.JSONObject saved = loadSavedProfile(a, config);
        org.json.JSONArray removed = saved.optJSONArray("removed");
        if (removed == null || removed.length() == 0) {
            a.toast("没有已删除的线路");
            return;
        }
        java.util.Map<String, String> nameById = new java.util.LinkedHashMap<>();
        if (config.raw != null && !config.raw.isEmpty()) {
            try {
                String origin = !config.origin.isEmpty() ? config.origin : a.configOrigin;
                Cms.Config rawParsed = Cms.parseConfig(config.raw, origin);
                for (Cms.Site s : rawParsed.sites) nameById.put(s.siteId(), s.name);
            } catch (Exception ignored) {
            }
        }
        final java.util.List<String> ids = new java.util.ArrayList<>();
        for (int i = 0; i < removed.length(); i++) {
            String id = removed.optString(i);
            if (!id.isEmpty()) ids.add(id);
        }
        String[] labels = new String[ids.size() + 1];
        labels[0] = "全部恢复（共 " + ids.size() + " 条）";
        for (int i = 0; i < ids.size(); i++) {
            String id = ids.get(i);
            labels[i + 1] = "恢复 · " + (nameById.containsKey(id) ? nameById.get(id) : id);
        }
        MobileBottomSheet.showPicker(
                a,
                "恢复已删除的线路",
                null,
                labels,
                0,
                idx -> {
                    String key = activeProfileKey(a, config);
                    if (idx == 0) {
                        saved.remove("removed");
                    } else {
                        String restoreId = ids.get(idx - 1);
                        org.json.JSONArray next = new org.json.JSONArray();
                        for (String id : ids) {
                            if (!id.equals(restoreId)) next.put(id);
                        }
                        try {
                            saved.put("removed", next);
                        } catch (org.json.JSONException ignored) {
                        }
                    }
                    a.prefs.edit().putString(key, saved.toString()).apply();
                    String origin = !config.origin.isEmpty() ? config.origin : a.configOrigin;
                    if (config.raw != null && !config.raw.isEmpty()) {
                        try {
                            Cms.Config fresh = Cms.parseConfig(config.raw, origin);
                            applyEdits(a, fresh, origin);
                            a.closeEngines();
                            a.config = fresh;
                            ensureValidSelectedSite(a, fresh);
                        } catch (Exception ignored) {
                        }
                    }
                    a.toast("已恢复线路");
                    if (onParentMutated != null) onParentMutated.run();
                });
    }

    /**
     * Compact 2-column small-card Multi-Depot / Saved-Subscription sheet replacing spacious legacy
     * full-width AppDialog pickers (Item 9).
     */
    static void showMobileDepotCardsSheet(final MainActivity a, int initialTab) {
        if (a == null || a.isFinishing()) return;
        final Cms.Config previous = a.config;
        final String previousOrigin = a.configOrigin;
        final String previousSelection = a.prefs.getString(Prefs.SELECTED_SITE, "");
        final ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];

        final org.json.JSONArray depots = previous != null ? previous.depots : null;
        final boolean hasDepots = depots != null && depots.length() > 0;
        final int[] activeTab = {hasDepots && initialTab == 0 ? 0 : 1};
        final boolean[] multiMode = {false};
        final java.util.Set<Integer> chosenDepots = new java.util.LinkedHashSet<>();
        final java.util.Set<String> chosenSubIds = new java.util.LinkedHashSet<>();
        final java.util.List<ConfigLibrary.Entry> loadedEntries = new java.util.ArrayList<>();
        final boolean[] entriesLoaded = {false};
        final String[] activeEntryId = {""};

        LinearLayout content = a.vertical();
        content.setPadding(0, a.dp(2), 0, a.dp(6));

        final LinearLayout batchBarHost = a.row();
        batchBarHost.setGravity(Gravity.CENTER_VERTICAL);
        batchBarHost.setVisibility(View.GONE);
        final LinearLayout bodyHost = a.vertical();
        final LinearLayout footerHost = a.row();
        footerHost.setPadding(0, a.dp(8), 0, 0);

        final Runnable[] renderAll = new Runnable[1];
        renderAll[0] =
                () -> {
                    batchBarHost.removeAllViews();
                    bodyHost.removeAllViews();
                    footerHost.removeAllViews();
                    int cols = 2;
                    int gap = a.dp(8);
                    LinearLayout row = null;
                    int colIdx = 0;

                    if (multiMode[0]) {
                        batchBarHost.setVisibility(View.VISIBLE);
                        batchBarHost.setPadding(a.dp(2), 0, a.dp(2), a.dp(8));
                        final int totalSelectable =
                                (activeTab[0] == 0 && hasDepots)
                                        ? depots.length()
                                        : loadedEntries.size();
                        final int curSelected =
                                (activeTab[0] == 0 && hasDepots)
                                        ? chosenDepots.size()
                                        : chosenSubIds.size();
                        final boolean allChecked =
                                totalSelectable > 0 && curSelected >= totalSelectable;
                        TextView selCount =
                                a.text(
                                        "已选 " + curSelected + " / " + totalSelectable + " 项",
                                        12.5f,
                                        p.textSecondary);
                        selCount.setTypeface(null, Typeface.BOLD);
                        batchBarHost.addView(selCount, new LinearLayout.LayoutParams(0, -2, 1f));

                        TextView toggleAll =
                                a.text(allChecked ? "取消全选" : "全选", 12.5f, p.accent);
                        toggleAll.setTypeface(null, Typeface.BOLD);
                        toggleAll.setPadding(a.dp(10), a.dp(5), a.dp(10), a.dp(5));
                        toggleAll.setBackground(MobileTheme.pillBg(a, true, 999));
                        MobileMotion.bindPress(toggleAll, 0.94f);
                        toggleAll.setOnClickListener(
                                v -> {
                                    if (activeTab[0] == 0 && hasDepots) {
                                        if (allChecked) chosenDepots.clear();
                                        else {
                                            for (int k = 0; k < depots.length(); k++)
                                                chosenDepots.add(k);
                                        }
                                    } else {
                                        if (allChecked) chosenSubIds.clear();
                                        else {
                                            for (ConfigLibrary.Entry en : loadedEntries)
                                                chosenSubIds.add(en.id);
                                        }
                                    }
                                    renderAll[0].run();
                                });
                        batchBarHost.addView(toggleAll);
                    } else {
                        batchBarHost.setVisibility(View.GONE);
                    }

                    if (activeTab[0] == 0 && hasDepots) {
                        for (int i = 0; i < depots.length(); i++) {
                            final int depotIdx = i;
                            org.json.JSONObject dep = depots.optJSONObject(i);
                            if (dep == null) continue;
                            final String dUrl = dep.optString("url", "").trim();
                            final String dName = dep.optString("name", "子仓库 " + (i + 1)).trim();
                            boolean isCur =
                                    !dUrl.isEmpty()
                                            && dUrl.equals(
                                                    previousOrigin == null ? "" : previousOrigin);
                            boolean checked = chosenDepots.contains(depotIdx);
                            if (row == null || colIdx >= cols) {
                                row = a.row();
                                row.setBaselineAligned(false);
                                LinearLayout.LayoutParams rlp =
                                        new LinearLayout.LayoutParams(-1, -2);
                                rlp.bottomMargin = gap;
                                bodyHost.addView(row, rlp);
                                colIdx = 0;
                            }
                            LinearLayout card =
                                    buildCompactDepotCard(
                                            a,
                                            p,
                                            dName,
                                            isCur ? "当前子仓" : compactHostOf(dUrl),
                                            isCur,
                                            multiMode[0],
                                            checked,
                                            null,
                                            null,
                                            () -> {
                                                if (multiMode[0]) {
                                                    if (checked) chosenDepots.remove(depotIdx);
                                                    else chosenDepots.add(depotIdx);
                                                    renderAll[0].run();
                                                    return;
                                                }
                                                if (handleRef[0] != null) handleRef[0].dismiss();
                                                switchMobileWarehouse(a, previous, dUrl);
                                            });
                            LinearLayout.LayoutParams clp =
                                    new LinearLayout.LayoutParams(0, -2, 1f);
                            if (colIdx + 1 < cols) clp.rightMargin = gap;
                            row.addView(card, clp);
                            colIdx++;
                        }
                    } else if (!entriesLoaded[0]) {
                        TextView loadingTv = a.text("正在读取已保存订阅…", 12.5f, p.textSecondary);
                        loadingTv.setPadding(a.dp(4), a.dp(14), a.dp(4), a.dp(14));
                        bodyHost.addView(loadingTv);
                    } else if (loadedEntries.isEmpty()) {
                        TextView emptyTv =
                                a.text("暂无已保存的订阅，点击下方导入网址或批量导入本地文件", 12.5f, p.textSecondary);
                        emptyTv.setPadding(a.dp(4), a.dp(16), a.dp(4), a.dp(16));
                        bodyHost.addView(emptyTv);
                    } else {
                        for (int i = 0; i < loadedEntries.size(); i++) {
                            final ConfigLibrary.Entry entry = loadedEntries.get(i);
                            final boolean isCur = entry.id.equals(activeEntryId[0]);
                            final boolean checked = chosenSubIds.contains(entry.id);
                            String stamp = SourceController.formatShortTimestamp(entry.updated);
                            String kindTag =
                                    ConfigLibrary.isLocalFileOrigin(entry.origin) ? "本地 · " : "";
                            String subText =
                                    (isCur ? "当前 · " : kindTag)
                                            + (stamp.isEmpty()
                                                    ? compactHostOf(entry.origin)
                                                    : stamp);
                            Runnable onRename =
                                    !multiMode[0]
                                            ? () ->
                                                    showRenameSubscriptionSheet(
                                                            a,
                                                            library,
                                                            entry,
                                                            () ->
                                                                    a.worker.execute(
                                                                            () -> {
                                                                                try {
                                                                                    java.util.List<
                                                                                                    ConfigLibrary
                                                                                                            .Entry>
                                                                                            next =
                                                                                                    library
                                                                                                            .entries();
                                                                                    a.ui.post(
                                                                                            () -> {
                                                                                                loadedEntries
                                                                                                        .clear();
                                                                                                loadedEntries
                                                                                                        .addAll(
                                                                                                                next);
                                                                                                renderAll[
                                                                                                        0]
                                                                                                        .run();
                                                                                            });
                                                                                } catch (
                                                                                        Exception
                                                                                                ignored) {
                                                                                }
                                                                            }))
                                            : null;
                            Runnable onDelete =
                                    (!isCur && loadedEntries.size() > 1 && !multiMode[0])
                                            ? () ->
                                                    MobileBottomSheet.showConfirm(
                                                            a,
                                                            "移除订阅「" + entry.name + "」？",
                                                            "移除后不影响当前使用的片源，多端云同步也会记录此次删除。",
                                                            "确认移除",
                                                            true,
                                                            () ->
                                                                    a.worker.execute(
                                                                            () -> {
                                                                                try {
                                                                                    library.remove(
                                                                                            entry.id);
                                                                                    if (!ConfigLibrary
                                                                                            .isLocalFileOrigin(
                                                                                                    entry
                                                                                                            .origin)) {
                                                                                        CloudSyncDialog
                                                                                                .onSubscriptionDeleted(
                                                                                                        a,
                                                                                                        entry
                                                                                                                .id);
                                                                                    }
                                                                                    java.util.List<
                                                                                                    ConfigLibrary
                                                                                                            .Entry>
                                                                                            next =
                                                                                                    library
                                                                                                            .entries();
                                                                                    a.ui.post(
                                                                                            () -> {
                                                                                                loadedEntries
                                                                                                        .clear();
                                                                                                loadedEntries
                                                                                                        .addAll(
                                                                                                                next);
                                                                                                a
                                                                                                        .toast(
                                                                                                                "已移除订阅："
                                                                                                                        + entry
                                                                                                                                .name);
                                                                                                renderAll[
                                                                                                        0]
                                                                                                        .run();
                                                                                            });
                                                                                } catch (
                                                                                        Exception
                                                                                                err) {
                                                                                    a.ui.post(
                                                                                            () ->
                                                                                                    a
                                                                                                            .notice(
                                                                                                                    "删除订阅失败："
                                                                                                                            + err
                                                                                                                                    .getMessage()));
                                                                                }
                                                                            }))
                                            : null;

                            if (row == null || colIdx >= cols) {
                                row = a.row();
                                row.setBaselineAligned(false);
                                LinearLayout.LayoutParams rlp =
                                        new LinearLayout.LayoutParams(-1, -2);
                                rlp.bottomMargin = gap;
                                bodyHost.addView(row, rlp);
                                colIdx = 0;
                            }
                            LinearLayout card =
                                    buildCompactDepotCard(
                                            a,
                                            p,
                                            entry.name,
                                            subText,
                                            isCur,
                                            multiMode[0],
                                            checked,
                                            onRename,
                                            onDelete,
                                            () -> {
                                                if (multiMode[0]) {
                                                    if (checked) chosenSubIds.remove(entry.id);
                                                    else chosenSubIds.add(entry.id);
                                                    renderAll[0].run();
                                                    return;
                                                }
                                                if (isCur) {
                                                    if (handleRef[0] != null)
                                                        handleRef[0].dismiss();
                                                    return;
                                                }
                                                if (handleRef[0] != null) handleRef[0].dismiss();
                                                a.worker.execute(
                                                        () -> {
                                                            try {
                                                                Cms.Config saved =
                                                                        Cms.parseConfig(
                                                                                library.raw(entry),
                                                                                entry.origin);
                                                                a.ui.post(
                                                                        () -> {
                                                                            if (a.isFinishing()
                                                                                    || a.config
                                                                                            != previous)
                                                                                return;
                                                                            try {
                                                                                SourceController
                                                                                        .saveConfig(
                                                                                                a,
                                                                                                saved,
                                                                                                entry.origin,
                                                                                                null,
                                                                                                entry.name,
                                                                                                null);
                                                                            } catch (Exception e) {
                                                                                a.notice(
                                                                                        "订阅切换失败，已保留当前片源");
                                                                            }
                                                                        });
                                                            } catch (Exception e) {
                                                                a.ui.post(
                                                                        () ->
                                                                                a.notice(
                                                                                        "无法读取这份订阅，已保留当前片源"));
                                                            }
                                                        });
                                            });
                            LinearLayout.LayoutParams clp =
                                    new LinearLayout.LayoutParams(0, -2, 1f);
                            if (colIdx + 1 < cols) clp.rightMargin = gap;
                            row.addView(card, clp);
                            colIdx++;
                        }
                    }

                    if (row != null && colIdx > 0 && colIdx < cols) {
                        row.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));
                    }

                    // Footer bar
                    boolean canBatch =
                            (activeTab[0] == 0 && hasDepots && depots.length() >= 2)
                                    || (activeTab[0] == 1 && !loadedEntries.isEmpty());
                    if (multiMode[0]) {
                        TextView cancelBtn = a.text("完成", 12.5f, p.textPrimary);
                        cancelBtn.setTypeface(null, Typeface.BOLD);
                        cancelBtn.setGravity(Gravity.CENTER);
                        cancelBtn.setBackground(MobileTheme.subtleBg(a, 999));
                        MobileMotion.bindPress(cancelBtn, 0.95f);
                        cancelBtn.setOnClickListener(
                                v -> {
                                    multiMode[0] = false;
                                    chosenSubIds.clear();
                                    chosenDepots.clear();
                                    renderAll[0].run();
                                });
                        LinearLayout.LayoutParams cLp =
                                new LinearLayout.LayoutParams(0, a.dp(38), 0.8f);
                        cLp.rightMargin = a.dp(6);
                        footerHost.addView(cancelBtn, cLp);

                        if (activeTab[0] == 1) {
                            TextView batchDelBtn = a.text("批量删除", 12.5f, p.danger);
                            batchDelBtn.setTypeface(null, Typeface.BOLD);
                            batchDelBtn.setGravity(Gravity.CENTER);
                            batchDelBtn.setBackground(
                                    a.bg(
                                            MobileTheme.withAlpha(
                                                    p.danger, p.isDark ? 0x26 : 0x16),
                                            999));
                            MobileMotion.bindPress(batchDelBtn, 0.95f);
                            batchDelBtn.setOnClickListener(
                                    v -> {
                                        if (chosenSubIds.isEmpty()) {
                                            a.toast("请先勾选要删除的订阅");
                                            return;
                                        }
                                        final java.util.List<ConfigLibrary.Entry> targets =
                                                new java.util.ArrayList<>();
                                        for (ConfigLibrary.Entry en : loadedEntries) {
                                            if (chosenSubIds.contains(en.id)) targets.add(en);
                                        }
                                        if (targets.isEmpty()) return;
                                        MobileBottomSheet.showConfirm(
                                                a,
                                                "批量删除 " + targets.size() + " 个订阅？",
                                                "删除后不可恢复；如包含当前使用订阅将自动切换至其他已存订阅。",
                                                "确认删除",
                                                true,
                                                () ->
                                                        a.worker.execute(
                                                                () -> {
                                                                    try {
                                                                        java.util.List<String> ids =
                                                                                new java.util.ArrayList<>();
                                                                        boolean removedActive =
                                                                                false;
                                                                        for (ConfigLibrary.Entry
                                                                                en : targets) {
                                                                            ids.add(en.id);
                                                                            if (en.id.equals(
                                                                                    activeEntryId[
                                                                                            0])) {
                                                                                removedActive =
                                                                                        true;
                                                                            }
                                                                            if (!ConfigLibrary
                                                                                    .isLocalFileOrigin(
                                                                                            en
                                                                                                    .origin)) {
                                                                                CloudSyncDialog
                                                                                        .onSubscriptionDeleted(
                                                                                                a,
                                                                                                en
                                                                                                        .id);
                                                                            }
                                                                        }
                                                                        int removedCount =
                                                                                library.removeBatch(
                                                                                        ids);
                                                                        java.util.List<
                                                                                        ConfigLibrary
                                                                                                .Entry>
                                                                                remaining =
                                                                                        library
                                                                                                .entries();
                                                                        Cms.Config fallbackCfg =
                                                                                null;
                                                                        ConfigLibrary.Entry
                                                                                fallbackEntry =
                                                                                        null;
                                                                        if (removedActive
                                                                                && !remaining
                                                                                        .isEmpty()) {
                                                                            fallbackEntry =
                                                                                    remaining.get(
                                                                                            0);
                                                                            fallbackCfg =
                                                                                    Cms.parseConfig(
                                                                                            library.raw(
                                                                                                    fallbackEntry),
                                                                                            fallbackEntry
                                                                                                    .origin);
                                                                        }
                                                                        final boolean fRemActive =
                                                                                removedActive;
                                                                        final Cms.Config fFbCfg =
                                                                                fallbackCfg;
                                                                        final ConfigLibrary.Entry
                                                                                fFbEntry =
                                                                                        fallbackEntry;
                                                                        a.ui.post(
                                                                                () -> {
                                                                                    chosenSubIds
                                                                                            .clear();
                                                                                    loadedEntries
                                                                                            .clear();
                                                                                    loadedEntries
                                                                                            .addAll(
                                                                                                    remaining);
                                                                                    a.toast(
                                                                                            "已删除 "
                                                                                                    + removedCount
                                                                                                    + " 个订阅");
                                                                                    if (fRemActive) {
                                                                                        if (handleRef[
                                                                                                        0]
                                                                                                != null)
                                                                                            handleRef[
                                                                                                            0]
                                                                                                    .dismiss();
                                                                                        if (fFbCfg
                                                                                                        != null
                                                                                                && fFbEntry
                                                                                                        != null) {
                                                                                            try {
                                                                                                SourceController
                                                                                                        .saveConfig(
                                                                                                                a,
                                                                                                                fFbCfg,
                                                                                                                fFbEntry
                                                                                                                        .origin,
                                                                                                                null,
                                                                                                                fFbEntry
                                                                                                                        .name,
                                                                                                                null);
                                                                                            } catch (
                                                                                                    Exception
                                                                                                            ignored) {
                                                                                            }
                                                                                        } else {
                                                                                            a
                                                                                                    .closeEngines();
                                                                                            a.config =
                                                                                                    null;
                                                                                            a
                                                                                                            .configOrigin =
                                                                                                    "";
                                                                                            if (a.configStore
                                                                                                    != null) {
                                                                                                try {
                                                                                                    a.configStore
                                                                                                            .deleteSequenced();
                                                                                                } catch (
                                                                                                        Exception
                                                                                                                ignored) {
                                                                                                }
                                                                                            }
                                                                                            a.prefs
                                                                                                    .edit()
                                                                                                    .remove(
                                                                                                            Prefs
                                                                                                                    .ORIGIN)
                                                                                                    .remove(
                                                                                                            Prefs
                                                                                                                    .SELECTED_SITE)
                                                                                                    .remove(
                                                                                                            Prefs
                                                                                                                    .ACTIVE_SUBSCRIPTION_ID)
                                                                                                    .apply();
                                                                                            a
                                                                                                    .refresh();
                                                                                        }
                                                                                        return;
                                                                                    }
                                                                                    renderAll[0]
                                                                                            .run();
                                                                                });
                                                                    } catch (Exception err) {
                                                                        a.ui.post(
                                                                                () ->
                                                                                        a.notice(
                                                                                                "批量删除失败："
                                                                                                        + err
                                                                                                                .getMessage()));
                                                                    }
                                                                }));
                                    });
                            LinearLayout.LayoutParams delLp =
                                    new LinearLayout.LayoutParams(0, a.dp(38), 1f);
                            delLp.rightMargin = a.dp(6);
                            footerHost.addView(batchDelBtn, delLp);
                        }

                        TextView mergeGo = a.text("合并分组", 12.5f, p.accentOnFill);
                        mergeGo.setTypeface(null, Typeface.BOLD);
                        mergeGo.setGravity(Gravity.CENTER);
                        mergeGo.setBackground(MobileTheme.accentPillBg(a, 999));
                        MobileMotion.bindPress(mergeGo, 0.95f);
                        mergeGo.setOnClickListener(
                                v -> {
                                    if (activeTab[0] == 0 && hasDepots) {
                                        java.util.List<SubscriptionManager.ImportSpec> specs =
                                                new java.util.ArrayList<>();
                                        for (int idx : chosenDepots) {
                                            org.json.JSONObject r = depots.optJSONObject(idx);
                                            if (r == null) continue;
                                            String u = r.optString("url", "").trim();
                                            String n = r.optString("name", "").trim();
                                            if (Cms.isHttp(u)) {
                                                specs.add(new SubscriptionManager.ImportSpec(n, u));
                                            }
                                        }
                                        if (specs.size() < 2) {
                                            a.toast("请至少勾选 2 个子仓库");
                                            return;
                                        }
                                        if (handleRef[0] != null) handleRef[0].dismiss();
                                        mergeMobileWarehousesSpecs(a, specs);
                                    } else {
                                        java.util.List<ConfigLibrary.Entry> chosen =
                                                new java.util.ArrayList<>();
                                        for (ConfigLibrary.Entry en : loadedEntries) {
                                            if (chosenSubIds.contains(en.id)
                                                    && !SubscriptionManager.isMergedOrigin(
                                                            en.origin)) {
                                                chosen.add(en);
                                            }
                                        }
                                        if (chosen.size() < 2) {
                                            a.toast("请至少勾选 2 个非合并订阅源");
                                            return;
                                        }
                                        if (handleRef[0] != null) handleRef[0].dismiss();
                                        SourceController.mergeSavedSubscriptions(a, chosen);
                                    }
                                });
                        footerHost.addView(
                                mergeGo, new LinearLayout.LayoutParams(0, a.dp(38), 1.1f));
                    } else {
                        if (canBatch) {
                            TextView mBtn = a.text("批量管理", 12.5f, p.textPrimary);
                            mBtn.setTypeface(null, Typeface.BOLD);
                            mBtn.setGravity(Gravity.CENTER);
                            mBtn.setBackground(MobileTheme.subtleBg(a, 999));
                            MobileMotion.bindPress(mBtn, 0.95f);
                            mBtn.setOnClickListener(
                                    v -> {
                                        multiMode[0] = true;
                                        chosenSubIds.clear();
                                        chosenDepots.clear();
                                        renderAll[0].run();
                                    });
                            LinearLayout.LayoutParams ml =
                                    new LinearLayout.LayoutParams(0, a.dp(38), 1f);
                            ml.rightMargin = a.dp(6);
                            footerHost.addView(mBtn, ml);
                        }

                        TextView fileBatchBtn = a.text("多选文件", 12.5f, p.textPrimary);
                        fileBatchBtn.setTypeface(null, Typeface.BOLD);
                        fileBatchBtn.setGravity(Gravity.CENTER);
                        fileBatchBtn.setBackground(MobileTheme.subtleBg(a, 999));
                        MobileMotion.bindPress(fileBatchBtn, 0.95f);
                        fileBatchBtn.setOnClickListener(
                                v -> {
                                    if (handleRef[0] != null) handleRef[0].dismiss();
                                    a.pickConfig();
                                });
                        LinearLayout.LayoutParams fl =
                                new LinearLayout.LayoutParams(0, a.dp(38), 1f);
                        fl.rightMargin = a.dp(6);
                        footerHost.addView(fileBatchBtn, fl);

                        TextView importBtn = a.text("导入新源", 12.5f, p.accentOnFill);
                        importBtn.setTypeface(null, Typeface.BOLD);
                        importBtn.setGravity(Gravity.CENTER);
                        importBtn.setBackground(MobileTheme.accentPillBg(a, 999));
                        MobileMotion.bindPress(importBtn, 0.95f);
                        importBtn.setOnClickListener(
                                v -> {
                                    if (handleRef[0] != null) handleRef[0].dismiss();
                                    UiWidgets.showMobileImportDialog(a);
                                });
                        footerHost.addView(
                                importBtn, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
                    }
                };

        if (hasDepots) {
            LinearLayout seg =
                    MobileSectionGroup.segmentedControl(
                            a,
                            new String[] {"当前多仓 (" + depots.length() + ")", "已存历史订阅"},
                            activeTab[0],
                            idx -> {
                                activeTab[0] = idx;
                                multiMode[0] = false;
                                renderAll[0].run();
                            });
            LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(-1, -2);
            slp.bottomMargin = a.dp(10);
            content.addView(seg, slp);
        }
        content.addView(batchBarHost, new LinearLayout.LayoutParams(-1, -2));
        content.addView(bodyHost, new LinearLayout.LayoutParams(-1, -2));
        content.addView(footerHost, new LinearLayout.LayoutParams(-1, -2));
        renderAll[0].run();

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a,
                        "多仓与订阅管理",
                        "点选切换 · 长按或点编辑可重命名 · 支持多选文件与批量管理",
                        null,
                        null,
                        content,
                        true);

        a.worker.execute(
                () -> {
                    try {
                        String resolvedActiveId = "";
                        if (previous != null && previous.raw != null && !previous.raw.isEmpty()) {
                            library.rememberIfAbsent(
                                    previous.raw,
                                    previousOrigin,
                                    SourceController.configName(previous),
                                    previousSelection);
                            resolvedActiveId =
                                    ConfigLibrary.identity(previousOrigin, previous.raw);
                        }
                        final String finalActiveId = resolvedActiveId;
                        final java.util.List<ConfigLibrary.Entry> entries = library.entries();
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing() || a.config != previous) return;
                                    entriesLoaded[0] = true;
                                    activeEntryId[0] = finalActiveId;
                                    loadedEntries.clear();
                                    loadedEntries.addAll(entries);
                                    if (activeTab[0] == 1 || !hasDepots) {
                                        renderAll[0].run();
                                    }
                                });
                    } catch (Exception ignored) {
                        a.ui.post(
                                () -> {
                                    entriesLoaded[0] = true;
                                    renderAll[0].run();
                                });
                    }
                });
    }

    private static void showRenameSubscriptionSheet(
            final MainActivity a,
            final ConfigLibrary library,
            final ConfigLibrary.Entry entry,
            final Runnable onRenamed) {
        if (a == null || a.isFinishing() || entry == null) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] hRef = new MobileBottomSheet.SheetHandle[1];
        LinearLayout panel = a.vertical();
        panel.setPadding(0, a.dp(4), 0, a.dp(8));

        final android.widget.EditText input = new android.widget.EditText(a);
        input.setSingleLine(true);
        input.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
        input.setHint("输入新的订阅名称");
        input.setHintTextColor(p.textTertiary);
        input.setTextColor(p.textPrimary);
        input.setTextSize(14.5f);
        String cur = entry.name == null ? "" : entry.name;
        input.setText(cur);
        input.setSelection(cur.length());
        input.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(12));
        input.setBackground(MobileTheme.subtleBg(a, 14));
        panel.addView(input, new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 12);

        TextView saveBtn = a.text("保存名称", 14.5f, p.accentOnFill);
        saveBtn.setTypeface(null, Typeface.BOLD);
        saveBtn.setGravity(Gravity.CENTER);
        saveBtn.setBackground(a.bg(p.accent, 14));
        MobileMotion.bindPress(saveBtn, 0.96f);
        final Runnable submitRename =
                () -> {
                    String nextName = input.getText().toString().trim();
                    if (nextName.isEmpty()) {
                        MobileMotion.shakeInvalid(input);
                        a.toast("订阅名称不能为空");
                        return;
                    }
                    if (hRef[0] != null) hRef[0].dismiss();
                    a.worker.execute(
                            () -> {
                                try {
                                    library.rename(entry.id, nextName);
                                    a.ui.post(
                                            () -> {
                                                a.toast("已重命名为：" + nextName);
                                                if (onRenamed != null) onRenamed.run();
                                            });
                                } catch (Exception err) {
                                    a.ui.post(() -> a.toast("重命名失败：" + err.getMessage()));
                                }
                            });
                };
        saveBtn.setOnClickListener(v -> submitRename.run());
        input.setOnEditorActionListener(
                (tv, actionId, ev) -> {
                    if (actionId == android.view.inputmethod.EditorInfo.IME_ACTION_DONE
                            || actionId == android.view.inputmethod.EditorInfo.IME_ACTION_GO) {
                        submitRename.run();
                        return true;
                    }
                    return false;
                });
        panel.addView(saveBtn, new LinearLayout.LayoutParams(-1, a.dp(46)));
        hRef[0] =
                MobileBottomSheet.showHandle(
                        a, "重命名订阅", "自定义订阅在列表中的显示名称", null, null, panel, false);
    }

    private static LinearLayout buildCompactDepotCard(
            MainActivity a,
            MobileTheme.Palette p,
            String title,
            String subtitle,
            boolean isCurrent,
            boolean multiMode,
            boolean checked,
            Runnable onRename,
            Runnable onDelete,
            Runnable onTap) {
        LinearLayout card = a.vertical();
        card.setPadding(a.dp(10), a.dp(9), a.dp(9), a.dp(9));
        boolean highlight = multiMode ? checked : isCurrent;
        android.graphics.drawable.GradientDrawable bg =
                a.bg(
                        highlight
                                ? MobileTheme.withAlpha(p.accent, p.isDark ? 0x2E : 0x1A)
                                : p.bgSubtle,
                        14);
        bg.setStroke(
                highlight ? a.dp(1.2f) : MobileTheme.hairlinePx(a),
                highlight ? p.accent : p.hairline);
        card.setBackground(bg);

        LinearLayout top = a.row();
        top.setGravity(Gravity.CENTER_VERTICAL);
        TextView t =
                a.text(
                        (isCurrent && !multiMode ? "✓ " : "") + (title == null ? "" : title),
                        13f,
                        highlight ? p.accent : p.textPrimary);
        t.setTypeface(null, Typeface.BOLD);
        t.setMaxLines(2);
        t.setEllipsize(android.text.TextUtils.TruncateAt.END);
        top.addView(t, new LinearLayout.LayoutParams(0, -2, 1f));

        if (multiMode) {
            MobileIcons.IconView chk =
                    MobileIcons.create(
                            a,
                            MobileIcons.IC_CHECK,
                            14f,
                            checked ? p.accent : MobileTheme.withAlpha(p.textTertiary, 0x55));
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
            clp.leftMargin = a.dp(4);
            top.addView(chk, clp);
        } else {
            if (onRename != null) {
                FrameLayout editBtn = new FrameLayout(a);
                editBtn.setContentDescription("重命名订阅");
                MobileIcons.IconView editIc =
                        MobileIcons.create(a, MobileIcons.IC_SLIDERS, 12.5f, p.textTertiary);
                editBtn.addView(
                        editIc, new FrameLayout.LayoutParams(a.dp(12.5f), a.dp(12.5f), Gravity.CENTER));
                MobileMotion.bindPress(editBtn, 0.88f);
                editBtn.setOnClickListener(v -> onRename.run());
                LinearLayout.LayoutParams elp = new LinearLayout.LayoutParams(a.dp(24), a.dp(24));
                elp.leftMargin = a.dp(2);
                top.addView(editBtn, elp);
            }
            if (onDelete != null) {
                FrameLayout delBtn = new FrameLayout(a);
                delBtn.setContentDescription("移除订阅");
                MobileIcons.IconView delIc =
                        MobileIcons.create(a, MobileIcons.IC_TRASH, 13f, p.textTertiary);
                delBtn.addView(
                        delIc, new FrameLayout.LayoutParams(a.dp(13), a.dp(13), Gravity.CENTER));
                MobileMotion.bindPress(delBtn, 0.88f);
                delBtn.setOnClickListener(v -> onDelete.run());
                LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(a.dp(24), a.dp(24));
                dlp.leftMargin = a.dp(2);
                top.addView(delBtn, dlp);
            }
        }
        card.addView(top, new LinearLayout.LayoutParams(-1, -2));

        TextView sub = a.text(subtitle == null ? "" : subtitle, 10.5f, p.textSecondary);
        sub.setSingleLine(true);
        sub.setEllipsize(android.text.TextUtils.TruncateAt.END);
        sub.setPadding(0, a.dp(3), 0, 0);
        card.addView(sub, new LinearLayout.LayoutParams(-1, -2));

        MobileMotion.bindPress(card, 0.96f);
        card.setOnClickListener(
                v -> {
                    if (onTap != null) onTap.run();
                });
        if (onRename != null) {
            card.setOnLongClickListener(
                    v -> {
                        onRename.run();
                        return true;
                    });
        }
        return card;
    }

    private static String compactHostOf(String url) {
        if (url == null || url.trim().isEmpty()) return "本地/配置";
        try {
            String host = android.net.Uri.parse(url.trim()).getHost();
            if (host != null && !host.isEmpty()) return host;
        } catch (Exception ignored) {
        }
        String clean = url.trim();
        return clean.length() > 24 ? clean.substring(0, 24) + "…" : clean;
    }

    private static void switchMobileWarehouse(
            final MainActivity a, final Cms.Config previous, final String url) {
        final long importSeq = SourceController.beginConfigImport(a);
        final boolean snapshotPrivate = a.privateMode;
        a.toast("正在读取子仓库…");
        a.worker.execute(
                () -> {
                    try {
                        Cms.Config selected =
                                Cms.parseConfig(SourceController.fetchImport(a, url), url);
                        String combined =
                                com.pilipala.source.Warehouse.retainDirectory(
                                        selected.raw,
                                        selected.origin,
                                        previous.raw,
                                        raw -> new org.json.JSONObject(Cms.withoutComments(raw)));
                        Cms.Config ready = Cms.parseConfig(combined, selected.origin);
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || a.isDestroyed()
                                            || a.switchingPrivacy
                                            || a.privateMode != snapshotPrivate
                                            || a.config != previous
                                            || !SourceController.isCurrentConfigImport(
                                                    a, importSeq)) {
                                        return;
                                    }
                                    try {
                                        SourceController.saveConfig(a, ready, ready.origin);
                                    } catch (Exception e) {
                                        a.notice("子仓库保存失败，请重试");
                                    }
                                });
                    } catch (Exception e) {
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing()
                                            && SourceController.isCurrentConfigImport(
                                                    a, importSeq)) {
                                        a.notice("子仓库读取失败，已保留原线路");
                                    }
                                });
                    }
                });
    }

    private static void mergeMobileWarehousesSpecs(
            final MainActivity a, final java.util.List<SubscriptionManager.ImportSpec> specs) {
        final long importSeq = SourceController.beginConfigImport(a);
        final boolean snapshotPrivate = a.privateMode;
        a.toast("正在读取 " + specs.size() + " 个子仓库并自动分组…");
        a.worker.execute(
                () -> {
                    try {
                        final SubscriptionManager.MergedResult merged =
                                SourceController.fetchAndMergeImportSpecs(a, specs, false);
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || a.isDestroyed()
                                            || a.switchingPrivacy
                                            || a.privateMode != snapshotPrivate
                                            || !SourceController.isCurrentConfigImport(
                                                    a, importSeq)) {
                                        return;
                                    }
                                    try {
                                        SourceController.saveConfig(
                                                a, merged.config, merged.origin);
                                        a.toast("已合并 " + merged.sourceCount + " 个子仓库并自动分组");
                                    } catch (Exception e) {
                                        a.notice("合并子仓库保存失败：" + a.message(e));
                                    }
                                });
                    } catch (Exception e) {
                        a.ui.post(
                                () -> {
                                    if (!a.isFinishing()
                                            && SourceController.isCurrentConfigImport(
                                                    a, importSeq)) {
                                        a.notice("子仓库合并失败：" + a.message(e));
                                    }
                                });
                    }
                });
    }
}
