package com.pilipala.marcomovie;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.widget.FrameLayout;

import org.json.*;

import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;

/** Same-signed test APK only. Synthetic fixture URLs are passed by the operator. */
public final class DecoderProbe extends Instrumentation {
    Bundle args;
    MainActivity activity;
    MoviePlayer player;
    TextureView texture;
    Surface surface;
    final CountDownLatch launched = new CountDownLatch(1);

    @Override
    public void callActivityOnCreate(Activity a, Bundle state) {
        super.callActivityOnCreate(a, state);
        if (a instanceof MainActivity) {
            activity = (MainActivity) a;
            launched.countDown();
        }
    }

    @Override
    public void onCreate(Bundle input) {
        super.onCreate(input);
        args = input;
        start();
    }

    void report(String key, String value) {
        Bundle b = new Bundle();
        b.putString(key, value);
        sendStatus(0, b);
    }

    @Override
    public void onStart() {
        JSONObject result = new JSONObject();
        try {
            Context context = getTargetContext();
            context.startActivity(
                    new Intent(context, MainActivity.class)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            if (!launched.await(15, TimeUnit.SECONDS)) throw new IOException("Activity timeout");
            if (args.containsKey("pauseScreenCase")) {
                runPauseScreenCase(args.getString("pauseScreenCase"), result);
            } else if (args.containsKey("surfaceCase")) {
                runSurfaceCase(args.getString("surfaceCase"), result);
            } else {
                runDecoderCases(result);
            }
        } catch (Throwable error) {
            try {
                result.put("passed", false);
                result.put("error", error.getClass().getSimpleName() + ": " + error.getMessage());
            } catch (Exception ignored) {
            }
        } finally {
            if (player != null) player.release();
            if (surface != null) surface.release();
            if (activity != null
                    && !args.containsKey("surfaceCase")
                    && !args.containsKey("pauseScreenCase"))
                runOnMainSync(
                        () ->
                                activity.getWindow()
                                        .clearFlags(
                                                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON));
        }
        String encoded =
                android.util.Base64.encodeToString(
                        result.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8),
                        android.util.Base64.NO_WRAP);
        for (int n = 0; n < encoded.length(); n += 60000)
            report("result_part", encoded.substring(n, Math.min(n + 60000, encoded.length())));
        finish(Activity.RESULT_OK, new Bundle());
    }

    void runDecoderCases(JSONObject result) throws Exception {
        result.put("capabilities", DecoderSupport.capabilities());
        JSONArray cases = new JSONArray(read(args.getString("base") + "cases.json"));
        JSONArray outcomes = new JSONArray();
        result.put("cases", outcomes);
        boolean all = true;
        for (int i = 0; i < cases.length(); i++) {
            JSONObject spec = cases.getJSONObject(i),
                    item =
                            new JSONObject()
                                    .put("file", spec.getString("file"))
                                    .put("mode", spec.getInt("mode"));
            outcomes.put(item);
            try {
                runCase(spec, item);
                all &= item.optBoolean("passed");
            } catch (Throwable error) {
                item.put("passed", false).put("exception", error.getClass().getSimpleName());
                all = false;
            } finally {
                if (player != null) {
                    player.release();
                    player = null;
                }
            }
            report("case", item.toString());
        }
        result.put("passed", all);
    }

    private interface UiCondition {
        boolean met();
    }

    private void awaitUi(String description, UiCondition condition) throws IOException {
        long deadline = SystemClock.elapsedRealtime() + 15000;
        boolean[] met = {false};
        do {
            runOnMainSync(() -> met[0] = condition.met());
            if (met[0]) return;
            SystemClock.sleep(100);
        } while (SystemClock.elapsedRealtime() < deadline);
        throw new IOException(description);
    }

    /** Exercises the actual playback screen with isolated preferences and a generated local clip. */
    private void runPauseScreenCase(String filename, JSONObject result) throws Exception {
        if (filename == null || !filename.matches("[a-zA-Z0-9._-]+"))
            throw new IOException("Invalid fixture");
        File media = new File(activity.getExternalFilesDir(null), filename);
        if (!media.isFile()) throw new IOException("Missing fixture");
        awaitUi("TV home not ready", () -> activity.layoutReady && activity.foreground);
        SharedPreferences original = activity.prefs;
        SharedPreferences fixture = activity.getSharedPreferences("pause_screen_probe", 0);
        try {
            for (int engine : new int[] {0, 1, 3}) {
                fixture.edit().clear().putInt(Prefs.PLAYER_ENGINE, engine).commit();
                runOnMainSync(
                        () -> {
                            activity.prefs = fixture;
                            Cms.Site site = new Cms.Site();
                            site.key = "screen-probe";
                            site.name = "屏保测试";
                            site.api = "";
                            Cms.Video video = new Cms.Video();
                            video.title = "屏保测试";
                            Cms.Episode episode = new Cms.Episode();
                            episode.name = "测试片段";
                            episode.url = Uri.fromFile(media).toString();
                            MainActivity.Screen page =
                                    new MainActivity.Screen(
                                            () -> activity.playerPage(site, video, episode));
                            page.player = true;
                            activity.open(page, false);
                        });
                awaitUi(
                        "Playback did not start: " + engine,
                        () ->
                                activity.prepared
                                        && activity.player != null
                                        && activity.player.isPlaying()
                                        && activity.playbackLayer.getKeepScreenOn());
                String backend = activity.player.getClass().getSimpleName();
                String expected =
                        engine == 0 ? "MoviePlayer" : engine == 1 ? "SystemPlayer" : "MpvPlayer";
                if (!expected.equals(backend))
                    throw new IOException("Expected " + expected + ", got " + backend);
                runOnMainSync(activity::togglePlayback);
                awaitUi(
                        "Pause held screen: " + backend,
                        () ->
                                !activity.player.isPlaying()
                                        && !activity.playbackLayer.getKeepScreenOn());
                runOnMainSync(activity::togglePlayback);
                awaitUi(
                        "Resume did not keep screen on: " + backend,
                        () ->
                                activity.player.isPlaying()
                                        && activity.playbackLayer.getKeepScreenOn());
                if (engine == 0 && "true".equals(args.getString("taskReturn"))) {
                    checkTaskReturn(false);
                    runOnMainSync(activity::togglePlayback);
                    checkTaskReturn(true);
                    runOnMainSync(activity::togglePlayback);
                }
                fixture.edit().putBoolean(Prefs.TV_PAUSE_SCREENSAVER, false).commit();
                runOnMainSync(activity::togglePlayback);
                awaitUi(
                        "Opt-out failed: " + backend,
                        () ->
                                !activity.player.isPlaying()
                                        && activity.playbackLayer.getKeepScreenOn());
                runOnMainSync(activity::releasePlayer);
                awaitUi(
                        "Exit held screen: " + backend,
                        () -> !activity.playbackLayer.getKeepScreenOn());
                report("pause_screen", backend + " passed");
                result.put(backend, true);
            }
            result.put("passed", true);
        } finally {
            runOnMainSync(
                    () -> {
                        activity.releasePlayer();
                        activity.prefs = original;
                    });
        }
    }

    /** Invoke with -e taskReturn true and a pauseScreenCase video longer than 20 seconds. */
    private void checkTaskReturn(boolean paused) throws Exception {
        awaitUi(
                "Missing initial frame",
                () ->
                        activity.prepared
                                && activity.player != null
                                && activity.player.getCurrentPosition() > 1200
                                && activity.player.isPlaying() != paused);
        MoviePlayer prior = activity.player;
        int before = prior.getCurrentPosition();
        Intent home =
                new Intent(Intent.ACTION_MAIN)
                        .addCategory(Intent.CATEGORY_HOME)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        getTargetContext().startActivity(home);
        awaitUi(
                "Codec retained after leaving playback",
                () ->
                        !activity.foreground
                                && activity.player == null
                                && activity.stoppedTvPlayback != null);
        PlaybackController.StoppedPlayback saved = activity.stoppedTvPlayback;
        if (saved.playOnReturn == paused || saved.position < before - 500) {
            throw new IOException("Lost playback position or play intent on stop");
        }
        Intent launcher =
                getTargetContext()
                        .getPackageManager()
                        .getLeanbackLaunchIntentForPackage(getTargetContext().getPackageName());
        if (launcher == null) throw new IOException("Missing TV launcher");
        getTargetContext().startActivity(launcher);
        awaitUi(
                "Did not recreate foreground player",
                () ->
                        activity.foreground
                                && activity.prepared
                                && activity.player != null
                                && activity.player != prior
                                && activity.player.isPlaying() != paused
                                && activity.player.getCurrentPosition() >= saved.position - 500
                                && activity.player.decoderDiagnostics().optInt("video_rendered")
                                        > 0);
        int position = activity.player.getCurrentPosition();
        int frames = activity.player.decoderDiagnostics().optInt("video_rendered");
        if (paused) {
            SystemClock.sleep(1000);
            if (Math.abs(activity.player.getCurrentPosition() - position) > 100) {
                throw new IOException(
                        "Playback resumed after returning to a manually paused video");
            }
            runOnMainSync(activity::togglePlayback);
        }
        awaitUi(
                "Audio clock advanced without continuous picture",
                () ->
                        activity.player != null
                                && activity.player.getCurrentPosition() > position + 600
                                && activity.player.decoderDiagnostics().optInt("video_rendered")
                                        >= frames + 7);
        if (paused) runOnMainSync(activity::togglePlayback);
    }

    /**
     * Plays a local fixture from the target's external files directory without changing settings.
     */
    void runSurfaceCase(String filename, JSONObject result) throws Exception {
        if (filename == null || !filename.matches("[A-Za-z0-9][A-Za-z0-9._-]*"))
            throw new IOException("Expected a local fixture filename");
        File external = activity.getExternalFilesDir(null);
        if (external == null || !new File(external, filename).isFile())
            throw new IOException("Missing surface fixture " + filename);
        File file = new File(external, filename);
        CountDownLatch attached = new CountDownLatch(1);
        VideoOutput[] output = new VideoOutput[1];
        java.util.concurrent.atomic.AtomicReference<Surface> live =
                new java.util.concurrent.atomic.AtomicReference<>();
        try {
            runOnMainSync(
                    () -> {
                        output[0] = new VideoOutput(activity, false);
                        output[0].setKeepScreenOn(true);
                        output[0].listen(
                                new VideoOutput.Listener() {
                                    public void available(Surface value) {
                                        live.set(value);
                                        attached.countDown();
                                    }

                                    public void destroyed() {
                                        live.set(null);
                                    }
                                });
                        activity.addContentView(output[0], new FrameLayout.LayoutParams(-1, -1));
                    });
            if (!attached.await(10, TimeUnit.SECONDS)) throw new IOException("No output surface");
            Surface target = live.get();
            boolean dedicated = output[0].usesSurfaceView();
            result.put("file", filename)
                    .put("output", output[0].outputName())
                    .put("surface_view", dedicated);
            if (!dedicated || target == null || !target.isValid())
                throw new IOException("Expected a live SurfaceView");
            player = new MoviePlayer(activity, 0);
            player.setSurface(target);
            player.setDataSource(activity, Uri.fromFile(file), Collections.emptyMap());
            player.setOnPreparedListener(p -> p.start());
            java.util.concurrent.atomic.AtomicBoolean failed =
                    new java.util.concurrent.atomic.AtomicBoolean();
            player.setOnErrorListener(
                    (p, code, extra) -> {
                        failed.set(true);
                        return true;
                    });
            player.prepareAsync();
            long until = SystemClock.elapsedRealtime() + 30000;
            while (!player.hasRenderedFirstFrameOnCurrentSurface()
                    && !failed.get()
                    && SystemClock.elapsedRealtime() < until) SystemClock.sleep(75);
            int start = player.getCurrentPosition();
            if (player.hasRenderedFirstFrameOnCurrentSurface()) SystemClock.sleep(2200);
            int advanced = player.getCurrentPosition() - start;
            JSONObject info = player.decoderDiagnostics();
            boolean firstFrame =
                    player.hasRenderedFirstFrameOnCurrentSurface()
                            && live.get() == target
                            && target.isValid();
            boolean hevc4k =
                    "video/hevc".equals(info.optString("video_mime"))
                            && info.optInt("width") == 3840
                            && info.optInt("height") == 2160;
            int lumaBits = info.optInt("luma_bitdepth", -1);
            // Some old platform codecs omit bit depth. Use the independently identified Main10
            // fixture in that case, but reject any selected track reported as another bit depth.
            result.put("decoder", info)
                    .put("first_frame_on_surface", firstFrame)
                    .put("advanced_ms", advanced)
                    .put("error", player.getLastError())
                    .put(
                            "passed",
                            firstFrame
                                    && hevc4k
                                    && advanced >= 1000
                                    && (lumaBits <= 0 || lumaBits == 10)
                                    && info.optInt("video_rendered") > 1
                                    && !failed.get());
        } finally {
            if (player != null) {
                player.release();
                player = null;
            }
            runOnMainSync(
                    () -> {
                        if (output[0] != null && output[0].getParent() instanceof ViewGroup)
                            ((ViewGroup) output[0].getParent()).removeView(output[0]);
                    });
        }
    }

    void freshSurface() throws Exception {
        CountDownLatch visible = new CountDownLatch(1);
        runOnMainSync(
                () -> {
                    if (surface != null) {
                        surface.release();
                        surface = null;
                    }
                    activity.releasePlayer();
                    activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                    FrameLayout root = new FrameLayout(activity);
                    root.setBackgroundColor(Color.BLACK);
                    texture = new TextureView(activity);
                    root.addView(texture, new FrameLayout.LayoutParams(-1, -1));
                    activity.setContentView(root);
                    texture.setSurfaceTextureListener(
                            new TextureView.SurfaceTextureListener() {
                                public void onSurfaceTextureAvailable(
                                        SurfaceTexture value, int w, int h) {
                                    surface = new Surface(value);
                                    visible.countDown();
                                }

                                public void onSurfaceTextureSizeChanged(
                                        SurfaceTexture value, int w, int h) {}

                                public boolean onSurfaceTextureDestroyed(SurfaceTexture value) {
                                    return true;
                                }

                                public void onSurfaceTextureUpdated(SurfaceTexture value) {}
                            });
                });
        if (!visible.await(10, TimeUnit.SECONDS))
            throw new IOException("No visible output surface");
    }

    void runCase(JSONObject spec, JSONObject item) throws Exception {
        freshSurface();
        String filename = spec.getString("file");
        if (!filename.matches("[A-Za-z0-9.-]+")) throw new IOException("Invalid fixture filename");
        File file = new File(activity.getCacheDir(), "decoder-test-" + filename);
        HttpURLConnection c =
                (HttpURLConnection) new URL(args.getString("base") + filename).openConnection();
        c.setConnectTimeout(10000);
        c.setReadTimeout(10000);
        try (InputStream in = c.getInputStream();
                OutputStream out = new FileOutputStream(file)) {
            byte[] b = new byte[32768];
            int n;
            while ((n = in.read(b)) != -1) out.write(b, 0, n);
        } finally {
            c.disconnect();
        }
        android.content.SharedPreferences prefs = activity.getSharedPreferences("movie", 0);
        Map<String, Boolean> saved = new HashMap<>();
        Set<String> absent = new HashSet<>();
        for (String key : new String[] {"software_audio", "prefer_aac"})
            if (spec.has(key)) {
                if (prefs.contains(key)) saved.put(key, prefs.getBoolean(key, false));
                else absent.add(key);
                prefs.edit().putBoolean(key, spec.getBoolean(key)).commit();
            }
        try {
            player = new MoviePlayer(activity, spec.getInt("mode"));
            player.setSurface(surface);
            player.setAudioAttributes(
                    new android.media.AudioAttributes.Builder()
                            .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MOVIE)
                            .build());
            player.setDataSource(activity, Uri.fromFile(file), Collections.emptyMap());
            CountDownLatch ready = new CountDownLatch(1);
            int[] failure = {0};
            player.setOnPreparedListener(
                    p -> {
                        p.start();
                        ready.countDown();
                    });
            player.setOnErrorListener(
                    (p, code, extra) -> {
                        failure[0] = code;
                        ready.countDown();
                        return true;
                    });
            player.prepareAsync();
            boolean prepared = ready.await(20, TimeUnit.SECONDS) && failure[0] == 0;
            item.put("prepared", prepared);
            if (!prepared) {
                item.put("error", player.getLastError()).put("passed", false);
                return;
            }
            int start = player.getCurrentPosition();
            SystemClock.sleep(2600);
            int end = player.getCurrentPosition();
            JSONObject info = player.decoderDiagnostics();
            item.put("decoder", info).put("advanced", end > start + 1400);
            Bitmap[] shot = {null};
            runOnMainSync(() -> shot[0] = texture.getBitmap(320, 180));
            Set<Integer> colors = new HashSet<>();
            if (shot[0] != null) {
                int[] pixels = new int[320 * 180];
                shot[0].getPixels(pixels, 0, 320, 0, 0, 320, 180);
                for (int j = 0; j < pixels.length; j += 17) colors.add(pixels[j]);
                if (spec.getInt("mode") == 2
                        && (filename.startsWith("av1") || filename.startsWith("vp9"))) {
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    shot[0].compress(Bitmap.CompressFormat.PNG, 100, bytes);
                    item.put(
                            "frame_base64",
                            android.util.Base64.encodeToString(
                                    bytes.toByteArray(), android.util.Base64.NO_WRAP));
                }
                shot[0].recycle();
            }
            item.put("frame_colors", colors.size());
            player.pause();
            SystemClock.sleep(200);
            int paused = player.getCurrentPosition();
            SystemClock.sleep(350);
            item.put("pause_stable", Math.abs(player.getCurrentPosition() - paused) < 150);
            player.setSpeed(1.25f);
            boolean checkSoftwarePicture = spec.opt("video") instanceof String;
            int framesBeforeSeek = player.decoderDiagnostics().optInt("video_rendered");
            player.seekTo(7000);
            player.start();
            long limit = SystemClock.elapsedRealtime() + 7000;
            while (SystemClock.elapsedRealtime() < limit
                    && (player.getCurrentPosition() < 7500
                            || !player.isPlaying()
                            || (checkSoftwarePicture
                                    && player.decoderDiagnostics().optInt("video_rendered")
                                            <= framesBeforeSeek))) SystemClock.sleep(100);
            int newFrames = player.decoderDiagnostics().optInt("video_rendered") - framesBeforeSeek;
            item.put("video_frames_after_seek", newFrames);
            item.put("seek_resume", player.getCurrentPosition() >= 7500 && player.isPlaying())
                    .put("seek_position", player.getCurrentPosition());
            if (spec.has("audio_mime"))
                item.put(
                        "audio_preference",
                        spec.getString("audio_mime").equals(info.optString("audio_mime")));
            String audio = info.optString("audio_decoder").toLowerCase(Locale.ROOT),
                    video = info.optString("video_decoder").toLowerCase(Locale.ROOT);
            boolean expectedAudio = !spec.has("audio") || audio.contains(spec.getString("audio"));
            boolean expectedVideo =
                    !(spec.opt("video") instanceof String)
                            || video.contains(spec.getString("video"));
            item.put("expected_decoders", expectedAudio && expectedVideo);
            item.put("error", player.getLastError());
            item.put(
                    "passed",
                    item.getBoolean("advanced")
                            && item.getBoolean("pause_stable")
                            && item.getBoolean("seek_resume")
                            && (!checkSoftwarePicture || newFrames > 0)
                            && colors.size() > 20
                            && info.optInt("audio_rendered") > 0
                            && info.optInt("video_rendered") > 0
                            && expectedAudio
                            && expectedVideo
                            && item.optBoolean("audio_preference", true)
                            && failure[0] == 0);
        } finally {
            file.delete();
            android.content.SharedPreferences.Editor edit = prefs.edit();
            for (Map.Entry<String, Boolean> entry : saved.entrySet())
                edit.putBoolean(entry.getKey(), entry.getValue());
            for (String key : absent) edit.remove(key);
            edit.commit();
        }
    }

    String read(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(10000);
        c.setReadTimeout(10000);
        try (InputStream in = c.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] b = new byte[4096];
            int n;
            while ((n = in.read(b)) != -1) out.write(b, 0, n);
            return out.toString("UTF-8");
        } finally {
            c.disconnect();
        }
    }
}
