package com.pilipala.marcomovie;

import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Future;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** Bounded parallel reads for original-quality Quark files served in small HTTP 206 slices. */
final class QuarkRangeReadAhead implements AutoCloseable {
    private static final int LANES = 2;
    private static final ThreadPoolExecutor WORKERS =
            new ThreadPoolExecutor(
                    LANES,
                    LANES,
                    15,
                    TimeUnit.SECONDS,
                    // A seek can cancel a request while its socket still waits on the origin.
                    // New playback must fall back immediately instead of queuing behind it.
                    new SynchronousQueue<>(),
                    job -> {
                        Thread thread = new Thread(job, "tv-quark-range");
                        thread.setDaemon(true);
                        return thread;
                    });

    static {
        WORKERS.allowCoreThreadTimeOut(true);
    }

    static boolean suitableSlice(long total, long size) {
        return total >= 256L * 1024 * 1024 && size >= 64 * 1024 && size <= 1024 * 1024;
    }

    static boolean applies(DataSpec spec, long[] range) {
        Uri uri = spec.uri;
        if (spec.httpMethod != DataSpec.HTTP_METHOD_GET
                || spec.length != C.LENGTH_UNSET
                || !ProxyAddress.isLoopbackHost(uri.getHost())
                || !"/proxy".equals(uri.getPath())
                || range[0] != spec.position
                || range[1] >= range[2] - 1) return false;
        long size = range[1] - range[0] + 1;
        if (!suitableSlice(range[2], size)) return false;
        String query = uri.getEncodedQuery();
        if (query != null) {
            for (String pair : query.split("&")) {
                if ("do=quark".equalsIgnoreCase(pair)) return true;
            }
        }
        return false;
    }

    interface RangeReader {
        byte[] read(long start, int count) throws IOException;
    }

    private final RangeReader reader;
    private final long limit;
    private final int stride;
    private final ArrayDeque<Future<byte[]>> pending = new ArrayDeque<>();
    private long nextConsume;
    private long nextRequest;

    static QuarkRangeReadAhead forProxy(
            DataSource.Factory factory,
            DataSpec spec,
            long[] range,
            List<TransferListener> listeners,
            String etag) {
        List<TransferListener> snapshot = new ArrayList<>(listeners);
        return new QuarkRangeReadAhead(
                range[1] + 1,
                range[2],
                (int) (range[1] - range[0] + 1),
                (start, count) ->
                        readProxyRange(factory, spec, snapshot, etag, range[2], start, count));
    }

    QuarkRangeReadAhead(long start, long limit, int stride, RangeReader reader) {
        this.nextConsume = this.nextRequest = start;
        this.limit = limit;
        this.stride = stride;
        this.reader = reader;
    }

    // Fill only when the decoder actually reads past the first response. Sniffing and short
    // seeks therefore do not spawn requests. A failed speculative slice resumes via the normal
    // range reader at the exact unconsumed offset.
    byte[] take(long offset) throws IOException {
        if (offset != nextConsume) return null;
        fill();
        Future<byte[]> first = pending.peekFirst();
        if (first == null) return null;
        try {
            byte[] bytes = first.get();
            pending.removeFirst();
            if (bytes != null) {
                nextConsume += bytes.length;
                fill();
            }
            return bytes;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("Interrupted during range read");
        } catch (ExecutionException e) {
            return null;
        }
    }

    private void fill() {
        while (pending.size() < LANES && nextRequest < limit) {
            final long start = nextRequest;
            final int count = (int) Math.min(stride, limit - start);
            try {
                pending.addLast(WORKERS.submit(() -> reader.read(start, count)));
            } catch (RejectedExecutionException busy) {
                break;
            }
            nextRequest += count;
        }
    }

    private static byte[] readProxyRange(
            DataSource.Factory factory,
            DataSpec spec,
            List<TransferListener> listeners,
            String etag,
            long total,
            long start,
            int count)
            throws IOException {
        DataSource source = factory.createDataSource();
        for (TransferListener listener : listeners) source.addTransferListener(listener);
        long end = start + count - 1;
        Map<String, String> headers = new LinkedHashMap<>(spec.httpRequestHeaders);
        headers.put(MoviePlayer.ChunkedProxyDataSource.HEADER_CHUNKED_CLIENT, "1");
        headers.put("Range", "bytes=" + start + "-" + end);
        // An explicit bounded Range with no DataSpec skip lets us reject an ignored Range (HTTP
        // 200) immediately, even when the decoder is reading many gigabytes into the file.
        DataSpec slice =
                spec.buildUpon()
                        .setPosition(0)
                        .setLength(C.LENGTH_UNSET)
                        .setHttpRequestHeaders(headers)
                        .build();
        try {
            source.open(slice);
            long[] range =
                    MoviePlayer.ChunkedProxyDataSource.parseResponseContentRange(
                            source.getResponseHeaders());
            if (range == null
                    || range[0] != start
                    || range[1] != end
                    || range[2] != total
                    || (etag != null && !etag.equals(etag(source.getResponseHeaders()))))
                return null;
            byte[] bytes = new byte[count];
            int done = 0;
            while (done < count && !Thread.currentThread().isInterrupted()) {
                int n = source.read(bytes, done, count - done);
                if (n <= 0) return null;
                done += n;
            }
            return done == count ? bytes : null;
        } finally {
            source.close();
        }
    }

    static String etag(Map<String, List<String>> headers) {
        for (Map.Entry<String, List<String>> entry : headers.entrySet()) {
            if ("ETag".equalsIgnoreCase(entry.getKey()) && !entry.getValue().isEmpty())
                return entry.getValue().get(0);
        }
        return null;
    }

    @Override
    public void close() {
        for (Future<byte[]> job : pending) job.cancel(true);
        pending.clear();
    }
}
