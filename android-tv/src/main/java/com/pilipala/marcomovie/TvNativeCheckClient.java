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
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructPollfd;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.net.SocketTimeoutException;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/** Owned by one background worker. Each binding has its own mailbox so late replies cannot cross runs. */
final class TvNativeCheckClient implements AutoCloseable {
    private static final int CONNECTED = -1, LOST = -2;
    private static final java.util.WeakHashMap<Cms.Config, TvNativeSearchPage.Family> families =
            new java.util.WeakHashMap<>();
    private final Context context;
    private Binding binding;
    private Messenger remote;
    private int sequence;

    TvNativeCheckClient(Context context) {
        this.context = context.getApplicationContext();
    }

    private static TvNativeSearchPage.Family family(Cms.Config cfg) {
        synchronized (families) {
            TvNativeSearchPage.Family family = families.get(cfg);
            if (family == null) {
                family = new TvNativeSearchPage.Family(cfg);
                families.put(cfg, family);
            }
            return family;
        }
    }

    private static boolean useWorker(MainActivity a, Cms.Config cfg, Cms.Site site) {
        if (cfg == null || site == null || !TvNativeCheckService.handles(site)) return false;
        if (TvNativeSearchPage.affected(site.type, site.api)) return true;
        // Existing private-space engines retain their own configuration and account state.
        if (a.privateMode) return false;
        TvNativeSearchPage.Family candidates = family(cfg);
        java.io.File files = a.getApplication().getFilesDir();
        TvNativeSearchPage.Family.Cache cached =
                declaration -> CspEngine.selectedContentId(files, declaration);
        long now = SystemClock.elapsedRealtime();
        return candidates.contains(site.primaryJar(cfg), cached, now)
                || candidates.contains(site.defaultJar(cfg), cached, now);
    }

    static Cms.Listing fetchPage(
            MainActivity activity, TvSearchContext scope, Cms.Site site, String term, int page)
            throws Exception {
        Cms.Config snapshot = activity.config;
        if (!scope.matches(snapshot, activity.privateMode, activity.engineEpoch)
                || Thread.currentThread().isInterrupted()) throw new InterruptedException();
        String raw;
        if (activity.isTvDevice() && useWorker(activity, snapshot, site)) {
            if (!activity.prefs.getBoolean(Prefs.EXPERIMENTAL_CSP, true))
                throw new IOException("此来源的扩展插件已关闭");
            try (TvNativeCheckClient client = new TvNativeCheckClient(activity)) {
                raw =
                        client.searchPage(
                                snapshot,
                                site,
                                term,
                                page,
                                () ->
                                        scope.matches(
                                                activity.config,
                                                activity.privateMode,
                                                activity.engineEpoch));
            }
        } else {
            SourceEngine direct = SourceController.engine(activity, site, scope);
            if (!scope.matches(activity.config, activity.privateMode, activity.engineEpoch)
                    || Thread.currentThread().isInterrupted()) throw new InterruptedException();
            raw = direct.search(term, page);
        }
        if (!scope.matches(activity.config, activity.privateMode, activity.engineEpoch)
                || Thread.currentThread().isInterrupted()) throw new InterruptedException();
        return Cms.listing(raw);
    }

    private static final class Binding implements ServiceConnection {
        final LinkedBlockingQueue<Message> events = new LinkedBlockingQueue<>();
        final Messenger reply =
                new Messenger(
                        new Handler(
                                Looper.getMainLooper(),
                                msg -> {
                                    events.offer(Message.obtain(msg));
                                    return true;
                                }));

        @Override
        public void onServiceConnected(ComponentName name, IBinder service) {
            events.offer(Message.obtain(null, CONNECTED, new Messenger(service)));
        }

        @Override
        public void onServiceDisconnected(ComponentName name) {
            events.offer(Message.obtain(null, LOST));
        }
    }

    private boolean connect() throws InterruptedException {
        if (binding != null) return remote != null;
        Binding next = new Binding();
        if (!context.bindService(
                new Intent(context, TvNativeCheckService.class), next, Context.BIND_AUTO_CREATE))
            return false;
        binding = next;
        Message ready = binding.events.poll(10, TimeUnit.SECONDS);
        if (ready == null || ready.what != CONNECTED) {
            close();
            return false;
        }
        remote = (Messenger) ready.obj;
        return true;
    }

    private interface Current {
        boolean valid();
    }

    private String searchPage(
            Cms.Config config, Cms.Site site, String term, int page, Current scope)
            throws Exception {
        if (!connect()) throw new IOException("来源搜索进程未能连接");
        if (!scope.valid() || Thread.currentThread().isInterrupted())
            throw new InterruptedException();
        Message query = Message.obtain(null, TvNativeCheckService.SEARCH_PAGE);
        query.replyTo = binding.reply;
        Bundle data = TvNativeCheckService.request(config, site);
        data.putString("term", term);
        data.putInt("page", page);
        long until = SystemClock.elapsedRealtime() + 30_000;
        data.putLong("until", until);
        ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
        boolean completed = false;
        try (ParcelFileDescriptor.AutoCloseInputStream input =
                        new ParcelFileDescriptor.AutoCloseInputStream(pipe[0]);
                ParcelFileDescriptor write = pipe[1]) {
            data.putParcelable("output", write);
            query.setData(data);
            remote.send(query);
            write.close(); // Only the service holds a writer now. Process death gives the reader
            // EOF.
            StructPollfd fd = new StructPollfd();
            fd.fd = pipe[0].getFileDescriptor();
            fd.events = (short) OsConstants.POLLIN;
            StructPollfd[] fds = {fd};
            String pageJson =
                    TvNativeSearchPage.read(
                            new FilterInputStream(input) {
                                private void await() throws IOException {
                                    while (!Thread.currentThread().isInterrupted()
                                            && scope.valid()) {
                                        long left = until - SystemClock.elapsedRealtime();
                                        if (left <= 0) throw new SocketTimeoutException("来源搜索超时");
                                        try {
                                            if (Os.poll(fds, (int) Math.min(150, left)) > 0) return;
                                        } catch (ErrnoException e) {
                                            if (e.errno != OsConstants.EINTR)
                                                throw new IOException(e);
                                        }
                                    }
                                    throw new InterruptedIOException("已取消来源搜索");
                                }

                                @Override
                                public int read() throws IOException {
                                    await();
                                    return super.read();
                                }

                                @Override
                                public int read(byte[] b, int off, int n) throws IOException {
                                    await();
                                    return super.read(b, off, n);
                                }
                            });
            completed = true;
            if (android.util.Log.isLoggable("MarcoSearchIPC", android.util.Log.DEBUG))
                android.util.Log.d("MarcoSearchIPC", "page received");
            return pageJson;
        } finally {
            if (!completed) {
                if (android.util.Log.isLoggable("MarcoSearchIPC", android.util.Log.DEBUG))
                    android.util.Log.d("MarcoSearchIPC", "page interrupted or unavailable");
                Message cancel = Message.obtain(null, TvNativeCheckService.CANCEL_PAGE);
                cancel.replyTo = binding.reply;
                try {
                    remote.send(cancel);
                } catch (RemoteException ignored) {
                }
            }
        }
    }

    TvSourceCheck.Result search(Cms.Config config, Cms.Site site, String pass)
            throws InterruptedException {
        long started = 0;
        TvSourceCheck.State state = TvSourceCheck.State.BUSY;
        try {
            if (!connect()) return new TvSourceCheck.Result(state, 0, pass, "");
            int id = ++sequence;
            Message query = Message.obtain(null, TvNativeCheckService.SEARCH);
            query.arg1 = id;
            query.replyTo = binding.reply;
            query.setData(TvNativeCheckService.request(config, site));
            remote.send(query);
            long until = SystemClock.elapsedRealtime() + 10000;
            while (true) {
                Message event =
                        binding.events.poll(
                                Math.max(0, until - SystemClock.elapsedRealtime()),
                                TimeUnit.MILLISECONDS);
                if (event == null || event.what == LOST || event.what == CONNECTED) {
                    if (started > 0)
                        state =
                                event == null
                                        ? TvSourceCheck.State.TIMEOUT
                                        : TvSourceCheck.State.ENGINE_EXIT;
                    break;
                }
                if (event.arg1 != id) continue;
                if (event.what == TvNativeCheckService.STARTED) {
                    started = SystemClock.elapsedRealtime();
                    until = started + 8000;
                } else if (event.what == TvNativeCheckService.RESULT && started > 0) {
                    Bundle body = event.getData();
                    state = TvSourceCheck.State.valueOf(body.getString("state", "FAILED"));
                    return new TvSourceCheck.Result(
                            state,
                            SystemClock.elapsedRealtime() - started,
                            pass,
                            body.getString("evidence", ""));
                }
            }
        } catch (RemoteException dead) {
            if (started > 0) state = TvSourceCheck.State.ENGINE_EXIT;
        }
        close();
        return new TvSourceCheck.Result(
                state, started == 0 ? 0 : SystemClock.elapsedRealtime() - started, pass, "");
    }

    @Override
    public void close() {
        if (binding != null) context.unbindService(binding);
        binding = null;
        remote = null;
    }
}
