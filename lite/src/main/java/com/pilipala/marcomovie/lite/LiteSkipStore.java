// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONObject;

/**
 * Per-video intro/outro skip persistence for Marco Movie Lite (API 14+).
 */
public final class LiteSkipStore {
    private static final String PREF_NAME = "marco_lite_skip";
    private static final String KEY_MAP = "skip_rules_v1";
    private static final int MAX_ENTRIES = 200;

    public static final class Rule {
        public int introMs;
        public int outroMs;

        public Rule(int introMs, int outroMs) {
            this.introMs = Math.max(0, introMs);
            this.outroMs = Math.max(0, outroMs);
        }
    }

    private LiteSkipStore() {}

    public static String makeKey(String siteKey, String vodId) {
        String s = siteKey == null ? "" : siteKey.trim();
        String v = vodId == null ? "" : vodId.trim();
        return s + "|" + v;
    }

    public static Rule getRule(Context context, String siteKey, String vodId) {
        if (context == null) return new Rule(0, 0);
        SharedPreferences sp = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE);
        return getRuleFromJson(sp.getString(KEY_MAP, "{}"), makeKey(siteKey, vodId));
    }

    public static void saveRule(
            Context context, String siteKey, String vodId, int introMs, int outroMs) {
        if (context == null) return;
        SharedPreferences sp = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE);
        String updated =
                putRuleJson(
                        sp.getString(KEY_MAP, "{}"), makeKey(siteKey, vodId), introMs, outroMs);
        sp.edit().putString(KEY_MAP, updated).apply();
    }

    public static Rule getRuleFromJson(String raw, String key) {
        if (raw == null || key == null || key.length() == 0) return new Rule(0, 0);
        try {
            JSONObject root = new JSONObject(raw);
            JSONObject obj = root.optJSONObject(key);
            if (obj == null) return new Rule(0, 0);
            return new Rule(obj.optInt("introMs", 0), obj.optInt("outroMs", 0));
        } catch (Exception ignored) {
            return new Rule(0, 0);
        }
    }

    public static String putRuleJson(String raw, String key, int introMs, int outroMs) {
        Map<String, Rule> map = new LinkedHashMap<String, Rule>();
        try {
            JSONObject root = new JSONObject(raw == null || raw.trim().length() == 0 ? "{}" : raw);
            Iterator<String> it = root.keys();
            while (it.hasNext()) {
                String k = it.next();
                JSONObject o = root.optJSONObject(k);
                if (o != null) {
                    map.put(k, new Rule(o.optInt("introMs", 0), o.optInt("outroMs", 0)));
                }
            }
        } catch (Exception ignored) {
        }
        map.remove(key);
        if (introMs > 0 || outroMs > 0) {
            map.put(key, new Rule(introMs, outroMs));
        }
        while (map.size() > MAX_ENTRIES) {
            Iterator<String> it = map.keySet().iterator();
            if (!it.hasNext()) break;
            it.next();
            it.remove();
        }
        JSONObject out = new JSONObject();
        try {
            for (Map.Entry<String, Rule> e : map.entrySet()) {
                out.put(
                        e.getKey(),
                        new JSONObject()
                                .put("introMs", e.getValue().introMs)
                                .put("outroMs", e.getValue().outroMs));
            }
        } catch (Exception ignored) {
        }
        return out.toString();
    }

    public static boolean shouldSkipIntro(Rule rule, int currentPosMs, int durationMs) {
        if (rule == null || rule.introMs <= 0) return false;
        if (durationMs > 0 && rule.introMs >= durationMs - 5000) return false;
        return currentPosMs >= 0 && currentPosMs < rule.introMs - 1500;
    }

    public static boolean shouldSkipOutro(Rule rule, int currentPosMs, int durationMs) {
        if (rule == null || rule.outroMs <= 0 || durationMs <= 0) return false;
        int triggerAt = durationMs - rule.outroMs;
        return triggerAt > 15000 && currentPosMs >= triggerAt;
    }

    public static String formatDurationShort(int ms) {
        if (ms <= 0) return "关";
        int sec = ms / 1000;
        int m = sec / 60;
        int s = sec % 60;
        return m > 0 ? String.format(java.util.Locale.US, "%d分%02d秒", m, s) : (s + "秒");
    }
}
