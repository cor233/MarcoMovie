package com.pilipala.marcomovie;

import java.io.InterruptedIOException;
import java.net.HttpURLConnection;
import java.util.Set;
import java.util.concurrent.*;

/** Cancellation reaches host-managed sockets, including requests made on the JS thread.
 * Third-party native networking is outside this scope and retains its own timeouts. */
final class RequestScope {
    private static final ThreadLocal<RequestScope> CURRENT = new ThreadLocal<>();
    private static final ExecutorService CLOSER =
            Executors.newFixedThreadPool(
                    2,
                    r -> {
                        Thread t = new Thread(r, "movie-request-close");
                        t.setDaemon(true);
                        return t;
                    });
    final Set<HttpURLConnection> connections =
            java.util.Collections.newSetFromMap(
                    new ConcurrentHashMap<HttpURLConnection, Boolean>());
    final Set<Runnable> cancelListeners =
            java.util.Collections.newSetFromMap(new ConcurrentHashMap<Runnable, Boolean>());
    volatile boolean cancelled;
    volatile boolean searchFastFail;
    volatile long deadlineNano;

    void configureSearchBudget(long timeoutMs) {
        this.searchFastFail = true;
        if (timeoutMs > 0L) {
            this.deadlineNano = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        }
    }

    static boolean isSearchFastFail() {
        RequestScope scope = CURRENT.get();
        return scope != null && scope.searchFastFail;
    }

    static int remainingBudgetMs() {
        RequestScope scope = CURRENT.get();
        if (scope == null || scope.deadlineNano <= 0L) return Integer.MAX_VALUE;
        long remMs = TimeUnit.NANOSECONDS.toMillis(scope.deadlineNano - System.nanoTime());
        return (int) Math.max(0L, Math.min(Integer.MAX_VALUE, remMs));
    }

    static int boundedTimeoutMs(int defaultMs, int minMs) {
        RequestScope scope = CURRENT.get();
        if (scope == null || scope.deadlineNano <= 0L) return defaultMs;
        int rem = remainingBudgetMs();
        if (rem <= 0) return minMs;
        return Math.max(minMs, Math.min(defaultMs, rem));
    }

    static RequestScope current() {
        return CURRENT.get();
    }

    static void checkCurrent() throws InterruptedIOException {
        RequestScope scope = CURRENT.get();
        if (scope != null) scope.check();
        else if (Thread.currentThread().isInterrupted())
            throw new InterruptedIOException("Request cancelled");
    }

    static void onCancel(Runnable listener) {
        RequestScope scope = CURRENT.get();
        if (scope != null && listener != null) {
            scope.cancelListeners.add(listener);
            if (scope.cancelled && scope.cancelListeners.remove(listener)) {
                listener.run();
            }
        }
    }

    static void offCancel(Runnable listener) {
        RequestScope scope = CURRENT.get();
        if (scope != null && listener != null) {
            scope.cancelListeners.remove(listener);
        }
    }

    <T> T call(Callable<T> work) throws Exception {
        RequestScope previous = CURRENT.get();
        if (previous == null) {
            Thread.interrupted();
        }
        CURRENT.set(this);
        try {
            check();
            return work.call();
        } finally {
            if (previous == null) {
                CURRENT.remove();
                Thread.interrupted();
            } else {
                CURRENT.set(previous);
            }
        }
    }

    void check() throws InterruptedIOException {
        if (cancelled || Thread.currentThread().isInterrupted())
            throw new InterruptedIOException("Request cancelled");
    }

    void attachConnection(HttpURLConnection connection) throws InterruptedIOException {
        if (connection == null) return;
        check();
        connections.add(connection);
        if (cancelled) {
            connections.remove(connection);
            CLOSER.execute(connection::disconnect);
            throw new InterruptedIOException("Request cancelled");
        }
    }

    void detachConnection(HttpURLConnection connection) {
        if (connection != null) connections.remove(connection);
    }

    static void attach(HttpURLConnection connection) throws InterruptedIOException {
        RequestScope scope = CURRENT.get();
        if (scope != null) {
            scope.attachConnection(connection);
        }
    }

    static void detach(HttpURLConnection connection) {
        RequestScope scope = CURRENT.get();
        if (scope != null) scope.detachConnection(connection);
    }

    void cancel() {
        cancelled = true;
        for (HttpURLConnection connection : connections)
            if (connections.remove(connection)) CLOSER.execute(connection::disconnect);
        for (Runnable listener : cancelListeners)
            if (cancelListeners.remove(listener)) {
                try {
                    listener.run();
                } catch (Exception ignored) {
                }
            }
    }

    static Future<?> submit(ExecutorService executor, Runnable work) {
        RequestScope scope = new RequestScope();
        FutureTask<Void> task =
                new FutureTask<Void>(
                        () ->
                                scope.call(
                                        () -> {
                                            work.run();
                                            return null;
                                        })) {
                    @Override
                    public boolean cancel(boolean interrupt) {
                        if (isDone()) return false;
                        // Publish cancellation before interrupting a delegate: catching
                        // InterruptedException clears its thread flag and may otherwise let it
                        // start a fallback request before FutureTask.cancel returns.
                        scope.cancelled = true;
                        boolean result = super.cancel(interrupt);
                        if (result) scope.cancel();
                        return result;
                    }
                };
        executor.execute(task);
        return task;
    }
}
