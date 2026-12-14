package com.pilipala.marcomovie;

import android.app.*;
import android.content.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import android.graphics.*;
import java.io.*;
import java.util.concurrent.*;
import org.json.*;

/** Synthetic source probe. Requires an explicitly provisioned, empty test installation. */
public final class HomeProbe extends Instrumentation {
    MainActivity a;
    String fixtureNamespace;
    String fixturePoster;
    SharedPreferences fixturePrefs;
    boolean isolatedTarget;
    volatile boolean failAnimeCategory;
    final CountDownLatch launched = new CountDownLatch(1);
    final JSONObject result = new JSONObject();
    SectionFixture activeSectionFixture;
    String sectionWait = "not-started";
    final java.util.concurrent.atomic.AtomicInteger homeRequests =
            new java.util.concurrent.atomic.AtomicInteger();
    final java.util.concurrent.atomic.AtomicInteger categoryRequests =
            new java.util.concurrent.atomic.AtomicInteger();
    volatile java.util.Map<String, String> receivedFilters = new java.util.LinkedHashMap<>();

    @Override
    public void callActivityOnCreate(Activity activity, Bundle state) {
        if (activity instanceof MainActivity) {
            try {
                Context base = activity.getBaseContext();
                java.lang.reflect.Field field = ContextWrapper.class.getDeclaredField("mBase");
                field.setAccessible(true);
                field.set(
                        activity,
                        new ContextWrapper(base) {
                            public SharedPreferences getSharedPreferences(String name, int mode) {
                                if (name.equals("movie") || name.equals("movie-private"))
                                    return fixturePrefs;
                                return super.getSharedPreferences(
                                        fixtureNamespace + "_" + name, mode);
                            }

                            public java.io.File getFilesDir() {
                                java.io.File file =
                                        new java.io.File(
                                                super.getCacheDir(), fixtureNamespace + "/files");
                                file.mkdirs();
                                return file;
                            }

                            public java.io.File getCacheDir() {
                                java.io.File file =
                                        new java.io.File(
                                                super.getCacheDir(), fixtureNamespace + "/cache");
                                file.mkdirs();
                                return file;
                            }

                            public java.io.File getExternalFilesDir(String type) {
                                java.io.File base = super.getExternalFilesDir(type);
                                java.io.File file =
                                        new java.io.File(
                                                base == null ? getCacheDir() : base,
                                                fixtureNamespace);
                                file.mkdirs();
                                return file;
                            }

                            public Context getApplicationContext() {
                                return this;
                            }
                        });
            } catch (Exception e) {
                throw new RuntimeException(e);
            }
        }
        super.callActivityOnCreate(activity, state);
        if (activity instanceof MainActivity) {
            a = (MainActivity) activity;
            final MainActivity created = a;
            created.getWindow()
                    .addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            created.ui.post(
                    new Runnable() {
                        public void run() {
                            if (created.isDestroyed()) return;
                            if (created.layoutReady) launched.countDown();
                            else created.ui.postDelayed(this, 16);
                        }
                    });
        }
    }

    @Override
    public void onCreate(Bundle args) {
        super.onCreate(args);
        isolatedTarget = args != null && "true".equals(args.getString("isolated_target"));
        fixtureNamespace = "home_probe_v17_" + SystemClock.elapsedRealtime();
        start();
    }

    boolean ui(Callable<Boolean> call) {
        FutureTask<Boolean> task = new FutureTask<>(call);
        runOnMainSync(task);
        try {
            return task.get();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new AssertionError(e);
        } catch (ExecutionException e) {
            throw new AssertionError(e.getCause());
        }
    }

    void check(String name, boolean value) throws Exception {
        result.put(name, value);
        if (!value) throw new AssertionError(name);
    }

    View tag(String name) {
        return a.root.findViewWithTag(name);
    }

    void await(Callable<Boolean> condition) throws Exception {
        long end = SystemClock.elapsedRealtime() + 12000;
        while (SystemClock.elapsedRealtime() < end) {
            if (ui(condition)) return;
            SystemClock.sleep(80);
        }
        throw new AssertionError("Wait timed out");
    }

    void click(String name) {
        boolean clicked =
                ui(
                        () -> {
                            View v = tag(name);
                            if (v == null) return false;
                            v.requestFocus();
                            return v.performClick();
                        });
        if (!clicked) throw new AssertionError("Unavailable click target: " + name);
        SystemClock.sleep(200);
    }

    void key(int code) {
        long end = SystemClock.elapsedRealtime() + 5000;
        while (SystemClock.elapsedRealtime() < end
                && !ui(
                        () ->
                                a.hasWindowFocus()
                                        || a.appDialog != null
                                        || a.accountDialog != null
                                        || a.sourceDialog != null
                                                && a.sourceDialog
                                                        .getWindow()
                                                        .getDecorView()
                                                        .hasWindowFocus())) SystemClock.sleep(100);
        if (!ui(
                () ->
                        a.hasWindowFocus()
                                || a.appDialog != null
                                || a.accountDialog != null
                                || a.sourceDialog != null
                                        && a.sourceDialog
                                                .getWindow()
                                                .getDecorView()
                                                .hasWindowFocus()))
            throw new AssertionError("Application lost window focus");
        sendKeyDownUpSync(code);
        SystemClock.sleep(300);
    }

    void climbToFeatured() throws Exception {
        for (int step = 0; step < 12; step++) {
            if (ui(() -> tag("home-curated-hero-play").hasFocus())) return;
            pacedUp();
        }
        throw new AssertionError("D-pad Up did not return to the featured action");
    }

    void pacedUp() {
        key(KeyEvent.KEYCODE_DPAD_UP);
        SystemClock.sleep(300);
    }

    void fastUp() {
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_UP);
        SystemClock.sleep(70);
    }

    boolean reducedPosterDrawsFocus() {
        boolean previous = a.reduced;
        Bitmap sample = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888);
        try {
            a.reduced = true;
            FrameLayout poster = new FrameLayout(a);
            TvV17PosterCard.focus(a, poster, null, true);
            android.graphics.drawable.Drawable rim = poster.getForeground();
            rim.setBounds(0, 0, 96, 96);
            rim.draw(new Canvas(sample));
            int focused = Color.alpha(sample.getPixel(48, 0));
            boolean stationary = poster.getScaleX() == 1f && poster.getTranslationZ() == 0f;
            TvV17PosterCard.focus(a, poster, null, false);
            sample.eraseColor(Color.TRANSPARENT);
            rim.draw(new Canvas(sample));
            return stationary && focused > 200 && Color.alpha(sample.getPixel(48, 0)) < 45;
        } finally {
            sample.recycle();
            a.reduced = previous;
        }
    }

    boolean noNav() {
        return tag("nav-home") == null && tag("nav-settings") == null && tag("nav-search") == null;
    }

    void frame(String name) {
        runOnMainSync(
                () -> {
                    Bitmap b =
                            Bitmap.createBitmap(
                                    a.root.getWidth(), a.root.getHeight(), Bitmap.Config.ARGB_8888);
                    a.root.draw(new Canvas(b));
                    try (FileOutputStream out =
                            new FileOutputStream(
                                    new File(
                                            a.getExternalFilesDir(null),
                                            "home-" + name + ".png"))) {
                        b.compress(Bitmap.CompressFormat.PNG, 100, out);
                    } catch (Exception error) {
                        throw new RuntimeException(error);
                    } finally {
                        b.recycle();
                    }
                });
    }

    String listing(String prefix, int count, int page) throws Exception {
        JSONArray list = new JSONArray();
        for (int i = 0; i < count; i++) {
            JSONObject video =
                    new JSONObject()
                            .put("vod_id", prefix + "-" + page + "-" + i)
                            .put("vod_name", prefix + " · " + (i + 1))
                            .put("vod_pic", fixturePoster)
                            .put("vod_remarks", "合成样本");
            // The fixture site ignores remote filters. Its listing still has enough metadata for
            // the production local fallback to narrow the first page to 9, 7 and then 5 matches.
            if ("c2".equals(prefix)) {
                video.put("vod_class", i < 9 ? "剧情" : "喜剧");
                video.put("vod_area", i < 7 ? "美国" : "法国");
                video.put("vod_year", i < 5 ? "2026" : "2025");
            }
            list.put(video);
        }
        return new JSONObject().put("page", page).put("pagecount", 2).put("list", list).toString();
    }

    boolean filterPanelLaidOut() {
        int[] position = new int[2];
        int bottom = Integer.MIN_VALUE;
        for (String name :
                new String[] {
                    "home-category-scroll",
                    "home-filter:class:0",
                    "home-filter:area:0",
                    "home-filter:year:0",
                    "home-filter-reset"
                }) {
            View row = tag(name);
            if (row == null || !row.isShown() || row.getHeight() == 0) return false;
            row.getLocationOnScreen(position);
            if (position[1] < bottom) return false;
            bottom = position[1] + row.getHeight();
        }
        View collapse = tag("home-filter-collapse");
        return a.appDialog == null && collapse != null && collapse.isShown();
    }

    boolean visibleFilterResultsMatch(int lastDimension) {
        if (a.current.homeState.videos.size() < 3) return false;
        for (Cms.Video video : a.current.homeState.videos) {
            if (!"剧情".equals(video.genre)
                    || (lastDimension >= 1 && !"美国".equals(video.area))
                    || (lastDimension >= 2 && !"2026".equals(video.year))) return false;
        }
        return true;
    }

    boolean fullLabel(TextView label) {
        android.text.Layout layout = label.getLayout();
        if (layout == null || layout.getLineCount() == 0) return false;
        for (int i = 0; i < layout.getLineCount(); i++)
            if (layout.getEllipsisCount(i) != 0) return false;
        return layout.getLineEnd(layout.getLineCount() - 1) == label.getText().length()
                && layout.getHeight()
                        <= label.getHeight()
                                - label.getCompoundPaddingTop()
                                - label.getCompoundPaddingBottom();
    }

    @Override
    public void onStart() {
        try {
            Context context = getTargetContext();
            // Context wrapping begins after attachBaseContext/Application creation. It cannot
            // isolate every process-global service: never run this on a user's installation.
            if (!isolatedTarget
                    || PrivacySpace.active
                    || !context.getSharedPreferences("movie", 0).getAll().isEmpty()
                    || !context.getSharedPreferences("movie-private", 0).getAll().isEmpty()
                    || new File(context.getFilesDir(), "config.json").exists())
                throw new AssertionError(
                        "HomeProbe requires -e isolated_target true and an empty dedicated test target; do not clear a user installation");
            SharedPreferences fixture = context.getSharedPreferences(fixtureNamespace, 0);
            fixturePrefs = fixture;
            check(
                    "fixture_defaults_written",
                    fixture.edit()
                            .putInt(Prefs.TV_NAVIGATION_MODE, 1)
                            .putInt(Prefs.TV_DOCK_POSITION, 0)
                            .putBoolean(Prefs.CAST_ENABLED, false)
                            .putBoolean(Prefs.STARTUP_ANIMATION, false)
                            .commit());
            result.put("fixture_namespace", fixtureNamespace);
            result.put("sdk_int", Build.VERSION.SDK_INT);
            result.put("device", Build.MANUFACTURER + "/" + Build.MODEL);
            result.put("input_scope", "instrumentation-injected keys; no physical remote claim");
            context.startActivity(
                    new Intent(context, MainActivity.class)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            if (!launched.await(15, TimeUnit.SECONDS)) throw new AssertionError("launch");
            runOnMainSync(
                    () -> {
                        a.prefs = fixture;
                        if (a.startupIntro != null) a.startupIntro.cancel();
                    });
            Cms.Site site = new Cms.Site();
            site.key = "home-fixture";
            site.name = "测试片库";
            site.api = "https://fixture.test/api";
            site.type = 1;
            Bitmap art = Bitmap.createBitmap(300, 450, Bitmap.Config.ARGB_8888);
            Canvas canvas = new Canvas(art);
            Paint p = new Paint(3);
            p.setShader(
                    new LinearGradient(
                            0, 0, 300, 450, 0xff42636a, 0xff272b35, Shader.TileMode.CLAMP));
            canvas.drawRect(0, 0, 300, 450, p);
            p.setShader(null);
            p.setColor(0xffd4d2c4);
            canvas.drawCircle(150, 130, 72, p);
            p.setColor(Color.WHITE);
            p.setTextSize(28);
            p.setTextAlign(Paint.Align.CENTER);
            canvas.drawText("山海之间", 150, 340, p);
            File posterFile = new File(a.getCacheDir(), "home-probe-poster.png");
            try (FileOutputStream out = new FileOutputStream(posterFile)) {
                if (!art.compress(Bitmap.CompressFormat.PNG, 100, out))
                    throw new IOException("fixture poster");
            }
            fixturePoster = android.net.Uri.fromFile(posterFile).toString();
            JSONArray records = new JSONArray();
            for (int i = 0; i < 4; i++) {
                WatchHistory.Entry e = new WatchHistory.Entry();
                e.site = site.key;
                e.id = "history-" + i;
                e.title = "继续观看 · " + (i + 1);
                e.poster = fixturePoster;
                e.episode = "第 6 集";
                e.line = "样本";
                e.position = 1200000;
                e.duration = 2400000;
                e.updated = System.currentTimeMillis();
                records.put(e.json());
            }
            final String savedRecords = records.toString();
            runOnMainSync(
                    () -> {
                        Cms.Config config = new Cms.Config();
                        config.raw = "{}";
                        config.sites.add(site);
                        a.config = config;
                        a.prefs
                                .edit()
                                .putBoolean("wallpaper_enabled", false)
                                .putBoolean("home_ambient", true)
                                .putString("selected_site", site.key)
                                .putString("watch_history", savedRecords)
                                .remove("home_columns")
                                .commit();
                        a.engines.put(
                                site.key,
                                new SourceEngine() {
                                    public String home() throws Exception {
                                        homeRequests.incrementAndGet();
                                        JSONObject o = new JSONObject(listing("推荐", 12, 1));
                                        JSONObject schemas = new JSONObject();
                                        JSONArray dimensions = new JSONArray();
                                        for (String[] item :
                                                new String[][] {
                                                    {"class", "类型", "剧情"},
                                                    {"area", "地区", "美国"},
                                                    {"year", "年份", "2026"}
                                                }) {
                                            dimensions.put(
                                                    new JSONObject()
                                                            .put("key", item[0])
                                                            .put("name", item[1])
                                                            .put(
                                                                    "value",
                                                                    new JSONArray()
                                                                            .put(
                                                                                    new JSONObject()
                                                                                            .put(
                                                                                                    "n",
                                                                                                    item[
                                                                                                            2])
                                                                                            .put(
                                                                                                    "v",
                                                                                                    item[
                                                                                                            2]))));
                                        }
                                        o.put("filters", schemas.put("c2", dimensions));
                                        JSONArray cats = new JSONArray();
                                        for (int i = 1; i <= 7; i++)
                                            cats.put(
                                                    new JSONObject()
                                                            .put("type_id", "c" + i)
                                                            .put(
                                                                    "type_name",
                                                                    new String[] {
                                                                                "豆瓣电影Top250",
                                                                                "电视剧",
                                                                                "动漫",
                                                                                "纪录片：自然地理、科学探索、人文历史与世界各地的真实故事，还有更多值得细看的精彩内容，分类名称完整展示验证，超长分类应自动增加高度并显示全部文字，不能通过省略号隐藏后半部分，也不能横向溢出或遮住右侧导航",
                                                                                "综艺",
                                                                                "其他",
                                                                                "空分类：这个分类的名称很长，用来验证更多分类弹窗与选中后的完整标题展示，不应隐藏任何文字"
                                                                            }
                                                                            [i - 1]));
                                        return o.put("class", cats).toString();
                                    }

                                    public String category(
                                            String id,
                                            int page,
                                            java.util.Map<String, String> filters)
                                            throws Exception {
                                        receivedFilters = new java.util.LinkedHashMap<>(filters);
                                        return category(id, page);
                                    }

                                    public String category(String id, int page) throws Exception {
                                        categoryRequests.incrementAndGet();
                                        if (id.equals("c1")) SystemClock.sleep(850);
                                        if (id.equals("c3") && failAnimeCategory) {
                                            failAnimeCategory = false;
                                            throw new IOException("fixture failure");
                                        }
                                        return listing(
                                                id, id.equals("c7") ? 0 : page == 1 ? 12 : 3, page);
                                    }

                                    public String search(String q, int page) throws Exception {
                                        return listing(q, 2, 1);
                                    }

                                    public boolean requiresExternalRuntime() {
                                        return false;
                                    }

                                    public String detail(String id) throws Exception {
                                        return new JSONObject()
                                                .put(
                                                        "list",
                                                        new JSONArray()
                                                                .put(
                                                                        new JSONObject()
                                                                                .put("vod_id", id)
                                                                                .put(
                                                                                        "vod_name",
                                                                                        "详情样本")
                                                                                .put(
                                                                                        "vod_pic",
                                                                                        fixturePoster)
                                                                                .put(
                                                                                        "vod_content",
                                                                                        "用于检查返回后分类、焦点与位置恢复。")
                                                                                .put(
                                                                                        "vod_play_from",
                                                                                        "样本")
                                                                                .put(
                                                                                        "vod_play_url",
                                                                                        "第 1 集$https://fixture.test/sample.mp4")))
                                                .toString();
                                    }
                                });
                        a.back.clear();
                        a.open(new MainActivity.Screen(a::home), false);
                    });
            await(() -> tag("home-video:11") != null);
            SystemClock.sleep(300);
            check(
                    "startup_keeps_saved_left_navigation",
                    ui(() -> a.homeDock.tvLeft && a.useLeftDock()));
            check(
                    "initial_category_is_recommended",
                    ui(
                            () ->
                                    a.current.homeState.category.isEmpty()
                                            && tag("home-tab:0").isSelected()));
            check(
                    "initial_focus_on_featured_play",
                    ui(() -> tag("home-curated-hero-play").hasFocus()));
            // The library has its own recommended tab below the featured shelves.
            runOnMainSync(() -> tag("source-switcher").requestFocus());
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check("source_down_enters_recommended_tab", ui(() -> tag("home-tab:0").hasFocus()));
            // Dispatch through the Activity: home navigation consumes these keys before
            // any tab OnKeyListener. No confirmation key should be needed to switch.
            key(KeyEvent.KEYCODE_DPAD_RIGHT);
            await(() -> a.current.homeState.category.equals("c1"));
            check("right_focus_selects_movie", ui(() -> tag("home-tab:1").hasFocus()));
            key(KeyEvent.KEYCODE_DPAD_RIGHT);
            await(() -> a.current.homeState.ready && a.current.homeState.category.equals("c2"));
            check(
                    "right_focus_selects_series_content",
                    ui(
                            () ->
                                    tag("home-tab:2").hasFocus()
                                            && a.current
                                                    .homeState
                                                    .videos
                                                    .get(0)
                                                    .title
                                                    .startsWith("c2")));
            SystemClock.sleep(900);
            check(
                    "focus_switch_rejects_late_movie_content",
                    ui(
                            () ->
                                    a.current.homeState.category.equals("c2")
                                            && a.current
                                                    .homeState
                                                    .videos
                                                    .get(0)
                                                    .title
                                                    .startsWith("c2")));
            key(KeyEvent.KEYCODE_DPAD_LEFT);
            await(() -> a.current.homeState.ready && a.current.homeState.category.equals("c1"));
            check("left_focus_selects_movie", ui(() -> tag("home-tab:1").hasFocus()));
            check(
                    "reduced_motion_draws_a_visible_stationary_poster_rim",
                    ui(this::reducedPosterDrawsFocus));
            SystemClock.sleep(400);
            runOnMainSync(() -> tag("home-tab:2").requestFocus());
            await(() -> a.current.homeState.ready && a.current.homeState.category.equals("c2"));
            check(
                    "focus_without_recent_key_selects_category",
                    ui(() -> tag("home-tab:2").hasFocus()));
            int requestsAfterFocus = categoryRequests.get();
            key(KeyEvent.KEYCODE_DPAD_CENTER);
            check(
                    "confirm_after_focus_does_not_reload",
                    categoryRequests.get() == requestsAfterFocus);
            check(
                    "category_focus_highlight_moves_before_loading",
                    ui(
                            () -> {
                                View movie = tag("home-tab:1");
                                movie.requestFocus();
                                return movie.hasFocus()
                                        && a.current.retainedHome.filters.selection.target == movie
                                        && a.current.homeState.category.equals("c2");
                            }));
            runOnMainSync(() -> tag("source-switcher").requestFocus());
            SystemClock.sleep(250);
            check(
                    "leaving_before_dwell_preserves_previous_category",
                    ui(
                            () ->
                                    a.current.homeState.category.equals("c2")
                                            && tag("source-switcher").hasFocus()));
            runOnMainSync(() -> tag("home-tab:1").requestFocus());
            await(
                    () ->
                            a.current.homeState.category.equals("c1")
                                    && tag("home-tab:1").isSelected());
            check(
                    "concrete_category_collapses_inline_filters_by_default",
                    ui(
                            () ->
                                    tag("home-filters").isShown()
                                            && tag("home-category-more") == null
                                            && tag("home-tab:7") != null
                                            && !tag("home-inline-filters").isShown()));
            click("home-tab:1");
            check(
                    "confirming_a_category_keeps_filters_closed",
                    ui(() -> !tag("home-inline-filters").isShown()));
            click("home-filters");
            check(
                    "explicit_filter_button_expands_inline_filters",
                    ui(() -> tag("home-inline-filters").isShown()));
            runOnMainSync(() -> tag("home-filter:class:0").requestFocus());
            SystemClock.sleep(250);
            check(
                    "filter_focus_does_not_open_or_switch",
                    ui(() -> a.appDialog == null && a.current.homeState.category.equals("c1")));
            runOnMainSync(() -> tag("home-tab:0").requestFocus());
            await(
                    () ->
                            a.current.homeState.ready
                                    && a.current.homeState.category.isEmpty()
                                    && !tag("home-inline-filters").isShown()
                                    && tag("home-video:11") != null);
            check(
                    "two_recent_resume_cards_share_the_first_shelf",
                    ui(
                            () ->
                                    tag("home-curated-history:0").getParent()
                                                    == tag("home-curated-history:1").getParent()
                                            && tag("home-curated-history:2") == null
                                            && tag("home-curated-first-split") != null));
            check(
                    "newest_history_is_first_and_resumable",
                    ui(
                            () ->
                                    tag("home-curated-history:0").hasOnClickListeners()
                                            && tag("home-curated-history:0")
                                                    .getContentDescription()
                                                    .toString()
                                                    .startsWith("继续观看 · 1")
                                            && tag("home-curated-history:1")
                                                    .getContentDescription()
                                                    .toString()
                                                    .startsWith("继续观看 · 2")));
            check("home_has_navigation", ui(() -> tag("nav-home") != null));
            check(
                    "five_columns",
                    ui(() -> ((ViewGroup) tag("home-video:0").getParent()).getChildCount() == 5));
            check(
                    "portrait_ratio",
                    ui(
                            () -> {
                                View image = ((ViewGroup) tag("home-video:0")).getChildAt(0);
                                return Math.abs(image.getHeight() / (float) image.getWidth() - 1.5)
                                        < .02;
                            }));
            check(
                    "larger_posters",
                    ui(
                            () ->
                                    ((ViewGroup) tag("home-video:0")).getChildAt(0).getWidth()
                                            >= a.dp(145)));
            check("dock_fixed_outside_scroll", ui(() -> tag("home-dock").getParent() == a.root));
            check(
                    "collapsed_left_dock_clears_poster_grid",
                    ui(
                            () -> {
                                View dock = tag("home-dock"), first = tag("home-video:0");
                                int[] xy = {0, 0};
                                first.getLocationOnScreen(xy);
                                return a.homeDock.tvLeft
                                        && !a.homeDock.expanded
                                        && dock.getRight() < xy[0];
                            }));
            check(
                    "icon_labels_accessible",
                    ui(() -> "搜索".contentEquals(tag("nav-search").getContentDescription())));
            runOnMainSync(() -> tag("home-video:0").requestFocus());
            key(KeyEvent.KEYCODE_DPAD_LEFT);
            check(
                    "grid_left_edge_enters_navigation",
                    ui(() -> tag("nav-home").hasFocus() && a.homeDock.expanded));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check("dock_down_moves_to_sources", ui(() -> tag("nav-sources").hasFocus()));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check("dock_down_moves_to_search", ui(() -> tag("nav-search").hasFocus()));
            check(
                    "page_marker_independent_of_focus",
                    ui(() -> tag("nav-home").isSelected() && !tag("nav-search").isSelected()));
            frame("dock-focus");
            key(KeyEvent.KEYCODE_DPAD_RIGHT);
            check(
                    "dock_right_restores_exact_card",
                    ui(() -> tag("home-video:0").hasFocus() && !a.homeDock.expanded));
            runOnMainSync(() -> tag("home-video:10").requestFocus());
            key(KeyEvent.KEYCODE_DPAD_LEFT);
            check("partial_row_enters_dock", ui(() -> tag("nav-home").hasFocus()));
            click("nav-settings");
            check("dock_hidden_on_secondary", ui(this::noNav));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("nav-settings") != null);
            key(KeyEvent.KEYCODE_DPAD_RIGHT);
            check(
                    "secondary_back_then_right_restores_card",
                    ui(() -> tag("home-video:10").hasFocus()));
            click("nav-accounts");
            SystemClock.sleep(350);
            check(
                    "account_panel_inside_screen",
                    ui(
                            () -> {
                                View v = a.accountDialog.findViewById(android.R.id.content);
                                int[] xy = {0, 0};
                                v.getLocationOnScreen(xy);
                                return xy[0] >= 0
                                        && xy[1] >= 0
                                        && xy[0] + v.getWidth() <= a.root.getWidth()
                                        && xy[1] + v.getHeight() <= a.root.getHeight();
                            }));
            frame("accounts");
            runOnMainSync(() -> a.accountDialog.dismiss());
            check("account_dismiss_restores_icon", ui(() -> tag("nav-accounts").hasFocus()));
            key(KeyEvent.KEYCODE_DPAD_RIGHT);
            check("account_right_restores_card", ui(() -> tag("home-video:10").hasFocus()));
            runOnMainSync(
                    () -> {
                        a.scroll.scrollTo(0, 0);
                        tag("home-curated-history:0").requestFocus();
                    });
            check(
                    "source_beside_discover",
                    ui(
                            () -> {
                                View v = tag("source-switcher");
                                return v.getLeft() < a.dp(100) && v.getWidth() <= a.dp(220);
                            }));
            check(
                    "category_long_title_complete",
                    ui(
                            () ->
                                    fullLabel((TextView) tag("home-tab:1"))
                                            && ((TextView) tag("home-tab:1"))
                                                    .getText()
                                                    .toString()
                                                    .equals("豆瓣电影Top250")));
            check(
                    "all_categories_shown_in_single_scrollable_row",
                    ui(
                            () ->
                                    tag("home-category-scroll") != null
                                            && tag("home-category-more") == null
                                            && tag("home-tab:7") != null
                                            && fullLabel((TextView) tag("home-tab:4"))
                                            && fullLabel((TextView) tag("home-tab:7"))
                                            && ((TextView) tag("home-tab:4")).getLineCount() == 1
                                            && tag("home-tab:4").getTop()
                                                    == tag("home-tab:0").getTop()
                                            && tag("home-tab:7").getTop()
                                                    == tag("home-tab:0").getTop()));
            runOnMainSync(() -> tag("home-tab:4").requestFocus());
            await(
                    () ->
                            a.current.homeState.category.equals(
                                    a.current.retainedHome.tabIds.get(a.getCurrentFocus())));
            check(
                    "single_row_category_focus_selects_category",
                    ui(() -> a.getCurrentFocus().isSelected()));
            pacedUp();
            check(
                    "single_row_category_up_reaches_source",
                    ui(() -> tag("source-switcher").hasFocus()));
            runOnMainSync(() -> tag("home-tab:0").requestFocus());
            await(
                    () ->
                            a.current.homeState.ready
                                    && a.current.homeState.category.isEmpty()
                                    && tag("home-video:11") != null);
            check(
                    "source_has_visible_dropdown",
                    ui(
                            () ->
                                    ((TextView) tag("source-switcher")).getCompoundDrawables()[2]
                                            != null));
            check(
                    "ambient_home_only",
                    ui(() -> a.homeAmbient != null && tag("home-ambient") != null));
            runOnMainSync(
                    () -> {
                        View card = tag("home-video:0");
                        Rect bounds = new Rect(0, 0, card.getWidth(), card.getHeight());
                        a.scroll.offsetDescendantRectToMyCoords(card, bounds);
                        a.scroll.scrollTo(0, bounds.top);
                        card.requestFocus();
                    });
            await(
                    () -> {
                        ImageView poster = TvV17PosterCard.findPosterView(tag("home-video:0"));
                        return a.homeAmbient.wanted == poster
                                && poster.getDrawable()
                                        instanceof android.graphics.drawable.BitmapDrawable
                                && a.homeAmbient.left
                                        == HomeAmbient.sample(
                                                ((android.graphics.drawable.BitmapDrawable)
                                                                poster.getDrawable())
                                                        .getBitmap(),
                                                0);
                    });
            check(
                    "ambient_uses_loaded_poster",
                    ui(() -> a.homeAmbient.adaptivePosterMode && a.homeAmbient.applied > 0));
            final int[] warm = {0}, cool = {0};
            runOnMainSync(
                    () -> {
                        Bitmap red = Bitmap.createBitmap(24, 24, Bitmap.Config.ARGB_8888);
                        red.eraseColor(0xffc05030);
                        Bitmap blue = Bitmap.createBitmap(24, 24, Bitmap.Config.ARGB_8888);
                        blue.eraseColor(0xff3060c0);
                        warm[0] = HomeAmbient.sample(red, 0);
                        cool[0] = HomeAmbient.sample(blue, 0);
                        red.recycle();
                        blue.recycle();
                    });
            check(
                    "ambient_colors_follow_art_and_stay_dim",
                    Color.red(warm[0]) > Color.blue(warm[0])
                            && Color.blue(cool[0]) > Color.red(cool[0])
                            && Color.red(warm[0]) <= 159
                            && Color.blue(cool[0]) <= 159);
            check(
                    "navigation_defers_new_poster_colors",
                    ui(
                            () -> {
                                a.dispatchKeyEvent(
                                        new KeyEvent(
                                                KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT));
                                a.dispatchKeyEvent(
                                        new KeyEvent(
                                                KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DPAD_RIGHT));
                                int left = a.homeAmbient.left;
                                int right = a.homeAmbient.right;
                                a.homeAmbient.transition(warm[0], cool[0]);
                                return retained().isNavigating()
                                        && !a.homeAmbient.loopRunning
                                        && a.homeAmbient.left == left
                                        && a.homeAmbient.right == right;
                            }));
            await(() -> !retained().isNavigating());
            check(
                    "ambient_reduced_motion_is_static",
                    ui(
                            () -> {
                                a.reduced = true;
                                a.homeAmbient.transition(warm[0], cool[0]);
                                // Check the requested colors in the same UI task: a queued
                                // posterReady may legitimately choose new colors afterwards.
                                return !a.homeAmbient.loopRunning
                                        && a.homeAmbient.morphProgress >= 1f
                                        && a.homeAmbient.left == warm[0]
                                        && a.homeAmbient.right == cool[0];
                            }));
            SystemClock.sleep(250);
            check(
                    "ambient_pending_poster_remains_static",
                    ui(() -> !a.homeAmbient.loopRunning && a.homeAmbient.morphProgress >= 1f));
            check(
                    "reducing_motion_finishes_an_active_transition_to_the_same_colors",
                    ui(
                            () -> {
                                a.reduced = false;
                                a.homeAmbient.transition(cool[0], warm[0]);
                                boolean transitioning = a.homeAmbient.morphProgress < 1f;
                                a.reduced = true;
                                a.homeAmbient.transition(cool[0], warm[0]);
                                return transitioning
                                        && !a.homeAmbient.loopRunning
                                        && a.homeAmbient.morphProgress >= 1f
                                        && a.homeAmbient.left == cool[0]
                                        && a.homeAmbient.right == warm[0];
                            }));
            runOnMainSync(() -> a.reduced = a.prefs.getBoolean("reduced", false));
            frame("overview");
            runOnMainSync(() -> tag("home-video:0").requestFocus());
            String source = ((TextView) tag("source-switcher")).getText().toString();
            key(KeyEvent.KEYCODE_DPAD_RIGHT);
            check(
                    "source_label_stable",
                    ui(
                            () ->
                                    source.equals(
                                            ((TextView) tag("source-switcher"))
                                                    .getText()
                                                    .toString())));
            pacedUp();
            check("poster_up_to_category", ui(() -> tag("home-tab:0").hasFocus()));
            pacedUp();
            check("category_up_to_source", ui(() -> tag("source-switcher").hasFocus()));
            pacedUp();
            check("source_up_to_movie_shelf", ui(() -> tag("home-curated-movie:0").hasFocus()));
            runOnMainSync(() -> a.current.homeState.categoryCache.remove("c1"));
            click("home-tab:1");
            click("home-tab:2");
            await(() -> a.current.homeState.ready && a.current.homeState.category.equals("c2"));
            SystemClock.sleep(1000);
            check(
                    "late_category_cannot_overwrite",
                    ui(() -> a.current.homeState.videos.get(0).id.startsWith("c2")));
            await(() -> tag("home-video:11") != null);
            View beforeAppend = tag("home-video:0");
            check(
                    "load_more_button_not_shown_before_auto_page",
                    ui(() -> !tag("home-load-more").isShown()));
            runOnMainSync(() -> tag("home-video:10").requestFocus());
            await(() -> tag("home-video:14") != null);
            check("pagination_keeps_existing_cards", ui(() -> tag("home-video:0") == beforeAppend));
            check(
                    "pagination_appends",
                    ui(
                            () ->
                                    a.current.homeState.videos.size() == 15
                                            && a.current.homeState.page == 2));
            check("page_end_hides_more", ui(() -> !tag("home-load-more").isShown()));
            runOnMainSync(() -> tag("home-video:14").requestFocus());
            SystemClock.sleep(300);
            check("scrolled_down_before_return", ui(() -> a.scroll.getScrollY() > a.dp(100)));
            for (int i = 0; i < 3; i++) fastUp();
            check(
                    "rapid_up_returns_to_category_without_opening_filters",
                    ui(() -> tag("home-tab:2").hasFocus() && !a.current.homeState.filtersExpanded));
            key(KeyEvent.KEYCODE_DPAD_CENTER);
            check(
                    "confirm_after_rapid_return_keeps_filters_closed",
                    ui(() -> !a.current.homeState.filtersExpanded));
            runOnMainSync(() -> tag("home-video:14").requestFocus());
            SystemClock.sleep(300);
            climbToFeatured();
            check(
                    "up_from_deep_grid_reaches_featured",
                    ui(() -> tag("home-curated-hero-play").hasFocus()));
            await(() -> a.scroll.getScrollY() == 0);
            check(
                    "featured_visible_after_up",
                    ui(
                            () -> {
                                View hero = tag("home-curated-hero-play");
                                Rect bounds = new Rect();
                                Rect screen = new Rect();
                                return a.root.getGlobalVisibleRect(screen)
                                        && hero.getGlobalVisibleRect(bounds)
                                        && screen.contains(bounds)
                                        && bounds.width() >= hero.getWidth()
                                        && bounds.height() >= hero.getHeight();
                            }));
            frame("history-top");
            runOnMainSync(() -> tag("nav-settings").requestFocus());
            fastUp();
            fastUp();
            fastUp();
            check(
                    "tv_three_up_follows_three_navigation_rows",
                    ui(() -> tag("nav-favorites").hasFocus()));
            key(KeyEvent.KEYCODE_MENU);
            check(
                    "menu_opens_source_chooser",
                    ui(
                            () ->
                                    a.sourceDialog != null
                                            && a.sourceDialog.isShowing()
                                            && a.sourceDialog
                                                            .findViewById(android.R.id.content)
                                                            .findViewWithTag(
                                                                    "source-choice:home-fixture")
                                                    != null));
            key(KeyEvent.KEYCODE_BACK);
            check(
                    "source_menu_back_preserves_home",
                    ui(() -> a.sourceDialog == null && a.current.home));

            View retainedHome = a.root;
            int homeCount = homeRequests.get(), categoryCount = categoryRequests.get();
            click("home-video:11");
            await(() -> tag("detail-favorite") != null);
            check("details_hide_nav", ui(this::noNav));
            check("ambient_not_on_detail", ui(() -> tag("home-ambient") == null));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("home-video:14") != null);
            check(
                    "back_restores_category_and_pages",
                    ui(
                            () ->
                                    a.current.homeState.category.equals("c2")
                                            && a.current.homeState.page == 2));
            check("back_restores_card_focus", ui(() -> tag("home-video:11").hasFocus()));
            check("back_reattaches_same_home_tree", ui(() -> a.root == retainedHome));
            check(
                    "detail_return_sends_no_catalogue_requests",
                    homeRequests.get() == homeCount && categoryRequests.get() == categoryCount);
            click("home-video:11");
            await(() -> tag("detail-favorite") != null);
            runOnMainSync(
                    () -> {
                        WatchHistory.Entry watched = new WatchHistory.Entry();
                        watched.site = "home-fixture";
                        watched.id = "c2-1-11";
                        watched.title = "刚看完的新片";
                        watched.poster = fixturePoster;
                        watched.line = "样本";
                        watched.episode = "第 1 集";
                        watched.position = 120000;
                        watched.duration = 120000;
                        watched.updated = System.currentTimeMillis();
                        a.prefs
                                .edit()
                                .putString(
                                        Prefs.WATCH_HISTORY,
                                        WatchHistory.upsert(
                                                a.prefs.getString(Prefs.WATCH_HISTORY, "[]"),
                                                watched))
                                .commit();
                    });
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("home-curated-history:0") != null);
            check(
                    "resume_refreshes_watch_history_immediately",
                    ui(
                            () ->
                                    a.root == retainedHome
                                            && tag("home-curated-history:0")
                                                    .getContentDescription()
                                                    .toString()
                                                    .startsWith("刚看完的新片")));
            runOnMainSync(() -> tag("home-tab:2").requestFocus());
            check(
                    "focus_category_keeps_filters_collapsed",
                    ui(() -> !tag("home-inline-filters").isShown()));
            click("home-filters");
            await(
                    () ->
                            tag("home-inline-filters").isShown()
                                    && tag("home-filter:class:0") != null
                                    && tag("home-filter:class:0").getWidth() > 0);
            check("filters_expand_as_three_inline_rows", ui(this::filterPanelLaidOut));
            check(
                    "opening_filters_focuses_first_filter_row",
                    ui(
                            () ->
                                    String.valueOf(a.getCurrentFocus().getTag())
                                            .startsWith("home-filter:class:")));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check(
                    "inline_filter_down_enters_area_row",
                    ui(
                            () ->
                                    String.valueOf(a.getCurrentFocus().getTag())
                                            .startsWith("home-filter:area:")));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check(
                    "inline_filter_down_enters_year_row",
                    ui(
                            () ->
                                    String.valueOf(a.getCurrentFocus().getTag())
                                            .startsWith("home-filter:year:")));
            for (int dimension = 0; dimension < 3; dimension++) {
                final int choice = dimension;
                String option = "home-filter:" + VideoFilters.DIMENSIONS[choice] + ":1";
                click(option);
                await(
                        () ->
                                a.current.homeState.ready
                                        && a.current.homeState.selectedFilters.size() == choice + 1
                                        && tag("home-video:2") != null);
                check(
                        "filter_selection_keeps_row_focus_" + choice,
                        ui(() -> tag(option).hasFocus() && tag(option).isSelected()));
                check(
                        "visible_filter_results_match_" + choice,
                        ui(() -> visibleFilterResultsMatch(choice)));
            }
            frame("inline-filters-expanded");
            check(
                    "all_three_tv_filters_reach_engine",
                    receivedFilters.size() == 3 && receivedFilters.get("year").equals("2026"));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check(
                    "last_filter_row_down_enters_actions",
                    ui(
                            () ->
                                    (tag("home-filter-reset").hasFocus()
                                                    || tag("home-filter-collapse").hasFocus())
                                            && a.current.homeState.filtersExpanded
                                            && a.current.homeState.selectedFilters.size() == 3));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check(
                    "filter_actions_down_enters_posters_and_folds_summary",
                    ui(
                            () ->
                                    String.valueOf(a.getCurrentFocus().getTag())
                                                    .startsWith("home-video:")
                                            && tag("home-filter-summary") != null
                                            && tag("home-filter-expand") != null
                                            && tag("home-filter-reset") != null
                                            && ((TextView) tag("home-filter-summary-text"))
                                                    .getText()
                                                    .toString()
                                                    .contains("2026")));
            key(KeyEvent.KEYCODE_DPAD_UP);
            check(
                    "poster_up_targets_filter_summary_expand",
                    ui(() -> tag("home-filter-expand").hasFocus()));
            View filteredHome = a.root;
            int filteredCount = categoryRequests.get();
            click("home-video:2");
            await(() -> tag("detail-favorite") != null);
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("home-video:2") != null);
            check(
                    "filtered_home_stays_resident",
                    ui(
                            () ->
                                    a.root == filteredHome
                                            && a.current.homeState.selectedFilters.size() == 3
                                            && tag("home-video:2").hasFocus()));
            check("filtered_return_does_not_reload", categoryRequests.get() == filteredCount);
            check(
                    "filter_summary_stays_visible_on_detail_return",
                    ui(
                            () ->
                                    tag("home-inline-filters").isShown()
                                            && tag("home-filter-summary") != null));
            click("home-filter-expand");
            check(
                    "summary_expand_reopens_existing_selection",
                    ui(
                            () ->
                                    tag("home-inline-filters").isShown()
                                            && tag("home-filter:year:1") != null
                                            && tag("home-filter:year:1").isSelected()));
            runOnMainSync(() -> tag("home-video:0").requestFocus());
            await(
                    () ->
                            !a.current.homeState.filtersExpanded
                                    && tag("home-filter-summary") != null
                                    && tag("home-filter-reset") != null);
            click("home-filter-reset");
            await(
                    () ->
                            a.current.homeState.ready
                                    && a.current.homeState.selectedFilters.isEmpty()
                                    && tag("home-video:0") != null);
            check(
                    "summary_reset_clears_filters_and_hides_bar",
                    ui(() -> !tag("home-inline-filters").isShown()));

            runOnMainSync(
                    () -> {
                        failAnimeCategory = true;
                        a.current.homeState.categoryCache.remove("c3");
                    });
            click("home-tab:3");
            await(() -> tag("home-load-more").isShown());
            check(
                    "failure_has_retry",
                    ui(
                            () ->
                                    ((TextView) tag("home-load-more"))
                                            .getText()
                                            .toString()
                                            .equals("重新加载")));
            click("home-load-more");
            await(() -> a.current.homeState.ready);
            check(
                    "retry_recovers",
                    ui(() -> a.current.homeState.videos.get(0).id.startsWith("c3")));
            click("home-tab:7");
            await(
                    () ->
                            a.current.homeState.ready
                                    && a.current.homeState.category.equals("c7")
                                    && ((HorizontalScrollView) tag("home-category-scroll"))
                                                    .getScrollX()
                                            > 0);
            check("empty_category_no_stale_posters", ui(() -> tag("home-video:0") == null));
            check(
                    "direct_tail_category_scrolled_and_complete",
                    ui(
                            () ->
                                    tag("home-category-more") == null
                                            && ((HorizontalScrollView) tag("home-category-scroll"))
                                                            .getScrollX()
                                                    > 0
                                            && fullLabel((TextView) tag("home-tab:7"))));
            click("home-tab:0");
            await(() -> tag("home-video:0") != null);
            click("nav-search");
            await(() -> tag("search-keyboard-scroll") != null);
            check("search_hides_nav", ui(this::noNav));
            check("search_has_focus", ui(() -> a.getCurrentFocus() != null));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("nav-home") != null);
            click("nav-favorites");
            await(() -> tag("mine-favorites") != null);
            click("mine-favorites");
            await(() -> tag("favorites-modern-header") != null);
            check("favorites_hide_nav", ui(this::noNav));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("mine-favorites") != null);
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("nav-home") != null);
            click("nav-live");
            check("live_hides_nav", ui(this::noNav));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("nav-home") != null);
            click("nav-settings");
            check("settings_hide_nav", ui(this::noNav));
            check("settings_has_focus", ui(() -> a.getCurrentFocus() != null));
            frame("settings");
            click("settings-appearance");
            await(() -> tag("setting-tv_dock_position") != null);
            click("setting-tv_dock_position");
            await(() -> a.appDialog != null && a.appDialog.isShowing());
            check("nested_settings_hide_nav", ui(this::noNav));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> a.appDialog == null && tag("setting-tv_dock_position") != null);
            check("back_to_settings_no_nav", ui(this::noNav));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("nav-settings") != null && tag("nav-settings").hasFocus());
            check("home_restores_nav_focus", ui(() -> tag("nav-settings").hasFocus()));
            click("nav-history");
            check("history_hides_nav", ui(this::noNav));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("home-curated-history:0") != null);
            final String singleRecord = new JSONArray().put(records.getJSONObject(0)).toString();
            runOnMainSync(
                    () -> {
                        a.prefs.edit().putString("watch_history", singleRecord).commit();
                        a.refresh();
                    });
            await(() -> tag("home-video:11") != null);
            check(
                    "one_history_entry_has_no_empty_continuation_area",
                    ui(
                            () ->
                                    tag("home-curated-history:0") != null
                                            && tag("home-curated-history:1") == null));
            click("nav-history");
            await(() -> tag("history-clear") != null);
            click("history-clear");
            await(() -> a.appDialog != null && a.appDialog.isShowing());
            runOnMainSync(
                    () -> a.appDialog.getButton(DialogInterface.BUTTON_POSITIVE).performClick());
            await(() -> a.appDialog == null && a.watchHistory().isEmpty());
            key(KeyEvent.KEYCODE_BACK);
            await(() -> tag("home-video:11") != null);
            check("no_history_no_blank_section", ui(() -> tag("home-curated-history:0") == null));
            runOnMainSync(() -> tag("home-video:11").requestFocus());
            SystemClock.sleep(250);
            climbToFeatured();
            await(() -> a.scroll.getScrollY() == 0);
            check("no_history_up_reveals_logo", ui(() -> a.scroll.getScrollY() == 0));
            runOnMainSync(() -> tag("nav-settings").requestFocus());
            int previousNav =
                    a.homeDock.horizontal ? KeyEvent.KEYCODE_DPAD_LEFT : KeyEvent.KEYCODE_DPAD_UP;
            key(previousNav);
            key(previousNav);
            key(previousNav);
            check(
                    "tv_no_history_three_steps_follow_visible_dock",
                    ui(() -> tag("nav-favorites").hasFocus()));
            frame("no-history");
            try (FileOutputStream out =
                    new FileOutputStream(new File(a.getFilesDir(), "wallpaper.jpg"))) {
                check(
                        "isolated_wallpaper_fixture",
                        art.compress(Bitmap.CompressFormat.JPEG, 85, out));
            }
            for (int mode : new int[] {Prefs.BG_MODE_WALLPAPER, Prefs.BG_MODE_DARK}) {
                click("nav-settings");
                click("settings-appearance");
                String modeTag = "tv-bg-mode:" + mode;
                await(() -> tag(modeTag) != null);
                click(modeTag);
                await(() -> a.prefs.getInt(Prefs.TV_BG_MODE, -1) == mode);
                key(KeyEvent.KEYCODE_BACK);
                await(() -> tag("home-video:11") != null);
                check(
                        mode == Prefs.BG_MODE_WALLPAPER
                                ? "custom_wallpaper_takes_priority"
                                : "ambient_can_be_disabled",
                        ui(
                                () ->
                                        !a.prefs.getBoolean(Prefs.HOME_AMBIENT, true)
                                                && a.prefs.getBoolean(
                                                                Prefs.WALLPAPER_ENABLED, false)
                                                        == (mode == Prefs.BG_MODE_WALLPAPER)
                                                && tag("home-ambient") == null));
            }
            SourceEngine originalFixture = a.engines.get(site.key);
            for (int round = 0; round < 10; round++) {
                CountDownLatch requested = new CountDownLatch(1), deliver = new CountDownLatch(1);
                runOnMainSync(
                        () -> {
                            a.engines.put(
                                    site.key,
                                    new SourceEngine() {
                                        public String home() throws Exception {
                                            requested.countDown();
                                            if (!deliver.await(5, TimeUnit.SECONDS))
                                                throw new IOException("fixture delivery timeout");
                                            return listing("迟到推荐", 12, 1);
                                        }

                                        public String category(String id, int page) {
                                            return "{}";
                                        }

                                        public String search(String q, int page) {
                                            return "{}";
                                        }

                                        public String detail(String id) {
                                            return "{}";
                                        }

                                        public boolean requiresExternalRuntime() {
                                            return false;
                                        }
                                    });
                            a.homeData.remove(site.key);
                            a.open(new MainActivity.Screen(a::home), false);
                        });
                try {
                    if (!requested.await(5, TimeUnit.SECONDS))
                        throw new AssertionError("home request not started");
                    runOnMainSync(() -> tag("nav-accounts").requestFocus());
                    deliver.countDown();
                    await(() -> tag("home-video:11") != null);
                    SystemClock.sleep(100);
                    check(
                            "late_home_preserves_user_dock_focus_" + round,
                            ui(() -> tag("nav-accounts").hasFocus()));
                } finally {
                    deliver.countDown();
                }
            }
            runOnMainSync(
                    () -> {
                        a.engines.put(site.key, originalFixture);
                        a.homeData.remove(site.key);
                    });
            glassNavigation();
            readingScroll();
            sectionPagingRegression();
            result.put("passed", true);
        } catch (Throwable e) {
            try {
                result.put("passed", false)
                        .put("error", e.toString())
                        .put("error_stack", android.util.Log.getStackTraceString(e));
            } catch (Exception ignored) {
            }
            if (a != null) {
                runOnMainSync(
                        () -> {
                            try {
                                View focus = a.getCurrentFocus();
                                result.put(
                                        "failure_focus",
                                        focus == null ? "none" : String.valueOf(focus.getTag()));
                                result.put("failure_window_focused", a.hasWindowFocus());
                            } catch (org.json.JSONException ignored) {
                            }
                        });
            }
            if (activeSectionFixture != null) captureSectionFailure();
        } finally {
            if (a != null) {
                runOnMainSync(
                        () -> {
                            if (a.sourceDialog != null) a.sourceDialog.dismiss();
                            if (a.appDialog != null) a.appDialog.dismiss();
                            a.ui.removeCallbacks(a.learnPendingTitles);
                            a.pendingTitles.clear();
                            a.cancelArtwork();
                            a.finish(); // Keep fixture prefs through onStop/onDestroy; never
                            // reopen user home.
                        });
            }
        }
        Bundle report = new Bundle();
        report.putString("result", result.toString());
        sendStatus(0, report);
        finish(Activity.RESULT_OK, new Bundle());
    }

    // Cms.listing accepts at most 500 items per response. Keep the 2001-item case
    // cumulative: all five pages must pass through the real parser and HomeScreen.
    String sectionListing(boolean wide, int page) throws Exception {
        if (!wide) return listing("section", page == 1 ? 40 : 5, page);
        if (page < 1 || page > 5) throw new IOException("unexpected section window page: " + page);
        return new JSONObject(listing("section", page < 5 ? 500 : 1, page))
                .put("pagecount", 5)
                .toString();
    }

    void verifySectionPageContract() throws Exception {
        java.util.Set<String> ids = new java.util.HashSet<>();
        JSONArray sizes = new JSONArray();
        for (int page = 1; page <= 5; page++) {
            Cms.Listing parsed = Cms.listing(sectionListing(true, page));
            sizes.put(parsed.videos.size());
            check(
                    "section_window_page_" + page + "_valid_cms_response",
                    parsed.page == page
                            && parsed.pageCount == 5
                            && parsed.videos.size() == (page < 5 ? 500 : 1));
            for (Cms.Video video : parsed.videos)
                if (!ids.add(video.id))
                    throw new AssertionError("duplicate section fixture id: " + video.id);
        }
        result.put("section_window_response_sizes", sizes);
        check("section_window_fixture_has_2001_unique_items", ids.size() == 2001);
    }

    /** Real HomeScreen + SourceEngine boundary; native reruns remain required after fixture changes. */
    final class SectionFixture implements SourceEngine {
        final boolean wide;
        final java.util.concurrent.atomic.AtomicInteger requests =
                new java.util.concurrent.atomic.AtomicInteger();
        final java.util.List<String> trace =
                java.util.Collections.synchronizedList(new java.util.ArrayList<String>());
        volatile CountDownLatch hold;
        volatile boolean failNext;

        SectionFixture(boolean wide) {
            this.wide = wide;
        }

        public String home() throws Exception {
            return new JSONObject(listing("section-home", 12, 1))
                    .put("pagecount", 1)
                    .put(
                            "class",
                            new JSONArray()
                                    .put(
                                            new JSONObject()
                                                    .put("type_id", "section")
                                                    .put("type_name", "分页夹具")))
                    .toString();
        }

        public String category(String id, int page) throws Exception {
            requests.incrementAndGet();
            trace.add(SystemClock.uptimeMillis() + ":request:" + id + ":" + page);
            CountDownLatch wait = hold;
            if (wait != null && !wait.await(10, TimeUnit.SECONDS))
                throw new IOException("section fixture release timeout");
            if (failNext) {
                failNext = false;
                trace.add(SystemClock.uptimeMillis() + ":failure:" + page);
                throw new IOException("section paging intentional failure");
            }
            trace.add(SystemClock.uptimeMillis() + ":response:" + page);
            return sectionListing(wide, page);
        }

        public String detail(String id) {
            return "{\"list\":[]}";
        }

        public String search(String query, int page) {
            return "{\"list\":[]}";
        }

        public boolean requiresExternalRuntime() {
            return false;
        }
    }

    HomeScreen retained() {
        return a.current.retainedHome;
    }

    // Diagnostic-only reads: never repair focus, pump paging or change a timeout here.
    JSONObject sectionViewDiagnostic(View view) throws Exception {
        JSONObject out = new JSONObject().put("present", view != null);
        if (view == null) return out;
        Rect rect = new Rect(), screen = new Rect();
        if (a.root != null) a.root.getGlobalVisibleRect(screen);
        boolean visible = view.getGlobalVisibleRect(rect);
        Rect intersection = new Rect(rect);
        return out.put("tag", String.valueOf(view.getTag()))
                .put("id", view.getId())
                .put("shown", view.isShown())
                .put("enabled", view.isEnabled())
                .put("focusable", view.isFocusable())
                .put("has_focus", view.hasFocus())
                .put("attached", view.isAttachedToWindow())
                .put("laid_out", view.isLaidOut())
                .put("width", view.getWidth())
                .put("height", view.getHeight())
                .put("alpha", view.getAlpha())
                .put("rect", rect.toShortString())
                .put("intersects_screen", visible && intersection.intersect(screen))
                .put("next_down_id", view.getNextFocusDownId());
    }

    void captureSectionFailure() {
        // Preserve the original failure even when diagnostic collection itself fails.
        JSONObject diagnostic = new JSONObject();
        try {
            diagnostic
                    .put("stage", result.optString("section_stage"))
                    .put("wait", sectionWait)
                    .put("uptime_ms", SystemClock.uptimeMillis());
            runOnMainSync(
                    () -> {
                        try {
                            diagnostic.put("activity_present", a != null);
                            if (a == null) return;
                            diagnostic
                                    .put("generation", a.generation)
                                    .put("window_focus", a.hasWindowFocus())
                                    .put("layout_ready", a.layoutReady)
                                    .put("focus", sectionViewDiagnostic(a.getCurrentFocus()));
                            HomeScreen h = a.current == null ? null : a.current.retainedHome;
                            diagnostic.put("retained_home_present", h != null);
                            if (h == null || h.state == null) return;
                            diagnostic
                                    .put("library", h.state.library)
                                    .put("category", h.state.category)
                                    .put("page", h.state.page)
                                    .put("pages", h.state.pages)
                                    .put("items", h.state.videos.size())
                                    .put("ready", h.state.ready)
                                    .put("busy", h.busy)
                                    .put("window_start", h.state.windowStart)
                                    .put("window_end", h.windowEnd())
                                    .put("grid_epoch", h.gridEpoch)
                                    .put("pending_grid", h.pendingGrid != null)
                                    .put("rows", h.rows.size())
                                    .put(
                                            "pending_focus",
                                            h.pendingFocus == null
                                                    ? JSONObject.NULL
                                                    : h.pendingFocus);
                            int cards = 0;
                            for (java.util.List<View> row : h.rows) cards += row.size();
                            diagnostic
                                    .put("rendered_cards", cards)
                                    .put(
                                            "last_card",
                                            sectionViewDiagnostic(
                                                    tag("home-video:" + (h.windowEnd() - 1))))
                                    .put(
                                            "status",
                                            h.status == null ? "" : h.status.getText().toString());
                            if (a.scroll != null)
                                diagnostic
                                        .put("scroll_y", a.scroll.getScrollY())
                                        .put("scroll_height", a.scroll.getHeight());
                            diagnostic.put(
                                    "category_requests", activeSectionFixture.requests.get());
                            synchronized (activeSectionFixture.trace) {
                                diagnostic.put(
                                        "request_trace", new JSONArray(activeSectionFixture.trace));
                            }
                        } catch (Exception error) {
                            try {
                                diagnostic.put("state_error", error.toString());
                            } catch (Exception ignored) {
                            }
                        }
                    });
            Bitmap image = getUiAutomation().takeScreenshot();
            if (image == null) throw new IOException("failure screenshot unavailable");
            try {
                File file =
                        new File(
                                a.getExternalFilesDir(null), "home-v17-section-failure-native.png");
                try (FileOutputStream stream = new FileOutputStream(file)) {
                    if (!image.compress(Bitmap.CompressFormat.PNG, 100, stream))
                        throw new IOException("failure screenshot compression failed");
                }
                diagnostic.put("native_screenshot", file.getAbsolutePath());
            } finally {
                image.recycle();
            }
        } catch (Throwable error) {
            try {
                diagnostic.put("capture_error", error.toString());
            } catch (Exception ignored) {
            }
        }
        try {
            result.put("section_failure_diagnostic", diagnostic);
            Bundle progress = new Bundle();
            progress.putString("section_failure_diagnostic", diagnostic.toString());
            sendStatus(2, progress);
        } catch (Exception ignored) {
        }
    }

    void readySection() throws Exception {
        await(
                () ->
                        a.current != null
                                && retained() != null
                                && !retained().busy
                                && a.current.homeState.ready
                                && a.current.homeState.category.equals("section"));
    }

    void sectionState(String label, SectionFixture engine, boolean screenshot) throws Exception {
        JSONObject state = new JSONObject();
        runOnMainSync(
                () -> {
                    try {
                        HomeScreen.State s = a.current.homeState;
                        View focus = a.getCurrentFocus();
                        Rect visible = new Rect(), screen = new Rect();
                        a.root.getGlobalVisibleRect(screen);
                        boolean intersects =
                                focus != null
                                        && focus.getGlobalVisibleRect(visible)
                                        && visible.intersect(screen);
                        float alpha = 1f;
                        View ancestor = focus;
                        while (ancestor != null) {
                            alpha *= ancestor.getAlpha();
                            ancestor =
                                    ancestor.getParent() instanceof View
                                            ? (View) ancestor.getParent()
                                            : null;
                        }
                        state.put("uptime_ms", SystemClock.uptimeMillis())
                                .put("generation", a.generation)
                                .put("library", s.library)
                                .put("category", s.category)
                                .put("page", s.page)
                                .put("window_start", s.windowStart)
                                .put("items", s.videos.size())
                                .put("busy", retained().busy)
                                .put("scroll_y", a.scroll.getScrollY())
                                .put("category_requests", engine.requests.get())
                                .put(
                                        "focus_tag",
                                        focus == null
                                                ? JSONObject.NULL
                                                : String.valueOf(focus.getTag()))
                                .put("focus_id", focus == null ? View.NO_ID : focus.getId())
                                .put("global_visible_rect", visible.toShortString())
                                .put("root_visible_rect", screen.toShortString())
                                .put("intersects_screen", intersects)
                                .put("ancestor_alpha_product", alpha);
                        synchronized (engine.trace) {
                            state.put("request_trace", new JSONArray(engine.trace));
                        }
                    } catch (Exception e) {
                        throw new RuntimeException(e);
                    }
                });
        result.put("section_" + label, state);
        Bundle progress = new Bundle();
        progress.putString("section_state", state.toString());
        sendStatus(2, progress); // Preserve the snapshot even if the following assertion fails.
        check(
                label + "_focus_has_visible_screen_intersection",
                state.getBoolean("intersects_screen")
                        && state.getDouble("ancestor_alpha_product") > 0);
        if (screenshot) {
            Bitmap image = getUiAutomation().takeScreenshot();
            if (image == null) throw new AssertionError("native screenshot unavailable: " + label);
            File path = new File(a.getExternalFilesDir(null), "home-v17-" + label + "-native.png");
            try (FileOutputStream stream = new FileOutputStream(path)) {
                if (!image.compress(Bitmap.CompressFormat.PNG, 100, stream))
                    throw new IOException("native screenshot compression failed");
            } finally {
                image.recycle();
            }
            state.put("native_screenshot", path.getAbsolutePath());
        }
    }

    void previewDownBurst() {
        long time = SystemClock.uptimeMillis();
        for (int repeat = 0; repeat < 4; repeat++) {
            sendKeySync(
                    new KeyEvent(
                            time,
                            SystemClock.uptimeMillis(),
                            KeyEvent.ACTION_DOWN,
                            KeyEvent.KEYCODE_DPAD_DOWN,
                            repeat));
            SystemClock.sleep(25);
        }
        sendKeySync(
                new KeyEvent(
                        time,
                        SystemClock.uptimeMillis(),
                        KeyEvent.ACTION_UP,
                        KeyEvent.KEYCODE_DPAD_DOWN,
                        0));
        SystemClock.sleep(400);
    }

    void placeSectionTargetInViewport(View target) {
        Rect bounds = new Rect(0, 0, target.getWidth(), target.getHeight());
        a.scroll.offsetDescendantRectToMyCoords(target, bounds);
        a.scroll.scrollTo(0, Math.max(0, bounds.centerY() - a.scroll.getHeight() / 2));
    }

    void lastCardDown() throws Exception {
        sectionWait = "await-last-card-created";
        result.put(
                "last_card_dispatch",
                new JSONObject().put("attempt_stage", result.optString("section_stage")));
        HomeRenderDiagnostics.awaitLastCard(
                this,
                a,
                this::retained,
                () -> {
                    View tail = tag("home-video:" + (retained().windowEnd() - 1));
                    return tail != null && tail.getHeight() > 0;
                },
                result,
                result.optString("section_stage"));
        sectionWait = "last-card-focus-and-dispatch";
        runOnMainSync(
                () -> {
                    HomeScreen h = retained();
                    if (h.busy) throw new AssertionError("paging precondition busy");
                    // Position focus without the existing near-end onFocus prefetch winning the
                    // race.
                    // Only this setup toggles busy; the subsequent activity dispatch uses ready
                    // state.
                    h.busy = true;
                    try {
                        View target = tag("home-video:" + (h.windowEnd() - 1));
                        placeSectionTargetInViewport(target);
                        JSONObject drive =
                                new JSONObject()
                                        .put("target_before", sectionViewDiagnostic(target));
                        result.put("last_card_dispatch", drive);
                        drive.put("focus_request_accepted", target.requestFocus())
                                .put(
                                        "actual_focus_after_request",
                                        sectionViewDiagnostic(a.getCurrentFocus()))
                                .put("target_after_focus", sectionViewDiagnostic(target));
                        View next = a.root.findViewById(target.getNextFocusDownId());
                        drive.put("down_target", sectionViewDiagnostic(next));
                    } catch (Exception error) {
                        throw new RuntimeException(error);
                    } finally {
                        h.busy = false;
                    }
                    long time = SystemClock.uptimeMillis();
                    boolean downHandled =
                            a.dispatchKeyEvent(
                                    new KeyEvent(
                                            time,
                                            time,
                                            KeyEvent.ACTION_DOWN,
                                            KeyEvent.KEYCODE_DPAD_DOWN,
                                            0));
                    boolean upHandled =
                            a.dispatchKeyEvent(
                                    new KeyEvent(
                                            time,
                                            time + 1,
                                            KeyEvent.ACTION_UP,
                                            KeyEvent.KEYCODE_DPAD_DOWN,
                                            0));
                    try {
                        result.getJSONObject("last_card_dispatch")
                                .put("down_handled", downHandled)
                                .put("up_handled", upHandled)
                                .put("window_start_after_dispatch", h.state.windowStart)
                                .put("busy_after_dispatch", h.busy)
                                .put(
                                        "focus_after_dispatch",
                                        sectionViewDiagnostic(a.getCurrentFocus()));
                    } catch (Exception error) {
                        throw new RuntimeException(error);
                    }
                });
        sectionWait = "last-card-dispatched";
    }

    void accumulateSectionWindow(String name, SectionFixture engine) throws Exception {
        // Build the large retained list using visible last-card DOWN events. Do not
        // seed State.videos or bypass Cms.listing with a pre-parsed category cache.
        for (int step = 0; !ui(() -> a.current.homeState.page == 5); step++) {
            if (step >= 20)
                throw new AssertionError(name + " cumulative paging did not reach page 5");
            final int[] before = new int[4];
            runOnMainSync(
                    () -> {
                        before[0] = a.current.homeState.page;
                        before[1] = a.current.homeState.windowStart;
                        before[2] = a.current.homeState.videos.size();
                        before[3] = retained().windowEnd();
                    });
            final int requests = engine.requests.get();
            final boolean bufferedWindow = before[3] < before[2];
            result.put("section_stage", name + "-accumulate-step-" + step);
            lastCardDown();
            sectionWait =
                    bufferedWindow ? "await-buffered-window-advanced" : "await-next-page-loaded";
            await(
                    () ->
                            !retained().busy
                                    && (bufferedWindow
                                            ? a.current.homeState.windowStart > before[1]
                                            : a.current.homeState.page == before[0] + 1));
            check(
                    name + "_accumulate_step_" + step,
                    ui(
                            () ->
                                    bufferedWindow
                                            ? a.current.homeState.page == before[0]
                                                    && a.current.homeState.videos.size()
                                                            == before[2]
                                                    && a.current.homeState.windowStart
                                                            == before[1] + retained().windowSize()
                                                    && engine.requests.get() == requests
                                            : a.current.homeState.page == before[0] + 1
                                                    && a.current.homeState.videos.size()
                                                            == Math.min(2001, (before[0] + 1) * 500)
                                                    && engine.requests.get() == requests + 1));
        }
        check(
                name + "_retains_2001_items_from_five_pages",
                ui(
                        () ->
                                a.current.homeState.videos.size() == 2001
                                        && a.current.homeState.pages == 5
                                        && engine.requests.get() == 5));
        sectionState(name + "-accumulated", engine, true);
        lastCardDown();
        check(name + "_accumulated_tail_does_not_request_extra", engine.requests.get() == 5);
        while (ui(() -> a.current.homeState.windowStart > 0)) {
            final int[] target = new int[1];
            runOnMainSync(
                    () ->
                            target[0] =
                                    Math.max(
                                            0,
                                            a.current.homeState.windowStart
                                                    - retained().windowSize()));
            click("home-earlier");
            await(() -> a.current.homeState.windowStart == target[0]);
        }
        check(
                name + "_returns_to_first_loaded_window",
                ui(
                        () ->
                                a.current.homeState.windowStart == 0
                                        && a.current.homeState.page == 5
                                        && a.current.homeState.videos.size() == 2001
                                        && engine.requests.get() == 5));
    }

    void sectionPagingRegression() throws Exception {
        verifySectionPageContract();
        // Exercise both navigation positions offered on TV.
        for (int layout = 0; layout < 2; layout++) {
            for (boolean wide : new boolean[] {false, true}) {
                final int selectedLayout = layout;
                String name = (layout == 0 ? "left" : "top") + (wide ? "-window" : "-page");
                SectionFixture engine = new SectionFixture(wide);
                activeSectionFixture = engine;
                sectionWait = "scenario-setup";
                Cms.Site source = new Cms.Site();
                source.key = "home-section-" + name;
                source.name = "独立分页夹具";
                source.type = 1;
                source.api = "https://fixture.test/section";
                runOnMainSync(
                        () -> {
                            a.prefs
                                    .edit()
                                    .putInt(Prefs.TV_NAVIGATION_MODE, selectedLayout == 0 ? 1 : 0)
                                    .putInt(Prefs.NAV_SCALE_PERCENT, 100)
                                    .putInt(Prefs.HOME_COLUMNS, 5)
                                    .putString("watch_history", "[]")
                                    .putString(Prefs.SELECTED_SITE, source.key)
                                    .putBoolean(Prefs.REDUCED, true)
                                    .commit();
                            a.reduced = true;
                            Cms.Config config = new Cms.Config();
                            config.raw = "{}";
                            config.sites.add(source);
                            a.config = config;
                            a.engines.put(source.key, engine);
                            a.back.clear();
                            a.open(new MainActivity.Screen(a::home), false);
                        });
                await(() -> tag("home-tab:1") != null && a.current.homeState.ready);
                check(
                        name + "_navigation_position",
                        ui(
                                () ->
                                        selectedLayout == 0
                                                ? a.homeDock.tvLeft
                                                : a.homeDock.tvTopLabeled));
                result.put("section_stage", name + "-first-page");
                sectionWait = "await-first-page-ready";
                click("home-tab:1");
                readySection();
                check(
                        name + "_fixture_first_page",
                        ui(
                                () ->
                                        a.current.homeState.page == 1
                                                && a.current.homeState.videos.size()
                                                        == (wide ? 500 : 40)));
                if (wide) accumulateSectionWindow(name, engine);
                result.put("section_stage", name + "-section-navigation");
                // The featured shelves and source library share a scrollable page.
                // Moving around the shelves must leave the library cursor and request count alone.
                runOnMainSync(() -> tag("home-curated-hero-play").requestFocus());
                final int beforeRequests = engine.requests.get();
                final int[] beforeShelf = new int[3];
                runOnMainSync(
                        () -> {
                            beforeShelf[0] = a.current.homeState.page;
                            beforeShelf[1] = a.current.homeState.windowStart;
                            beforeShelf[2] = a.current.homeState.videos.size();
                        });
                key(KeyEvent.KEYCODE_DPAD_DOWN);
                check(
                        name + "_featured_down_reaches_first_shelf",
                        ui(() -> tag("home-curated-drama:0").hasFocus()));
                key(KeyEvent.KEYCODE_DPAD_DOWN);
                check(
                        name + "_shelf_navigation_preserves_library",
                        ui(
                                () ->
                                        a.current.retainedHome.curatedMovieCards.contains(
                                                        a.getCurrentFocus())
                                                && engine.requests.get() == beforeRequests
                                                && a.current.homeState.page == beforeShelf[0]
                                                && a.current.homeState.windowStart == beforeShelf[1]
                                                && a.current.homeState.videos.size()
                                                        == beforeShelf[2]));
                if (layout == 0) {
                    runOnMainSync(() -> tag("home-curated-movie:0").requestFocus());
                    key(KeyEvent.KEYCODE_DPAD_LEFT);
                    check(
                            name + "_left_recalls_dock",
                            ui(() -> a.homeDock.contains(a.getCurrentFocus())));
                    key(KeyEvent.KEYCODE_DPAD_RIGHT);
                    check(
                            name + "_right_restores_shelf",
                            ui(() -> tag("home-curated-movie:0").hasFocus()));
                    key(KeyEvent.KEYCODE_DPAD_LEFT);
                    key(KeyEvent.KEYCODE_BACK);
                    check(
                            name + "_back_restores_shelf",
                            ui(() -> tag("home-curated-movie:0").hasFocus()));
                }
                final int beforeVisible = engine.requests.get();
                if (!wide) {
                    engine.hold = new CountDownLatch(1);
                    engine.failNext = true;
                }
                try {
                    lastCardDown();
                    if (wide) {
                        await(() -> a.current.homeState.windowStart > 0);
                        check(
                                name + "_visible_advances_window_without_request",
                                ui(
                                        () ->
                                                a.current.homeState.windowStart
                                                                == retained().windowSize()
                                                        && engine.requests.get() == beforeVisible));
                        click("home-earlier");
                        await(() -> a.current.homeState.windowStart == 0);
                    } else {
                        await(() -> engine.requests.get() == beforeVisible + 1 && retained().busy);
                        previewDownBurst();
                        check(
                                name + "_busy_deduplicates",
                                engine.requests.get() == beforeVisible + 1);
                        runOnMainSync(
                                () -> {
                                    View tab = tag("home-tab:1");
                                    tab.requestFocus();
                                    placeSectionTargetInViewport(tab);
                                });
                        engine.hold.countDown();
                        readySection();
                        check(
                                name + "_failure_preserves_page_and_retry",
                                ui(
                                        () ->
                                                a.current.homeState.page == 1
                                                        && a.current.homeState.videos.size() == 40
                                                        && tag("home-load-more").isShown()
                                                        && engine.requests.get()
                                                                == beforeVisible + 1));
                        sectionState(name + "-failure", engine, true);
                        engine.hold = new CountDownLatch(1);
                        click("home-load-more");
                        await(() -> engine.requests.get() == beforeVisible + 2 && retained().busy);
                        runOnMainSync(() -> tag("home-curated-hero-play").requestFocus());
                        engine.hold.countDown();
                        readySection();
                        check(
                                name + "_inflight_completion_allowed",
                                ui(
                                        () ->
                                                a.current.homeState.page == 2
                                                        && a.current.homeState.videos.size()
                                                                == 45));
                        lastCardDown();
                        check(
                                name + "_tail_does_not_request_extra",
                                engine.requests.get() == beforeVisible + 2);
                    }
                    sectionState(name + "-finished", engine, true);
                } finally {
                    if (engine.hold != null) engine.hold.countDown();
                    engine.hold = null;
                }
            }
        }
    }

    void readingScroll() throws Exception {
        runOnMainSync(
                () ->
                        a.open(
                                new MainActivity.Screen(() -> new SettingsScreen(a).appearance()),
                                true));
        await(() -> tag("setting-tv_dock_position") != null);
        check("settings_use_reading_scroll", ui(() -> ((TvScrollView) a.scroll).readingMode));
        StringBuilder notes = new StringBuilder();
        for (int n = 1; n <= 64; n++) {
            notes.append("- 改进电视遥控器操作，第").append(n).append("条阅读样本。\n");
        }
        UpdateManager.Release sample =
                new UpdateManager.Release(
                        new JSONObject()
                                .put("schema", 1)
                                .put("versionName", "9.9.9")
                                .put("versionCode", 999)
                                .put("minSdk", 23)
                                .put("size", 1024)
                                .put("sha256", new String(new char[64]).replace('\0', 'a'))
                                .put("url", UpdatePolicy.downloads("9.9.9", false)[1])
                                .put("prerelease", false)
                                .put("notes", notes.toString()),
                        "stable",
                        false);
        UpdateManager updates = UpdateManager.get(a);
        UpdateManager.Release original = updates.available;
        try {
            runOnMainSync(
                    () -> {
                        updates.available = sample;
                        a.open(new MainActivity.Screen(() -> new UpdateScreen(a).show()), true);
                    });
            await(
                    () ->
                            tag("update-view-all-notes") != null
                                    && tag("update-view-all-notes").isShown());
            check(
                    "update_page_shows_compact_preview",
                    ui(
                            () ->
                                    !((TextView) tag("update-notes"))
                                            .getText()
                                            .toString()
                                            .contains("第64条")));
            click("update-view-all-notes");
            await(
                    () ->
                            a.appDialog != null
                                    && a.appDialog.getWindow().getDecorView().hasWindowFocus()
                                    && a.appDialog
                                                    .getWindow()
                                                    .getDecorView()
                                                    .findViewWithTag("update-full-notes")
                                            != null);
            TextView body =
                    a.appDialog.getWindow().getDecorView().findViewWithTag("update-full-notes");
            FrameLayout clip =
                    a.appDialog.getWindow().getDecorView().findViewWithTag("scroll-viewport-clip");
            TvScrollView scroll = (TvScrollView) clip.getChildAt(0);
            await(() -> body.hasFocus() && scroll.limit() > scroll.getHeight() * 2);
            check(
                    "full_update_notes_include_last_item",
                    ui(() -> scroll.readingMode && body.getText().toString().contains("第64条")));
            int readingStep =
                    TvReadingScrollPolicy.step(
                            scroll.getHeight() - a.dp(24), body.getLineHeight(), a.dp(48));
            int startY = scroll.getScrollY();
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            await(() -> scroll.motion == null);
            check(
                    "long_update_down_scrolls_one_reading_page",
                    ui(
                            () ->
                                    body.hasFocus()
                                            && scroll.getScrollY() > startY
                                            && scroll.getScrollY() - startY <= readingStep
                                            && scroll.getScrollY() < scroll.limit()));
            check(
                    "held_remote_does_not_queue_large_reading_jump",
                    ui(
                            () -> {
                                int before = scroll.getScrollY();
                                long now = SystemClock.uptimeMillis();
                                for (int n = 0; n < 12; n++) {
                                    a.appDialog.dispatchKeyEvent(
                                            new KeyEvent(
                                                    now,
                                                    now + n * 5,
                                                    KeyEvent.ACTION_DOWN,
                                                    KeyEvent.KEYCODE_DPAD_DOWN,
                                                    n));
                                }
                                a.appDialog.dispatchKeyEvent(
                                        new KeyEvent(
                                                now,
                                                now + 60,
                                                KeyEvent.ACTION_UP,
                                                KeyEvent.KEYCODE_DPAD_DOWN,
                                                0));
                                return scroll.goal > before && scroll.goal <= before + readingStep;
                            }));
            await(() -> scroll.motion == null);
            int beforeUp = scroll.getScrollY();
            key(KeyEvent.KEYCODE_DPAD_UP);
            await(() -> scroll.motion == null);
            check(
                    "reading_up_reverses_by_one_reading_page",
                    ui(
                            () ->
                                    body.hasFocus()
                                            && scroll.getScrollY() < beforeUp
                                            && beforeUp - scroll.getScrollY() <= readingStep));
            frame("long-update-reading");
            int maxSteps = scroll.limit() / Math.max(1, readingStep) + 2;
            for (int n = 0; n < maxSteps && ui(() -> scroll.getScrollY() < scroll.limit()); n++) {
                key(KeyEvent.KEYCODE_DPAD_DOWN);
                await(() -> scroll.motion == null);
            }
            check(
                    "reading_reaches_bottom_with_body_focused",
                    ui(() -> body.hasFocus() && scroll.getScrollY() == scroll.limit()));
            key(KeyEvent.KEYCODE_DPAD_DOWN);
            check(
                    "reading_reaches_close_action_at_bottom",
                    ui(
                            () ->
                                    a.appDialog
                                            .getWindow()
                                            .getDecorView()
                                            .findViewWithTag("dialog-action:-1")
                                            .hasFocus()));
            key(KeyEvent.KEYCODE_BACK);
            await(() -> a.appDialog == null && tag("update-view-all-notes").hasFocus());
        } finally {
            runOnMainSync(
                    () -> {
                        if (a.appDialog != null) a.appDialog.dismiss();
                        updates.available = original;
                    });
        }
        runOnMainSync(() -> a.open(new MainActivity.Screen(a::home), false));
        await(() -> tag("home-video:11") != null);
        check(
                "home_keeps_its_browsing_scroll_policy",
                ui(() -> !((TvScrollView) a.scroll).readingMode));
    }

    private boolean topBarFits() {
        View brand = tag("home-brand");
        View bar = tag("home-dock");
        if (bar == null || brand == null || bar.getWidth() == 0) return false;
        Rect railBounds = new Rect(), brandBounds = new Rect();
        if (!bar.getGlobalVisibleRect(railBounds) || !brand.getGlobalVisibleRect(brandBounds))
            return false;
        return bar.getParent() == a.root
                && brand.getParent() == a.root
                && railBounds.left >= brandBounds.right
                && Math.abs(railBounds.centerY() - brandBounds.centerY()) <= a.dp(4)
                && railBounds.right <= a.root.getWidth()
                && railBounds.width() > railBounds.height();
    }

    private void chooseDockPosition(int choice) throws Exception {
        runOnMainSync(
                () ->
                        a.open(
                                new MainActivity.Screen(() -> new SettingsScreen(a).appearance()),
                                true));
        await(() -> tag("setting-" + Prefs.TV_DOCK_POSITION) != null);
        click("setting-" + Prefs.TV_DOCK_POSITION);
        String option = "dialog-option:" + choice;
        await(
                () ->
                        a.appDialog != null
                                && a.appDialog.getWindow().getDecorView().findViewWithTag(option)
                                        != null);
        runOnMainSync(
                () ->
                        a.appDialog
                                .getWindow()
                                .getDecorView()
                                .findViewWithTag(option)
                                .performClick());
        await(() -> a.useLeftDock() == (choice == 1) && a.appDialog == null);
        runOnMainSync(a::onBackPressed);
        await(
                () ->
                        a.homeDock != null
                                && a.homeDock.tvLeft == (choice == 1)
                                && tag("home-dock").getWidth() > 0);
    }

    void glassNavigation() throws Exception {
        runOnMainSync(
                () -> {
                    a.prefs
                            .edit()
                            .putInt(Prefs.TV_NAVIGATION_MODE, 0)
                            .putInt(Prefs.NAV_SCALE_PERCENT, 100)
                            .putString(Prefs.WATCH_HISTORY, "[]")
                            .apply();
                    a.reduced = false;
                    a.open(new MainActivity.Screen(a::home), false);
                });
        await(
                () ->
                        tag("home-tab:1") != null
                                && a.homeDock != null
                                && a.homeDock.tvTopLabeled
                                && a.current.retainedHome.filters.selection.positioned);
        runOnMainSync(() -> tag("home-tab:1").requestFocus());
        await(
                () ->
                        a.current.homeState.category.equals("c1")
                                && a.current.retainedHome.filters.selection.target
                                        == tag("home-tab:1"));
        runOnMainSync(
                () -> {
                    tag("home-tab:2").requestFocus();
                    tag("home-tab:0").requestFocus();
                });
        await(
                () ->
                        a.current.homeState.category.isEmpty()
                                && a.current.retainedHome.filters.selection.target
                                        == tag("home-tab:0")
                                && a.current.retainedHome.filters.selection.animator == null);
        check(
                "category_lens_settles_on_selected_tab",
                ui(
                        () -> {
                            GlassSelection glass = a.current.retainedHome.filters.selection;
                            return glass.positioned
                                    && Math.abs(
                                                    glass.left.value
                                                            - tag("home-tab:0").getLeft()
                                                            - a.dp(1))
                                            < 1.1f;
                        }));
        runOnMainSync(() -> tag("nav-home").requestFocus());
        await(this::topBarFits);
        check(
                "top_dock_shows_brand_and_label",
                ui(
                        () -> {
                            View home = tag("nav-home");
                            return home.hasFocus()
                                    && home.getContentDescription().equals("首页")
                                    && ((ViewGroup) home).getChildAt(1) instanceof TextView
                                    && ((TextView) ((ViewGroup) home).getChildAt(1))
                                            .getText()
                                            .equals("首页");
                        }));
        key(KeyEvent.KEYCODE_DPAD_RIGHT);
        check("top_right_moves_to_sources", ui(() -> tag("nav-sources").hasFocus()));
        key(KeyEvent.KEYCODE_DPAD_RIGHT);
        check("top_right_moves_to_search", ui(() -> tag("nav-search").hasFocus()));
        key(KeyEvent.KEYCODE_DPAD_LEFT);
        check("top_left_moves_to_sources", ui(() -> tag("nav-sources").hasFocus()));
        key(KeyEvent.KEYCODE_DPAD_DOWN);
        check(
                "top_down_returns_to_content",
                ui(
                        () ->
                                a.getCurrentFocus() != null
                                        && a.current.retainedHome != null
                                        && !a.homeDock.contains(a.getCurrentFocus())));
        frame("glass-top-dock");
        runOnMainSync(() -> tag("nav-accounts").requestFocus());
        click("nav-accounts");
        await(() -> a.accountDialog != null && a.accountDialog.isShowing());
        check(
                "top_account_panel_fits_screen",
                ui(
                        () -> {
                            View panel =
                                    a.accountDialog
                                            .getWindow()
                                            .getDecorView()
                                            .findViewWithTag("account-panel");
                            if (panel == null || panel.getWidth() == 0) return false;
                            int[] point = new int[2];
                            panel.getLocationOnScreen(point);
                            return point[0] >= 0
                                    && point[0] + panel.getWidth() <= a.windowWidth()
                                    && point[1] >= 0
                                    && point[1] + panel.getHeight() <= a.windowHeight();
                        }));
        runOnMainSync(() -> a.accountDialog.dismiss());
        await(() -> tag("nav-accounts").hasFocus());

        runOnMainSync(
                () -> {
                    a.prefs.edit().putInt(Prefs.NAV_SCALE_PERCENT, 140).apply();
                    a.refresh();
                });
        await(() -> a.homeDock != null && a.homeDock.navScale > 1.3f && topBarFits());
        check("large_top_dock_brand_and_items_remain_visible", ui(this::topBarFits));
        frame("glass-top-large");

        chooseDockPosition(1);
        check(
                "left_position_setting_persisted",
                ui(
                        () ->
                                a.useLeftDock()
                                        && !a.homeDock.horizontal
                                        && tag("home-dock").getLeft() < a.root.getWidth() / 4));
        runOnMainSync(() -> tag("nav-home").requestFocus());
        await(() -> a.homeDock.expanded && tag("nav-home").hasFocus());
        key(KeyEvent.KEYCODE_DPAD_DOWN);
        check("left_dock_down_moves_to_sources", ui(() -> tag("nav-sources").hasFocus()));
        key(KeyEvent.KEYCODE_DPAD_RIGHT);
        await(
                () ->
                        !a.homeDock.expanded
                                && a.getCurrentFocus() != null
                                && !a.homeDock.contains(a.getCurrentFocus()));
        frame("glass-left-dock");
        chooseDockPosition(0);
        check(
                "top_dock_can_be_restored",
                ui(() -> a.homeDock.tvTopLabeled && a.homeDock.horizontal));

        runOnMainSync(
                () -> {
                    a.reduced = true;
                    tag("home-tab:1").requestFocus();
                });
        await(() -> a.current.homeState.category.equals("c1"));
        check(
                "reduced_motion_category_lens_settles",
                ui(
                        () -> {
                            GlassSelection glass = a.current.retainedHome.filters.selection;
                            return glass.target == tag("home-tab:1")
                                    && glass.animator == null
                                    && glass.left.value == glass.left.target;
                        }));
        runOnMainSync(
                () -> {
                    a.reduced = false;
                    a.prefs.edit().putInt(Prefs.NAV_SCALE_PERCENT, 100).apply();
                    a.refresh();
                });
        await(() -> a.homeDock != null && a.homeDock.tvTopLabeled);
    }
}
