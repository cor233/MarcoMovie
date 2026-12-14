package com.pilipala.marcomovie;

import android.app.Activity;
import android.app.Dialog;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.TextView;
import androidx.recyclerview.widget.RecyclerView;
import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.Locale;
import java.util.TreeSet;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** On-device remote key regression for the live guide and drawer. */
public final class LiveReReviewProbe extends Instrumentation {
    private static final String FIRST_GROUP = "少量频道";
    private final CountDownLatch launched = new CountDownLatch(1);
    private MainActivity activity;
    private boolean coldOnly;

    @Override
    public void onCreate(Bundle args) {
        super.onCreate(args);
        coldOnly = args != null && Boolean.parseBoolean(args.getString("coldOnly", "false"));
        start();
    }

    @Override
    public void callActivityOnCreate(Activity instance, Bundle state) {
        super.callActivityOnCreate(instance, state);
        if (instance instanceof MainActivity) {
            activity = (MainActivity) instance;
            launched.countDown();
        }
    }

    @Override
    public void onStart() {
        Bundle results = new Bundle();
        Context context = getTargetContext();
        SharedPreferences fixturePrefs = context.getSharedPreferences("codex_live_review_probe", 0);
        SharedPreferences orderPrefs = context.getSharedPreferences(LivePreferences.ORDER_PREF_FILE, 0);
        String originalOrders = orderPrefs.getString(LivePreferences.KEY_GROUP_ORDERS_JSON, null);
        try (ServerSocket server = new ServerSocket(0, 20, InetAddress.getByName("127.0.0.1"))) {
            context.startActivity(new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            check(launched.await(20, TimeUnit.SECONDS), "Activity launched");
            waitFor(() -> activity.layoutReady && activity.hasWindowFocus(), 20_000, "Activity ready");
            String base = "http://127.0.0.1:" + server.getLocalPort();
            startFixture(server, catalogue(base), media());
            fixturePrefs.edit().clear().putString(Prefs.LIVE_URL, base + "/guide.m3u")
                    .putString(Prefs.LIVE_NAME, "频道页测试源").putBoolean(Prefs.LIVE_MERGE_SOURCES, false)
                    .putBoolean(Prefs.LIVE_HIGH_QUALITY, false).commit();
            MainActivity a = activity;
            SharedPreferences originalPrefs = a.prefs;
            Cms.Config originalConfig = a.config;
            boolean originalPrivateMode = a.privateMode;
            try {
                runOnMainSync(() -> {
                    if (a.startupIntro != null) a.startupIntro.cancel();
                    a.config = new Cms.Config();
                    a.prefs = fixturePrefs;
                    a.privateMode = true;
                    if (!coldOnly) LivePreferences.setGroupCustomOrderKeys(a, FIRST_GROUP, Collections.emptyList());
                    a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                });
                waitFor(() -> {
                    View entry = a.getWindow().getDecorView().findViewWithTag("nav-live");
                    return a.current != null && a.current.home && entry != null && entry.requestFocus();
                }, 6000, "Focus the HomeDock live entry");
                long begin = SystemClock.elapsedRealtime();
                key(KeyEvent.KEYCODE_DPAD_CENTER);
                waitFor(() -> focusedRow(guideRows()) == 0, 10_000, "First channel row focused");
                results.putLong("first_channel_focus_ms", SystemClock.elapsedRealtime() - begin);
                check(ui(() -> a.liveSession.epgLoading), "First channel focused before XMLTV completed");
                if (!coldOnly) {
                    headerFade(results);
                    retryFocus(results);
                    reorderFocus(results);
                    drawerNumber(results);
                }
            } finally {
                runOnMainSync(() -> {
                    TvLiveChannelDrawer.dismissIfShowing();
                    a.releasePlayer();
                    a.prefs = originalPrefs;
                    a.config = originalConfig;
                    a.privateMode = originalPrivateMode;
                    a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                });
            }
            results.putString("summary", "PASS live fix re-review");
        } catch (Exception | AssertionError failure) {
            results.putString("error", android.util.Log.getStackTraceString(failure));
        } finally {
            if (!coldOnly) orderPrefs.edit().putString(LivePreferences.KEY_GROUP_ORDERS_JSON, originalOrders).commit();
            fixturePrefs.edit().clear().commit();
        }
        writeResults(context, results);
        finish(results.containsKey("error") ? Activity.RESULT_CANCELED : Activity.RESULT_OK, results);
    }

    private void headerFade(Bundle results) throws Exception {
        key(KeyEvent.KEYCODE_1);
        waitFor(() -> headerEnd().getAlpha() == 0f, 800, "P3 digits fade out the guide header actions");
        key(KeyEvent.KEYCODE_BACK);
        waitFor(() -> headerEnd().getAlpha() == 1f, 800, "P3 cancel restores the guide header actions");
        results.putBoolean("p3_header_fade", true);
    }

    private View headerEnd() {
        return (View) activity.root.findViewWithTag("v17-live-more").getParent();
    }

    private void retryFocus(Bundle results) throws Exception {
        key(KeyEvent.KEYCODE_GUIDE);
        waitFor(() -> {
            View retry = dialogView("live-epg-retry");
            return retry != null && retry.hasFocus();
        }, 9000, "F1 the empty failed guide focuses Retry");
        runOnMainSync(() -> check(dialogView("live-epg-day-offset-0").requestFocus(), "Focus today's tab"));
        key(KeyEvent.KEYCODE_DPAD_DOWN);
        waitFor(() -> dialogView("live-epg-retry").hasFocus(), 3000, "F1 date tab DOWN reaches Retry");
        results.putBoolean("f1_retry_focused", true);
        key(KeyEvent.KEYCODE_BACK);
        waitFor(() -> activity.hasWindowFocus() && focusedRow(guideRows()) == 0,
                3000, "Focus returns to the guide");
    }

    private void reorderFocus(Bundle results) throws Exception {
        long down = SystemClock.uptimeMillis();
        sendKeySync(new KeyEvent(down, down, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MENU, 0));
        sendKeySync(new KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MENU, 0));
        waitFor(() -> findText(dialogView(null), "调整频道顺序") != null, 4000, "Open channel action menu");
        waitFor(() -> findText(dialogView(null), "调整频道顺序").requestFocus(), 3000, "Focus reorder action");
        key(KeyEvent.KEYCODE_DPAD_CENTER);
        waitFor(() -> dialogView(null) == null && focusedRow(guideRows()) == 0, 4000, "Enter channel reorder");
        key(KeyEvent.KEYCODE_DPAD_LEFT);
        check(ui(() -> focusedRow(guideRows()) == 0), "F3 reorder retains row on LEFT");
        key(KeyEvent.KEYCODE_DPAD_RIGHT);
        check(ui(() -> focusedRow(guideRows()) == 0), "F3 reorder retains row on RIGHT");
        results.putBoolean("f3_reorder_left_right", true);
        key(KeyEvent.KEYCODE_DPAD_DOWN);
        waitFor(() -> {
            RecyclerView rows = guideRows();
            TvLiveChannelAdapter adapter = (TvLiveChannelAdapter) rows.getAdapter();
            return focusedRow(rows) == 1 && "测试频道 1".equals(adapter.rowAt(1).name)
                    && hasRowNumber(rows, 0, "001") && hasRowNumber(rows, 1, "002");
        }, 4000, "P3 moving a channel immediately refreshes both visible numbers");
        results.putBoolean("p3_both_row_numbers_updated", true);
        key(KeyEvent.KEYCODE_BACK);
        waitFor(() -> focusedRow(guideRows()) == 1, 4000, "Finish channel reorder");
        key(KeyEvent.KEYCODE_DPAD_CENTER);
        waitFor(() -> activity.current.player && activity.prepared, 15_000, "Play the focused live channel");
    }

    private void drawerNumber(Bundle results) throws Exception {
        runOnMainSync(() -> TvLiveChannelDrawer.show(activity));
        waitFor(() -> focusedRow((RecyclerView) dialogView("drawer-channel-list")) >= 0,
                6000, "Drawer channel focused");
        int index = activity.liveSession.index;
        long playback = activity.playbackSessionId;
        int digit = index == 0 ? KeyEvent.KEYCODE_2 : KeyEvent.KEYCODE_1;
        key(digit);
        check(ui(() -> dialogView("live-number").isShown()), "F4 drawer pending number is visible");
        long down = SystemClock.uptimeMillis();
        sendKeySync(new KeyEvent(down, down, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MENU, 0));
        SystemClock.sleep(500);
        sendKeySync(new KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_DOWN,
                KeyEvent.KEYCODE_MENU, 1, 0, -1, 0, KeyEvent.FLAG_LONG_PRESS));
        SystemClock.sleep(1150);
        long up = SystemClock.uptimeMillis();
        sendKeySync(new KeyEvent(down, up, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MENU,
                0, 0, -1, 0, KeyEvent.FLAG_CANCELED | KeyEvent.FLAG_CANCELED_LONG_PRESS));
        check(ui(() -> TvLiveChannelDrawer.isShowing() && !dialogView("live-number").isShown()
                && activity.liveSession.index == index && activity.playbackSessionId == playback),
                "F4 holding MENU past the numeric timeout cancels the pending tune");
        results.putBoolean("f4_drawer_long_menu_no_tune", true);
        key(digit);
        check(ui(() -> dialogView("live-number").isShown()), "F4 drawer receives a new number");
        runOnMainSync(() -> TvLiveEpgDialog.show(activity, activity.liveSession,
                activity.liveSession.channels.get(index), true));
        waitFor(() -> dialogView("live-epg-dialog") != null, 4000, "F4 open programme modal above drawer");
        SystemClock.sleep(1600);
        key(KeyEvent.KEYCODE_BACK);
        waitFor(() -> dialogView("drawer-channel-list") != null, 3000, "F4 return to drawer");
        check(ui(() -> !dialogView("live-number").isShown()
                && activity.liveSession.index == index && activity.playbackSessionId == playback),
                "F4 programme modal cancels the number in the drawer's own window");
        results.putBoolean("f4_drawer_modal_no_tune", true);
    }

    private RecyclerView guideRows() {
        return activity.root == null ? null : activity.root.findViewWithTag("v17-live-channel-list");
    }

    private View dialogView(String tag) {
        Dialog dialog = TvDialogFocusCoordinator.peekTopShowingDialog(activity, null);
        if (dialog == null) return null;
        View root = dialog.getWindow().getDecorView();
        return tag == null ? root : root.findViewWithTag(tag);
    }

    private static View findText(View view, String text) {
        if (view instanceof TextView && text.contentEquals(((TextView) view).getText())) {
            for (View focus = view; focus != null; focus = focus.getParent() instanceof View
                    ? (View) focus.getParent() : null) {
                if (focus.isFocusable()) return focus;
            }
        }
        if (!(view instanceof ViewGroup)) return null;
        ViewGroup group = (ViewGroup) view;
        for (int i = 0; i < group.getChildCount(); i++) {
            View found = findText(group.getChildAt(i), text);
            if (found != null) return found;
        }
        return null;
    }

    private static int focusedRow(RecyclerView rows) {
        if (rows == null || !rows.hasFocus()) return -1;
        RecyclerView.ViewHolder holder = rows.findContainingViewHolder(rows.findFocus());
        return holder == null ? -1 : holder.getBindingAdapterPosition();
    }

    private static boolean hasRowNumber(RecyclerView rows, int position, String number) {
        RecyclerView.ViewHolder holder = rows.findViewHolderForAdapterPosition(position);
        return holder != null && findText(holder.itemView, number) != null;
    }

    private interface Condition {
        boolean test();
    }

    private boolean ui(Condition condition) {
        boolean[] result = {false};
        runOnMainSync(() -> result[0] = condition.test());
        return result[0];
    }

    private void waitFor(Condition condition, long timeout, String message) throws Exception {
        long deadline = SystemClock.elapsedRealtime() + timeout;
        do {
            if (ui(condition)) return;
            SystemClock.sleep(16);
        } while (SystemClock.elapsedRealtime() < deadline);
        throw new AssertionError(message);
    }

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private void key(int code) {
        sendKeyDownUpSync(code);
    }

    private byte[] media() throws IOException {
        try (InputStream in = getContext().getAssets().open("guide.mp4");
                ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            for (int count; (count = in.read(buffer)) >= 0;) out.write(buffer, 0, count);
            return out.toByteArray();
        }
    }

    private static byte[] catalogue(String base) {
        StringBuilder text = new StringBuilder("#EXTM3U x-tvg-url=\"").append(base).append("/epg.xml\"\n");
        for (int n = 1; n <= 2026; n++) {
            String group = n <= 2 ? FIRST_GROUP : n <= 2002 ? "千台频道" : "测试分组 " + ((n - 2003) / 2);
            text.append("#EXTINF:-1 tvg-id=\"probe-").append(n).append("\" group-title=\"").append(group)
                    .append("\",测试频道 ").append(n).append('\n').append(base)
                    .append("/live.mp4?channel=").append(n).append('\n');
        }
        return text.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static void startFixture(ServerSocket server, byte[] playlist, byte[] media) {
        Thread accept = new Thread(() -> {
            while (!server.isClosed()) {
                try {
                    Socket client = server.accept();
                    Thread request = new Thread(() -> respond(client, playlist, media), "live-probe-http");
                    request.setDaemon(true);
                    request.start();
                } catch (IOException closed) {
                    return;
                }
            }
        }, "live-probe-server");
        accept.setDaemon(true);
        accept.start();
    }

    private static void respond(Socket client, byte[] playlist, byte[] media) {
        try (Socket socket = client; BufferedReader in = new BufferedReader(
                new InputStreamReader(socket.getInputStream(), StandardCharsets.US_ASCII))) {
            socket.setSoTimeout(2000);
            String request = in.readLine();
            if (request == null) return;
            OutputStream out = socket.getOutputStream();
            if (request.contains("/epg.xml")) {
                SystemClock.sleep(3500);
                out.write("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        .getBytes(StandardCharsets.US_ASCII));
                return;
            }
            boolean isPlaylist = request.contains("/guide.m3u");
            byte[] bytes = isPlaylist ? playlist : media;
            boolean partial = false;
            int start = 0;
            for (String line; (line = in.readLine()) != null && !line.isEmpty();) {
                String header = line.toLowerCase(Locale.ROOT);
                if (header.startsWith("range: bytes=")) {
                    start = Math.min(bytes.length - 1, Integer.parseInt(header.substring(13).split("-")[0]));
                    partial = true;
                }
            }
            String status = partial ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK";
            String range = partial ? "Content-Range: bytes " + start + "-" + (bytes.length - 1)
                    + "/" + bytes.length + "\r\n" : "";
            out.write((status + "\r\n" + range + "Content-Type: "
                    + (isPlaylist ? "audio/x-mpegurl; charset=UTF-8" : "video/mp4") + "\r\nContent-Length: "
                    + (bytes.length - start) + "\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
            if (!request.startsWith("HEAD ")) out.write(bytes, start, bytes.length - start);
        } catch (IOException ignored) {
            // The player can close a range request while switching or leaving playback.
        }
    }

    private static void writeResults(Context context, Bundle results) {
        File file = new File(context.getExternalFilesDir(null), "codex-live-rereview-result.txt");
        try (FileOutputStream out = new FileOutputStream(file)) {
            for (String key : new TreeSet<>(results.keySet())) {
                out.write((key + "=" + String.valueOf(results.get(key)) + "\n").getBytes(StandardCharsets.UTF_8));
            }
        } catch (IOException failure) {
            android.util.Log.w("LiveReReviewProbe", "Could not save probe results", failure);
        }
    }
}
