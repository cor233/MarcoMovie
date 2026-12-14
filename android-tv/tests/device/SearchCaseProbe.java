package com.pilipala.marcomovie;

import android.app.*;
import android.content.*;
import android.os.*;
import android.view.*;
import java.util.*;
import java.util.concurrent.*;
import org.json.*;

public final class SearchCaseProbe extends Instrumentation {
    MainActivity a;
    final CountDownLatch launched = new CountDownLatch(1);
    final JSONObject report = new JSONObject();
    final List<String> requests = Collections.synchronizedList(new ArrayList<>());
    boolean keyboardOnly, speedOnly;

    @Override
    public void onCreate(Bundle b) {
        super.onCreate(b);
        keyboardOnly = b != null && "keyboard".equals(b.getString("suite"));
        speedOnly = b != null && "speed".equals(b.getString("suite"));
        start();
    }

    @Override
    public void callActivityOnCreate(Activity activity, Bundle b) {
        super.callActivityOnCreate(activity, b);
        if (activity instanceof MainActivity) {
            a = (MainActivity) activity;
            launched.countDown();
        }
    }

    boolean ui(Callable<Boolean> fn) {
        boolean[] v = {false};
        runOnMainSync(
                () -> {
                    try {
                        v[0] = fn.call();
                    } catch (Exception e) {
                        throw new RuntimeException(e);
                    }
                });
        return v[0];
    }

    void check(String key, boolean ok) throws Exception {
        report.put(key, ok);
        if (!ok) throw new AssertionError(key);
    }

    void await(Callable<Boolean> fn) throws Exception {
        long end = SystemClock.elapsedRealtime() + 10000;
        while (SystemClock.elapsedRealtime() < end) {
            if (ui(fn)) return;
            SystemClock.sleep(30);
        }
        throw new AssertionError("timeout");
    }

    String results(boolean chinese) throws Exception {
        JSONArray list = new JSONArray();
        if (chinese) {
            list.put(new JSONObject().put("vod_id", "one").put("vod_name", "斗罗大陆"));
            list.put(new JSONObject().put("vod_id", "two").put("vod_name", "【动漫】斗罗大陆 第二季"));
            list.put(new JSONObject().put("vod_id", "wrong").put("vod_name", "无关样本"));
        } else
            list.put(
                    new JSONObject()
                            .put("vod_id", "literal")
                            .put("vod_name", "Literal provider result"));
        return new JSONObject().put("list", list).toString();
    }

    boolean completeKeyboard(GlobalSearchScreen screen) {
        int originalColumns = screen.columns;
        PinyinKeyboardModel.Mode originalMode = screen.keyboard.mode();
        try {
            for (int posterColumns = 2; posterColumns <= 6; posterColumns++) {
                screen.columns = posterColumns;
                for (PinyinKeyboardModel.Mode mode : PinyinKeyboardModel.Mode.values()) {
                    screen.keyboard.mode(mode);
                    screen.rebuildKeys();
                    String expected =
                            mode == PinyinKeyboardModel.Mode.NUMBERS
                                    ? "1234567890-_:.,!?@#&/"
                                    : "abcdefghijklmnopqrstuvwxyz";
                    if (mode == PinyinKeyboardModel.Mode.PINYIN) expected += "'";
                    StringBuilder actual = new StringBuilder();
                    for (int r = 0; r < screen.keys.getChildCount(); r++) {
                        ViewGroup row = (ViewGroup) screen.keys.getChildAt(r);
                        if (row.getChildCount() != 6) return false;
                        for (int c = 0; c < row.getChildCount(); c++) {
                            View key = row.getChildAt(c);
                            if (key instanceof android.widget.Button) {
                                if (!key.isFocusable() || !key.isClickable()) return false;
                                actual.append(((android.widget.Button) key).getText());
                            }
                        }
                    }
                    if (!expected.toUpperCase(Locale.ROOT).contentEquals(actual)) return false;
                }
            }
            return true;
        } finally {
            screen.columns = originalColumns;
            screen.keyboard.mode(originalMode);
            screen.rebuildKeys();
        }
    }

    void remote(int keyCode) {
        a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, keyCode));
        a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, keyCode));
    }

    boolean focusedKey(GlobalSearchScreen screen, View key) {
        return !screen.tvLeftCollapsed && a.getCurrentFocus() == key;
    }

    boolean horizontalRows(GlobalSearchScreen screen) {
        for (int r = 0; r < screen.keys.getChildCount(); r++) {
            ViewGroup row = (ViewGroup) screen.keys.getChildAt(r);
            int count = row.getChildCount();
            while (count > 0 && !row.getChildAt(count - 1).isFocusable()) count--;
            if (count == 0) continue;
            row.getChildAt(0).requestFocus();
            if (!focusedKey(screen, row.getChildAt(0))) return false;
            for (int col = 0; col < count; col++) {
                remote(KeyEvent.KEYCODE_DPAD_RIGHT);
                if (!focusedKey(screen, row.getChildAt(Math.min(col + 1, count - 1)))) return false;
            }
            // A held key continues sending DOWN events to the boundary key.
            long now = SystemClock.uptimeMillis();
            a.dispatchKeyEvent(
                    new KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT, 3));
            a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DPAD_RIGHT));
            if (!focusedKey(screen, row.getChildAt(count - 1))) return false;
            for (int col = count - 1; col >= 0; col--) {
                remote(KeyEvent.KEYCODE_DPAD_LEFT);
                if (!focusedKey(screen, row.getChildAt(Math.max(col - 1, 0)))) return false;
            }
        }
        return true;
    }

    void checkKeyboardFocus(GlobalSearchScreen screen) throws Exception {
        for (String category :
                new String[] {
                    android.content.Intent.CATEGORY_LAUNCHER,
                    android.content.Intent.CATEGORY_LEANBACK_LAUNCHER
                }) {
            android.content.Intent launcher =
                    new android.content.Intent(android.content.Intent.ACTION_MAIN)
                            .addCategory(category)
                            .setPackage(a.getPackageName());
            android.content.pm.ResolveInfo entry =
                    a.getPackageManager().resolveActivity(launcher, 0);
            android.graphics.drawable.Drawable icon = entry.loadIcon(a.getPackageManager());
            check(
                    "wide_launcher_" + category,
                    icon.getIntrinsicWidth() * 9 == icon.getIntrinsicHeight() * 16);
        }
        for (int pass = 0; pass < 6; pass++) {
            runOnMainSync(
                    () -> screen.modeButtons.get(PinyinKeyboardModel.Mode.PINYIN).requestFocus());
            for (int direction :
                    new int[] {
                        KeyEvent.KEYCODE_DPAD_RIGHT,
                        KeyEvent.KEYCODE_DPAD_RIGHT,
                        KeyEvent.KEYCODE_DPAD_RIGHT,
                        KeyEvent.KEYCODE_DPAD_LEFT,
                        KeyEvent.KEYCODE_DPAD_LEFT
                    }) {
                sendKeyDownUpSync(direction);
                sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_CENTER);
                waitForIdleSync();
                check(
                        "mode_stays_focused_" + pass + "_" + direction,
                        ui(
                                () ->
                                        focusedKey(
                                                screen,
                                                screen.modeButtons.get(screen.keyboard.mode()))));
            }
        }
        for (PinyinKeyboardModel.Mode mode : PinyinKeyboardModel.Mode.values()) {
            runOnMainSync(
                    () -> {
                        View switcher = screen.modeButtons.get(mode);
                        switcher.requestFocus();
                        switcher.performClick();
                    });
            // Idle can precede the next display frame after rebuildKeys() on a real TV.
            await(
                    () -> {
                        View first = ((ViewGroup) screen.keys.getChildAt(0)).getChildAt(0);
                        return first.isShown() && first.getWidth() > 0 && first.getHeight() > 0;
                    });
            check("horizontal_focus_every_key_" + mode, ui(() -> horizontalRows(screen)));
        }
        runOnMainSync(
                () -> {
                    screen.modeButtons.get(PinyinKeyboardModel.Mode.PINYIN).performClick();
                    screen.saveHistory("fixture_focus");
                    screen.showHistory();
                });
        await(
                () ->
                        screen.tvRecentContainer.findViewWithTag("search-history:fixture_focus")
                                != null);
        check(
                "transient_exit_returns_to_keyboard",
                ui(
                        () -> {
                            View qr = screen.tvLeftPanel.findViewWithTag("search-qr-button");
                            View card =
                                    screen.tvRecentContainer.findViewWithTag(
                                            "search-history:fixture_focus");
                            return qr.requestFocus() && card.requestFocus() && qr.requestFocus();
                        }));
        waitForIdleSync();
        check(
                "keyboard_still_open_after_transient_exit",
                ui(() -> !screen.tvLeftCollapsed && screen.tvLeftPanel.hasFocus()));
        runOnMainSync(() -> remote(KeyEvent.KEYCODE_DPAD_RIGHT));
        await(() -> screen.tvLeftCollapsed && screen.tvRightPanel.hasFocus());
        check("keyboard_collapses_after_focus_leaves_card", true);
        await(() -> screen.tvLeftPanel.getVisibility() == View.GONE);
        check(
                "menu_sent_to_active_search_window",
                ui(
                        () ->
                                a.hasWindowFocus()
                                        && !a.isOwnModalDialogShowing()
                                        && a.activeOnboarding == null
                                        && screen.current()));
        sendKeyDownUpSync(KeyEvent.KEYCODE_MENU);
        await(() -> !screen.tvLeftCollapsed && screen.tvLeftPanel.hasFocus());
        check("menu_restores_input_card", true);
    }

    void checkLegacyMatchModes(SharedPreferences fixture) throws Exception {
        for (int value = 0; value <= 1; value++) {
            check(
                    "fixture_saved_legacy_integer_" + value,
                    fixture.edit().putInt("search_match_mode", value).commit());
            check(
                    "open_search_with_legacy_integer_" + value,
                    ui(
                            () -> {
                                GlobalSearchScreen previous = a.searchScreen;
                                a.openSearch("");
                                return a.searchScreen != null
                                        && a.searchScreen != previous
                                        && a.searchScreen.keys != null
                                        && a.getWindow()
                                                        .getDecorView()
                                                        .findViewWithTag("search-match:EXACT")
                                                == null
                                        && a.getWindow()
                                                        .getDecorView()
                                                        .findViewWithTag("search-match:FUZZY")
                                                == null;
                            }));
        }
        check("all_search_keys_across_poster_columns", ui(() -> completeKeyboard(a.searchScreen)));
        fixture.edit().remove("search_match_mode").commit();
    }

    @Override
    public void onStart() {
        SharedPreferences original = null;
        Cms.Config config = null;
        PhoneticSearchIndex previous = null;
        try {
            Context context = getTargetContext();
            context.startActivity(
                    new Intent(context, MainActivity.class)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            if (!launched.await(15, TimeUnit.SECONDS)) throw new AssertionError("launch");
            await(() -> a.layoutReady);
            original = a.prefs;
            config = a.config;
            previous = a.phonetic;
            PhoneticSearchIndex fresh =
                    new PhoneticSearchIndex(
                            context.getAssets().open("search/pinyin-characters.tsv"),
                            context.getAssets().open("search/pinyin-phrases.dict.yaml"),
                            context.getAssets().open("search/title-phrases.txt"));
            SharedPreferences fixture =
                    context.getSharedPreferences(
                            keyboardOnly ? "search_keyboard_fixture" : "search_case_fixture", 0);
            fixture.edit().clear().commit();
            runOnMainSync(
                    () -> {
                        a.prefs = fixture;
                        a.phonetic = fresh;
                        a.phoneticReady.countDown();
                        if (a.startupIntro != null) a.startupIntro.cancel();
                        Cms.Config cfg = new Cms.Config();
                        cfg.raw = "{}";
                        for (int i = 0; !keyboardOnly && i < 2; i++) {
                            final boolean chinese = i == 0;
                            Cms.Site site = new Cms.Site();
                            site.key = "case-" + i;
                            site.name = chinese ? "中文检索样本" : "原词检索样本";
                            site.type = 1;
                            site.api = "https://fixture.test/api";
                            site.searchable = true;
                            cfg.sites.add(site);
                            a.engines.put(
                                    site.key,
                                    new SourceEngine() {
                                        public String home() {
                                            return "{}";
                                        }

                                        public String category(String id, int page) {
                                            return "{}";
                                        }

                                        public String detail(String id) {
                                            return "{}";
                                        }

                                        public boolean requiresExternalRuntime() {
                                            return false;
                                        }

                                        public String search(String q, int page) throws Exception {
                                            requests.add((chinese ? "cn:" : "literal:") + q);
                                            if (speedOnly) Thread.sleep(chinese ? 30L : 1300L);
                                            return chinese && q.equals("斗罗大陆")
                                                    ? results(true)
                                                    : !chinese && q.equalsIgnoreCase("dldl")
                                                            ? results(false)
                                                            : "{\"list\":[]}";
                                        }
                                    });
                        }
                        a.config = cfg;
                    });
            if (keyboardOnly) {
                runOnMainSync(
                        () -> {
                            // Leave the real device's welcome notice unread when testing after an
                            // upgrade.
                            AppDialog notice = a.appDialog;
                            if (notice != null
                                    && notice.isShowing()
                                    && notice.getWindow() != null
                                    && notice.getWindow()
                                                    .getDecorView()
                                                    .findViewWithTag("tv-first-launch-notice-body")
                                            != null) {
                                notice.setOnDismissListener(null);
                                notice.dismiss();
                            }
                            a.openSearch("");
                        });
                checkKeyboardFocus(a.searchScreen);
            }
            checkLegacyMatchModes(fixture);
            if (keyboardOnly) {
                report.put("passed", true);
                return;
            }
            final GlobalSearchScreen screen = a.searchScreen;
            if (speedOnly) {
                long start = SystemClock.elapsedRealtime();
                runOnMainSync(() -> {
                    screen.keyboard.set("斗罗大陆");
                    screen.changed();
                });
                await(() -> screen.displayed.size() >= 2);
                report.put("first_results_ms", SystemClock.elapsedRealtime() - start);
                check("first_batch_before_slow_source", ui(() -> screen.finished < 2));
                runOnMainSync(() -> screen.submit());
                await(() -> screen.finished == 2 && screen.displayed.size() >= 2);
                check("explicit_search_keeps_running_same_query",
                        Collections.frequency(requests, "cn:斗罗大陆") == 1
                                && Collections.frequency(requests, "literal:斗罗大陆") == 1);
                report.put("passed", true);
                return;
            }
            runOnMainSync(
                    () -> {
                        screen.keyboard.set("dldl");
                        screen.changed();
                    });
            await(
                    () ->
                            screen.submitted.equals("dldl")
                                    && screen.finished == 2
                                    && screen.displayed.size() >= 3);
            check("fresh_initials_auto_searches_chinese_title", requests.contains("cn:斗罗大陆"));
            check("literal_acronym_is_also_sent", requests.contains("literal:dldl"));
            check(
                    "initials_return_title_without_browsing",
                    ui(() -> screen.results.get("case-0").videos.size() == 2));
            check(
                    "decorated_title_survives_filter",
                    ui(() -> screen.results.get("case-0").videos.get(1).title.startsWith("【动漫】")));
            check(
                    "unrelated_expansion_result_rejected",
                    ui(
                            () ->
                                    screen.results.get("case-0").videos.stream()
                                            .noneMatch(v -> v.id.equals("wrong"))));
            check(
                    "literal_provider_result_preserved",
                    ui(() -> screen.results.get("case-1").videos.size() == 1));
            requests.clear();
            runOnMainSync(
                    () -> {
                        screen.keyboard.set("douluodalu");
                        screen.changed();
                        screen.submit(false);
                    });
            await(() -> screen.submitted.equals("douluodalu") && screen.finished == 2);
            check("full_pinyin_calls_same_chinese_query", requests.contains("cn:斗罗大陆"));
            check(
                    "full_pinyin_returns_both_title_variants",
                    ui(() -> screen.results.get("case-0").videos.size() == 2));
            requests.clear();
            runOnMainSync(
                    () -> {
                        screen.keyboard.set("斗罗大陆");
                        screen.changed();
                        screen.submit(false);
                    });
            await(() -> screen.submitted.equals("斗罗大陆") && screen.finished == 2);
            check(
                    "chinese_query_remains_literal",
                    requests.contains("cn:斗罗大陆") && requests.size() == 2);
            check("shortcuts_do_not_apply_on_search_page", ui(() -> !a.current.home));
            runOnMainSync(
                    () -> {
                        a.dispatchKeyEvent(
                                new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MENU));
                        a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MENU));
                    });
            check("menu_does_not_open_source_chooser_on_search", ui(() -> a.sourceDialog == null));
            report.put("passed", true);
        } catch (Throwable e) {
            try {
                report.put("passed", false).put("error", e.toString());
            } catch (Exception ignored) {
            }
        } finally {
            if (a != null && original != null) {
                SharedPreferences prefs = original;
                Cms.Config saved = config;
                PhoneticSearchIndex index = previous;
                runOnMainSync(
                        () -> {
                            if (a.searchScreen != null) a.searchScreen.close();
                            a.ui.removeCallbacks(a.learnPendingTitles);
                            a.pendingTitles.clear();
                            a.prefs = prefs;
                            a.config = saved;
                            a.phonetic = index;
                            if (!keyboardOnly)
                                a.engines.keySet().removeIf(key -> key.startsWith("case-"));
                            a.back.clear();
                            if (!keyboardOnly) a.open(new MainActivity.Screen(a::home), false);
                        });
            }
            Bundle result = new Bundle();
            result.putString("result", report.toString());
            sendStatus(0, result);
            finish(Activity.RESULT_OK, new Bundle());
        }
    }
}
