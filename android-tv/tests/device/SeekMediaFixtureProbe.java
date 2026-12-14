package com.pilipala.marcomovie;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.BitmapDrawable;
import android.os.*;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.lang.reflect.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/** A public, loopback-only fixture through the real installed player's touch timeline. */
public final class SeekMediaFixtureProbe extends Instrumentation {
    private MainActivity a;
    private Bundle args;
    private File output, scratch;
    private final JSONObject result = new JSONObject();
    private final Map<String, SharedPreferences> stores = new HashMap<>();

    public void onCreate(Bundle b) {
        super.onCreate(b);
        args = b;
        start();
    }

    // Preserve actual values while making framework writes during this probe transient.
    private SharedPreferences readOnly(SharedPreferences source) {
        ClassLoader cl = getClass().getClassLoader();
        SharedPreferences.Editor editor =
                (SharedPreferences.Editor)
                        java.lang.reflect.Proxy.newProxyInstance(
                                cl,
                                new Class[] {SharedPreferences.Editor.class},
                                (p, m, argv) -> {
                                    if (m.getName().equals("commit")) return true;
                                    if (m.getName().equals("apply")) return null;
                                    if (m.getName().equals("hashCode"))
                                        return System.identityHashCode(p);
                                    if (m.getName().equals("equals")) return p == argv[0];
                                    return p;
                                });
        return (SharedPreferences)
                java.lang.reflect.Proxy.newProxyInstance(
                        cl,
                        new Class[] {SharedPreferences.class},
                        (p, m, argv) -> {
                            if (m.getName().equals("edit")) return editor;
                            if (m.getName().startsWith("register")
                                    || m.getName().startsWith("unregister")) return null;
                            if (m.getName().equals("hashCode")) return System.identityHashCode(p);
                            if (m.getName().equals("equals")) return p == argv[0];
                            try {
                                return m.invoke(source, argv);
                            } catch (InvocationTargetException e) {
                                throw e.getCause();
                            }
                        });
    }

    private ContextWrapper guarded(Context base) {
        return new ContextWrapper(base) {
            @Override
            public File getCacheDir() {
                if (scratch == null) {
                    scratch =
                            new File(
                                    base.getCacheDir(),
                                    "tv-seek-fixture-" + java.util.UUID.randomUUID());
                    if (!scratch.mkdir())
                        throw new IllegalStateException("isolated player cache unavailable");
                }
                return scratch;
            }

            @Override
            public SharedPreferences getSharedPreferences(String name, int mode) {
                synchronized (stores) {
                    SharedPreferences p = stores.get(name);
                    if (p == null) {
                        p = readOnly(super.getSharedPreferences(name, mode));
                        stores.put(name, p);
                    }
                    return p;
                }
            }
        };
    }

    public void callActivityOnCreate(Activity activity, Bundle saved) {
        if (activity instanceof MainActivity) {
            try {
                Field f = ContextWrapper.class.getDeclaredField("mBase");
                f.setAccessible(true);
                f.set(activity, guarded(activity.getBaseContext()));
            } catch (Exception e) {
                throw new IllegalStateException("read-only activity storage unavailable", e);
            }
        }
        super.callActivityOnCreate(activity, saved);
        if (activity instanceof MainActivity) a = (MainActivity) activity;
    }

    interface Work<T> {
        T get() throws Exception;
    }

    <T> T ui(Work<T> w) throws Exception {
        FutureTask<T> t = new FutureTask<>(w::get);
        runOnMainSync(t);
        return t.get();
    }

    void await(String label, Work<Boolean> condition, int timeout) throws Exception {
        long end = SystemClock.uptimeMillis() + timeout;
        while (SystemClock.uptimeMillis() < end) {
            if (ui(condition)) return;
            Thread.sleep(80);
        }
        throw new AssertionError(label);
    }

    static void require(boolean ok, String reason) {
        if (!ok) throw new AssertionError(reason);
    }

    private static void removeScratch(File owning, File f) throws IOException {
        String root = owning.getCanonicalPath(), path = f.getCanonicalPath();
        if (!path.equals(root) && !path.startsWith(root + File.separator)) return;
        if (f.isDirectory()) {
            File[] children = f.listFiles();
            if (children != null) for (File child : children) removeScratch(owning, child);
        }
        if (!f.delete() && f.exists()) throw new IOException("fixture cache cleanup failed");
    }

    private final class AssetsServer implements AutoCloseable {
        final Map<String, byte[]> files = new HashMap<>();
        final ServerSocket socket;
        final ExecutorService pool = Executors.newFixedThreadPool(4);
        final AtomicInteger reads = new AtomicInteger(), ranges = new AtomicInteger();

        AssetsServer() throws Exception {
            for (String name : getContext().getAssets().list("")) {
                if (!name.matches("ridge(?:[.]mp4|[.]m3u8|-[0-9]{2}[.]ts)")) continue;
                try (InputStream in = getContext().getAssets().open(name);
                        ByteArrayOutputStream b = new ByteArrayOutputStream()) {
                    byte[] buf = new byte[8192];
                    int n;
                    while ((n = in.read(buf)) >= 0) b.write(buf, 0, n);
                    files.put("/" + name, b.toByteArray());
                }
            }
            require(
                    files.size() == 18,
                    "64-second fixture bundle must have mp4, playlist, 16 segments");
            socket = new ServerSocket(0, 12, InetAddress.getByName("127.0.0.1"));
            Thread accept =
                    new Thread(
                            () -> {
                                while (!socket.isClosed())
                                    try {
                                        Socket s = socket.accept();
                                        pool.execute(() -> serve(s));
                                    } catch (Exception e) {
                                        if (!socket.isClosed())
                                            android.util.Log.w("SeekFixture", "accept failed");
                                    }
                            },
                            "seek-fixture-local");
            accept.setDaemon(true);
            accept.start();
        }

        private void serve(Socket incoming) {
            try (Socket s = incoming) {
                s.setSoTimeout(4500);
                BufferedReader r =
                        new BufferedReader(new InputStreamReader(s.getInputStream(), "US-ASCII"));
                String request = r.readLine();
                if (request == null) return;
                String[] parts = request.split(" ");
                if (parts.length < 2) return;
                byte[] data = files.get(parts[1].split("[?]", 2)[0]);
                String range = null, field;
                for (int i = 0; i < 50 && (field = r.readLine()) != null && !field.isEmpty(); i++)
                    if (field.toLowerCase(Locale.ROOT).startsWith("range:"))
                        range = field.substring(6).trim();
                OutputStream o = s.getOutputStream();
                if (data == null) {
                    o.write(
                            "HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                                    .getBytes("US-ASCII"));
                    return;
                }
                int start = 0, end = data.length - 1;
                if (range != null) {
                    java.util.regex.Matcher m =
                            java.util.regex.Pattern.compile("bytes=(\\d+)-(\\d*)").matcher(range);
                    if (!m.matches() || Long.parseLong(m.group(1)) >= data.length) {
                        o.write(
                                ("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */"
                                                + data.length
                                                + "\r\n"
                                                + "Content-Length: 0\r\n"
                                                + "Connection: close\r\n\r\n")
                                        .getBytes("US-ASCII"));
                        return;
                    }
                    start = Integer.parseInt(m.group(1));
                    if (!m.group(2).isEmpty())
                        end = (int) Math.min(end, Long.parseLong(m.group(2)));
                    ranges.incrementAndGet();
                }
                String mime =
                        parts[1].endsWith(".m3u8")
                                ? "application/vnd.apple.mpegurl"
                                : parts[1].endsWith(".ts") ? "video/mp2t" : "video/mp4";
                String h =
                        "HTTP/1.1 "
                                + (range == null ? "200 OK" : "206 Partial Content")
                                + "\r\nContent-Type: "
                                + mime
                                + "\r\nAccept-Ranges: bytes\r\nContent-Length: "
                                + (end - start + 1)
                                + "\r\n"
                                + (range == null
                                        ? ""
                                        : "Content-Range: bytes "
                                                + start
                                                + "-"
                                                + end
                                                + "/"
                                                + data.length
                                                + "\r\n")
                                + "Connection: close\r\n\r\n";
                o.write(h.getBytes("US-ASCII"));
                if (!parts[0].equals("HEAD")) o.write(data, start, end - start + 1);
                o.flush();
                reads.incrementAndGet();
            } catch (Exception ignored) {
                /* normal player cancellation */
            }
        }

        String base() {
            return "http://127.0.0.1:" + socket.getLocalPort();
        }

        public void close() {
            try {
                socket.close();
            } catch (IOException ignored) {
            }
            pool.shutdownNow();
        }
    }

    private void touch(int action, float fraction, long down) throws Exception {
        ui(
                () -> {
                    SeekBar bar = a.playbackControls.timeline;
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
                    return true;
                });
    }

    private ViewGroup panel() {
        return a.root.findViewWithTag("tv-seek-frame-preview");
    }

    private Bitmap picture() {
        ViewGroup p = panel();
        if (p == null || !p.isShown() || p.getChildCount() < 2) return null;
        ImageView i = (ImageView) p.getChildAt(0);
        return i.isShown() && i.getDrawable() instanceof BitmapDrawable
                ? ((BitmapDrawable) i.getDrawable()).getBitmap()
                : null;
    }

    private long pixels(Bitmap b) {
        if (b == null || b.isRecycled()) return 0;
        long h = 1;
        java.util.HashSet<Integer> colors = new java.util.HashSet<>();
        for (int y = 0; y < b.getHeight(); y += 3)
            for (int x = 0; x < b.getWidth(); x += 3) {
                int c = b.getPixel(x, y);
                h = 31 * h + c;
                colors.add(c);
            }
        return colors.size() < 16 ? 0 : h;
    }

    private JSONObject probePoint(float f, long previous, boolean enabled, int point)
            throws Exception {
        ui(
                () -> {
                    a.showControls(true);
                    return true;
                });
        await(
                "visible timeline",
                () ->
                        a.playbackControls.timeline.isShown()
                                && a.playbackControls.timeline.getWidth() > 150,
                4000);
        long down = SystemClock.uptimeMillis();
        touch(MotionEvent.ACTION_DOWN, Math.max(.02f, f - .03f), down);
        touch(MotionEvent.ACTION_MOVE, f, down);
        try {
            await(
                    "actual touch reached requested target",
                    () ->
                            Math.abs(
                                            a.playbackControls.timeline.getProgress()
                                                            / (float)
                                                                    a.playbackControls.timeline
                                                                            .getMax()
                                                    - f)
                                    < .035f,
                    2500);
            if (!enabled) {
                Thread.sleep(1600);
                require(
                        ui(
                                () -> {
                                    for (String name :
                                            new String[] {
                                                "seekFramePreview", "seekPreviewAnchor"
                                            }) {
                                        Field v = PlaybackControls.class.getDeclaredField(name);
                                        v.setAccessible(true);
                                        if (v.get(a.playbackControls) != null) return false;
                                    }
                                    return panel() == null;
                                }),
                        "disabled mode created a preview worker/panel");
                return new JSONObject().put("off_no_worker_or_panel", true);
            }
            await(
                    "visible same-target nonempty pixels",
                    () -> {
                        long h = pixels(picture());
                        if (h == 0 || h == previous) return false;
                        String time =
                                ((TextView) panel().getChildAt(1))
                                        .getText()
                                        .toString()
                                        .replace("约", "")
                                        .trim();
                        String[] t = time.split(":");
                        if (t.length != 2) return false;
                        int sampled = (Integer.parseInt(t[0]) * 60 + Integer.parseInt(t[1])) * 1000;
                        return Math.abs(a.playbackControls.timeline.getProgress() - sampled)
                                <= 3500;
                    },
                    18000);
            JSONObject info =
                    ui(
                            () -> {
                                SeekBar rail = a.playbackControls.timeline;
                                Bitmap image = picture();
                                ViewGroup p = panel();
                                Rect box = new Rect(), track = new Rect(), root = new Rect();
                                require(
                                        p.getGlobalVisibleRect(box)
                                                && rail.getGlobalVisibleRect(track)
                                                && a.root.getGlobalVisibleRect(root),
                                        "preview not actually visible");
                                Rect thumb = rail.getThumb().getBounds();
                                float x =
                                        track.left
                                                + (rail.getPaddingLeft()
                                                                - rail.getThumbOffset()
                                                                + thumb.exactCenterX())
                                                        * track.width()
                                                        / rail.getWidth();
                                float y =
                                        track.top
                                                + (rail.getPaddingTop() + thumb.exactCenterY())
                                                        * track.height()
                                                        / rail.getHeight();
                                require(
                                        root.contains(box)
                                                && box.bottom <= y + 1
                                                && y - box.bottom <= a.dp(38)
                                                && x >= box.left - 4
                                                && x <= box.right + 4
                                                && Math.abs(x - box.exactCenterX()) <= a.dp(5),
                                        "panel not centered above actual thumb: "
                                                + box
                                                + " vs "
                                                + x
                                                + ","
                                                + y);
                                return new JSONObject()
                                        .put("target_ms", rail.getProgress())
                                        .put("caption", ((TextView) p.getChildAt(1)).getText())
                                        .put("frame_width", image.getWidth())
                                        .put("frame_height", image.getHeight())
                                        .put("pixels", pixels(image))
                                        .put("window", box.flattenToString())
                                        .put("thumb_x", x)
                                        .put("thumb_y", y)
                                        .put("elapsed_ms", SystemClock.uptimeMillis() - down);
                            });
            Bitmap shot = getUiAutomation().takeScreenshot();
            require(shot != null, "screenshot unavailable");
            File file = new File(output, "stop-" + point + ".png");
            try (FileOutputStream out = new FileOutputStream(file)) {
                shot.compress(Bitmap.CompressFormat.PNG, 95, out);
            } finally {
                shot.recycle();
            }
            return info.put("screenshot", file.toString());
        } finally {
            touch(MotionEvent.ACTION_CANCEL, f, down);
        }
    }

    @Override
    public void onStart() {
        Bundle report = new Bundle();
        int code = Activity.RESULT_CANCELED;
        try (AssetsServer server = new AssetsServer()) {
            String type = args.getString("source", "mp4"), expect = args.getString("expect", "on");
            require(type.equals("mp4") || type.equals("hls"), "source must be mp4 or hls");
            require(expect.equals("on") || expect.equals("off"), "expect must be on or off");
            boolean enabled = expect.equals("on");
            getTargetContext()
                    .startActivity(
                            new Intent(getTargetContext(), MainActivity.class)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(
                    "normal app entry",
                    () -> a != null && a.layoutReady && a.hasWindowFocus(),
                    20000);
            require(
                    ui(
                            () ->
                                    !a.privateMode
                                            && !a.switchingPrivacy
                                            && a.player == null
                                            && a.activeLine == null
                                            && a.activeEpisode == null
                                            && a.playingBookmark == null),
                    "run from the ordinary idle home screen");
            require(
                    ui(() -> a.prefs.getBoolean(Prefs.TV_SEEK_PREVIEW, true) == enabled),
                    "user preview switch differs from expected; left unchanged");
            output =
                    new File(
                            getTargetContext().getExternalFilesDir(null),
                            "seek-fixture/"
                                    + type
                                    + "-"
                                    + expect
                                    + "-"
                                    + System.currentTimeMillis());
            require(output.mkdirs(), "evidence directory");
            String asset = type.equals("mp4") ? "/ridge.mp4" : "/ridge.m3u8";
            ui(
                    () -> {
                        Cms.Site s = new Cms.Site();
                        s.key = "test-local-seek";
                        s.api = server.base();
                        s.name = "本地样片";
                        Cms.Video v = new Cms.Video();
                        v.title = "本地验收样片";
                        Cms.Episode e = new Cms.Episode();
                        e.name = "正片";
                        e.url = server.base() + asset;
                        a.openPlayer(s, v, e);
                        return true;
                    });
            await(
                    "normal playback first frame",
                    () ->
                            a.prepared
                                    && a.player != null
                                    && a.player.isPlaying()
                                    && a.player.getDuration() > 60000
                                    && a.player.hasRenderedFirstFrameOnCurrentSurface(),
                    25000);
            sendKeyDownUpSync(KeyEvent.KEYCODE_MEDIA_PAUSE);
            await("pause actual position", () -> a.player != null && !a.player.isPlaying(), 4500);
            require(
                    ui(
                            () ->
                                    a.activeLine == null
                                            && a.activeEpisode == null
                                            && a.playingBookmark == null),
                    "fixture cannot own a history record");
            JSONObject first = probePoint(.265625f, 0, enabled, 1),
                    second = probePoint(.71875f, first.optLong("pixels"), enabled, 2);
            result.put("passed", true)
                    .put("source", type)
                    .put("enabled", enabled)
                    .put("first", first)
                    .put("second", second)
                    .put("http_requests", server.reads.get())
                    .put("range_requests", server.ranges.get())
                    .put("output", output);
            code = Activity.RESULT_OK;
        } catch (Throwable t) {
            report.putString("error", android.util.Log.getStackTraceString(t));
        } finally {
            try {
                if (a != null)
                    ui(
                            () -> {
                                if (a.player != null) a.releasePlayer();
                                a.finish();
                                return true;
                            });
            } catch (Exception ignored) {
            }
            try {
                if (scratch != null) removeScratch(scratch, scratch);
            } catch (Exception cleanup) {
                report.putString("cleanup", cleanup.toString());
            }
            report.putString("result", result.toString());
            finish(code, report);
        }
    }
}
