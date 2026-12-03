package com.pilipala.marcomovie;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.RemoteException;
import android.os.SystemClock;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/** Owned by one background worker. Each binding has its own mailbox so late replies cannot cross runs. */
final class TvNativeCheckClient implements AutoCloseable {
    private static final int CONNECTED = -1, LOST = -2;
    private final Context context;
    private Binding binding;
    private Messenger remote;
    private int sequence;

    TvNativeCheckClient(Context context) { this.context = context.getApplicationContext(); }

    private static final class Binding implements ServiceConnection {
        final LinkedBlockingQueue<Message> events = new LinkedBlockingQueue<>();
        final Messenger reply = new Messenger(new Handler(Looper.getMainLooper(), msg -> {
            events.offer(Message.obtain(msg));
            return true;
        }));
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
            events.offer(Message.obtain(null, CONNECTED, new Messenger(service)));
        }
        @Override public void onServiceDisconnected(ComponentName name) {
            events.offer(Message.obtain(null, LOST));
        }
    }

    TvSourceCheck.Result search(Cms.Config config, Cms.Site site, String pass) throws InterruptedException {
        long started = 0;
        TvSourceCheck.State state = TvSourceCheck.State.BUSY;
        try {
            if (binding == null) {
                Binding next = new Binding();
                if (!context.bindService(new Intent(context, TvNativeCheckService.class), next, Context.BIND_AUTO_CREATE))
                    return new TvSourceCheck.Result(state, 0, pass, "");
                binding = next;
                Message ready = binding.events.poll(10, TimeUnit.SECONDS);
                if (ready == null || ready.what != CONNECTED) {
                    close();
                    return new TvSourceCheck.Result(state, 0, pass, "");
                }
                remote = (Messenger) ready.obj;
            }
            int id = ++sequence;
            Message query = Message.obtain(null, TvNativeCheckService.SEARCH);
            query.arg1 = id;
            query.replyTo = binding.reply;
            query.setData(TvNativeCheckService.request(config, site));
            remote.send(query);
            long until = SystemClock.elapsedRealtime() + 10000;
            while (true) {
                Message event = binding.events.poll(Math.max(0, until - SystemClock.elapsedRealtime()), TimeUnit.MILLISECONDS);
                if (event == null || event.what == LOST || event.what == CONNECTED) {
                    if (started > 0) state = event == null ? TvSourceCheck.State.TIMEOUT : TvSourceCheck.State.ENGINE_EXIT;
                    break;
                }
                if (event.arg1 != id) continue;
                if (event.what == TvNativeCheckService.STARTED) {
                    started = SystemClock.elapsedRealtime();
                    until = started + 8000;
                } else if (event.what == TvNativeCheckService.RESULT && started > 0) {
                    Bundle body = event.getData();
                    state = TvSourceCheck.State.valueOf(body.getString("state", "FAILED"));
                    return new TvSourceCheck.Result(state, SystemClock.elapsedRealtime() - started, pass, body.getString("evidence", ""));
                }
            }
        } catch (RemoteException dead) {
            if (started > 0) state = TvSourceCheck.State.ENGINE_EXIT;
        }
        close();
        return new TvSourceCheck.Result(state, started == 0 ? 0 : SystemClock.elapsedRealtime() - started, pass, "");
    }

    @Override public void close() {
        if (binding != null) context.unbindService(binding);
        binding = null;
        remote = null;
    }
}
