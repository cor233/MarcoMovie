package com.pilipala.marcomovie;

import android.app.*;
import android.content.*;
import android.os.*;
import android.view.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import org.json.*;

/** Detail latency and lifecycle checks. Fixtures never alter user sources or history. */
public final class DetailProbe extends Instrumentation {
    MainActivity a;
    Bundle args;
    String previewRun;
    final CountDownLatch launched = new CountDownLatch(1);
    final JSONObject report = new JSONObject();
    private Class<?> media3PlayerType;

    @Override
    public void onCreate(Bundle b) {
        super.onCreate(b);
        args = b;
        if (b != null && b.getString("episodePreviewDemo") != null)
            previewRun = "tv_preview_test_" + SystemClock.elapsedRealtime();
        start();
    }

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
                                if (previewRun != null)
                                    return super.getSharedPreferences(
                                            previewRun + "_" + name, mode);
                                if ("true".equals(args.getString("pluginFinish"))) {
                                    return super.getSharedPreferences(
                                            "detail_finish_probe_" + name, mode);
                                }
                                return super.getSharedPreferences(
                                        name.equals("movie") ? "detail_layout_bootstrap" : name,
                                        mode);
                            }

                            public java.io.File getFilesDir() {
                                java.io.File file =
                                        new java.io.File(
                                                getCacheDir(),
                                                previewRun == null
                                                        ? "detail-layout-empty"
                                                        : previewRun);
                                file.mkdirs();
                                return file;
                            }

                            public java.io.File getCacheDir() {
                                if (!"true".equals(args.getString("pluginFinish")))
                                    return super.getCacheDir();
                                java.io.File file =
                                        new java.io.File(
                                                super.getCacheDir(), "detail-finish-probe");
                                file.mkdirs();
                                return file;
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

    void await(Callable<Boolean> fn) throws Exception {
        long until = SystemClock.elapsedRealtime() + 15000;
        while (SystemClock.elapsedRealtime() < until) {
            if (ui(fn)) return;
            SystemClock.sleep(10);
        }
        throw new AssertionError("wait timeout");
    }

    void check(String key, boolean value) throws Exception {
        report.put(key, value);
        if (!value) throw new AssertionError(key);
    }

    View tag(String key) {
        return a.root.findViewWithTag(key);
    }

    long enter(Cms.Site site, Cms.Video video) throws Exception {
        long start = SystemClock.elapsedRealtime();
        runOnMainSync(() -> a.open(new MainActivity.Screen(() -> a.detail(site, video)), true));
        await(() -> tag("detail-play") != null);
        return SystemClock.elapsedRealtime() - start;
    }

    String response(String id) throws Exception {
        StringBuilder episodes = new StringBuilder();
        for (int i = 0; i < 200; i++) {
            if (i > 0) episodes.append('#');
            episodes.append(i == 0 ? "这是一个很长的完整剧集标题，需要在聚焦时展示全部文字而不省略 — 第 " : "第 ")
                    .append(i + 1)
                    .append(" 集$https://fixture.test/")
                    .append(i)
                    .append(".mp4");
        }
        return new JSONObject()
                .put(
                        "list",
                        new JSONArray()
                                .put(
                                        new JSONObject()
                                                .put("vod_id", id)
                                                .put("vod_name", "选集响应样本")
                                                .put("vod_play_from", "样本线路$$$备用线路")
                                                .put(
                                                        "vod_play_url",
                                                        episodes.toString()
                                                                + "$$$"
                                                                + episodes.toString())))
                .toString();
    }

    void cancelledEpisodeChange(Cms.Site site, Cms.Line line, Cms.Episode episode)
            throws Exception {
        Cms.Video complete = Cms.listing(response("sample")).videos.get(0);
        runOnMainSync(() -> a.changeEpisode(site, complete, line, episode, 0));
        check(
                "episode_change_renders_details_before_resolution",
                ui(
                        () ->
                                !a.current.player
                                        && a.player == null
                                        && tag("detail-cover") != null
                                        && tag("playback-loading") != null
                                        && tag("detail-play") != null));
        runOnMainSync(() -> a.onBackPressed());
        check(
                "episode_change_cancel_returns_to_operable_details",
                ui(
                        () ->
                                !a.current.player
                                        && tag("playback-loading") == null
                                        && tag("detail-play") != null));
        SystemClock.sleep(1400);
        check(
                "cancelled_episode_change_cannot_restore_old_player",
                ui(() -> a.player == null && !a.current.player && tag("detail-cover") != null));
    }

    void failedSourceFinish() throws Exception {
        Cms.Site site = new Cms.Site();
        site.key = "detail-finish-fixture";
        site.name = "失效资源测试";
        site.type = 1;
        site.api = "https://fixture.invalid/api";
        Cms.Video video = new Cms.Video();
        video.id = "expired";
        video.title = "失效资源测试";
        CountDownLatch releaseSource = new CountDownLatch(1);
        String failure = "此资源已失效";
        AtomicInteger calls = new AtomicInteger();
        SourceEngine source =
                new SourceEngine() {
                    public String home() {
                        return "{}";
                    }

                    public String category(String id, int page) {
                        return "{}";
                    }

                    public String search(String query, int page) {
                        return "{}";
                    }

                    public boolean requiresExternalRuntime() {
                        return false;
                    }

                    public String detail(String id) throws Exception {
                        calls.incrementAndGet();
                        if (!releaseSource.await(15, TimeUnit.SECONDS))
                            throw new AssertionError("fixture timeout");
                        a.finish();
                        a.ui.post(a::finishAffinity);
                        a.ui.post(a::finishAndRemoveTask);
                        throw new CspEngine.EngineException(failure, null);
                    }
                };
        MainActivity.Screen home = a.current;
        runOnMainSync(
                () -> {
                    a.config = new Cms.Config();
                    a.engines.put(site.key, source);
                });
        try {
            enter(site, video);
            MainActivity.Screen detail = a.current;
            int generation = a.generation;
            releaseSource.countDown();
            await(
                    () -> {
                        View status = tag("detail-loading");
                        return status instanceof android.widget.TextView
                                && failure.contentEquals(
                                        ((android.widget.TextView) status).getText());
                    });
            check(
                    "expired_source_keeps_detail_and_back_stack",
                    ui(
                            () ->
                                    calls.get() == 1
                                            && !a.isFinishing()
                                            && a.current == detail
                                            && a.generation == generation
                                            && a.back.peek() == home
                                            && tag("detail-play") != null));
            sendKeyDownUpSync(KeyEvent.KEYCODE_BACK);
            await(() -> a.current == home);
            check(
                    "user_back_returns_to_original_home",
                    ui(() -> a.current.home && tag("detail-play") == null));
        } finally {
            releaseSource.countDown();
            runOnMainSync(() -> a.engines.remove(site.key));
        }
    }

    // Used only by the focused episode-card probe. Capture the actual app hierarchy in root
    // coordinates.
    private android.graphics.Bitmap previewViewBitmap() {
        java.util.concurrent.FutureTask<android.graphics.Bitmap> shot =
                new java.util.concurrent.FutureTask<>(
                        () -> {
                            android.view.View root = a == null ? null : a.root;
                            if (root == null
                                    || !root.isShown()
                                    || root.getWidth() < 1
                                    || root.getHeight() < 1) return null;
                            android.graphics.Bitmap result =
                                    android.graphics.Bitmap.createBitmap(
                                            root.getWidth(),
                                            root.getHeight(),
                                            android.graphics.Bitmap.Config.ARGB_8888);
                            android.graphics.Canvas canvas = new android.graphics.Canvas(result);
                            root.draw(canvas);

                            return result;
                        });
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) shot.run();
        else runOnMainSync(shot);
        try {
            return shot.get();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("Interrupted while capturing the episode card", e);
        } catch (java.util.concurrent.ExecutionException e) {
            throw new IllegalStateException("Could not capture the episode card", e.getCause());
        }
    }

    private void previewCapture(String name) throws Exception {
        String capture = args.getString("capture");
        if ("none".equals(capture)
                || "record".equals(capture)
                || (capture != null
                        && capture.startsWith("only-")
                        && !capture.substring(5).equals(name))) return;
        android.graphics.Bitmap image =
                "view".equals(capture) ? previewViewBitmap() : getUiAutomation().takeScreenshot();
        if (image == null) throw new AssertionError("No screenshot for " + name);
        java.io.File dir =
                new java.io.File(getTargetContext().getExternalFilesDir(null), "preview-evidence");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new java.io.IOException(dir.toString());
        try (java.io.OutputStream output =
                new java.io.FileOutputStream(new java.io.File(dir, name + ".png"))) {
            image.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, output);
        } finally {
            image.recycle();
        }
    }

    private String previewText(String tag) {
        View focused = a.getCurrentFocus();
        return cardText(focused, tag);
    }

    private String cardText(View card, String tag) {
        View view = card == null ? null : card.findViewWithTag(tag);
        return view instanceof android.widget.TextView
                ? ((android.widget.TextView) view).getText().toString()
                : "";
    }

    private void previewWait(String what, Callable<Boolean> ready) throws Exception {
        long deadline = SystemClock.uptimeMillis() + 45000;
        while (SystemClock.uptimeMillis() < deadline) {
            if (ui(ready)) return;
            SystemClock.sleep(100);
        }
        ui(
                () -> {
                    View focused = a.getCurrentFocus();
                    report.put(
                            "focused_view",
                            focused == null ? "none" : String.valueOf(focused.getTag()));
                    report.put("window_focus", a.hasWindowFocus());
                    report.put("reduced_motion", a.reduced);
                    report.put("focused_still_present", stillBitmap(focused) != null);
                    report.put("prepared", a.prepared);
                    report.put("playing", a.playing);
                    report.put(
                            "position",
                            a.prepared && a.player != null ? a.player.getCurrentPosition() : -1);
                    return true;
                });
        previewCapture("failed");
        throw new AssertionError("Timed out: " + what);
    }

    private int previewInt(Callable<Integer> read) throws Exception {
        java.util.concurrent.FutureTask<Integer> task = new java.util.concurrent.FutureTask<>(read);
        runOnMainSync(task);
        return task.get();
    }

    private void previewKey(int action, int code, long down) {
        runOnMainSync(
                () ->
                        a.dispatchKeyEvent(
                                new KeyEvent(down, SystemClock.uptimeMillis(), action, code, 0)));
    }

    private void timelineTouch(int action, float fraction, long down) {
        runOnMainSync(
                () -> {
                    android.widget.SeekBar bar = a.playbackControls.timeline;
                    MotionEvent e =
                            MotionEvent.obtain(
                                    down,
                                    SystemClock.uptimeMillis(),
                                    action,
                                    bar.getPaddingLeft()
                                            + fraction
                                                    * (bar.getWidth()
                                                            - bar.getPaddingLeft()
                                                            - bar.getPaddingRight()),
                                    bar.getHeight() / 2f,
                                    0);
                    try {
                        bar.dispatchTouchEvent(e);
                    } finally {
                        e.recycle();
                    }
                });
    }

    private void storyboardPreview(String base) throws Exception {
        runOnMainSync(() -> tag("episode:观测站:2").performClick());
        previewWait(
                "HLS playback ready",
                () ->
                        a.prepared
                                && a.player != null
                                && a.playing
                                && a.player.isPlaying()
                                && a.player.getDuration() > 50000);
        long pause = SystemClock.uptimeMillis();
        previewKey(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE, pause);
        previewKey(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE, pause);
        runOnMainSync(() -> a.showControls(true));
        previewWait(
                "visible timeline",
                () -> !a.playing && a.playbackControls.timeline.getWidth() > 100);
        int original = previewInt(() -> a.player.getCurrentPosition());
        android.graphics.Bitmap reference;
        try (java.io.InputStream stream =
                new java.net.URL(base + "/ridge-sprite.jpg").openStream()) {
            reference = android.graphics.BitmapFactory.decodeStream(stream);
        }
        if (reference == null) throw new AssertionError("fixture storyboard unavailable");
        long down = SystemClock.uptimeMillis();
        timelineTouch(MotionEvent.ACTION_DOWN, .20f, down);
        float[] positions =
                "record".equals(args.getString("capture"))
                        ? new float[] {.02f, .12f, .24f, .38f, .52f, .63f, .73f, .86f, .98f}
                        : new float[] {.02f, .24f, .73f, .98f};
        for (float fraction : positions) {
            timelineTouch(MotionEvent.ACTION_MOVE, fraction, down);
            previewWait(
                    "VTT tile at " + fraction,
                    () -> {
                        View panel = tag("tv-seek-frame-preview");
                        if (!(panel instanceof android.view.ViewGroup) || !panel.isShown())
                            return false;
                        android.widget.ImageView image =
                                (android.widget.ImageView)
                                        ((android.view.ViewGroup) panel).getChildAt(0);
                        if (!(image.getDrawable()
                                instanceof android.graphics.drawable.BitmapDrawable)) return false;
                        android.graphics.Bitmap actual =
                                ((android.graphics.drawable.BitmapDrawable) image.getDrawable())
                                        .getBitmap();
                        int cell = a.playbackControls.timeline.getProgress() / 5000;
                        int diff = 0;
                        for (int row = 1; row <= 5; row++)
                            for (int col = 1; col <= 8; col++) {
                                int px =
                                        actual.getPixel(
                                                col * actual.getWidth() / 9,
                                                row * actual.getHeight() / 6);
                                int ref =
                                        reference.getPixel(
                                                (cell % 5) * 160 + col * 160 / 9,
                                                (cell / 5) * 90 + row * 90 / 6);
                                diff +=
                                        Math.abs(
                                                android.graphics.Color.red(px)
                                                        - android.graphics.Color.red(ref));
                                diff +=
                                        Math.abs(
                                                android.graphics.Color.green(px)
                                                        - android.graphics.Color.green(ref));
                                diff +=
                                        Math.abs(
                                                android.graphics.Color.blue(px)
                                                        - android.graphics.Color.blue(ref));
                            }
                        return diff < 120 * 5;
                    });
            report.put(
                    "matched_vtt_at_" + (int) (fraction * 100),
                    previewInt(() -> a.playbackControls.timeline.getProgress()));
            previewWait(
                    "thumbnail above the live seek node at " + fraction,
                    () -> anchoredPreview("touch_" + Math.round(fraction * 100)));
            if (!"none".equals(args.getString("capture"))) {
                // The ImageView owns the tile before Android's display compositor presents it.
                // Keep the finger down while the actual display catches up to that bitmap.
                View[] panel = new View[1];
                CountDownLatch drawn = new CountDownLatch(1);
                runOnMainSync(
                        () -> {
                            panel[0] = tag("tv-seek-frame-preview");
                            panel[0].postOnAnimation(
                                    () -> panel[0].postOnAnimation(drawn::countDown));
                        });
                if (!drawn.await(6, TimeUnit.SECONDS))
                    throw new AssertionError("preview display did not draw");
                SystemClock.sleep(1000);
            }
            previewCapture("vtt-" + (int) (fraction * 100));
        }
        timelineTouch(MotionEvent.ACTION_CANCEL, .73f, down);
        previewWait(
                "VTT cancel leaves paused position",
                () ->
                        Math.abs(a.player.getCurrentPosition() - original) < 1100
                                && !tag("tv-seek-frame-preview").isShown());
        reference.recycle();
        report.put("passed", true);
    }

    private boolean anchoredPreview(String sample) throws Exception {
        View panel = tag("tv-seek-frame-preview");
        android.widget.SeekBar rail = a.playbackControls.timeline;
        View compact = tag("tv-seek-preview-rail");
        if (compact instanceof android.widget.SeekBar && compact.isShown())
            rail = (android.widget.SeekBar) compact;
        if (panel == null || !panel.isShown() || !rail.isShown() || rail.getThumb() == null)
            return false;
        android.graphics.Rect card = new android.graphics.Rect();
        android.graphics.Rect track = new android.graphics.Rect();
        android.graphics.Rect screen = new android.graphics.Rect();
        if (!panel.getGlobalVisibleRect(card)
                || !rail.getGlobalVisibleRect(track)
                || !a.root.getGlobalVisibleRect(screen)) return false;
        android.graphics.Rect thumb = rail.getThumb().getBounds();
        float x =
                track.left
                        + (rail.getPaddingLeft() - rail.getThumbOffset() + thumb.exactCenterX())
                                * track.width()
                                / rail.getWidth();
        float y =
                track.top
                        + (rail.getPaddingTop() + thumb.exactCenterY())
                                * track.height()
                                / rail.getHeight();
        float tolerance = 4f;
        boolean insideScreen =
                screen.contains(card)
                        && card.width() == panel.getWidth()
                        && card.height() == panel.getHeight();
        boolean above = card.bottom <= y + 1 && y - card.bottom <= a.dp(38);
        boolean coversThumb = x >= card.left - tolerance && x <= card.right + tolerance;
        boolean awayFromEdges =
                x > screen.left + card.width() / 2f + a.dp(38)
                        && x < screen.right - card.width() / 2f - a.dp(38);
        boolean aligned = !awayFromEdges || Math.abs(x - card.exactCenterX()) <= tolerance;
        View image = ((ViewGroup) panel).getChildAt(0);
        android.graphics.Rect imageBounds = new android.graphics.Rect();
        image.getGlobalVisibleRect(imageBounds);
        report.put(
                "anchor_" + sample,
                new JSONObject()
                        .put("node_x", Math.round(x))
                        .put("node_y", Math.round(y))
                        .put("rail", track.flattenToString())
                        .put("window", card.flattenToString())
                        .put("image", imageBounds.flattenToString()));
        return insideScreen && above && coversThumb && aligned;
    }

    private void episodePreviews(String base) throws Exception {
        if (!android.os.Build.FINGERPRINT.contains("generic")
                && !android.os.Build.MODEL.startsWith("sdk"))
            throw new AssertionError("Use a disposable emulator");
        boolean showcase = "showcase".equals(args.getString("previewCase"));
        boolean fallback = "still-fallback".equals(args.getString("previewCase"));
        String fixturePort = showcase ? "18766" : fallback ? "18767" : "18764";
        if (!("http://127.0.0.1:" + fixturePort).equals(base))
            throw new AssertionError("Expected the ADB reverse demo catalog");
        if ((showcase || fallback) && args.getString("capture") == null)
            args.putString("capture", "view");
        Cms.Config config =
                Cms.parseConfig(
                        Cms.fetch(base + "/config.json", java.util.Collections.emptyMap()),
                        base + "/config.json");
        Cms.Site site = config.sites.get(0);
        HttpT4Engine engine = new HttpT4Engine(site);
        Cms.Video show = Cms.listing(engine.detail("field-notes-1")).videos.get(0);
        check(
                "structured_episode_count",
                show.lines.size() == 1 && show.lines.get(0).episodes.size() == (showcase ? 7 : 4));
        boolean navigate = "navigate".equals(args.getString("previewCase"));
        if (navigate) {
            for (int n = 4; n <= 14; n++) {
                Cms.Episode ep = new Cms.Episode();
                ep.name = "第" + n + "集";
                ep.url = base + "/harbor.mp4?layout=" + n;
                ep.details =
                        new JSONObject()
                                .put("url", ep.url)
                                .put("episode_number", n)
                                .put("season_number", 1)
                                .put("title", "观测日志 " + n)
                                .put("overview", "布局验证样本 " + n);
                show.lines.get(0).episodes.add(ep);
            }
        }
        runOnMainSync(
                () -> {
                    if (a.startupIntro != null) a.startupIntro.cancel();
                    a.config = config;
                    a.formFactor = TvLayoutPolicy.FORM_TV;
                    a.engines.put(site.key, engine);
                    a.open(new MainActivity.Screen(() -> a.detail(site, show, show)), true);
                });
        previewWait(
                "production episode cards",
                () -> a.hasWindowFocus() && tag("episode:观测站:1") instanceof ViewGroup);
        // Let the initial detail focus restoration finish before emulating a viewer's first move.
        SystemClock.sleep(1400);
        if (fallback) {
            checkStillFallbacks(base);
            report.put("passed", true);
            return;
        }
        if (showcase) {
            showcaseGrid(show.lines.get(0));
            report.put("passed", true);
            return;
        }
        if (navigate) {
            checkGridNavigation();
            report.put("passed", true);
            return;
        }
        if ("storyboard".equals(args.getString("previewCase"))) {
            previewWait("HLS episode button", () -> tag("episode:观测站:2") != null);
            storyboardPreview(base);
            return;
        }
        if (!"progress".equals(args.getString("previewCase"))
                && !"long".equals(args.getString("previewCase"))
                && !"stationary".equals(args.getString("previewCase"))) checkFocusedEpisodes();
        if ("cards".equals(args.getString("previewCase"))) {
            playSelectedFullEpisode();
            report.put("passed", true);
            return;
        }
        checkRemotePreview();
    }

    private void checkFocusedEpisodes() throws Exception {
        View first = tag("episode:观测站:1");
        check(
                "individual_cards",
                ui(
                        () -> {
                            for (int idx = 0; idx < 4; idx++) {
                                View card = tag("episode:观测站:" + idx);
                                if (!(card instanceof ViewGroup)
                                        || !card.isFocusable()
                                        || !card.isClickable()
                                        || card.findViewWithTag("episode-preview-art") == null
                                        || card.findViewWithTag("episode-preview-summary") == null)
                                    return false;
                            }
                            return first.findViewWithTag("episode-preview-art")
                                    != tag("episode:观测站:2").findViewWithTag("episode-preview-art");
                        }));
        checkStaticCardFocus();
        for (int idx : new int[] {1, 2, 0, 3}) {
            final String label = "episode:观测站:" + idx;
            if (idx == 2) {
                sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_RIGHT);
                previewWait("right key focuses the next card", () -> tag(label).hasFocus());
            } else {
                previewWait(
                        "focus " + label, () -> tag(label) != null && tag(label).requestFocus());
            }
            String expected = idx == 1 ? "潮线上的灯塔" : idx == 2 ? "山脊观测站" : idx == 0 ? "末班渡船" : "特别篇";
            previewWait(
                    "episode " + expected,
                    () ->
                            (cardText(tag(label), "episode-card-number")
                                            + cardText(tag(label), "episode-preview-title"))
                                    .contains(expected));
            previewWait("card and focused row fit in the viewport", () -> fullyVisible(tag(label)));
            if (idx == 1 && "cards".equals(args.getString("previewCase"))) {
                previewWait(
                        "four distinct complete cards including the special",
                        () -> measureFirstRow("cards_four", null));
            }
            if (idx != 3) {
                final String phrase = idx == 1 ? "清晨" : idx == 2 ? "山脊" : "夜航灯";
                check(
                        "summary_" + idx,
                        ui(() -> cardText(tag(label), "episode-preview-summary").contains(phrase)));
                if (idx == 1) {
                    View neighbor = tag("episode:观测站:2");
                    previewWait(
                            "neighbor card shows its own still and synopsis",
                            () ->
                                    fullyVisible(neighbor)
                                            && cardText(neighbor, "episode-preview-summary")
                                                    .contains("山脊")
                                            && ((android.widget.ImageView)
                                                                    neighbor.findViewWithTag(
                                                                            "episode-preview-art"))
                                                            .getDrawable()
                                                    instanceof
                                                    android.graphics.drawable.BitmapDrawable);
                }
                previewWait("visible still for " + idx, () -> stillBitmap(tag(label)) != null);
            } else {
                check(
                        "missing_summary_fallback",
                        ui(() -> previewText("episode-preview-summary").contains("暂无")));
            }
            previewCapture("episode-" + idx);
        }
    }

    private android.graphics.Bitmap stillBitmap(View card) {
        if (card == null) return null;
        android.widget.ImageView image =
                (android.widget.ImageView) card.findViewWithTag("episode-preview-art");
        if (image == null
                || !image.isShown()
                || !(image.getDrawable() instanceof android.graphics.drawable.BitmapDrawable))
            return null;
        android.graphics.Bitmap bitmap =
                ((android.graphics.drawable.BitmapDrawable) image.getDrawable()).getBitmap();
        return bitmap == null || bitmap.isRecycled() ? null : bitmap;
    }

    /** Check even invisible video output, and any actual player owned by an episode cell. */
    private boolean hasCardPlayer(View view) throws Exception {
        if (view instanceof TextureView || view instanceof SurfaceView) return true;
        if (view instanceof TvEpisodeFocusCard) {
            if (media3PlayerType == null)
                media3PlayerType =
                        Class.forName("androidx.media3.common.Player", false, a.getClassLoader());
            for (java.lang.reflect.Field field : view.getClass().getDeclaredFields()) {
                Class<?> type = field.getType();
                if (media3PlayerType.isAssignableFrom(type)
                        || android.media.MediaPlayer.class.isAssignableFrom(type)
                        || MoviePlayer.class.isAssignableFrom(type)) {
                    field.setAccessible(true);
                    if (field.get(view) != null) return true;
                }
            }
        }
        if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++)
                if (hasCardPlayer(group.getChildAt(i))) return true;
        }
        return false;
    }

    private void assertHeldStill(
            String phase,
            View first,
            View second,
            android.graphics.Bitmap[] reference,
            View focused,
            long durationMs)
            throws Exception {
        long start = SystemClock.uptimeMillis();
        int samples = 0;
        do {
            boolean unchanged =
                    ui(
                            () -> {
                                android.graphics.Bitmap left = stillBitmap(first),
                                        right = stillBitmap(second);
                                View grid = tag("detail-tier3-grid");
                                return focused.hasFocus()
                                        && left != null
                                        && right != null
                                        && left.sameAs(reference[0])
                                        && right.sameAs(reference[1])
                                        && grid != null
                                        && !hasCardPlayer(grid)
                                        && a.player == null
                                        && !a.prepared;
                            });
            check(phase, unchanged);
            samples++;
            SystemClock.sleep(150);
        } while (SystemClock.uptimeMillis() - start < durationMs);
        report.put(phase + "_samples", samples);
        report.put(phase + "_elapsed_ms", SystemClock.uptimeMillis() - start);
    }

    private void checkStaticCardFocus() throws Exception {
        remoteEnterEpisodeGrid();
        View first = tag("episode:观测站:1"), second = tag("episode:观测站:2");
        previewWait(
                "two visible distinct stills before focusing the second card",
                () ->
                        first.hasFocus()
                                && !second.hasFocus()
                                && fullyVisible(first)
                                && fullyVisible(second)
                                && stillBitmap(first) != null
                                && stillBitmap(second) != null);
        final android.graphics.Bitmap[] reference = new android.graphics.Bitmap[2];
        runOnMainSync(
                () -> {
                    android.graphics.Bitmap left = stillBitmap(first), right = stillBitmap(second);
                    // sameAs compares the bitmap format too. The TV poster cache may use RGB_565.
                    reference[0] = left.copy(left.getConfig(), false);
                    reference[1] = right.copy(right.getConfig(), false);
                });
        try {
            check("neighbor_images_differ", !reference[0].sameAs(reference[1]));
            assertHeldStill("before_second_card_focus", first, second, reference, first, 900);
            previewCapture("static-before-focus");
            sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_RIGHT);
            previewWait("remote focuses second card", second::hasFocus);
            assertHeldStill("focused_card_remains_static", first, second, reference, second, 3600);
            previewCapture("static-held-focus");
            sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_LEFT);
            previewWait("remote leaves second card", first::hasFocus);
            assertHeldStill("after_second_card_blur", first, second, reference, first, 900);
            previewCapture("static-after-blur");
        } finally {
            for (android.graphics.Bitmap bitmap : reference) if (bitmap != null) bitmap.recycle();
        }
    }

    private android.graphics.Bitmap fixtureStill(String url) throws Exception {
        java.net.URLConnection connection = new java.net.URL(url).openConnection();
        connection.setConnectTimeout(4000);
        connection.setReadTimeout(8000);
        try (java.io.InputStream input = connection.getInputStream()) {
            android.graphics.Bitmap bitmap = android.graphics.BitmapFactory.decodeStream(input);
            if (bitmap == null) throw new AssertionError("Could not decode fixture still");
            return bitmap;
        }
    }

    /** Decode the test oracle from an independent local copy of the fixture video. */
    private android.graphics.Bitmap fixtureVideoFrame(String url) throws Exception {
        java.io.File copy = java.io.File.createTempFile("episode-oracle-", ".mp4", a.getCacheDir());
        android.media.MediaMetadataRetriever oracle = new android.media.MediaMetadataRetriever();
        try {
            java.net.URLConnection connection = new java.net.URL(url).openConnection();
            connection.setConnectTimeout(4000);
            connection.setReadTimeout(10000);
            try (java.io.InputStream input = connection.getInputStream();
                    java.io.OutputStream out = new java.io.FileOutputStream(copy)) {
                byte[] block = new byte[16384];
                int n;
                while ((n = input.read(block)) != -1) out.write(block, 0, n);
            }
            oracle.setDataSource(copy.getAbsolutePath());
            long duration =
                    Long.parseLong(
                            oracle.extractMetadata(
                                    android.media.MediaMetadataRetriever.METADATA_KEY_DURATION));
            android.graphics.Bitmap frame =
                    oracle.getFrameAtTime(
                            Math.min(45000, duration / 12) * 1000,
                            android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
            if (frame == null) throw new AssertionError("Could not decode reference video frame");
            return frame;
        } finally {
            oracle.release();
            copy.delete();
        }
    }

    private double rgbError(android.graphics.Bitmap actual, android.graphics.Bitmap reference) {
        if (actual == null) return Double.POSITIVE_INFINITY;
        int sum = 0;
        for (int y = 1; y <= 8; y++)
            for (int x = 1; x <= 16; x++) {
                int a = actual.getPixel(x * actual.getWidth() / 17, y * actual.getHeight() / 9);
                int b =
                        reference.getPixel(
                                x * reference.getWidth() / 17, y * reference.getHeight() / 9);
                sum +=
                        Math.abs(android.graphics.Color.red(a) - android.graphics.Color.red(b))
                                + Math.abs(
                                        android.graphics.Color.green(a)
                                                - android.graphics.Color.green(b))
                                + Math.abs(
                                        android.graphics.Color.blue(a)
                                                - android.graphics.Color.blue(b));
            }
        return sum / (8.0 * 16 * 3);
    }

    private void checkStillFallbacks(String base) throws Exception {
        remoteEnterEpisodeGrid();
        View[] cards = new View[4];
        for (int i = 0; i < cards.length; i++) cards[i] = tag("episode:观测站:" + i);
        // Release the app's bounded frame extractor before the independent test oracle opens a
        // decoder of its own on low-memory TVs and 32-bit emulators.
        previewWait(
                "direct episode artwork rendered before opening the oracle",
                () -> stillBitmap(cards[2]) != null);
        android.graphics.Bitmap[] expected = new android.graphics.Bitmap[3];
        try {
            expected[0] = fixtureStill(base + "/night.jpg");
            expected[1] = fixtureStill(base + "/harbor.jpg");
            expected[2] = fixtureVideoFrame(base + "/ridge.mp4");
            String[] keys = {
                "dedicated_still", "first_sequence_frame", "single_direct_video_frame"
            };
            for (int i = 0; i < 3; i++) {
                final int index = i;
                previewWait(
                        keys[i],
                        () -> {
                            android.graphics.Bitmap actual = stillBitmap(cards[index]);
                            if (actual == null) return false;
                            double error = rgbError(actual, expected[index]);
                            double other =
                                    Math.min(
                                            rgbError(actual, expected[(index + 1) % 3]),
                                            rgbError(actual, expected[(index + 2) % 3]));
                            report.put(
                                    keys[index],
                                    new JSONObject()
                                            .put("rgb_mae", error)
                                            .put("other_mae", other)
                                            .put("width", actual.getWidth())
                                            .put("height", actual.getHeight()));
                            return error <= (index == 2 ? 13 : 7) && error + 4 < other;
                        });
            }
            checkStaticCardFocus();
            check(
                    "unsupported_source_keeps_placeholder",
                    ui(
                            () -> {
                                View label = cards[3].findViewWithTag("episode-card-no-art");
                                return label != null
                                        && label.isShown()
                                        && stillBitmap(cards[3]) == null
                                        && !hasCardPlayer(tag("detail-tier3-grid"));
                            }));
            previewCapture("single-frame-fallbacks");
        } finally {
            for (android.graphics.Bitmap bitmap : expected) if (bitmap != null) bitmap.recycle();
        }
    }

    private void remoteEnterEpisodeGrid() throws Exception {
        JSONArray path = new JSONArray();
        for (int step = 0; step < 15; step++) {
            if (ui(
                    () ->
                            a.getCurrentFocus() != null
                                    && String.valueOf(a.getCurrentFocus().getTag())
                                            .startsWith("episode:"))) break;
            sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_DOWN);
            SystemClock.sleep(160);
            ui(
                    () -> {
                        View focused = a.getCurrentFocus();
                        path.put(focused == null ? "none" : String.valueOf(focused.getTag()));
                        return true;
                    });
        }
        report.put("remote_path_from_hero", path);
        check(
                "remote_can_enter_grid",
                ui(
                        () ->
                                a.getCurrentFocus() != null
                                        && String.valueOf(a.getCurrentFocus().getTag())
                                                .startsWith("episode:")));
    }

    private void checkGridNavigation() throws Exception {
        View first = tag("episode:观测站:1"), second = tag("episode:观测站:2");
        remoteEnterEpisodeGrid();
        previewWait("first episode focus", first::requestFocus);
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_RIGHT);
        previewWait("move right to second card", second::hasFocus);
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_DOWN);
        previewWait(
                "move down to another card row",
                () -> {
                    View selected = a.getCurrentFocus();
                    return selected != null
                            && String.valueOf(selected.getTag()).startsWith("episode:")
                            && selected.getParent() != second.getParent()
                            && fullyVisible(selected);
                });
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_UP);
        previewWait("move back to second card", second::hasFocus);
        report.put("remote_right_down_up", true);
        navigateShortLastRow();
    }

    private android.graphics.Rect bounds(View v) {
        android.graphics.Rect out = new android.graphics.Rect();
        if (v != null) v.getGlobalVisibleRect(out);
        return out;
    }

    private JSONObject textMetrics(View card, String tag) throws Exception {
        android.widget.TextView v = (android.widget.TextView) card.findViewWithTag(tag);
        android.text.Layout layout = v.getLayout();
        int lines = layout == null ? 0 : layout.getLineCount();
        int ellipsized = 0;
        for (int i = 0; i < lines; i++) ellipsized += layout.getEllipsisCount(i);
        return new JSONObject()
                .put("text", v.getText().toString())
                .put("bounds", bounds(v).flattenToString())
                .put("size_px", (double) v.getTextSize())
                .put(
                        "size_sp",
                        v.getTextSize()
                                / (double) a.getResources().getDisplayMetrics().scaledDensity)
                .put("rendered_lines", lines)
                .put("ellipsized_chars", ellipsized);
    }

    /** Sample the actual focus-frame drawable from its outside edge towards the card body. */
    private String frameStripe(View card) {
        int n = Math.min(card.getWidth(), a.dp(8));
        if (n < 1 || card.getBackground() == null) return "";
        android.graphics.Bitmap strip =
                android.graphics.Bitmap.createBitmap(
                        n, 1, android.graphics.Bitmap.Config.ARGB_8888);
        try {
            android.graphics.Canvas canvas = new android.graphics.Canvas(strip);
            canvas.translate(0, -card.getHeight() / 2);
            card.getBackground().draw(canvas);
            StringBuilder colors = new StringBuilder();
            for (int x = 0; x < n; x++) {
                if (x != 0) colors.append(",");
                colors.append(Integer.toHexString(strip.getPixel(x, 0)));
            }
            return colors.toString();
        } finally {
            strip.recycle();
        }
    }

    private String posterSignature(android.widget.ImageView art) {
        if (!(art.getDrawable() instanceof android.graphics.drawable.BitmapDrawable)) return "";
        android.graphics.Bitmap bitmap =
                ((android.graphics.drawable.BitmapDrawable) art.getDrawable()).getBitmap();
        if (bitmap == null || bitmap.isRecycled()) return "";
        long fingerprint = 1469598103934665603L;
        for (int y = 1; y <= 6; y++)
            for (int x = 1; x <= 10; x++) {
                fingerprint =
                        (fingerprint
                                        ^ bitmap.getPixel(
                                                x * bitmap.getWidth() / 11,
                                                y * bitmap.getHeight() / 7))
                                * 1099511628211L;
            }
        return Long.toHexString(fingerprint);
    }

    private boolean measureFirstRow(String id, Cms.Line showcase) throws Exception {
        android.util.DisplayMetrics dm = a.getResources().getDisplayMetrics();
        JSONObject sample =
                new JSONObject()
                        .put("density_dpi", dm.densityDpi)
                        .put("font_scale", (double) a.getResources().getConfiguration().fontScale)
                        .put("viewport", bounds(a.root).flattenToString());
        JSONArray cards = new JSONArray();
        report.put(id, sample.put("cards", cards)); // retain partial dimensions on a failure
        ViewGroup parent = null;
        android.graphics.Rect previous = null;
        java.util.Set<String> posters = new java.util.HashSet<>();
        boolean ready = true;
        for (int index : new int[] {1, 2, 0, 3}) {
            View card = tag("episode:观测站:" + index);
            if (!(card instanceof TvEpisodeFocusCard) || !(card.getParent() instanceof ViewGroup))
                return false;
            if (parent == null) parent = (ViewGroup) card.getParent();
            android.graphics.Rect rect = bounds(card);
            android.widget.ImageView art =
                    (android.widget.ImageView) card.findViewWithTag("episode-preview-art");
            android.graphics.Rect media = bounds((View) art.getParent());
            String poster = posterSignature(art), header = cardText(card, "episode-card-number");
            JSONObject number = textMetrics(card, "episode-card-number");
            JSONObject title = textMetrics(card, "episode-preview-title");
            JSONObject summary = textMetrics(card, "episode-preview-summary");
            cards.put(
                    new JSONObject()
                            .put("source_index", index)
                            .put("bounds", rect.flattenToString())
                            .put("width_dp", rect.width() / (double) dm.density)
                            .put("height_dp", rect.height() / (double) dm.density)
                            .put("image_bounds", media.flattenToString())
                            .put("poster_signature", poster)
                            .put("image_width_px", media.width())
                            .put("image_height_px", media.height())
                            .put("fully_visible", fullyVisible(card))
                            .put("has_focus", card.hasFocus())
                            .put("frame_argb_edge_inward", frameStripe(card))
                            .put("number", number)
                            .put("title", title)
                            .put("summary", summary));
            ready &=
                    parent == card.getParent()
                            && parent.getChildCount() == 4
                            && fullyVisible(card)
                            && card.getWidth() > 0
                            && card.isFocusable()
                            && card.isClickable()
                            && !header.isEmpty()
                            && number.getInt("rendered_lines") > 0
                            && summary.getInt("rendered_lines") > 0
                            && media.width() > 0
                            && media.height() > 0
                            && rect.contains(media);
            if (previous != null)
                ready &=
                        rect.left >= previous.right
                                && Math.abs(rect.top - previous.top) <= 1
                                && Math.abs(rect.bottom - previous.bottom) <= 1;
            if (showcase != null) {
                JSONObject details = showcase.episodes.get(index).details;
                ready &=
                        details != null
                                && !poster.isEmpty()
                                && posters.add(poster)
                                && !title.getString("text").isEmpty()
                                && title.getString("text").equals(details.optString("title"))
                                && !summary.getString("text").isEmpty()
                                && summary.getString("text").equals(details.optString("overview"));
            } else if (index != 3) {
                ready &= !poster.isEmpty() && posters.add(poster);
            } else {
                ready &= header.contains("特别篇") && summary.getString("text").contains("暂无");
            }
            previous = rect;
        }
        return ready;
    }

    private java.util.List<View> realCards(ViewGroup row) {
        java.util.List<View> cards = new java.util.ArrayList<>();
        for (int i = 0; i < row.getChildCount(); i++)
            if (row.getChildAt(i) instanceof TvEpisodeFocusCard) cards.add(row.getChildAt(i));
        return cards;
    }

    private void navigateShortLastRow() throws Exception {
        java.util.List<java.util.List<View>> rows = new java.util.ArrayList<>();
        View first = tag("episode:观测站:1");
        check(
                "four_column_partial_tail_fixture",
                ui(
                        () -> {
                            ViewGroup all = (ViewGroup) first.getParent().getParent();
                            for (int i = 0; i < all.getChildCount(); i++) {
                                if (!(all.getChildAt(i) instanceof ViewGroup)) continue;
                                java.util.List<View> row = realCards((ViewGroup) all.getChildAt(i));
                                if (!row.isEmpty()) rows.add(row);
                            }
                            if (rows.size() < 2) return false;
                            for (int i = 0; i < rows.size() - 1; i++)
                                if (rows.get(i).size() != 4) return false;
                            return rows.get(rows.size() - 1).size() == 3;
                        }));
        // Both callers just navigated to column two; every subsequent transition is a real key.
        check("second_column_has_focus", ui(() -> rows.get(0).get(1).hasFocus()));
        JSONArray steps = new JSONArray();
        report.put("physical_fourth_column_route", steps);
        for (int col = 2; col < 4; col++)
            verifyMove(KeyEvent.KEYCODE_DPAD_RIGHT, rows.get(0).get(col), 0, col, steps);
        for (int r = 1; r < rows.size(); r++) {
            int col = rows.get(r).size() - 1;
            verifyMove(KeyEvent.KEYCODE_DPAD_DOWN, rows.get(r).get(col), r, col, steps);
        }
        int prev = rows.size() - 2;
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_UP);
        previewWait(
                "up returns to the aligned column or the originating fourth column",
                () -> {
                    View actual = a.getCurrentFocus();
                    int col = rows.get(prev).indexOf(actual);
                    if (col < 2 || !fullyVisible(actual)) return false;
                    recordGridKey(KeyEvent.KEYCODE_DPAD_UP, actual, prev, col, steps);
                    return true;
                });
    }

    private void verifyMove(int key, View target, int row, int col, JSONArray path)
            throws Exception {
        sendKeyDownUpSync(key);
        previewWait(
                "remote moves to row " + (row + 1) + " column " + (col + 1),
                () -> target.hasFocus() && fullyVisible(target));
        ui(
                () -> {
                    recordGridKey(key, target, row, col, path);
                    return true;
                });
    }

    private void recordGridKey(int key, View target, int row, int col, JSONArray path)
            throws Exception {
        path.put(
                new JSONObject()
                        .put("key", KeyEvent.keyCodeToString(key))
                        .put("row", row + 1)
                        .put("column", col + 1)
                        .put("tag", String.valueOf(target.getTag()))
                        .put("label", cardText(target, "episode-card-number"))
                        .put("bounds", bounds(target).flattenToString()));
    }

    private void showcaseGrid(Cms.Line line) throws Exception {
        View first = tag("episode:观测站:1"), second = tag("episode:观测站:2");
        remoteEnterEpisodeGrid();
        previewWait("remote enters first episode", () -> first.hasFocus() && fullyVisible(first));
        previewWait(
                "four distinct loaded episode stills, titles and summaries",
                () -> measureFirstRow("showcase_first_focus", line));
        previewCapture("showcase-first");
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_RIGHT);
        previewWait(
                "right key moves the focus outline to the second episode",
                () ->
                        second.hasFocus()
                                && !first.hasFocus()
                                && measureFirstRow("showcase_second_focus", line));
        check(
                "frame_style_follows_focus",
                ui(
                        () -> {
                            JSONArray before =
                                    report.getJSONObject("showcase_first_focus")
                                            .getJSONArray("cards");
                            JSONArray after =
                                    report.getJSONObject("showcase_second_focus")
                                            .getJSONArray("cards");
                            String active =
                                    before.getJSONObject(0).getString("frame_argb_edge_inward");
                            String neutral =
                                    before.getJSONObject(1).getString("frame_argb_edge_inward");
                            return !active.isEmpty()
                                    && !active.equals(neutral)
                                    && active.equals(
                                            after.getJSONObject(1)
                                                    .getString("frame_argb_edge_inward"))
                                    && !active.equals(
                                            after.getJSONObject(0)
                                                    .getString("frame_argb_edge_inward"));
                        }));
        previewCapture("showcase-grid");
        navigateShortLastRow();
        previewCapture("showcase-two-rows");
    }

    private boolean fullyVisible(View target) {
        android.graphics.Rect visible = new android.graphics.Rect();
        return target != null
                && target.getGlobalVisibleRect(visible)
                && visible.height() >= target.getHeight() - 1
                && visible.width() >= target.getWidth() - 1;
    }

    private void playSelectedFullEpisode() throws Exception {
        previewWait("select episode 3", () -> tag("episode:观测站:0").requestFocus());
        Cms.Episode selected = ((TvEpisodeFocusCard) tag("episode:观测站:0")).boundEpisode();
        sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_CENTER);
        previewWait(
                "playing full episode",
                () ->
                        a.prepared
                                && a.player != null
                                && a.playing
                                && a.player.isPlaying()
                                && a.player.getDuration() > 50000);
        check(
                "center_plays_selected_episode",
                ui(
                        () ->
                                a.current != null
                                        && a.current.player
                                        && a.activeEpisode != null
                                        && selected.name.equals(a.activeEpisode.name)
                                        && selected.url.equals(a.activeEpisode.url)));
    }

    private void checkRemotePreview() throws Exception {
        playSelectedFullEpisode();
        long pause = SystemClock.uptimeMillis();
        previewKey(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE, pause);
        previewKey(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE, pause);
        previewWait("paused", () -> !a.playing);
        if ("stationary".equals(args.getString("previewCase"))) {
            runOnMainSync(() -> a.showControls(true));
            previewWait(
                    "visible direct-file timeline",
                    () -> a.playbackControls.timeline.getWidth() > 100);
            long down = SystemClock.uptimeMillis();
            int start = previewInt(() -> a.player.getCurrentPosition());
            timelineTouch(MotionEvent.ACTION_DOWN, .14f, down);
            timelineTouch(MotionEvent.ACTION_MOVE, .16f, down);
            previewWait(
                    "direct file frame at fixed target", () -> displayedPreviewBitmap() != null);
            report.put(
                    "stationary_target_ms",
                    previewInt(() -> a.playbackControls.timeline.getProgress()));
            timelineTouch(MotionEvent.ACTION_CANCEL, .16f, down);
            check(
                    "canceled_kept_position",
                    ui(() -> Math.abs(a.player.getCurrentPosition() - start) < 1100));
            report.put("passed", true);
            return;
        }
        runOnMainSync(() -> a.showControls(false));
        int original = previewInt(() -> a.player.getCurrentPosition());
        long down = SystemClock.uptimeMillis();
        previewKey(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT, down);
        previewWait(
                "actual frame",
                () ->
                        tag("tv-seek-frame-preview") != null
                                && tag("tv-seek-frame-preview").isShown());
        int target = previewInt(() -> a.seekGesture.target);
        if ("long".equals(args.getString("previewCase"))) {
            int duration = previewInt(() -> a.player.getDuration());
            report.put("first_in_motion_target_ms", target);
            android.graphics.Bitmap[] first = new android.graphics.Bitmap[1];
            runOnMainSync(() -> first[0] = displayedPreviewBitmap());
            check(
                    "frame_before_end_of_long_episode",
                    duration >= 600000 && target < duration * .8f);
            previewWait(
                    "second image while remote is still advancing",
                    () -> {
                        android.graphics.Bitmap next = displayedPreviewBitmap();
                        return a.seekGesture.active
                                && a.seekGesture.target > target
                                && a.seekGesture.target < duration - 1000
                                && next != null
                                && next != first[0];
                    });
            report.put("second_in_motion_target_ms", previewInt(() -> a.seekGesture.target));
        }
        if (!"long".equals(args.getString("previewCase")))
            previewWait(
                    "remote thumbnail above its visible track", () -> anchoredPreview("remote"));
        int originalDuring = previewInt(() -> a.player.getCurrentPosition());
        check("main_position_during_preview", Math.abs(originalDuring - original) < 1100);
        report.put("seek_target_ms", target);
        report.put("main_position_ms", originalDuring);
        previewCapture("seek");
        previewKey(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DPAD_RIGHT, down);
        previewWait(
                "single committed seek",
                () ->
                        !a.seekGesture.active
                                && a.player.getCurrentPosition() > original + 1000
                                && (tag("tv-seek-frame-preview") == null
                                        || !tag("tv-seek-frame-preview").isShown()));
        report.put("position_after_release", previewInt(() -> a.player.getCurrentPosition()));
        int committed = previewInt(() -> a.player.getCurrentPosition());
        long retry = SystemClock.uptimeMillis();
        previewKey(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_REWIND, retry);
        previewWait("second scrub", () -> a.seekGesture.active);
        runOnMainSync(
                () ->
                        a.dispatchKeyEvent(
                                new KeyEvent(
                                        retry,
                                        SystemClock.uptimeMillis(),
                                        KeyEvent.ACTION_UP,
                                        KeyEvent.KEYCODE_MEDIA_REWIND,
                                        0,
                                        0,
                                        -1,
                                        0,
                                        KeyEvent.FLAG_CANCELED)));
        previewWait(
                "canceled without seek",
                () ->
                        !a.seekGesture.active
                                && Math.abs(a.player.getCurrentPosition() - committed) < 1100);
        report.put("canceled_kept_position", true);
        report.put("passed", true);
    }

    private android.graphics.Bitmap displayedPreviewBitmap() {
        View panel = tag("tv-seek-frame-preview");
        if (!(panel instanceof android.view.ViewGroup) || !panel.isShown()) return null;
        View image = ((android.view.ViewGroup) panel).getChildAt(0);
        if (!(image instanceof android.widget.ImageView)) return null;
        android.graphics.drawable.Drawable drawable =
                ((android.widget.ImageView) image).getDrawable();
        return drawable instanceof android.graphics.drawable.BitmapDrawable
                ? ((android.graphics.drawable.BitmapDrawable) drawable).getBitmap()
                : null;
    }

    @Override
    public void onStart() {
        SharedPreferences original = null;
        Cms.Config old = null;
        CountDownLatch release = new CountDownLatch(1);
        try {
            Context c = getTargetContext();
            c.startActivity(
                    new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            if (!launched.await(15, TimeUnit.SECONDS)) throw new AssertionError("launch");
            original = a.prefs;
            old = a.config;
            if (args.getString("episodePreviewDemo") != null) {
                episodePreviews(args.getString("episodePreviewDemo"));
            } else if ("true".equals(args.getString("pluginFinish"))) {
                failedSourceFinish();
                report.put("passed", true);
            } else if ("true".equals(args.getString("live"))) {
                Cms.Site site = null;
                String key = a.prefs.getString("selected_site", "");
                for (Cms.Site s : a.config.sites) if (s.key.equals(key)) site = s;
                if (site == null) throw new AssertionError("selected source unavailable");
                long begin = SystemClock.elapsedRealtime();
                SourceEngine engine = a.engine(site);
                report.put("engine_ms", SystemClock.elapsedRealtime() - begin);
                Cms.Listing list = Cms.listing(engine.home());
                if (list.videos.isEmpty()) list = Cms.listing(engine.homeVideos());
                if (list.videos.isEmpty()) {
                    java.util.List<Cms.Category> cats = Cms.categories(engine.home());
                    if (!cats.isEmpty()) list = Cms.listing(engine.category(cats.get(0).id, 1));
                }
                if (list.videos.isEmpty()) throw new AssertionError("no sample");
                Cms.Video sample = list.videos.get(0);
                begin = SystemClock.elapsedRealtime();
                String raw = engine.detail(sample.id);
                report.put("source_detail_ms", SystemClock.elapsedRealtime() - begin);
                begin = SystemClock.elapsedRealtime();
                Cms.Listing parsed = Cms.listing(raw);
                report.put("parse_ms", SystemClock.elapsedRealtime() - begin);
                report.put(
                        "lines", parsed.videos.isEmpty() ? 0 : parsed.videos.get(0).lines.size());
                report.put("page_first_ms", enter(site, sample));
                report.put("page_repeat_ms", enter(site, sample));
                report.put("passed", true);
            } else {
                SharedPreferences fixture = c.getSharedPreferences("detail_probe_fixture", 0);
                fixture.edit().clear().commit();
                Cms.Site s = new Cms.Site();
                s.key = "detail-fixture";
                s.type = 1;
                s.api = "https://fixture.test/api";
                s.name = "详情样本";
                Cms.Video video = new Cms.Video();
                video.id = "sample";
                video.title = "选集响应样本";
                AtomicInteger calls = new AtomicInteger();
                AtomicInteger cancelled = new AtomicInteger();
                SourceEngine source =
                        new SourceEngine() {
                            public String home() {
                                return "{}";
                            }

                            public String category(String id, int page) {
                                return "{}";
                            }

                            public String search(String q, int page) {
                                return "{}";
                            }

                            public boolean requiresExternalRuntime() {
                                return false;
                            }

                            public String detail(String id) throws Exception {
                                calls.incrementAndGet();
                                try {
                                    Thread.sleep(id.equals("slow") ? 4000 : 600);
                                } catch (InterruptedException e) {
                                    cancelled.incrementAndGet();
                                    throw e;
                                }
                                return response(id);
                            }
                        };
                runOnMainSync(
                        () -> {
                            if (a.startupIntro != null) a.startupIntro.cancel();
                            a.prefs = fixture;
                            a.config = new Cms.Config();
                            a.engines.put(s.key, source);
                            a.back.clear();
                        });
                if (args.getString("poster") != null) video.poster = args.getString("poster");
                report.put("first_ms", enter(s, video));
                await(() -> tag("episode:样本线路:49") != null);
                if (args.getString("poster") != null) {
                    await(
                            () ->
                                    ((ImmersivePoster) tag("detail-cover")).image.getDrawable()
                                            instanceof android.graphics.drawable.BitmapDrawable);
                    check(
                            "detail_poster_decodes_enough_pixels",
                            ui(
                                    () -> {
                                        ImmersivePoster cover =
                                                (ImmersivePoster) tag("detail-cover");
                                        android.graphics.Bitmap bitmap =
                                                ((android.graphics.drawable.BitmapDrawable)
                                                                cover.image.getDrawable())
                                                        .getBitmap();
                                        return bitmap.getWidth() >= cover.image.getWidth()
                                                && bitmap.getWidth() <= 1200
                                                && bitmap.getHeight() <= 1800;
                                    }));
                }
                check(
                        "episodes_share_poster_info_column",
                        ui(() -> tag("episode-full-title").getParent().getParent() != a.body));
                check(
                        "title_is_above_fixed_poster",
                        ui(
                                () -> {
                                    View title = tag("detail-title"), cover = tag("detail-cover");
                                    int[] t = new int[2], p = new int[2];
                                    title.getLocationOnScreen(t);
                                    cover.getLocationOnScreen(p);
                                    return title.getParent() == cover.getParent()
                                            && t[1] + title.getHeight() <= p[1];
                                }));
                check(
                        "line_buttons_are_inline",
                        ui(
                                () ->
                                        tag("detail-line:0") != null
                                                && tag("detail-line:1") != null
                                                && tag("detail-lines") == null));
                runOnMainSync(() -> tag("episode:样本线路:0").requestFocus());
                check(
                        "focused_episode_full_title",
                        ui(
                                () ->
                                        ((android.widget.TextView) tag("episode-full-title"))
                                                .getText()
                                                .toString()
                                                .contains("全部文字而不省略")));
                SystemClock.sleep(300);
                android.graphics.Bitmap image = getUiAutomation().takeScreenshot();
                if (image != null) {
                    try (java.io.FileOutputStream output =
                            new java.io.FileOutputStream(
                                    new java.io.File(
                                            a.getExternalFilesDir(null), "detail-0415.png"))) {
                        image.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, output);
                    }
                    image.recycle();
                }
                runOnMainSync(() -> tag("detail-line:1").performClick());
                await(() -> tag("episode:备用线路:0") != null);
                check(
                        "inline_line_switch_selected",
                        ui(() -> tag("detail-line:1").isSelected() && a.appDialog == null));
                runOnMainSync(() -> tag("detail-line:0").performClick());
                await(() -> tag("episode:样本线路:49") != null);
                final int[] posterY = {0};
                runOnMainSync(
                        () -> {
                            int[] point = new int[2];
                            tag("detail-cover").getLocationOnScreen(point);
                            posterY[0] = point[1];
                            tag("episode:样本线路:49").requestFocus();
                        });
                await(() -> ((TvScrollView) a.scroll).motion == null);
                check(
                        "only_detail_column_scrolls",
                        ui(
                                () -> {
                                    int[] point = new int[2];
                                    tag("detail-cover").getLocationOnScreen(point);
                                    return point[1] == posterY[0]
                                            && a.scroll.getScrollY() > 0
                                            && a.scroll == tag("detail-scroll");
                                }));
                check(
                        "fixed_poster_remains_visible",
                        ui(
                                () -> {
                                    android.graphics.Rect rect = new android.graphics.Rect();
                                    View cover = tag("detail-cover");
                                    return cover.getGlobalVisibleRect(rect)
                                            && rect.height() >= cover.getHeight() - 2;
                                }));
                runOnMainSync(
                        () -> {
                            a.current.episodeFocus = -1;
                            tag("episodes-order").performClick();
                        });
                await(() -> tag("episode:样本线路:150") != null);
                check(
                        "descending_starts_with_latest_episode",
                        ui(
                                () ->
                                        a.prefs.getBoolean("episodes_descending", false)
                                                && tag("episode:样本线路:199") != null
                                                && ((ViewGroup) tag("episode:样本线路:199").getParent())
                                                                .getChildAt(0)
                                                        == tag("episode:样本线路:199")));
                runOnMainSync(() -> tag("episodes-next").performClick());
                await(() -> tag("episode:样本线路:100") != null);
                check(
                        "descending_next_group_has_correct_range",
                        ui(
                                () ->
                                        tag("episode:样本线路:149") != null
                                                && tag("episode:样本线路:150") == null));
                runOnMainSync(() -> tag("episode:样本线路:123").requestFocus());
                runOnMainSync(() -> tag("episodes-order").performClick());
                await(() -> tag("episode:样本线路:49") != null && tag("episodes-order").hasFocus());
                check(
                        "order_changes_list_without_following_old_episode",
                        ui(
                                () ->
                                        !a.prefs.getBoolean("episodes_descending", true)
                                                && tag("episode:样本线路:0") != null
                                                && tag("episode:样本线路:123") == null));
                check("sort_focus_stays_on_control", ui(() -> tag("episodes-order").hasFocus()));
                report.put("repeat_ms", enter(s, video));
                report.put("detail_calls_after_repeat", calls.get());
                if (!"true".equals(args.getString("baseline"))) {
                    check("repeat_uses_cache", calls.get() == 1);
                    check("repeat_under_300ms", report.getLong("repeat_ms") < 300);
                    await(() -> tag("episode:样本线路:49") != null);
                    runOnMainSync(
                            () -> {
                                tag("episode:样本线路:49").requestFocus();
                                a.open(
                                        new MainActivity.Screen(() -> a.renderPage("返回测试", "")),
                                        true);
                                a.onBackPressed();
                            });
                    await(
                            () ->
                                    tag("episode:样本线路:49") != null
                                            && tag("episode:样本线路:49").hasFocus());
                    check("return_restores_late_episode_focus", true);
                    check("return_does_not_refetch", calls.get() == 1);
                    runOnMainSync(
                            () -> {
                                tag("detail-line:1").performClick();
                                tag("episodes-next").performClick();
                            });
                    await(() -> tag("episode:备用线路:99") != null);
                    runOnMainSync(
                            () -> {
                                tag("episode:备用线路:75").requestFocus();
                                a.open(
                                        new MainActivity.Screen(() -> a.renderPage("跨页返回测试", "")),
                                        true);
                                a.onBackPressed();
                            });
                    await(
                            () ->
                                    tag("episode:备用线路:75") != null
                                            && tag("episode:备用线路:75").hasFocus());
                    check("return_preserves_alternate_line_and_page_without_playback", true);
                    runOnMainSync(() -> tag("detail-line:0").performClick());
                    await(() -> tag("episode:样本线路:49") != null);
                    runOnMainSync(
                            () -> {
                                tag("detail-play").requestFocus();
                                a.scroll.scrollTo(0, 0);
                                tag("episode:样本线路:49").requestFocus();
                            });
                    check(
                            "secondary_uses_spring_scroll",
                            ui(
                                    () ->
                                            a.scroll instanceof TvScrollView
                                                    && ((TvScrollView) a.scroll).motion != null));
                    SystemClock.sleep(800);
                    final int[] positions = new int[2];
                    runOnMainSync(
                            () -> {
                                positions[0] = a.scroll.getScrollY();
                                a.scroll.executeKeyEvent(
                                        new KeyEvent(
                                                KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_UP));
                                positions[1] = a.scroll.getScrollY();
                            });
                    check("secondary_key_has_no_position_jump", positions[0] == positions[1]);

                    CountDownLatch occupied = new CountDownLatch(3);
                    for (int i = 0; i < 3; i++)
                        a.worker.execute(
                                () -> {
                                    occupied.countDown();
                                    try {
                                        release.await();
                                    } catch (InterruptedException ignored) {
                                    }
                                });
                    if (!occupied.await(5, TimeUnit.SECONDS))
                        throw new AssertionError("worker fixture");
                    Cms.Video second = new Cms.Video();
                    second.id = "second";
                    second.title = "独立调度";
                    report.put("busy_worker_detail_ms", enter(s, second));
                    release.countDown();
                    check(
                            "detail_not_queued_behind_general_workers",
                            report.getLong("busy_worker_detail_ms") < 2000);
                    Cms.Site resolving = new Cms.Site();
                    resolving.key = "detail-resolve";
                    resolving.type = 3;
                    resolving.api = "csp_Fixture";
                    final AtomicInteger playerCalls = new AtomicInteger();
                    a.engines.put(
                            resolving.key,
                            new SourceEngine() {
                                public String home() {
                                    return "{}";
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
                                    return true;
                                }

                                public String player(String flag, String id) throws Exception {
                                    playerCalls.incrementAndGet();
                                    try {
                                        Thread.sleep(1200);
                                    } catch (InterruptedException ignored) {
                                    }
                                    return new JSONObject()
                                            .put(
                                                    "url",
                                                    args.getString("base")
                                                            + (id.equals("parser")
                                                                    ? "resolve.html"
                                                                    : "h264-aac.mp4"))
                                            .put("parse", id.equals("parser") ? 1 : 0)
                                            .toString();
                                }
                            });
                    Cms.Line line = new Cms.Line();
                    line.name = "等待样本";
                    Cms.Episode episode = new Cms.Episode();
                    episode.name = "第1集";
                    episode.url = "opaque";
                    line.episodes.add(episode);
                    final MainActivity.Screen[] owner = {null};
                    final int[] stack = {0};
                    runOnMainSync(
                            () -> {
                                owner[0] = a.current;
                                stack[0] = a.back.size();
                                a.resolvePlayer(resolving, video, line, episode);
                            });
                    check(
                            "loading_keeps_details_and_back_stack",
                            ui(
                                    () ->
                                            a.current == owner[0]
                                                    && a.back.size() == stack[0]
                                                    && tag("playback-loading") != null
                                                    && tag("detail-cover") != null));
                    await(() -> playerCalls.get() > 0);
                    runOnMainSync(() -> a.onBackPressed());
                    check(
                            "back_cancels_loading",
                            ui(() -> tag("playback-loading") == null && a.current == owner[0]));
                    SystemClock.sleep(1400);
                    check(
                            "cancelled_result_cannot_start_playback",
                            ui(() -> a.player == null && a.current == owner[0]));
                    runOnMainSync(() -> a.resolvePlayer(resolving, video, line, episode));
                    await(() -> a.prepared);
                    check(
                            "loading_success_opens_player_once",
                            ui(
                                    () ->
                                            a.current.player
                                                    && a.back.size() == stack[0] + 1
                                                    && tag("playback-loading") == null));
                    cancelledEpisodeChange(resolving, line, episode);
                    runOnMainSync(() -> a.resolvePlayer(resolving, video, line, episode));
                    await(() -> a.prepared);
                    runOnMainSync(() -> a.leavePlayback());
                    episode.url = "parser";
                    runOnMainSync(() -> a.resolvePlayer(resolving, video, line, episode));
                    check(
                            "web_resolution_stays_on_details",
                            ui(
                                    () ->
                                            tag("detail-cover") != null
                                                    && tag("playback-loading") != null));
                    await(() -> a.prepared);
                    check(
                            "web_resolution_opens_player",
                            ui(() -> a.current.player && tag("playback-loading") == null));
                    runOnMainSync(() -> a.leavePlayback());
                    a.engines.remove(resolving.key);
                    Cms.Video slow = new Cms.Video();
                    slow.id = "slow";
                    slow.title = "已离开的样本";
                    runOnMainSync(
                            () -> a.open(new MainActivity.Screen(() -> a.detail(s, slow)), true));
                    SystemClock.sleep(150);
                    runOnMainSync(
                            () ->
                                    a.open(
                                            new MainActivity.Screen(() -> a.renderPage("已离开", "")),
                                            true));
                    SystemClock.sleep(150);
                    check("leaving_cancels_detail", cancelled.get() > 0);
                    check(
                            "late_detail_does_not_replace_page",
                            ui(() -> tag("detail-play") == null));
                }
                report.put("passed", true);
            }
        } catch (Throwable error) {
            try {
                report.put("passed", false).put("error", error.toString());
            } catch (Exception ignored) {
            }
        } finally {
            release.countDown();
            if (a != null) {
                SharedPreferences p = original;
                Cms.Config cfg = old;
                runOnMainSync(
                        () -> {
                            a.ui.removeCallbacks(a.learnPendingTitles);
                            a.pendingTitles.clear();
                            if (p != null) a.prefs = p;
                            a.config = cfg;
                            a.engines.remove("detail-fixture");
                            a.back.clear();
                            a.renderPage("验证完成", "");
                            a.exitApp();
                        });
            }
        }
        Bundle result = new Bundle();
        result.putString("result", report.toString());
        sendStatus(0, result);
        finish(Activity.RESULT_OK, new Bundle());
    }
}
