package com.pilipala.marcomovie;

import android.app.*;
import android.content.*;
import android.os.*;
import android.view.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import org.json.*;

/** Slow local sources exercise TV request ordering; no external network or user accounts. */
public final class LoadingProbe extends Instrumentation {
    private boolean playbackFeedback;
    private boolean mpvTrackFeedback;
    private boolean danmuToolbarFeedback;
    private boolean sourceSwitchFeedback;
    MainActivity a;
    Cms.Site site;
    final CountDownLatch launched = new CountDownLatch(1);
    final JSONObject result = new JSONObject();

    @Override
    public void onCreate(Bundle args) {
        super.onCreate(args);
        playbackFeedback = args != null && "true".equals(args.getString("playbackFeedback"));
        mpvTrackFeedback = args != null && "true".equals(args.getString("mpvTrackFeedback"));
        danmuToolbarFeedback = args != null && "true".equals(args.getString("danmuToolbarFeedback"));
        sourceSwitchFeedback = args != null && "true".equals(args.getString("sourceSwitchFeedback"));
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
                                return super.getSharedPreferences(
                                        name.equals("movie") ? "loading-fixture" : name, mode);
                            }

                            public java.io.File getFilesDir() {
                                java.io.File dir =
                                        new java.io.File(super.getCacheDir(), "loading-empty");
                                dir.mkdirs();
                                return dir;
                            }
                        });
            } catch (Exception error) {
                throw new RuntimeException(error);
            }
        }
        super.callActivityOnCreate(activity, state);
        if (activity instanceof MainActivity) {
            a = (MainActivity) activity;
            a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            a.ui.post(
                    new Runnable() {
                        public void run() {
                            if (a.layoutReady) launched.countDown();
                            else a.ui.postDelayed(this, 16);
                        }
                    });
        }
    }

    boolean ui(Callable<Boolean> call) {
        boolean[] value = {false};
        runOnMainSync(
                () -> {
                    try {
                        value[0] = call.call();
                    } catch (Exception error) {
                        throw new RuntimeException(error);
                    }
                });
        return value[0];
    }

    void check(String name, boolean value) throws Exception {
        result.put(name, value);
        if (!value) throw new AssertionError(name);
    }

    boolean await(Callable<Boolean> call, int timeout) {
        long end = SystemClock.elapsedRealtime() + timeout;
        while (SystemClock.elapsedRealtime() < end) {
            if (ui(call)) return true;
            SystemClock.sleep(20);
        }
        return false;
    }

    View tag(String name) {
        return a.root.findViewWithTag(name);
    }

    View sourceControl(String name) {
        if (a.sourceDialog == null || !a.sourceDialog.isShowing()) return null;
        View control = a.sourceDialog.getWindow().getDecorView().findViewWithTag(name);
        return control != null && control.isShown() ? control : null;
    }

    View choice(View view, String label) {
        if (view instanceof android.widget.Button
                && ((android.widget.Button) view).getText().toString().contains(label)) return view;
        if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                View found = choice(group.getChildAt(i), label);
                if (found != null) return found;
            }
        }
        return null;
    }

    void selectSubscriptionAction(String cardTag, String label) throws Exception {
        check("open_actions_for_" + label, ui(() -> sourceControl(cardTag).performClick()));
        check(
                "select_" + label,
                await(
                        () -> {
                            if (a.appDialog == null || !a.appDialog.isShowing()) return false;
                            View action = choice(a.appDialog.getWindow().getDecorView(), label);
                            return action != null && action.isShown() && action.performClick();
                        },
                        3000));
    }

    static String listing(String id) {
        return "{\"list\":[{\"vod_id\":\"" + id + "\",\"vod_name\":\"加载样本\"}],\"pagecount\":1}";
    }

    static String detail(String id) {
        return "{\"list\":[{\"vod_id\":\""
                + id
                + "\",\"vod_name\":\"加载样本\",\"vod_content\":\"样本简介\",\"vod_play_from\":\"样本\",\"vod_play_url\":\"第一集$https://fixture.test/video\"}]}";
    }

    Cms.Video video(String id) {
        Cms.Video v = new Cms.Video();
        v.id = id;
        v.title = "加载样本";
        return v;
    }

    static class Source implements SourceEngine {
        public String home() throws Exception {
            return "{\"class\":[{\"type_id\":\"movie\",\"type_name\":\"电影\"},{\"type_id\":\"series\",\"type_name\":\"剧集\"}],\"list\":[]}";
        }

        public String category(String id, int page) throws Exception {
            return listing(id);
        }

        public String search(String q, int page) {
            return "{}";
        }

        public String detail(String id) throws Exception {
            return LoadingProbe.detail(id);
        }

        public boolean requiresExternalRuntime() {
            return false;
        }
    }

    void setSource(SourceEngine source) {
        runOnMainSync(
                () -> {
                    a.cancelPageRequests();
                    a.detailCache.clear();
                    a.homeData.clear();
                    a.engines.put(site.key, source);
                });
    }

    void home() {
        runOnMainSync(() -> a.open(new MainActivity.Screen(a::home), false));
    }

    void requestDetail(String id, AtomicReference<String> received) {
        runOnMainSync(() -> a.loadDetail(site, id, v -> received.set(v.id)));
    }

    void saveConfig(Cms.Config config, String origin) throws Exception {
        AtomicReference<Exception> error = new AtomicReference<>();
        runOnMainSync(
                () -> {
                    try {
                        a.saveConfig(config, origin);
                    } catch (Exception failure) {
                        error.set(failure);
                    }
                });
        if (error.get() != null) throw error.get();
    }

    private SurfaceView findVideoSurface(View view) {
        if (view instanceof SurfaceView && view.isShown()) return (SurfaceView) view;
        if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                SurfaceView surface = findVideoSurface(group.getChildAt(i));
                if (surface != null) return surface;
            }
        }
        return null;
    }

    private int videoPixel() throws Exception {
        AtomicReference<SurfaceView> surface = new AtomicReference<>();
        runOnMainSync(() -> surface.set(findVideoSurface(a.playbackLayer)));
        if (surface.get() != null && Build.VERSION.SDK_INT >= 24
                && surface.get().getHolder().getSurface().isValid()) {
            android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(16, 16, android.graphics.Bitmap.Config.ARGB_8888);
            CountDownLatch done = new CountDownLatch(1);
            AtomicInteger status = new AtomicInteger(-1);
            PixelCopy.request(surface.get(), b, code -> { status.set(code); done.countDown(); }, a.ui);
            if (done.await(1, TimeUnit.SECONDS) && status.get() == PixelCopy.SUCCESS) {
                int color = b.getPixel(8, 8);
                b.recycle();
                return color;
            }
        }
        android.graphics.Bitmap shot = getUiAutomation().takeScreenshot();
        if (shot == null) return 0;
        int color = shot.getPixel(shot.getWidth() / 2, shot.getHeight() / 2);
        shot.recycle();
        return color;
    }

    // Uses two short local H.264 clips in the target's external files directory.
    void checkFeedbackPlayback() throws Exception {
        Cms.Video series = video("feedback-fixture");
        Cms.Line line = new Cms.Line();
        line.name = "fixture";
        series.lines.add(line);
        for (int i = 1; i <= 2; i++) {
            Cms.Episode ep = new Cms.Episode();
            ep.name = "E" + i;
            java.io.File clip = new java.io.File(a.getExternalFilesDir(null), "feedback-fixture/e" + i + ".mp4");
            check("clip_" + i, clip.isFile());
            ep.url = android.net.Uri.fromFile(clip).toString();
            line.episodes.add(ep);
        }
        check("danmu_defaults_off", !DanmuSettingsPanel.loadConfig(a, true, "seriesA").enabled);
        DanmuSettingsPanel.setEnabled(a, "seriesA", true);
        check("only_selected_series", DanmuSettingsPanel.loadConfig(a, true, "seriesA").enabled
                && !DanmuSettingsPanel.loadConfig(a, true, "seriesB").enabled);
        DanmuSettingsPanel.setEnabled(a, "", true);
        DanmuSettingsPanel.setEnabled(a, "seriesA", false);
        check("series_off_global_on", !DanmuSettingsPanel.loadConfig(a, true, "seriesA").enabled
                && DanmuSettingsPanel.loadConfig(a, true, "seriesB").enabled);
        DanmuSettingsPanel.setEnabled(a, "", false);
        runOnMainSync(() -> a.changeEpisode(site, series, line, line.episodes.get(0), 0));
        check("first_playing", await(() -> a.player != null && a.prepared && a.player.isPlaying(), 18000));
        runOnMainSync(() -> {
            PlaybackControls.TV_DRAMA_SPEED_SESSION.setSpeedForDrama(site, series, 1.5f);
            a.player.setSpeed(1.5f);
            a.showControls(false);
        });
        check("art_after_hud", await(() -> a.playerChrome.persistentTitleLogo != null
                && a.playerChrome.persistentTitleLogo.isShown(), 2500));
        runOnMainSync(() -> a.showControls(true));
        check("art_hidden_with_controls", ui(() -> a.controlsVisible && !a.playerChrome.persistentTitleLogo.isShown()));
        runOnMainSync(() -> a.showControls(false));
        check("second_episode", await(() -> a.activeEpisode == line.episodes.get(1)
                && a.playerChrome != null && a.playerChrome.automaticEpisode, 20000));
        check("second_playing", await(() -> a.playbackControls != null && a.player != null
                && a.prepared && a.player.isPlaying() && a.playerChrome.automaticEpisode, 18000));
        long end = SystemClock.elapsedRealtime() + 4500;
        check("second_file_duration", ui(() -> a.player.getDuration() > 24000 && a.player.getDuration() < 26000));
        int blue = 0, darkAfterBlue = 0, hud = 0, lastFrames = -1;
        long lastAdvance = 0, longestGap = 0;
        while (SystemClock.elapsedRealtime() < end) {
            if (ui(() -> a.controlsVisible || (a.playbackLoading != null && a.playbackLoading.isShown()))) hud++;
            int frames = a.player.decoderDiagnostics().optInt("video_rendered", 0);
            long now = SystemClock.elapsedRealtime();
            if (lastAdvance != 0) longestGap = Math.max(longestGap, now - lastAdvance);
            if (frames > lastFrames) { lastFrames = frames; lastAdvance = now; }
            int c = videoPixel();
            result.put("sample_rgb", Integer.toHexString(c));
            if (android.graphics.Color.blue(c) > 130 && android.graphics.Color.red(c) < 80) blue++;
            else if (blue > 0 && android.graphics.Color.blue(c) < 40) darkAfterBlue++;
            SystemClock.sleep(80);
        }
        result.put("blue_samples", blue).put("dark_samples_after_blue", darkAfterBlue).put("hud_samples", hud);
        check("second_speed", ui(() -> a.prepared && a.player != null && Math.abs(1.5f - a.player.getSpeed()) < 0.01f));
        check("quiet_autoplay", hud == 0);
        result.put("rendered_frames", lastFrames).put("max_sampled_render_gap_ms", longestGap);
        check("frames_advance", lastFrames >= 50 && longestGap < 1000);
        LiveCatalog.Source live = new LiveCatalog.Source();
        LiveCatalog.Catalog catalog = new LiveCatalog.Catalog();
        LiveCatalog.Group group = new LiveCatalog.Group();
        group.name = "fixture";
        catalog.groups.add(group);
        runOnMainSync(() -> a.prefs.edit().putInt(Prefs.PLAYER_ENGINE, 1).apply());
        for (int i = 0; i < 4; i++) {
            LiveCatalog.Channel channel = new LiveCatalog.Channel();
            channel.name = "fixture " + i;
            LiveCatalog.Stream stream = new LiveCatalog.Stream();
            stream.url = line.episodes.get(i % 2).url;
            channel.streams.add(stream);
            group.channels.add(channel);
            MoviePlayer previous = a.player;
            runOnMainSync(() -> LiveController.playLive(a, live, channel, stream));
            check("system_live_channel_" + i, await(() -> a.player instanceof SystemPlayer
                    && a.player != previous && a.prepared && a.player.isPlaying(), 12000));
        }
        runOnMainSync(() -> a.liveSession = LiveSession.forChannel(live, catalog, group.channels.get(3)));
        MainActivity.Screen original = a.current;
        runOnMainSync(() -> {
            for (int i = 0; i < 3; i++) {
                a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_CHANNEL_UP));
                a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_CHANNEL_UP));
            }
            if (a.current != original || a.liveSession.index != 3)
                throw new AssertionError("channel burst replaced the player before debounce");
        });
        check("burst_lands_on_final_channel", await(() -> a.liveSession.index == 2
                && a.current != original && a.player instanceof SystemPlayer
                && a.prepared && a.player.isPlaying(), 12000));
        MainActivity.Screen afterBurst = a.current;
        runOnMainSync(() -> {
            a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_CHANNEL_UP));
            a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_CHANNEL_UP));
            a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_CHANNEL_DOWN));
            a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_CHANNEL_DOWN));
        });
        SystemClock.sleep(450);
        check("opposite_keys_keep_playing_channel", ui(() -> a.liveSession.index == 2
                && a.current == afterBurst && a.pendingLiveStep == null && a.player.isPlaying()));
        if (blue >= 3) check("continuous_second_picture", darkAfterBlue == 0);
        else result.put("continuous_second_picture", "unverified: screenshot did not capture the fixture color");
    }

    private void checkMpvTrackFeedback() throws Exception {
        java.io.File clip = new java.io.File(a.getExternalFilesDir(null), "feedback-fixture/tracks.mkv");
        check("mpv_fixture", clip.isFile());
        Cms.Video video = video("mpv-track-fixture");
        Cms.Line line = new Cms.Line();
        line.name = "fixture";
        Cms.Episode ep = new Cms.Episode();
        ep.name = "fixture";
        ep.url = android.net.Uri.fromFile(clip).toString();
        line.episodes.add(ep);
        video.lines.add(line);
        runOnMainSync(() -> {
            a.prefs.edit().putInt(Prefs.PLAYER_ENGINE, 3).apply();
            a.changeEpisode(site, video, line, ep, 0);
        });
        check("mpv_engine_prepared", await(() -> a.player instanceof MpvPlayer
                && a.prepared && a.player.isPlaying(), 20000));
        check("mpv_two_audio_one_subtitle", await(() -> a.player.trackLabels(1).size() == 2
                && a.player.trackLabels(3).size() == 1, 5000));
        java.lang.reflect.Field field = MpvPlayer.class.getDeclaredField("MPV_NATIVE_LOCK");
        field.setAccessible(true);
        Object nativeLock = field.get(null);
        int targetAudio = ui(() -> a.player.trackLabels(1).get(0).startsWith("✓")) ? 1 : 0;
        synchronized (nativeLock) {
            long start = SystemClock.elapsedRealtime();
            runOnMainSync(() -> {
                a.playbackControls.tracksCombinedMenu();
                a.player.selectTrack(1, targetAudio);
            });
            check("track_menu_opened_while_native_worker_blocked",
                    ui(() -> a.playbackControls.dialogOpen) && SystemClock.elapsedRealtime() - start < 1500L);
            check("track_selection_did_not_wait_for_native",
                    ui(() -> !a.player.trackLabels(1).get(targetAudio).startsWith("✓")));
        }
        check("queued_audio_selected", await(() -> a.player.trackLabels(1)
                .get(targetAudio).startsWith("✓"), 5000));
        runOnMainSync(() -> a.player.selectTrack(3, -2));
        check("subtitle_disabled", await(() -> !a.player.trackLabels(3).get(0).startsWith("✓"), 5000));
        runOnMainSync(() -> a.player.selectTrack(3, 0));
        check("subtitle_selected", await(() -> a.player.trackLabels(3).get(0).startsWith("✓"), 5000));
        checkMpvPlayPause(nativeLock);
    }

    private void checkMpvPlayPause(Object nativeLock) throws Exception {
        MoviePlayer player = a.player;
        runOnMainSync(() -> {
            if (a.playbackControls.activeDialog != null) a.playbackControls.activeDialog.dismiss();
            a.showControls(false);
        });
        check("mpv_advancing_before_pause", await(() -> player.getCurrentPosition() >= 800, 5000));
        synchronized (nativeLock) {
            int before = player.getCurrentPosition();
            long started = SystemClock.elapsedRealtime();
            check("mpv_remote_pause_intent_returns", ui(() -> remotePlayPause() && !player.isPlaying()));
            check("mpv_remote_resume_intent_returns", ui(() -> remotePlayPause() && player.isPlaying()));
            check("mpv_last_rapid_pause_intent_wins", ui(() -> remotePlayPause() && !player.isPlaying())
                    && SystemClock.elapsedRealtime() - started < 1500);
            check("mpv_position_still_advances_with_worker_held",
                    await(() -> player.getCurrentPosition() >= before + 150, 1800));
        }
        SystemClock.sleep(350L);
        int pausedAt = player.getCurrentPosition();
        SystemClock.sleep(500L);
        check("mpv_pause_applied_to_native",
                !player.isPlaying() && Math.abs(player.getCurrentPosition() - pausedAt) <= 120);
        check("mpv_resume_accepted", ui(() -> remotePlayPause() && player.isPlaying()));
        check("mpv_native_advances_after_resume",
                await(() -> player.getCurrentPosition() >= pausedAt + 250, 4000));
    }

    private boolean remotePlayPause() {
        boolean handled = a.dispatchKeyEvent(
                new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE));
        a.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE));
        return handled;
    }

    private boolean clickPlayerOption(String label) {
        Dialog dialog = a.playbackControls.activeDialog;
        if (dialog == null || !dialog.isShowing()) return false;
        View action = choice(dialog.getWindow().getDecorView(), label);
        return action != null && action.performClick();
    }

    private boolean isDanmuButtonVisible() {
        View button = a.playbackControls.buttons.get(TvPlayerToolbarOrder.KEY_DANMAKU);
        return button != null && button.getVisibility() == View.VISIBLE;
    }

    private void checkProfessionalDanmuFeedback() throws Exception {
        Cms.Video video = video("professional-danmu-fixture");
        Cms.Line line = new Cms.Line();
        line.name = "fixture";
        video.lines.add(line);
        for (int i = 1; i <= 2; i++) {
            java.io.File clip = new java.io.File(a.getExternalFilesDir(null),
                    "feedback-fixture/e" + i + ".mp4");
            check("toolbar_clip_" + i, clip.isFile());
            Cms.Episode episode = new Cms.Episode();
            episode.name = "E" + i;
            episode.url = android.net.Uri.fromFile(clip).toString();
            line.episodes.add(episode);
        }
        runOnMainSync(() -> {
            a.prefs.edit().putInt(Prefs.TV_PLAYER_STYLE, 1)
                    .putString(DanmuSettingsPanel.KEY_SERVER_URLS, "").apply();
            DanmuSettingsPanel.setEnabled(a, "", true);
            a.changeEpisode(site, video, line, line.episodes.get(0), 0);
        });
        check("professional_series_starts_enabled", await(() -> a.prepared
                && !a.playbackControls.modernTv && isDanmuButtonVisible(), 15000));
        check("open_danmu_button", ui(() -> a.playbackControls.buttons
                .get(TvPlayerToolbarOrder.KEY_DANMAKU).performClick()));
        check("select_disable", ui(() -> clickPlayerOption("关闭弹幕")));
        check("select_this_series", ui(() -> clickPlayerOption("本剧集")));
        check("professional_button_hidden_immediately", ui(() -> !isDanmuButtonVisible()
                && !a.playbackControls.danmaku.enabled));
        check("global_remains_enabled", DanmuSettingsPanel.loadConfig(a, true).enabled);
        runOnMainSync(() -> a.changeEpisode(site, video, line, line.episodes.get(1), 0));
        check("professional_button_stays_hidden_after_selecting_episode", await(() -> a.prepared
                && a.activeEpisode == line.episodes.get(1) && !isDanmuButtonVisible()
                && !a.playbackControls.danmaku.enabled, 15000));
        check("open_more", ui(() -> a.playbackControls.buttons
                .get(TvPlayerToolbarOrder.KEY_MORE).performClick()));
        check("open_danmu_from_more", ui(() -> clickPlayerOption("弹幕（状态")));
        check("select_enable", ui(() -> clickPlayerOption("开启弹幕")));
        check("enable_this_series", ui(() -> clickPlayerOption("本剧集")));
        check("professional_button_returns_on_enable", ui(() -> isDanmuButtonVisible()
                && a.playbackControls.danmaku.enabled));
        runOnMainSync(() -> {
            a.prefs.edit().putString(Prefs.TV_PLAYER_TOOLBAR_ORDER, "episodes,tracks,more").apply();
            a.changeEpisode(site, video, line, line.episodes.get(0), 0);
        });
        check("custom_order_still_hides_button_when_enabled", await(() -> a.prepared
                && a.activeEpisode == line.episodes.get(0) && !isDanmuButtonVisible()
                && a.playbackControls.danmaku.enabled, 15000));
    }

    private void checkSourceSwitchFeedback() throws Exception {
        java.io.File dir = new java.io.File(a.getExternalFilesDir(null), "feedback-fixture");
        java.io.File first = new java.io.File(dir, "e1.mp4");
        java.io.File second = new java.io.File(dir, "e2.mp4");
        check("switch_fixtures_exist", first.isFile() && second.isFile());
        Cms.Video original = video("source-switch-fixture");
        Cms.Line line = new Cms.Line();
        line.name = "fixture";
        Cms.Episode ep = new Cms.Episode();
        ep.name = "第1集";
        ep.url = android.net.Uri.fromFile(first).toString();
        line.episodes.add(ep);
        original.lines.add(line);

        Cms.Site alternative = new Cms.Site();
        alternative.key = "alternative-switch";
        alternative.name = "测试换源";
        alternative.api = "https://switch.fixture.test/api";
        alternative.type = 1;
        alternative.searchable = true;

        AtomicInteger searches = new AtomicInteger(), details = new AtomicInteger();
        JSONObject hit = new JSONObject().put("vod_id", "alternate").put("vod_name", original.title);
        String resultListing = new JSONObject().put("list", new JSONArray().put(hit)).toString();
        hit.put("vod_play_from", "fixture").put("vod_play_url",
                "第1集$" + android.net.Uri.fromFile(second));
        String resultDetail = new JSONObject().put("list", new JSONArray().put(hit)).toString();
        runOnMainSync(() -> {
            a.config.sites.add(alternative);
            a.engines.put(alternative.key, new Source() {
                @Override public String search(String keyword, int page) {
                    searches.incrementAndGet();
                    return resultListing;
                }
                @Override public String detail(String id) {
                    details.incrementAndGet();
                    SystemClock.sleep(500L);
                    return resultDetail;
                }
            });
            a.changeEpisode(site, original, line, ep, 0);
        });
        check("original_stream_playing",
                await(() -> a.prepared && a.player != null && a.player.isPlaying(), 15000));
        MoviePlayer playing = a.player;
        runOnMainSync(() -> a.player.seekTo(3000));
        check("source_switch_position_set", await(() -> playing.getCurrentPosition() >= 2700, 5000));
        runOnMainSync(() -> TvInPlayerSourceSwitcher.chooseLineOrSource(a, a.playbackControls, null));
        check("switch_prewarmed_detail", await(() -> TvDetailHost.getCachedAggregatedSources(a, original)
                .stream().anyMatch(c -> alternative.key.equals(c.site.key)
                        && Cms.hasReadyLines(c.effectiveVideo())), 8000));
        check("old_source_continues_during_warmup", ui(() -> a.player == playing && playing.isPlaying()));
        check("scan_more_action", ui(() -> clickPlayerOption("扫描更多同名片源")));
        check("select_warm_source", ui(() -> clickPlayerOption(alternative.name)));
        check("new_source_playing_with_position", await(() -> a.prepared && a.player != playing
                && a.playbackControls.site == alternative && a.player.getDuration() > 24000
                && a.player.isPlaying() && a.player.getCurrentPosition() >= 2600, 15000));
        check("one_search_and_one_detail", searches.get() == 1 && details.get() == 1);
    }

    @Override
    public void onStart() {
        CountDownLatch release = new CountDownLatch(1);
        try {
            Context context = getTargetContext();
            context.startActivity(
                    new Intent(context, MainActivity.class)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            if (!launched.await(20, TimeUnit.SECONDS)) throw new AssertionError("launch");
            check("clean_tv_defaults_to_top_navigation", ui(a::useTopDock));
            site = new Cms.Site();
            site.key = "loading-fixture";
            site.name = "加载测试";
            site.type = 1;
            site.api = "https://fixture.test/api";
            runOnMainSync(
                    () -> {
                        if (a.startupIntro != null) a.startupIntro.cancel();
                        a.prefs
                                .edit()
                                .clear()
                                .putString(Prefs.SELECTED_SITE, site.key)
                                .putBoolean("startup_animation", false)
                                .commit();
                        a.config = new Cms.Config();
                        a.config.sites.add(site);
                        a.reduced = false;
                        a.back.clear();
                    });

            if (sourceSwitchFeedback) {
                checkSourceSwitchFeedback();
                result.put("passed", true);
                return;
            }
            if (danmuToolbarFeedback) {
                checkProfessionalDanmuFeedback();
                result.put("passed", true);
                return;
            }
            if (mpvTrackFeedback) {
                checkMpvTrackFeedback();
                result.put("passed", true);
                return;
            }
            if (playbackFeedback) {
                checkFeedbackPlayback();
                result.put("passed", true);
                return;
            }
            AtomicInteger recommendations = new AtomicInteger(), categories = new AtomicInteger();
            CountDownLatch recommendationEntered = new CountDownLatch(1),
                    recommendationCancelled = new CountDownLatch(1);
            setSource(
                    new Source() {
                        public String homeVideos() throws Exception {
                            if (recommendations.incrementAndGet() == 1) {
                                RequestScope.onCancel(recommendationCancelled::countDown);
                                recommendationEntered.countDown();
                                release.await(8, TimeUnit.SECONDS);
                                RequestScope.checkCurrent();
                            }
                            return listing("recommendation");
                        }

                        public String category(String id, int page) {
                            categories.incrementAndGet();
                            return listing(id);
                        }
                    });
            long began = SystemClock.elapsedRealtime();
            home();
            check("slow_recommendation_started", recommendationEntered.await(3, TimeUnit.SECONDS));
            check(
                    "categories_visible_before_recommendations",
                    await(() -> tag("home-tab:1") != null, 1800));
            result.put("navigation_ready_ms", SystemClock.elapsedRealtime() - began);
            began = SystemClock.elapsedRealtime();
            runOnMainSync(() -> tag("home-tab:1").requestFocus());
            check(
                    "focus_loads_movie_while_recommendation_pending",
                    await(
                            () ->
                                    a.current.homeState.ready
                                            && "movie".equals(a.current.homeState.category),
                            1800));
            result.put("focus_to_category_ms", SystemClock.elapsedRealtime() - began);
            check(
                    "category_cancels_old_recommendation",
                    recommendationCancelled.await(1, TimeUnit.SECONDS));
            SystemClock.sleep(100);
            result.put("category_calls_after_cancel", categories.get());
            check("cancelled_home_skips_fallback_request", categories.get() == 1);
            runOnMainSync(() -> a.current.retainedHome.choose("series", true));
            check("series_ready", await(() -> a.current.homeState.ready, 1800));
            int loaded = categories.get();
            runOnMainSync(() -> a.current.retainedHome.choose("movie", true));
            check(
                    "returning_category_reuses_cache",
                    ui(() -> a.current.homeState.ready) && categories.get() == loaded);
            runOnMainSync(() -> a.current.retainedHome.choose("", true));
            check(
                    "return_to_pending_recommendations_reloads",
                    await(
                            () ->
                                    a.current.homeState.ready
                                            && !a.current.homeState.videos.isEmpty()
                                            && "recommendation"
                                                    .equals(a.current.homeState.videos.get(0).id),
                            2000));

            AtomicInteger serializedDetails = new AtomicInteger();
            setSource(
                    new QueuedSourceEngine(
                            new Source() {
                                public String home() {
                                    return listing("plugin");
                                }

                                public boolean requiresExternalRuntime() {
                                    return true;
                                }

                                public String detail(String id) {
                                    serializedDetails.incrementAndGet();
                                    return LoadingProbe.detail(id);
                                }
                            }));
            home();
            check("plugin_home_ready", await(() -> tag("home-video:0") != null, 2000));
            SystemClock.sleep(700);
            check("first_card_is_not_automatically_prefetched", serializedDetails.get() == 0);
            runOnMainSync(() -> tag("home-video:0").requestFocus());
            SystemClock.sleep(700);
            check("focus_does_not_speculate_on_serialized_plugin", serializedDetails.get() == 0);
            AtomicReference<String> received = new AtomicReference<>();
            requestDetail("selected", received);
            check(
                    "selected_plugin_detail_runs_once",
                    await(() -> "selected".equals(received.get()), 1800)
                            && serializedDetails.get() == 1);

            AtomicInteger speculative = new AtomicInteger(), selected = new AtomicInteger();
            CountDownLatch speculativeEntered = new CountDownLatch(1);
            setSource(
                    new Source() {
                        public String detail(String id) throws Exception {
                            if (id.startsWith("hover")) {
                                speculative.incrementAndGet();
                                speculativeEntered.countDown();
                                release.await(8, TimeUnit.SECONDS);
                            } else selected.incrementAndGet();
                            return LoadingProbe.detail(id);
                        }
                    });
            runOnMainSync(
                    () -> {
                        for (int i = 0; i < 8; i++)
                            SourceController.prefetchDetail(a, site, video("hover" + i));
                    });
            check("one_optional_request_started", speculativeEntered.await(2, TimeUnit.SECONDS));
            received.set(null);
            began = SystemClock.elapsedRealtime();
            requestDetail("clicked", received);
            check(
                    "click_does_not_wait_for_unrelated_prefetch",
                    await(() -> "clicked".equals(received.get()), 1800));
            result.put("detail_while_prefetch_blocked_ms", SystemClock.elapsedRealtime() - began);
            check("rapid_focus_keeps_only_one_optional_request", speculative.get() == 1);
            AtomicReference<String> shared = new AtomicReference<>();
            requestDetail("hover0", shared);
            release.countDown();
            check(
                    "matching_click_shares_existing_request",
                    await(() -> "hover0".equals(shared.get()), 2000) && speculative.get() == 1);
            received.set(null);
            requestDetail("clicked", received);
            check(
                    "repeat_detail_reuses_valid_cache",
                    await(() -> "clicked".equals(received.get()), 1000) && selected.get() == 1);
            check("prefetch_finished", await(() -> a.detailPrefetch.isDone(), 2000));

            AtomicInteger retry = new AtomicInteger();
            setSource(
                    new Source() {
                        public String detail(String id) {
                            return retry.incrementAndGet() == 1 ? "{}" : LoadingProbe.detail(id);
                        }
                    });
            runOnMainSync(() -> SourceController.prefetchDetail(a, site, video("retry")));
            check("empty_prefetch_finishes", await(() -> a.detailPrefetch.isDone(), 2000));
            received.set(null);
            requestDetail("retry", received);
            check(
                    "empty_prefetch_does_not_poison_detail_cache",
                    await(() -> "retry".equals(received.get()), 2000) && retry.get() == 2);

            Cms.Video complete = Cms.listing(detail("complete")).videos.get(0);
            complete.description = "";
            int before = retry.get();
            runOnMainSync(
                    () -> {
                        a.reduced = true;
                        a.openListing(site, complete);
                    });
            check(
                    "reduced_mode_uses_existing_episodes",
                    await(() -> tag("episode:样本:0") != null, 1500) && retry.get() == before);
            runOnMainSync(() -> a.reduced = false);

            CountDownLatch refreshEntered = new CountDownLatch(1),
                    refreshCancelled = new CountDownLatch(1);
            AtomicInteger homeCalls = new AtomicInteger();
            setSource(
                    new Source() {
                        public String home() throws Exception {
                            if (homeCalls.incrementAndGet() > 1) {
                                RequestScope.onCancel(refreshCancelled::countDown);
                                refreshEntered.countDown();
                                new CountDownLatch(1).await(8, TimeUnit.SECONDS);
                            }
                            return super.home()
                                    .replace(
                                            "\"list\":[]",
                                            "\"list\":[{\"vod_id\":\"home\",\"vod_name\":\"样本\"}]");
                        }
                    });
            home();
            check("refresh_fixture_ready", await(() -> tag("home-video:0") != null, 2000));
            runOnMainSync(() -> a.current.retainedHome.refreshHomeSilently());
            check("silent_refresh_started", refreshEntered.await(2, TimeUnit.SECONDS));
            runOnMainSync(() -> a.current.retainedHome.choose("movie", true));
            check("category_cancels_silent_refresh", refreshCancelled.await(1, TimeUnit.SECONDS));
            check(
                    "category_after_refresh_ready",
                    await(
                            () ->
                                    a.current.homeState.ready
                                            && "movie".equals(a.current.homeState.category),
                            1800));
            runOnMainSync(
                    () -> {
                        a.cancelPageRequests();
                        a.configStore =
                                new ConfigStore(
                                        new java.io.File(
                                                a.getCacheDir(),
                                                "subscription-probe-" + System.nanoTime()));
                        a.multiSourceStore = new TvMultiSourceStore(a.configStore.directory);
                        a.config = null;
                        a.configOrigin = "";
                    });
            String firstOrigin = "http://127.0.0.1:9/first/config.json";
            String secondOrigin = "http://127.0.0.1:9/second/config.json";
            String firstRaw =
                    "{\"sites\":[{\"key\":\"duplicate\",\"name\":\"第一个订阅\",\"type\":1,\"api\":\"./api\"}]}";
            String secondRaw =
                    "{\"sites\":[{\"key\":\"duplicate\",\"name\":\"第二个订阅\",\"type\":1,\"api\":\"./api\"}]}";
            saveConfig(Cms.parseConfig(firstRaw, firstOrigin), firstOrigin);
            saveConfig(Cms.parseConfig(secondRaw, secondOrigin), secondOrigin);
            ConfigLibrary library = new ConfigLibrary(a.configStore.directory);
            check(
                    "tv_import_keeps_both_subscriptions",
                    library.entries().size() == 2
                            && library.raw(library.entries().get(0)).equals(firstRaw));
            check("new_subscription_is_active", ui(() -> a.configOrigin.equals(secondOrigin)));
            saveConfig(Cms.parseConfig(secondRaw, secondOrigin), secondOrigin);
            check("reimport_updates_existing_subscription", library.entries().size() == 2);
            TvMultiSourceStore.State saved = a.multiSourceStore.readState();
            TvMultiSourceStore.SubscriptionRecord first = saved.findByOrigin(firstOrigin);
            TvMultiSourceStore.SubscriptionRecord second = saved.findByOrigin(secondOrigin);
            check(
                    "replace_preserves_first_and_selects_second",
                    first != null
                            && !first.enabled
                            && second != null
                            && second.enabled
                            && second.id.equals(saved.currentSubscriptionId));
            String firstCard = "sub-card:" + first.id;
            String secondCard = "sub-card:" + second.id;
            runOnMainSync(() -> SourcePicker.show(a));
            check(
                    "saved_sources_entry_is_available",
                    ui(() -> sourceControl("source-library") != null));
            runOnMainSync(() -> sourceControl("source-library").performClick());
            check(
                    "saved_subscriptions_tab_shows_both_cards",
                    await(
                            () ->
                                    sourceControl(firstCard) != null
                                            && sourceControl(firstCard).isFocusable()
                                            && sourceControl(secondCard) != null,
                            3000));
            selectSubscriptionAction(firstCard, "启用此源");
            check(
                    "enabling_saved_subscription_keeps_current_source",
                    await(
                            () -> {
                                View card = sourceControl(firstCard);
                                TvMultiSourceStore.State state = a.multiSourceStore.readState();
                                return card != null
                                        && card.getContentDescription().toString().contains("已启用")
                                        && state.enabledCount() == 2
                                        && second.id.equals(state.currentSubscriptionId);
                            },
                            4000));
            selectSubscriptionAction(firstCard, "设为当前浏览");
            String firstSite = TvMultiSourceStore.stableSiteKey(first.id, "duplicate");
            check(
                    "older_subscription_restored_from_saved_copy",
                    await(
                            () -> {
                                View card = sourceControl(firstCard);
                                return card != null
                                        && card.getContentDescription().toString().contains("当前浏览")
                                        && first.id.equals(
                                                a.multiSourceStore.readState()
                                                        .currentSubscriptionId)
                                        && firstSite.equals(
                                                a.prefs.getString(Prefs.SELECTED_SITE, ""));
                            },
                            4000));
            check(
                    "switch_preserves_other_saved_source",
                    new ConfigLibrary(a.configStore.directory).entries().size() == 2);
            runOnMainSync(
                    () -> {
                        if (a.sourceDialog != null) a.sourceDialog.dismiss();
                    });
            result.put("passed", true);
        } catch (Throwable error) {
            try {
                result.put("passed", false).put("error", error.toString());
            } catch (Exception ignored) {
            }
        } finally {
            release.countDown();
            if (a != null) runOnMainSync(() -> a.cancelPageRequests());
            Bundle report = new Bundle();
            report.putString("result", result.toString());
            sendStatus(0, report);
            finish(Activity.RESULT_OK, new Bundle());
        }
    }
}
