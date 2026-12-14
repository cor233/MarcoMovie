package com.pilipala.marcomovie;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * On-demand Blu-ray / DVD / video {@code .iso} streaming proxy for Android Mobile.
 *
 * <p>Direct Java counterpart to Marco Movie's Flutter/iOS/macOS {@code BlurayIsoProxy}, optimized
 * for high-latency cloud-drive HTTP proxies (e.g. Quark/FTY local proxies and {@link
 * CloudMediaProxy}):
 *
 * <ul>
 *   <li>Fast-paths disguised container files (MKV/MP4/TS/M2TS/AVI/FLV renamed to {@code .iso}) on
 *       the very first block read so they stream directly without overhead.
 *   <li>Mounts UDF 2.50 (ECMA-167, including Type 2 Metadata Partitions) and ISO-9660 / Joliet
 *       (ECMA-119) volumes using aligned {@code 256 KiB} block-cached Range reads (typically 2-3
 *       HTTP requests total) with full 64-bit {@code long} offsets for multi-gigabyte UHD discs.
 *   <li>Parses {@code BDMV/PLAYLIST/*.mpls} (filtering suspected fake loop playlists), falls back
 *       to largest {@code BDMV/STREAM/*.m2ts}, DVD {@code VIDEO_TS/VTS_XX_1..9.VOB}, or largest
 *       embedded video file, and serves a clean virtual HTTP 206 byte stream using continuous
 *       single-connection extent streaming.
 * </ul>
 */
final class BlurayIsoProxy implements Closeable {
    static final int SECTOR_SIZE = 2048;
    static final int MOUNT_BLOCK_SIZE = 256 * 1024;
    static final int MAX_CACHED_MOUNT_BLOCKS = 16;
    static final long DEFAULT_MOUNT_TIMEOUT_MS = 12_000L;
    private static final int STREAM_COPY_BUFFER_BYTES = 64 * 1024;
    private static final int MAX_CONCURRENT_REQUESTS = 16;
    private static final int MAX_REDIRECTS = 8;

    private static final Set<String> ORIGIN_BOUND_HEADERS =
            Collections.unmodifiableSet(
                    new HashSet<>(
                            Arrays.asList(
                                    "authorization",
                                    "proxy-authorization",
                                    "cookie",
                                    "cookie2",
                                    "x-api-key",
                                    "x-emby-token",
                                    "x-plex-token")));

    private static final Pattern CONTENT_RANGE_TOTAL_PATTERN =
            Pattern.compile("^bytes\\s+\\d+-\\d+/(\\d+)$", Pattern.CASE_INSENSITIVE);
    private static final Pattern DVD_VOB_PATTERN =
            Pattern.compile("^VTS_(\\d{2})_([1-9])\\.VOB$", Pattern.CASE_INSENSITIVE);

    static final class BlurayIsoException extends IOException {
        final String code;

        BlurayIsoException(String code, String message) {
            super(message);
            this.code = code == null ? "iso_error" : code;
        }
    }

    static final class IsoExtent {
        final long isoOffset;
        final long length;

        IsoExtent(long isoOffset, long length) {
            this.isoOffset = isoOffset;
            this.length = length;
        }
    }

    static final class IsoFileEntry {
        final String name;
        final long size;
        final List<IsoExtent> extents;
        final byte[] inlineData;

        IsoFileEntry(String name, long size, List<IsoExtent> extents, byte[] inlineData) {
            this.name = name;
            this.size = size;
            this.extents =
                    extents == null
                            ? Collections.<IsoExtent>emptyList()
                            : Collections.unmodifiableList(new ArrayList<>(extents));
            this.inlineData = inlineData;
        }
    }

    static final class IsoDirEntry {
        final String name;
        final boolean isDir;
        final IsoFileEntry file;

        IsoDirEntry(String name, boolean isDir, IsoFileEntry file) {
            this.name = name;
            this.isDir = isDir;
            this.file = file;
        }
    }

    static final class VirtualSegment {
        final long virtualStart;
        final long virtualEnd;
        final IsoFileEntry file;

        VirtualSegment(long virtualStart, long virtualEnd, IsoFileEntry file) {
            this.virtualStart = virtualStart;
            this.virtualEnd = virtualEnd;
            this.file = file;
        }
    }

    static final class PlaylistResolution {
        final String playlistName;
        final List<IsoFileEntry> files;
        final long totalBytes;
        final String fileExt;
        final String contentType;
        final double durationSeconds;

        PlaylistResolution(
                String playlistName,
                List<IsoFileEntry> files,
                long totalBytes,
                String fileExt,
                String contentType,
                double durationSeconds) {
            this.playlistName = playlistName;
            this.files = Collections.unmodifiableList(new ArrayList<>(files));
            this.totalBytes = totalBytes;
            this.fileExt = fileExt;
            this.contentType = contentType;
            this.durationSeconds = durationSeconds;
        }
    }

    interface IsoRangeReader extends Closeable {
        long totalLength() throws IOException;

        byte[] readAt(long offset, int length) throws IOException;

        void streamRange(
                long isoOffset,
                long length,
                OutputStream out,
                AtomicBoolean cancelled,
                Set<HttpURLConnection> activeConns)
                throws IOException;

        @Override
        void close();
    }

    static final class LocalFileIsoReader implements IsoRangeReader {
        private final File file;
        private RandomAccessFile raf;
        private long cachedLength = -1L;
        private volatile boolean closed;

        LocalFileIsoReader(File file) {
            this.file = file;
        }

        private synchronized RandomAccessFile ensureOpen() throws IOException {
            if (closed) throw new IOException("ISO reader closed");
            if (raf != null) return raf;
            if (file == null || !file.isFile()) {
                throw new IOException("ISO 文件不存在");
            }
            raf = new RandomAccessFile(file, "r");
            cachedLength = raf.length();
            return raf;
        }

        @Override
        public synchronized long totalLength() throws IOException {
            ensureOpen();
            return cachedLength;
        }

        @Override
        public synchronized byte[] readAt(long offset, int length) throws IOException {
            if (closed || offset < 0L || length <= 0) return new byte[0];
            RandomAccessFile f = ensureOpen();
            if (offset >= cachedLength) return new byte[0];
            int want = (int) Math.min(length, cachedLength - offset);
            f.seek(offset);
            byte[] buf = new byte[want];
            int total = 0;
            while (total < want) {
                int n = f.read(buf, total, want - total);
                if (n < 0) break;
                total += n;
            }
            return total == want ? buf : Arrays.copyOf(buf, total);
        }

        @Override
        public void streamRange(
                long isoOffset,
                long length,
                OutputStream out,
                AtomicBoolean cancelled,
                Set<HttpURLConnection> activeConns)
                throws IOException {
            if (closed || isoOffset < 0L || length <= 0L) return;
            try (RandomAccessFile local = new RandomAccessFile(file, "r")) {
                long total = local.length();
                if (isoOffset >= total) return;
                long remaining = Math.min(length, total - isoOffset);
                local.seek(isoOffset);
                byte[] buf = new byte[STREAM_COPY_BUFFER_BYTES];
                while (remaining > 0L && !closed && !cancelled.get()) {
                    int take = (int) Math.min(buf.length, remaining);
                    int n = local.read(buf, 0, take);
                    if (n < 0) break;
                    out.write(buf, 0, n);
                    remaining -= n;
                }
            }
        }

        @Override
        public synchronized void close() {
            closed = true;
            if (raf != null) {
                try {
                    raf.close();
                } catch (Throwable ignored) {
                }
                raf = null;
            }
        }
    }

    static final class HttpRangeIsoReader implements IsoRangeReader {
        private final URI initialUri;
        private final Map<String, String> headers;
        private final boolean allowPrivateOrigin;
        private volatile URI resolvedUri;
        private volatile long totalLength = -1L;
        private volatile boolean closed;

        HttpRangeIsoReader(String url, Map<String, String> headers) {
            String normalized = ProxyAddress.normalizeMediaHttpUrl(url.trim());
            this.initialUri = URI.create(normalized);
            this.headers =
                    headers == null
                            ? Collections.<String, String>emptyMap()
                            : Collections.unmodifiableMap(new LinkedHashMap<>(headers));
            this.allowPrivateOrigin = isPrivateOrLoopbackHost(initialUri.getHost());
        }

        static boolean sameOrigin(URI a, URI b) {
            if (a == null || b == null) return false;
            String sa = a.getScheme() == null ? "" : a.getScheme().toLowerCase(Locale.ROOT);
            String sb = b.getScheme() == null ? "" : b.getScheme().toLowerCase(Locale.ROOT);
            if (!sa.equals(sb)) return false;
            String ha = a.getHost() == null ? "" : a.getHost().toLowerCase(Locale.ROOT);
            String hb = b.getHost() == null ? "" : b.getHost().toLowerCase(Locale.ROOT);
            if (!ha.equals(hb)) return false;
            int pa = a.getPort() > 0 ? a.getPort() : ("https".equals(sa) ? 443 : 80);
            int pb = b.getPort() > 0 ? b.getPort() : ("https".equals(sb) ? 443 : 80);
            return pa == pb;
        }

        private static boolean isPrivateOrLoopbackHost(String host) {
            if (host == null || host.trim().isEmpty()) return false;
            String h = host.trim().toLowerCase(Locale.ROOT);
            if (ProxyAddress.isLoopbackHost(h) || "localhost".equals(h)) return true;
            if (h.startsWith("10.")
                    || h.startsWith("192.168.")
                    || h.startsWith("169.254.")
                    || h.startsWith("127.")) {
                return true;
            }
            if (h.startsWith("172.")) {
                String[] parts = h.split("\\.");
                if (parts.length >= 2) {
                    try {
                        int second = Integer.parseInt(parts[1]);
                        if (second >= 16 && second <= 31) return true;
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
            return false;
        }

        private boolean isAllowedTarget(URI next) {
            if (next == null) return false;
            String scheme =
                    next.getScheme() == null ? "" : next.getScheme().toLowerCase(Locale.ROOT);
            if (!"http".equals(scheme) && !"https".equals(scheme)) return false;
            if (next.getHost() == null || next.getHost().isEmpty() || next.getUserInfo() != null) {
                return false;
            }
            if (sameOrigin(next, initialUri) || allowPrivateOrigin) return true;
            return !isPrivateOrLoopbackHost(next.getHost());
        }

        private void applyHeaders(HttpURLConnection conn, URI target, String range) {
            boolean sameOrigin = sameOrigin(target, initialUri);
            boolean targetIsLoopback = ProxyAddress.isLoopbackHost(target.getHost());
            String targetHost =
                    target.getHost() == null ? "" : target.getHost().toLowerCase(Locale.ROOT);
            String initHost =
                    initialUri.getHost() == null
                            ? ""
                            : initialUri.getHost().toLowerCase(Locale.ROOT);
            boolean sameQuarkRoot =
                    initHost.endsWith(".quark.cn") && targetHost.endsWith(".quark.cn");
            for (Map.Entry<String, String> entry : headers.entrySet()) {
                String k = entry.getKey();
                String v = entry.getValue();
                if (k == null || v == null || k.isEmpty() || v.isEmpty()) continue;
                String lower = k.toLowerCase(Locale.ROOT);
                if ("host".equals(lower)
                        || "range".equals(lower)
                        || "content-length".equals(lower)
                        || "accept-encoding".equals(lower)
                        || "connection".equals(lower)) {
                    continue;
                }
                if (targetIsLoopback
                        && ("cookie".equals(lower)
                                || "authorization".equals(lower)
                                || "proxy-authorization".equals(lower))) {
                    continue;
                }
                if (!sameOrigin && !sameQuarkRoot && ORIGIN_BOUND_HEADERS.contains(lower)) {
                    continue;
                }
                conn.setRequestProperty(k, v);
            }
            conn.setRequestProperty("Accept-Encoding", "identity");
            if (range != null && !range.isEmpty()) {
                conn.setRequestProperty("Range", range);
            }
        }

        private HttpURLConnection openRangeConnection(
                String range, int connectTimeoutMs, int readTimeoutMs) throws IOException {
            URI current = resolvedUri != null ? resolvedUri : initialUri;
            for (int hop = 0; hop <= MAX_REDIRECTS; hop++) {
                if (closed) throw new IOException("ISO reader closed");
                HttpURLConnection conn =
                        ProxyAddress.openHttpConnection(new URL(current.toString()));
                conn.setInstanceFollowRedirects(false);
                conn.setConnectTimeout(connectTimeoutMs);
                conn.setReadTimeout(readTimeoutMs);
                conn.setRequestMethod("GET");
                applyHeaders(conn, current, range);
                int status;
                try {
                    status = conn.getResponseCode();
                } catch (IOException io) {
                    conn.disconnect();
                    throw io;
                }
                if (status == 301
                        || status == 302
                        || status == 303
                        || status == 307
                        || status == 308) {
                    String loc = conn.getHeaderField("Location");
                    conn.disconnect();
                    if (loc == null || loc.trim().isEmpty() || hop >= MAX_REDIRECTS) {
                        throw new IOException("ISO 重定向失败");
                    }
                    URI next = current.resolve(loc.trim());
                    if (!isAllowedTarget(next)) {
                        throw new IOException("ISO 重定向目标不受信任");
                    }
                    current = next;
                    resolvedUri = next;
                    continue;
                }
                return conn;
            }
            throw new IOException("ISO 重定向次数过多");
        }

        static long parseTotalFromContentRange(String cr) {
            if (cr == null || cr.trim().isEmpty()) return -1L;
            Matcher m = CONTENT_RANGE_TOTAL_PATTERN.matcher(cr.trim());
            if (!m.matches()) return -1L;
            try {
                return Long.parseLong(m.group(1));
            } catch (NumberFormatException ignored) {
                return -1L;
            }
        }

        private void captureTotalLength(HttpURLConnection conn, int status) {
            if (totalLength >= 0L) return;
            if (status == 206) {
                long parsed = parseTotalFromContentRange(conn.getHeaderField("Content-Range"));
                if (parsed > 0L) totalLength = parsed;
            } else if (status == 200) {
                String cl = conn.getHeaderField("Content-Length");
                if (cl != null && !cl.trim().isEmpty()) {
                    try {
                        long parsed = Long.parseLong(cl.trim());
                        if (parsed > 0L) totalLength = parsed;
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
        }

        @Override
        public long totalLength() throws IOException {
            if (totalLength >= 0L) return totalLength;
            readAt(0L, SECTOR_SIZE);
            return totalLength;
        }

        @Override
        public byte[] readAt(long offset, int length) throws IOException {
            if (closed || offset < 0L || length <= 0) return new byte[0];
            if (totalLength >= 0L && offset >= totalLength) return new byte[0];
            long end =
                    totalLength > 0L
                            ? Math.min(offset + length - 1L, totalLength - 1L)
                            : offset + length - 1L;
            int expected = (int) Math.max(0L, end - offset + 1L);
            if (expected <= 0) return new byte[0];
            HttpURLConnection conn = openRangeConnection("bytes=" + offset + "-" + end, 5000, 9000);
            try {
                int status = conn.getResponseCode();
                if (status == 416) return new byte[0];
                if (status != 206 && status != 200) {
                    throw new IOException("ISO Range HTTP " + status);
                }
                captureTotalLength(conn, status);
                try (InputStream in = conn.getInputStream()) {
                    if (status == 200 && offset > 0L) {
                        skipFully(in, offset);
                    }
                    byte[] out = new byte[expected];
                    int got = 0;
                    while (got < expected && !closed) {
                        int n = in.read(out, got, expected - got);
                        if (n < 0) break;
                        got += n;
                    }
                    return got == expected ? out : Arrays.copyOf(out, got);
                }
            } finally {
                conn.disconnect();
            }
        }

        @Override
        public void streamRange(
                long isoOffset,
                long length,
                OutputStream out,
                AtomicBoolean cancelled,
                Set<HttpURLConnection> activeConns)
                throws IOException {
            if (closed || isoOffset < 0L || length <= 0L) return;
            long cursor = isoOffset;
            long remaining = length;
            byte[] buf = new byte[STREAM_COPY_BUFFER_BYTES];
            int shortReadRetries = 0;
            while (remaining > 0L && !closed && !cancelled.get()) {
                long reqEnd = cursor + remaining - 1L;
                HttpURLConnection conn =
                        openRangeConnection("bytes=" + cursor + "-" + reqEnd, 8000, 20000);
                if (activeConns != null) activeConns.add(conn);
                try {
                    if (cancelled.get() || closed) return;
                    int status = conn.getResponseCode();
                    if (status == 416) return;
                    if (status != 206 && status != 200) {
                        throw new IOException("ISO stream HTTP " + status);
                    }
                    captureTotalLength(conn, status);
                    long streamedThisConn = 0L;
                    try (InputStream in = conn.getInputStream()) {
                        if (status == 200 && cursor > 0L) {
                            skipFully(in, cursor);
                        }
                        while (remaining > 0L && !closed && !cancelled.get()) {
                            int take = (int) Math.min(buf.length, remaining);
                            int n = in.read(buf, 0, take);
                            if (n < 0) break;
                            if (n > 0) {
                                out.write(buf, 0, n);
                                cursor += n;
                                remaining -= n;
                                streamedThisConn += n;
                            }
                        }
                    }
                    if (remaining > 0L && !closed && !cancelled.get()) {
                        if (streamedThisConn > 0L && shortReadRetries < 2) {
                            shortReadRetries++;
                            continue;
                        }
                        break;
                    }
                } finally {
                    if (activeConns != null) activeConns.remove(conn);
                    conn.disconnect();
                }
            }
        }

        private static void skipFully(InputStream in, long toSkip) throws IOException {
            byte[] discard = new byte[8192];
            long left = toSkip;
            while (left > 0L) {
                int n = in.read(discard, 0, (int) Math.min(discard.length, left));
                if (n < 0) throw new EOFException("Unexpected EOF while skipping ISO range");
                left -= n;
            }
        }

        @Override
        public void close() {
            closed = true;
        }
    }

    /**
     * Aligned {@code 256 KiB} block LRU cache used strictly during filesystem and {@code .mpls}
     * mounting so parsing UDF 2.50 + BDMV metadata requires only 2-3 HTTP requests instead of 20+
     * tiny 2 KiB Range requests.
     */
    static final class BlockCachedReader {
        private final IsoRangeReader inner;
        private final long deadlineMs;
        private final int blockSize;
        private final LinkedHashMap<Long, byte[]> blocks =
                new LinkedHashMap<Long, byte[]>(32, 0.75f, true) {
                    @Override
                    protected boolean removeEldestEntry(Map.Entry<Long, byte[]> eldest) {
                        return size() > MAX_CACHED_MOUNT_BLOCKS;
                    }
                };

        BlockCachedReader(IsoRangeReader inner, long timeoutMs) {
            this(inner, timeoutMs, MOUNT_BLOCK_SIZE);
        }

        BlockCachedReader(IsoRangeReader inner, long timeoutMs, int blockSize) {
            this.inner = inner;
            this.deadlineMs =
                    timeoutMs > 0L ? (System.currentTimeMillis() + timeoutMs) : Long.MAX_VALUE;
            this.blockSize = Math.max(SECTOR_SIZE, blockSize);
        }

        private void checkDeadline() throws IOException {
            if (System.currentTimeMillis() > deadlineMs) {
                throw new IOException("ISO 元数据解析超时");
            }
        }

        long totalLength() throws IOException {
            checkDeadline();
            return inner.totalLength();
        }

        private byte[] readBlock(long blockIndex) throws IOException {
            byte[] existing = blocks.get(blockIndex);
            if (existing != null) return existing;
            checkDeadline();
            byte[] data = inner.readAt(blockIndex * (long) blockSize, blockSize);
            if (data != null && data.length > 0) {
                blocks.put(blockIndex, data);
            }
            return data == null ? new byte[0] : data;
        }

        byte[] readSector(long sectorIndex) throws IOException {
            return readBytes(sectorIndex * (long) SECTOR_SIZE, SECTOR_SIZE);
        }

        byte[] readBytes(long offset, int length) throws IOException {
            if (offset < 0L || length <= 0) return new byte[0];
            checkDeadline();
            if (length <= blockSize * 2) {
                long startBlock = offset / blockSize;
                long endBlock = (offset + length - 1L) / blockSize;
                ByteArrayOutputStream out = new ByteArrayOutputStream(length);
                for (long b = startBlock; b <= endBlock; b++) {
                    byte[] blk = readBlock(b);
                    if (blk.length == 0) break;
                    long blkBase = b * (long) blockSize;
                    int sliceStart = (int) Math.max(0L, offset - blkBase);
                    int sliceEnd = (int) Math.min(blk.length, offset + length - blkBase);
                    if (sliceEnd > sliceStart) {
                        out.write(blk, sliceStart, sliceEnd - sliceStart);
                    }
                    if (blk.length < blockSize) break;
                }
                return out.toByteArray();
            }
            return inner.readAt(offset, length);
        }
    }

    static final class UdfPartition {
        final long startSector;
        final long lengthSectors;

        UdfPartition(long startSector, long lengthSectors) {
            this.startSector = startSector;
            this.lengthSectors = lengthSectors;
        }
    }

    static final class UdfPartitionMap {
        final int partitionNumber;
        final boolean isMetadata;
        final long metadataFileLoc;
        final long metadataMirrorLoc;

        static UdfPartitionMap physical(int partitionNumber) {
            return new UdfPartitionMap(partitionNumber, false, 0L, 0L);
        }

        static UdfPartitionMap metadata(
                int partitionNumber, long metadataFileLoc, long metadataMirrorLoc) {
            return new UdfPartitionMap(partitionNumber, true, metadataFileLoc, metadataMirrorLoc);
        }

        private UdfPartitionMap(
                int partitionNumber,
                boolean isMetadata,
                long metadataFileLoc,
                long metadataMirrorLoc) {
            this.partitionNumber = partitionNumber;
            this.isMetadata = isMetadata;
            this.metadataFileLoc = metadataFileLoc;
            this.metadataMirrorLoc = metadataMirrorLoc;
        }
    }

    static final class ParsedUdfFileEntry {
        final boolean isDir;
        final long size;
        final List<IsoExtent> extents;
        final byte[] inlineData;

        ParsedUdfFileEntry(boolean isDir, long size, List<IsoExtent> extents, byte[] inlineData) {
            this.isDir = isDir;
            this.size = size;
            this.extents = extents;
            this.inlineData = inlineData;
        }
    }

    static final class UdfDirChild {
        final String name;
        final boolean isDir;
        final long block;
        final int partRef;

        UdfDirChild(String name, boolean isDir, long block, int partRef) {
            this.name = name;
            this.isDir = isDir;
            this.block = block;
            this.partRef = partRef;
        }
    }

    static final class Iso9660Child {
        final String name;
        final boolean isDir;
        final long sector;
        final long size;

        Iso9660Child(String name, boolean isDir, long sector, long size) {
            this.name = name;
            this.isDir = isDir;
            this.sector = sector;
            this.size = size;
        }
    }

    /** Virtual UDF 2.50 / ISO-9660 filesystem over an {@link IsoRangeReader}. */
    static final class IsoFilesystem {
        private final BlockCachedReader reader;
        final boolean isUdf;
        private final int blockSize;

        // UDF state
        private final Map<Integer, UdfPartition> udfPhysPartitions = new LinkedHashMap<>();
        private final Map<Integer, UdfPartitionMap> udfMaps = new LinkedHashMap<>();
        private final Map<Integer, List<IsoExtent>> udfMetadataExtents = new LinkedHashMap<>();
        private long udfRootBlock = -1L;
        private int udfRootPartRef = 0;

        // ISO-9660 state
        private long isoRootSector = -1L;
        private long isoRootSize = 0L;
        private boolean isoJoliet = false;

        private IsoFilesystem(BlockCachedReader reader, boolean isUdf, int blockSize) {
            this.reader = reader;
            this.isUdf = isUdf;
            this.blockSize = blockSize;
        }

        static int u16LE(byte[] b, int off) {
            return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8);
        }

        static long u32LE(byte[] b, int off) {
            return ((long) (b[off] & 0xFF))
                    | (((long) (b[off + 1] & 0xFF)) << 8)
                    | (((long) (b[off + 2] & 0xFF)) << 16)
                    | (((long) (b[off + 3] & 0xFF)) << 24);
        }

        static long u64LE(byte[] b, int off) {
            return u32LE(b, off) | (u32LE(b, off + 4) << 32);
        }

        static IsoFilesystem tryMount(BlockCachedReader reader) throws IOException {
            IsoFilesystem udf = tryMountUdf(reader);
            if (udf != null) return udf;
            return tryMountIso9660(reader);
        }

        private static IsoFilesystem tryMountUdf(BlockCachedReader reader) throws IOException {
            byte[] avdp = reader.readSector(256L);
            if (avdp.length < 32 || u16LE(avdp, 0) != 2) {
                long total = reader.totalLength();
                if (total >= 258L * SECTOR_SIZE) {
                    long totalSectors = total / SECTOR_SIZE;
                    long[] candidates = new long[] {totalSectors - 257L, totalSectors - 1L};
                    for (long candidate : candidates) {
                        if (candidate > 256L) {
                            byte[] alt = reader.readSector(candidate);
                            if (alt.length >= 32 && u16LE(alt, 0) == 2) {
                                avdp = alt;
                                break;
                            }
                        }
                    }
                }
            }
            if (avdp.length < 32 || u16LE(avdp, 0) != 2) return null;

            long mvdsLength = u32LE(avdp, 16);
            long mvdsLocation = u32LE(avdp, 20);
            if (mvdsLength < SECTOR_SIZE || mvdsLocation <= 0L) return null;

            int mvdsSectors = (int) Math.min((mvdsLength + SECTOR_SIZE - 1L) / SECTOR_SIZE, 64L);
            Map<Integer, UdfPartition> physParts = new LinkedHashMap<>();
            List<UdfPartitionMap> rawMaps = new ArrayList<>();
            int lvdBlockSize = 0;
            long fsdLength = 0L;
            long fsdBlock = 0L;
            int fsdPartRef = 0;

            for (int i = 0; i < mvdsSectors; i++) {
                byte[] sec = reader.readSector(mvdsLocation + i);
                if (sec.length < 16) break;
                int tagId = u16LE(sec, 0);
                if (tagId == 8) break; // Terminating Descriptor
                if (tagId == 5 && sec.length >= 196) {
                    int partNum = u16LE(sec, 22);
                    long startSec = u32LE(sec, 188);
                    long lenSec = u32LE(sec, 192);
                    physParts.put(partNum, new UdfPartition(startSec, lenSec));
                } else if (tagId == 6 && sec.length >= 440) {
                    long bs = u32LE(sec, 212);
                    lvdBlockSize = bs > 0L && bs <= 65536L ? (int) bs : SECTOR_SIZE;
                    fsdLength = u32LE(sec, 248);
                    fsdBlock = u32LE(sec, 252);
                    fsdPartRef = u16LE(sec, 256);
                    long mapTableLen = u32LE(sec, 264);
                    long numMaps = u32LE(sec, 268);
                    int mapOff = 440;
                    int mapLimit = (int) Math.min(sec.length, 440L + mapTableLen);
                    for (int m = 0; m < numMaps && mapOff + 2 <= mapLimit; m++) {
                        int mType = sec[mapOff] & 0xFF;
                        int mLen = sec[mapOff + 1] & 0xFF;
                        if (mLen < 2 || mapOff + mLen > mapLimit) break;
                        if (mType == 1 && mLen >= 6) {
                            int pNum = u16LE(sec, mapOff + 4);
                            rawMaps.add(UdfPartitionMap.physical(pNum));
                        } else if (mType == 2 && mLen >= 64) {
                            int pNum = u16LE(sec, mapOff + 38);
                            long metaLoc = u32LE(sec, mapOff + 40);
                            long metaMirrorLoc = u32LE(sec, mapOff + 44);
                            rawMaps.add(UdfPartitionMap.metadata(pNum, metaLoc, metaMirrorLoc));
                        } else {
                            rawMaps.add(UdfPartitionMap.physical(0));
                        }
                        mapOff += mLen;
                    }
                }
            }

            if (physParts.isEmpty() || lvdBlockSize <= 0 || fsdLength == 0L) {
                return null;
            }

            IsoFilesystem mounted = new IsoFilesystem(reader, true, lvdBlockSize);
            mounted.udfPhysPartitions.putAll(physParts);
            for (int i = 0; i < rawMaps.size(); i++) {
                mounted.udfMaps.put(i, rawMaps.get(i));
            }
            if (mounted.udfMaps.isEmpty()) {
                int firstPart = physParts.keySet().iterator().next();
                mounted.udfMaps.put(0, UdfPartitionMap.physical(firstPart));
            }

            // Resolve Type 2 UDF 2.50 Metadata Partition maps
            for (int i = 0; i < rawMaps.size(); i++) {
                UdfPartitionMap map = rawMaps.get(i);
                if (!map.isMetadata) continue;
                UdfPartition phys = mounted.udfPhysPartitions.get(map.partitionNumber);
                if (phys == null) continue;
                long[] locs = new long[] {map.metadataFileLoc, map.metadataMirrorLoc};
                for (long candidateLoc : locs) {
                    if (candidateLoc == 0L && map.metadataMirrorLoc != 0L) continue;
                    long feOffset = (phys.startSector + candidateLoc) * (long) lvdBlockSize;
                    byte[] feBytes = reader.readBytes(feOffset, lvdBlockSize);
                    ParsedUdfFileEntry parsed =
                            mounted.parseUdfFileEntryRaw(feBytes, i, map.partitionNumber);
                    if (parsed != null && !parsed.extents.isEmpty()) {
                        mounted.udfMetadataExtents.put(i, parsed.extents);
                        break;
                    }
                }
            }

            // Read File Set Descriptor (FSD)
            long fsdOff = mounted.resolveUdfBlockOffset(fsdPartRef, fsdBlock);
            if (fsdOff < 0L) return null;
            byte[] fsdBytes = reader.readBytes(fsdOff, lvdBlockSize);
            if (fsdBytes.length < 416 || u16LE(fsdBytes, 0) != 256) return null;

            mounted.udfRootBlock = u32LE(fsdBytes, 404);
            mounted.udfRootPartRef = u16LE(fsdBytes, 408);
            return mounted;
        }

        private long resolveUdfBlockOffset(int partitionRef, long logicalBlock) {
            UdfPartitionMap map = udfMaps.get(partitionRef);
            if (map == null) {
                if (udfPhysPartitions.isEmpty()) return -1L;
                UdfPartition first = udfPhysPartitions.values().iterator().next();
                return (first.startSector + logicalBlock) * (long) blockSize;
            }
            if (!map.isMetadata) {
                UdfPartition phys = udfPhysPartitions.get(map.partitionNumber);
                if (phys == null) return -1L;
                return (phys.startSector + logicalBlock) * (long) blockSize;
            }
            List<IsoExtent> metaExtents = udfMetadataExtents.get(partitionRef);
            if (metaExtents == null || metaExtents.isEmpty()) {
                UdfPartition phys = udfPhysPartitions.get(map.partitionNumber);
                if (phys == null) return -1L;
                return (phys.startSector + logicalBlock) * (long) blockSize;
            }
            long byteInMeta = logicalBlock * (long) blockSize;
            for (IsoExtent ext : metaExtents) {
                if (byteInMeta < ext.length) {
                    return ext.isoOffset + byteInMeta;
                }
                byteInMeta -= ext.length;
            }
            return -1L;
        }

        private ParsedUdfFileEntry parseUdfFileEntryRaw(
                byte[] fe, int defaultPartRef, Integer forcePhysicalPartNum) throws IOException {
            if (fe == null || fe.length < 176) return null;
            int tagId = u16LE(fe, 0);
            if (tagId != 261 && tagId != 266) return null;
            int fileType = fe[27] & 0xFF;
            boolean isDir = fileType == 4;
            int icbFlags = u16LE(fe, 34);
            int allocType = icbFlags & 0x07;
            long infoLen = u64LE(fe, 56);

            long lEa;
            long lAd;
            int adBase;
            if (tagId == 266) {
                if (fe.length < 216) return null;
                lEa = u32LE(fe, 208);
                lAd = u32LE(fe, 212);
                adBase = (int) (216L + lEa);
            } else {
                lEa = u32LE(fe, 168);
                lAd = u32LE(fe, 172);
                adBase = (int) (176L + lEa);
            }
            if (adBase < 0 || adBase > fe.length || lAd < 0L) return null;
            int adEnd = (int) Math.min(fe.length, adBase + lAd);

            if (allocType == 3) {
                int end = (int) Math.min(adEnd, adBase + Math.max(0L, infoLen));
                byte[] inline = end > adBase ? Arrays.copyOfRange(fe, adBase, end) : new byte[0];
                return new ParsedUdfFileEntry(
                        isDir, infoLen, Collections.<IsoExtent>emptyList(), inline);
            }

            List<IsoExtent> extents = new ArrayList<>();
            parseUdfAdList(
                    fe, adBase, adEnd, allocType, defaultPartRef, forcePhysicalPartNum, extents, 0);
            return new ParsedUdfFileEntry(isDir, infoLen, extents, null);
        }

        private void parseUdfAdList(
                byte[] buf,
                int start,
                int end,
                int allocType,
                int defaultPartRef,
                Integer forcePhysicalPartNum,
                List<IsoExtent> extents,
                int depth)
                throws IOException {
            if (depth > 8) return;
            int pos = start;
            if (allocType == 0) {
                // short_ad (8 bytes)
                while (pos + 8 <= end) {
                    long rawLen = u32LE(buf, pos);
                    int extType = (int) ((rawLen >>> 30) & 0x03L);
                    long len = rawLen & 0x3FFFFFFFL;
                    long blk = u32LE(buf, pos + 4);
                    pos += 8;
                    if (len == 0L) continue;
                    long isoOff;
                    if (forcePhysicalPartNum != null) {
                        UdfPartition phys = udfPhysPartitions.get(forcePhysicalPartNum);
                        isoOff = phys == null ? -1L : (phys.startSector + blk) * (long) blockSize;
                    } else {
                        isoOff = resolveUdfBlockOffset(defaultPartRef, blk);
                    }
                    if (extType == 3 && isoOff >= 0L) {
                        byte[] aed = reader.readBytes(isoOff, blockSize);
                        if (aed.length >= 24 && u16LE(aed, 0) == 258) {
                            long nextLAd = u32LE(aed, 20);
                            parseUdfAdList(
                                    aed,
                                    24,
                                    (int) Math.min(aed.length, 24L + nextLAd),
                                    allocType,
                                    defaultPartRef,
                                    forcePhysicalPartNum,
                                    extents,
                                    depth + 1);
                        }
                    } else if (extType == 0 && isoOff >= 0L) {
                        extents.add(new IsoExtent(isoOff, len));
                    }
                }
            } else if (allocType == 1) {
                // long_ad (16 bytes)
                while (pos + 16 <= end) {
                    long rawLen = u32LE(buf, pos);
                    int extType = (int) ((rawLen >>> 30) & 0x03L);
                    long len = rawLen & 0x3FFFFFFFL;
                    long blk = u32LE(buf, pos + 4);
                    int pRef = u16LE(buf, pos + 8);
                    pos += 16;
                    if (len == 0L) continue;
                    long isoOff = resolveUdfBlockOffset(pRef, blk);
                    if (extType == 3 && isoOff >= 0L) {
                        byte[] aed = reader.readBytes(isoOff, blockSize);
                        if (aed.length >= 24 && u16LE(aed, 0) == 258) {
                            long nextLAd = u32LE(aed, 20);
                            parseUdfAdList(
                                    aed,
                                    24,
                                    (int) Math.min(aed.length, 24L + nextLAd),
                                    allocType,
                                    defaultPartRef,
                                    forcePhysicalPartNum,
                                    extents,
                                    depth + 1);
                        }
                    } else if (extType == 0 && isoOff >= 0L) {
                        extents.add(new IsoExtent(isoOff, len));
                    }
                }
            }
        }

        private static String decodeUdfDstring(byte[] bytes, int off, int len) {
            if (bytes == null || len <= 0 || off + len > bytes.length) return "";
            int compId = bytes[off] & 0xFF;
            if (compId == 8) {
                return new String(bytes, off + 1, len - 1, StandardCharsets.ISO_8859_1);
            }
            if (compId == 16) {
                int pairs = (len - 1) / 2;
                char[] chars = new char[pairs];
                for (int i = 0; i < pairs; i++) {
                    int b0 = bytes[off + 1 + i * 2] & 0xFF;
                    int b1 = bytes[off + 2 + i * 2] & 0xFF;
                    chars[i] = (char) ((b0 << 8) | b1);
                }
                return new String(chars);
            }
            return new String(bytes, off, len, StandardCharsets.UTF_8);
        }

        private byte[] readUdfEntryBytes(ParsedUdfFileEntry entry, int maxBytes)
                throws IOException {
            if (entry.inlineData != null) return entry.inlineData;
            int targetLen = (int) Math.min(entry.size, maxBytes);
            ByteArrayOutputStream out = new ByteArrayOutputStream(Math.max(256, targetLen));
            for (IsoExtent ext : entry.extents) {
                if (out.size() >= targetLen) break;
                int need = (int) Math.min(ext.length, targetLen - out.size());
                byte[] chunk = reader.readBytes(ext.isoOffset, need);
                if (chunk.length > 0) out.write(chunk);
            }
            return out.toByteArray();
        }

        private static IsoFilesystem tryMountIso9660(BlockCachedReader reader) throws IOException {
            int pvdBlockSize = SECTOR_SIZE;
            long pvdRootSector = -1L;
            long pvdRootSize = 0L;
            int jolietBlockSize = SECTOR_SIZE;
            long jolietRootSector = -1L;
            long jolietRootSize = 0L;

            for (int secIdx = 16; secIdx < 32; secIdx++) {
                byte[] sec = reader.readSector(secIdx);
                if (sec.length < 190) break;
                if (sec[1] != 0x43
                        || sec[2] != 0x44
                        || sec[3] != 0x30
                        || sec[4] != 0x30
                        || sec[5] != 0x31) {
                    break;
                }
                int volType = sec[0] & 0xFF;
                if (volType == 255) break;
                if (volType == 1 && pvdRootSector < 0L) {
                    int bs = u16LE(sec, 128);
                    pvdBlockSize = bs > 0 ? bs : SECTOR_SIZE;
                    pvdRootSector = u32LE(sec, 156 + 2);
                    pvdRootSize = u32LE(sec, 156 + 10);
                } else if (volType == 2) {
                    int esc0 = sec[88] & 0xFF;
                    int esc1 = sec[89] & 0xFF;
                    int esc2 = sec[90] & 0xFF;
                    if (esc0 == 0x25
                            && esc1 == 0x2F
                            && (esc2 == 0x40 || esc2 == 0x43 || esc2 == 0x45)) {
                        int bs = u16LE(sec, 128);
                        jolietBlockSize = bs > 0 ? bs : SECTOR_SIZE;
                        jolietRootSector = u32LE(sec, 156 + 2);
                        jolietRootSize = u32LE(sec, 156 + 10);
                    }
                }
            }

            if (jolietRootSector >= 0L && jolietRootSize > 0L) {
                IsoFilesystem fs = new IsoFilesystem(reader, false, jolietBlockSize);
                fs.isoRootSector = jolietRootSector;
                fs.isoRootSize = jolietRootSize;
                fs.isoJoliet = true;
                return fs;
            }
            if (pvdRootSector >= 0L && pvdRootSize > 0L) {
                IsoFilesystem fs = new IsoFilesystem(reader, false, pvdBlockSize);
                fs.isoRootSector = pvdRootSector;
                fs.isoRootSize = pvdRootSize;
                fs.isoJoliet = false;
                return fs;
            }
            return null;
        }

        List<IsoDirEntry> listDirectory(String... pathSegments) throws IOException {
            if (isUdf) return listUdfDirectory(pathSegments);
            return listIso9660Directory(pathSegments);
        }

        private List<UdfDirChild> readUdfDirChildren(long block, int partRef) throws IOException {
            long feOff = resolveUdfBlockOffset(partRef, block);
            if (feOff < 0L) return Collections.emptyList();
            byte[] feBytes = reader.readBytes(feOff, blockSize);
            ParsedUdfFileEntry parsed = parseUdfFileEntryRaw(feBytes, partRef, null);
            if (parsed == null || !parsed.isDir) return Collections.emptyList();
            byte[] dirData = readUdfEntryBytes(parsed, 4 * 1024 * 1024);
            List<UdfDirChild> out = new ArrayList<>();
            int pos = 0;
            while (pos + 38 <= dirData.length) {
                int tagId = u16LE(dirData, pos);
                if (tagId != 257) break;
                int chars = dirData[pos + 18] & 0xFF;
                int lFi = dirData[pos + 19] & 0xFF;
                long childBlock = u32LE(dirData, pos + 24);
                int childPartRef = u16LE(dirData, pos + 28);
                int lIu = u16LE(dirData, pos + 36);
                int recordLen = ((38 + lIu + lFi + 3) / 4) * 4;
                if (recordLen <= 0 || pos + 38 + lIu + lFi > dirData.length) break;
                boolean isDeleted = (chars & 0x04) != 0;
                boolean isParent = (chars & 0x08) != 0;
                if (!isDeleted && !isParent && lFi > 0) {
                    String name = decodeUdfDstring(dirData, pos + 38 + lIu, lFi).trim();
                    if (!name.isEmpty()) {
                        out.add(
                                new UdfDirChild(
                                        name, (chars & 0x02) != 0, childBlock, childPartRef));
                    }
                }
                pos += recordLen;
            }
            return out;
        }

        private List<IsoDirEntry> listUdfDirectory(String[] pathSegments) throws IOException {
            if (udfRootBlock < 0L) return Collections.emptyList();
            long curBlock = udfRootBlock;
            int curPartRef = udfRootPartRef;
            if (pathSegments != null) {
                for (String seg : pathSegments) {
                    String target = seg.toLowerCase(Locale.ROOT);
                    List<UdfDirChild> children = readUdfDirChildren(curBlock, curPartRef);
                    UdfDirChild matched = null;
                    for (UdfDirChild c : children) {
                        if (c.isDir && c.name.toLowerCase(Locale.ROOT).equals(target)) {
                            matched = c;
                            break;
                        }
                    }
                    if (matched == null) return Collections.emptyList();
                    curBlock = matched.block;
                    curPartRef = matched.partRef;
                }
            }
            List<UdfDirChild> children = readUdfDirChildren(curBlock, curPartRef);
            List<IsoDirEntry> result = new ArrayList<>(children.size());
            for (UdfDirChild c : children) {
                if (c.isDir) {
                    result.add(new IsoDirEntry(c.name, true, null));
                } else {
                    long feOff = resolveUdfBlockOffset(c.partRef, c.block);
                    if (feOff < 0L) continue;
                    byte[] feBytes = reader.readBytes(feOff, blockSize);
                    ParsedUdfFileEntry parsed = parseUdfFileEntryRaw(feBytes, c.partRef, null);
                    if (parsed != null && !parsed.isDir) {
                        result.add(
                                new IsoDirEntry(
                                        c.name,
                                        false,
                                        new IsoFileEntry(
                                                c.name,
                                                parsed.size,
                                                parsed.extents,
                                                parsed.inlineData)));
                    }
                }
            }
            return result;
        }

        private List<Iso9660Child> readIso9660Dir(long sector, long size) throws IOException {
            int capped = (int) Math.min(size, 4L * 1024L * 1024L);
            byte[] bytes = reader.readBytes(sector * (long) blockSize, capped);
            List<Iso9660Child> out = new ArrayList<>();
            int pos = 0;
            while (pos < bytes.length) {
                int recLen = bytes[pos] & 0xFF;
                if (recLen == 0) {
                    int nextSectorBoundary = ((pos / blockSize) + 1) * blockSize;
                    if (nextSectorBoundary >= bytes.length) break;
                    pos = nextSectorBoundary;
                    continue;
                }
                if (pos + 34 > bytes.length || pos + recLen > bytes.length) break;
                long extLoc = u32LE(bytes, pos + 2);
                long dataLen = u32LE(bytes, pos + 10);
                int flags = bytes[pos + 25] & 0xFF;
                int nameLen = bytes[pos + 32] & 0xFF;
                if (pos + 33 + nameLen <= bytes.length && nameLen > 0) {
                    boolean isSpecial =
                            nameLen == 1 && (bytes[pos + 33] == 0 || bytes[pos + 33] == 1);
                    if (!isSpecial) {
                        String name;
                        if (isoJoliet) {
                            int pairs = nameLen / 2;
                            char[] chars = new char[pairs];
                            for (int i = 0; i < pairs; i++) {
                                int b0 = bytes[pos + 33 + i * 2] & 0xFF;
                                int b1 = bytes[pos + 34 + i * 2] & 0xFF;
                                chars[i] = (char) ((b0 << 8) | b1);
                            }
                            name = new String(chars);
                        } else {
                            name =
                                    new String(
                                            bytes, pos + 33, nameLen, StandardCharsets.ISO_8859_1);
                        }
                        int semi = name.indexOf(';');
                        if (semi >= 0) name = name.substring(0, semi);
                        name = name.trim();
                        if (!name.isEmpty()) {
                            out.add(new Iso9660Child(name, (flags & 0x02) != 0, extLoc, dataLen));
                        }
                    }
                }
                pos += recLen;
            }
            return out;
        }

        private List<IsoDirEntry> listIso9660Directory(String[] pathSegments) throws IOException {
            if (isoRootSector < 0L) return Collections.emptyList();
            long curSector = isoRootSector;
            long curSize = isoRootSize;
            if (pathSegments != null) {
                for (String seg : pathSegments) {
                    String target = seg.toLowerCase(Locale.ROOT);
                    List<Iso9660Child> children = readIso9660Dir(curSector, curSize);
                    Iso9660Child matched = null;
                    for (Iso9660Child c : children) {
                        if (c.isDir && c.name.toLowerCase(Locale.ROOT).equals(target)) {
                            matched = c;
                            break;
                        }
                    }
                    if (matched == null) return Collections.emptyList();
                    curSector = matched.sector;
                    curSize = matched.size;
                }
            }
            List<Iso9660Child> children = readIso9660Dir(curSector, curSize);
            List<IsoDirEntry> result = new ArrayList<>(children.size());
            for (Iso9660Child c : children) {
                if (c.isDir) {
                    result.add(new IsoDirEntry(c.name, true, null));
                } else {
                    IsoExtent extent = new IsoExtent(c.sector * (long) blockSize, c.size);
                    result.add(
                            new IsoDirEntry(
                                    c.name,
                                    false,
                                    new IsoFileEntry(
                                            c.name,
                                            c.size,
                                            Collections.singletonList(extent),
                                            null)));
                }
            }
            return result;
        }

        byte[] readFileBytes(IsoFileEntry file, int maxBytes) throws IOException {
            if (file == null) return new byte[0];
            if (file.inlineData != null) return file.inlineData;
            int targetLen = (int) Math.min(file.size, maxBytes);
            ByteArrayOutputStream out = new ByteArrayOutputStream(Math.max(256, targetLen));
            for (IsoExtent ext : file.extents) {
                if (out.size() >= targetLen) break;
                int need = (int) Math.min(ext.length, targetLen - out.size());
                byte[] chunk = reader.readBytes(ext.isoOffset, need);
                if (chunk.length > 0) out.write(chunk);
            }
            return out.toByteArray();
        }
    }

    static final class ParsedMplsPlayItem {
        final String clipName;
        final long inTimeTicks;
        final long outTimeTicks;

        ParsedMplsPlayItem(String clipName, long inTimeTicks, long outTimeTicks) {
            this.clipName = clipName;
            this.inTimeTicks = inTimeTicks;
            this.outTimeTicks = outTimeTicks;
        }

        double durationSeconds() {
            return outTimeTicks > inTimeTicks ? (outTimeTicks - inTimeTicks) / 45000.0 : 0.0;
        }
    }

    static final class ParsedMplsPlaylist {
        final String fileName;
        final List<ParsedMplsPlayItem> playItems;
        final double totalDurationSeconds;

        ParsedMplsPlaylist(
                String fileName, List<ParsedMplsPlayItem> playItems, double totalDurationSeconds) {
            this.fileName = fileName;
            this.playItems = playItems;
            this.totalDurationSeconds = totalDurationSeconds;
        }

        private static int u16BE(byte[] b, int off) {
            return ((b[off] & 0xFF) << 8) | (b[off + 1] & 0xFF);
        }

        private static long u32BE(byte[] b, int off) {
            return (((long) (b[off] & 0xFF)) << 24)
                    | (((long) (b[off + 1] & 0xFF)) << 16)
                    | (((long) (b[off + 2] & 0xFF)) << 8)
                    | ((long) (b[off + 3] & 0xFF));
        }

        static ParsedMplsPlaylist parse(String fileName, byte[] bytes) {
            if (bytes == null || bytes.length < 40) return null;
            if (bytes[0] != 'M' || bytes[1] != 'P' || bytes[2] != 'L' || bytes[3] != 'S') {
                return null;
            }
            long playlistStartLong = u32BE(bytes, 8);
            if (playlistStartLong < 40L || playlistStartLong + 10L > bytes.length) return null;
            int playlistStart = (int) playlistStartLong;
            int numPlayItems = u16BE(bytes, playlistStart + 6);
            int pos = playlistStart + 10;
            List<ParsedMplsPlayItem> items = new ArrayList<>();
            double totalDuration = 0.0;

            for (int i = 0; i < numPlayItems && pos + 2 <= bytes.length; i++) {
                int itemLen = u16BE(bytes, pos);
                if (itemLen < 20 || pos + 2 + itemLen > bytes.length) break;
                int base = pos + 2;
                String clipName = new String(bytes, base, 5, StandardCharsets.ISO_8859_1).trim();
                long inTime = u32BE(bytes, base + 14);
                long outTime = u32BE(bytes, base + 18);
                ParsedMplsPlayItem item = new ParsedMplsPlayItem(clipName, inTime, outTime);
                totalDuration += item.durationSeconds();
                items.add(item);
                pos += 2 + itemLen;
            }
            if (items.isEmpty()) return null;
            return new ParsedMplsPlaylist(fileName, items, totalDuration);
        }

        boolean isSuspectedFakeLoop() {
            if (playItems.size() <= 1) return false;
            Map<String, Integer> counts = new HashMap<>();
            int consecutiveDupes = 0;
            for (int i = 0; i < playItems.size(); i++) {
                String key = playItems.get(i).clipName.toUpperCase(Locale.ROOT);
                Integer prev = counts.get(key);
                counts.put(key, prev == null ? 1 : prev + 1);
                if (i > 0 && playItems.get(i - 1).clipName.toUpperCase(Locale.ROOT).equals(key)) {
                    consecutiveDupes++;
                }
            }
            if (consecutiveDupes >= 2) return true;
            int maxSingle = 0;
            for (int c : counts.values()) {
                if (c > maxSingle) maxSingle = c;
            }
            if (maxSingle >= 3) return true;
            if (playItems.size() >= 6 && counts.size() * 1.5 < playItems.size()) return true;
            if (playItems.size() > 40 && counts.size() < playItems.size() * 0.7) return true;
            return false;
        }
    }

    private static final class MplsCandidate {
        final ParsedMplsPlaylist playlist;
        final List<IsoFileEntry> files;
        final long totalBytes;
        final boolean isFakeLoop;

        MplsCandidate(
                ParsedMplsPlaylist playlist,
                List<IsoFileEntry> files,
                long totalBytes,
                boolean isFakeLoop) {
            this.playlist = playlist;
            this.files = files;
            this.totalBytes = totalBytes;
            this.isFakeLoop = isFakeLoop;
        }
    }

    private static final class VobPart {
        final int part;
        final IsoFileEntry file;

        VobPart(int part, IsoFileEntry file) {
            this.part = part;
            this.file = file;
        }
    }

    static PlaylistResolution resolvePlayableEntries(IsoFilesystem fs) throws IOException {
        // 1. Blu-ray BDMV structure
        List<IsoDirEntry> streamDir = fs.listDirectory("BDMV", "STREAM");
        Map<String, IsoFileEntry> m2tsByClip = new LinkedHashMap<>();
        for (IsoDirEntry entry : streamDir) {
            if (entry.isDir || entry.file == null) continue;
            String upper = entry.name.toUpperCase(Locale.ROOT);
            if (upper.endsWith(".M2TS")) {
                String clip = upper.substring(0, upper.length() - 5);
                m2tsByClip.put(clip, entry.file);
            }
        }

        if (!m2tsByClip.isEmpty()) {
            List<IsoDirEntry> playlistDir = fs.listDirectory("BDMV", "PLAYLIST");
            List<MplsCandidate> candidates = new ArrayList<>();
            for (IsoDirEntry entry : playlistDir) {
                if (entry.isDir || entry.file == null) continue;
                if (!entry.name.toUpperCase(Locale.ROOT).endsWith(".MPLS")) continue;
                byte[] mplsBytes = fs.readFileBytes(entry.file, 2 * 1024 * 1024);
                ParsedMplsPlaylist parsed = ParsedMplsPlaylist.parse(entry.name, mplsBytes);
                if (parsed == null) continue;
                List<IsoFileEntry> files = new ArrayList<>();
                boolean valid = true;
                long totalBytes = 0L;
                for (ParsedMplsPlayItem item : parsed.playItems) {
                    IsoFileEntry f = m2tsByClip.get(item.clipName.toUpperCase(Locale.ROOT));
                    if (f == null || f.size <= 0L) {
                        valid = false;
                        break;
                    }
                    files.add(f);
                    totalBytes += f.size;
                }
                if (valid && !files.isEmpty() && totalBytes > 0L) {
                    candidates.add(
                            new MplsCandidate(
                                    parsed, files, totalBytes, parsed.isSuspectedFakeLoop()));
                }
            }

            if (!candidates.isEmpty()) {
                List<MplsCandidate> clean = new ArrayList<>();
                for (MplsCandidate c : candidates) {
                    if (!c.isFakeLoop) clean.add(c);
                }
                List<MplsCandidate> pool = clean.isEmpty() ? candidates : clean;
                Collections.sort(
                        pool,
                        new Comparator<MplsCandidate>() {
                            @Override
                            public int compare(MplsCandidate a, MplsCandidate b) {
                                int durCmp =
                                        Double.compare(
                                                b.playlist.totalDurationSeconds,
                                                a.playlist.totalDurationSeconds);
                                if (durCmp != 0) return durCmp;
                                int sizeCmp = Long.compare(b.totalBytes, a.totalBytes);
                                if (sizeCmp != 0) return sizeCmp;
                                return a.playlist.fileName.compareTo(b.playlist.fileName);
                            }
                        });
                MplsCandidate best = pool.get(0);
                return new PlaylistResolution(
                        best.playlist.fileName,
                        best.files,
                        best.totalBytes,
                        ".m2ts",
                        "video/mp2t",
                        best.playlist.totalDurationSeconds);
            }

            // Fallback: largest .m2ts inside BDMV/STREAM
            IsoFileEntry largestM2ts = null;
            for (IsoFileEntry f : m2tsByClip.values()) {
                if (f.size > 0L && (largestM2ts == null || f.size > largestM2ts.size)) {
                    largestM2ts = f;
                }
            }
            if (largestM2ts != null) {
                return new PlaylistResolution(
                        largestM2ts.name,
                        Collections.singletonList(largestM2ts),
                        largestM2ts.size,
                        ".m2ts",
                        "video/mp2t",
                        0.0);
            }
        }

        // 2. DVD VIDEO_TS/*.VOB fallback
        List<IsoDirEntry> vobDir = fs.listDirectory("VIDEO_TS");
        Map<String, List<VobPart>> titleSets = new LinkedHashMap<>();
        for (IsoDirEntry entry : vobDir) {
            if (entry.isDir || entry.file == null) continue;
            Matcher m = DVD_VOB_PATTERN.matcher(entry.name.toUpperCase(Locale.ROOT));
            if (!m.matches()) continue;
            String setId = m.group(1);
            int part = Integer.parseInt(m.group(2));
            List<VobPart> list = titleSets.get(setId);
            if (list == null) {
                list = new ArrayList<>();
                titleSets.put(setId, list);
            }
            list.add(new VobPart(part, entry.file));
        }
        if (!titleSets.isEmpty()) {
            String bestSetId = null;
            List<VobPart> bestParts = null;
            long bestTotal = -1L;
            for (Map.Entry<String, List<VobPart>> e : titleSets.entrySet()) {
                long sum = 0L;
                for (VobPart p : e.getValue()) sum += p.file.size;
                if (sum > bestTotal) {
                    bestTotal = sum;
                    bestSetId = e.getKey();
                    bestParts = e.getValue();
                }
            }
            if (bestParts != null && bestTotal > 0L) {
                Collections.sort(
                        bestParts,
                        new Comparator<VobPart>() {
                            @Override
                            public int compare(VobPart a, VobPart b) {
                                return Integer.compare(a.part, b.part);
                            }
                        });
                List<IsoFileEntry> files = new ArrayList<>(bestParts.size());
                for (VobPart p : bestParts) files.add(p.file);
                return new PlaylistResolution(
                        "VTS_" + bestSetId, files, bestTotal, ".vob", "video/mpeg", 0.0);
            }
        }

        // 3. Generic data ISO containing a video file at root or 1-level subdir
        IsoFileEntry bestVideo = findLargestVideoFile(fs);
        if (bestVideo != null && bestVideo.size > 0L) {
            String ext = extractVideoExt(bestVideo.name);
            return new PlaylistResolution(
                    bestVideo.name,
                    Collections.singletonList(bestVideo),
                    bestVideo.size,
                    ext,
                    mimeForVideoExt(ext),
                    0.0);
        }

        return null;
    }

    private static IsoFileEntry findLargestVideoFile(IsoFilesystem fs) throws IOException {
        List<IsoDirEntry> root = fs.listDirectory();
        IsoFileEntry best = null;
        int checkedDirs = 0;
        for (IsoDirEntry entry : root) {
            if (!entry.isDir && entry.file != null && isVideoFileName(entry.name)) {
                if (best == null || entry.file.size > best.size) best = entry.file;
            }
        }
        for (IsoDirEntry entry : root) {
            if (entry.isDir && checkedDirs < 8) {
                String upper = entry.name.toUpperCase(Locale.ROOT);
                if ("BDMV".equals(upper)
                        || "CERTIFICATE".equals(upper)
                        || "VIDEO_TS".equals(upper)
                        || "AUDIO_TS".equals(upper)) {
                    continue;
                }
                checkedDirs++;
                for (IsoDirEntry child : fs.listDirectory(entry.name)) {
                    if (!child.isDir && child.file != null && isVideoFileName(child.name)) {
                        if (best == null || child.file.size > best.size) best = child.file;
                    }
                }
            }
        }
        return best;
    }

    private static boolean isVideoFileName(String name) {
        return !extractVideoExt(name).isEmpty();
    }

    private static String extractVideoExt(String name) {
        if (name == null) return "";
        String lower = name.trim().toLowerCase(Locale.ROOT);
        for (String ext :
                new String[] {
                    ".m2ts", ".mkv", ".mp4", ".m4v", ".ts", ".mov", ".avi", ".vob", ".mpg", ".mpeg"
                }) {
            if (lower.endsWith(ext)) return ext;
        }
        return "";
    }

    private static String mimeForVideoExt(String ext) {
        if (".m2ts".equals(ext) || ".ts".equals(ext)) return "video/mp2t";
        if (".mkv".equals(ext)) return "video/x-matroska";
        if (".mp4".equals(ext) || ".m4v".equals(ext)) return "video/mp4";
        if (".vob".equals(ext) || ".mpg".equals(ext) || ".mpeg".equals(ext)) return "video/mpeg";
        return "application/octet-stream";
    }

    /** Active local HTTP 206 virtual stream lease for a mounted {@code .iso} disc image. */
    static final class Lease {
        final String id;
        final String token;
        final String streamPath;
        final IsoRangeReader reader;
        final List<VirtualSegment> segments;
        final PlaylistResolution resolution;
        final AtomicBoolean revoked = new AtomicBoolean(false);
        final Set<HttpURLConnection> activeConns =
                Collections.newSetFromMap(new ConcurrentHashMap<HttpURLConnection, Boolean>());

        Lease(
                String id,
                String token,
                IsoRangeReader reader,
                List<VirtualSegment> segments,
                PlaylistResolution resolution) {
            this.id = id;
            this.token = token;
            this.streamPath = "/bluray/" + id + "/" + token + "/stream" + resolution.fileExt;
            this.reader = reader;
            this.segments = Collections.unmodifiableList(new ArrayList<>(segments));
            this.resolution = resolution;
        }

        void revoke() {
            if (revoked.compareAndSet(false, true)) {
                for (HttpURLConnection conn : activeConns) {
                    try {
                        conn.disconnect();
                    } catch (Throwable ignored) {
                    }
                }
                activeConns.clear();
                reader.close();
            }
        }
    }

    static boolean isIsoTarget(String rawUrlOrPath) {
        return isIsoTarget(rawUrlOrPath, null);
    }

    static boolean isIsoTarget(String rawUrlOrPath, Cms.Episode ep) {
        if (ep != null && ep.media != null && ep.media.optBoolean("_isoHint", false)) {
            return true;
        }
        if (rawUrlOrPath == null || rawUrlOrPath.trim().isEmpty()) return false;
        String trimmed = rawUrlOrPath.trim();
        String lower = trimmed.toLowerCase(Locale.ROOT);
        if (lower.startsWith("http://")
                || lower.startsWith("https://")
                || lower.startsWith("file://")) {
            try {
                URI uri = URI.create(ProxyAddress.normalizeMediaHttpUrl(trimmed));
                String path = uri.getPath();
                if (path != null && path.toLowerCase(Locale.ROOT).endsWith(".iso")) {
                    return true;
                }
                // CloudMediaProxy recovered Quark/UC lease URLs have opaque /cloud/<id> paths;
                // inspect episode name when the lease originates from our own loopback proxy.
                if (ep != null
                        && ProxyAddress.isLoopbackHost(uri.getHost())
                        && path != null
                        && path.startsWith("/cloud/")
                        && hasIsoEpisodeName(ep.name)) {
                    return true;
                }
                return false;
            } catch (IllegalArgumentException ignored) {
                int q = lower.indexOf('?');
                String clean = q >= 0 ? lower.substring(0, q) : lower;
                return clean.endsWith(".iso");
            }
        }
        String cleanPath = trimmed.split("[?#]", 2)[0].toLowerCase(Locale.ROOT);
        return cleanPath.endsWith(".iso");
    }

    static boolean hasIsoEpisodeName(String episodeName) {
        if (episodeName == null || episodeName.trim().isEmpty()) return false;
        String clean = episodeName.trim().toLowerCase(Locale.ROOT);
        if (clean.endsWith(".iso")) return true;
        int space = clean.lastIndexOf(".iso");
        return space > 0
                && space + 4 < clean.length()
                && !Character.isLetterOrDigit(clean.charAt(space + 4));
    }

    private static volatile BlurayIsoProxy sharedInstance;

    static synchronized BlurayIsoProxy shared() throws IOException {
        if (sharedInstance == null || sharedInstance.closed) {
            sharedInstance = new BlurayIsoProxy();
        }
        return sharedInstance;
    }

    static void releaseInactiveLeases(MainActivity a) {
        releaseInactiveLeases(a, "");
    }

    static void releaseInactiveLeases(MainActivity a, String extraKeepLeaseId) {
        BlurayIsoProxy inst = sharedInstance;
        if (inst == null || inst.closed) return;
        Set<String> keep = new HashSet<>();
        if (extraKeepLeaseId != null && !extraKeepLeaseId.trim().isEmpty()) {
            keep.add(extraKeepLeaseId.trim());
        }
        if (a != null) {
            collectLeaseId(keep, a.activeEpisode);
            if (a.inlinePlayer != null) {
                String inlineLease = a.inlinePlayer.activeBlurayLeaseId();
                if (!inlineLease.isEmpty()) keep.add(inlineLease);
            }
            if (a.pendingLiveHandoff != null) {
                collectLeaseId(keep, a.pendingLiveHandoff.resolvedEpisode);
            }
            if (a.fullscreenInlineReturn != null) {
                collectLeaseId(keep, a.fullscreenInlineReturn.resolved);
            }
        }
        inst.releaseExcept(keep);
    }

    private static void collectLeaseId(Set<String> out, Cms.Episode ep) {
        if (ep == null || ep.media == null) return;
        String id = ep.media.optString("_blurayLeaseId", "").trim();
        if (!id.isEmpty()) out.add(id);
    }

    private final ServerSocket server;
    private final Map<String, Lease> leases = new ConcurrentHashMap<>();
    private final ThreadPoolExecutor connectionPool =
            new ThreadPoolExecutor(
                    0,
                    MAX_CONCURRENT_REQUESTS * 2,
                    30,
                    TimeUnit.SECONDS,
                    new SynchronousQueue<Runnable>(),
                    r -> {
                        Thread t = new Thread(r, "marco-bluray-iso-conn");
                        t.setDaemon(true);
                        return t;
                    });
    private volatile boolean closed;

    BlurayIsoProxy() throws IOException {
        this.server = new ServerSocket();
        this.server.setReuseAddress(true);
        this.server.bind(new InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0));
        Thread accept =
                new Thread(
                        () -> {
                            while (!closed) {
                                try {
                                    Socket sock = server.accept();
                                    connectionPool.execute(() -> serve(sock));
                                } catch (Throwable e) {
                                    if (!closed) {
                                        try {
                                            Thread.sleep(20L);
                                        } catch (InterruptedException ie) {
                                            Thread.currentThread().interrupt();
                                            break;
                                        }
                                    }
                                }
                            }
                        },
                        "marco-bluray-iso-accept");
        accept.setDaemon(true);
        accept.start();
    }

    int getPort() {
        return server.getLocalPort();
    }

    String leaseUrl(Lease lease) {
        return "http://127.0.0.1:" + getPort() + lease.streamPath;
    }

    /**
     * Attempts to mount an {@code .iso} URL or file and register a virtual HTTP 206 streaming
     * lease.
     *
     * <p>Returns {@code null} when the target is a disguised playable container (MKV/MP4/TS/M2TS
     * renamed to {@code .iso}) or is not a recognizable UDF 2.50 / ISO-9660 volume, allowing the
     * caller to fall back seamlessly to direct streaming. Throws {@link BlurayIsoException} when a
     * valid UDF/ISO-9660 filesystem was mounted but contains no playable video stream.
     */
    Lease open(String target, Map<String, String> headers) throws IOException {
        IsoRangeReader reader = createReader(target, headers);
        return openWithReader(reader, DEFAULT_MOUNT_TIMEOUT_MS);
    }

    Lease openWithReader(IsoRangeReader reader, long mountTimeoutMs) throws IOException {
        boolean handedOff = false;
        try {
            BlockCachedReader cached = new BlockCachedReader(reader, mountTimeoutMs);
            byte[] head = cached.readBytes(0L, SECTOR_SIZE);
            if (head.length == 0) return null;
            // Fast-path disguised MKV/MP4/TS/M2TS/AVI/FLV files renamed to .iso
            if (PersonalNetdiskLibrary.isPlayableContainerMagic(head, Math.min(head.length, 192))) {
                AppLog.i(
                        "BlurayIsoProxy",
                        "Disguised container detected at byte 0; bypassing ISO mount");
                return null;
            }
            IsoFilesystem fs = IsoFilesystem.tryMount(cached);
            if (fs == null) {
                return null;
            }
            PlaylistResolution resolution = resolvePlayableEntries(fs);
            if (resolution == null || resolution.files.isEmpty() || resolution.totalBytes <= 0L) {
                throw new BlurayIsoException(
                        "iso_no_playable_video", "当前光盘镜像(.iso)中未找到可播放视频，请切换其他线路");
            }
            List<VirtualSegment> segments = new ArrayList<>(resolution.files.size());
            long cursor = 0L;
            for (IsoFileEntry f : resolution.files) {
                if (f.size <= 0L) continue;
                segments.add(new VirtualSegment(cursor, cursor + f.size - 1L, f));
                cursor += f.size;
            }
            if (segments.isEmpty()) {
                throw new BlurayIsoException(
                        "iso_no_playable_video", "当前光盘镜像(.iso)中未找到可播放视频，请切换其他线路");
            }
            String id = UUID.randomUUID().toString().replace("-", "");
            String token = UUID.randomUUID().toString().replace("-", "");
            Lease lease = new Lease(id, token, reader, segments, resolution);
            leases.put(id, lease);
            handedOff = true;
            AppLog.i(
                    "BlurayIsoProxy",
                    "Mounted "
                            + (fs.isUdf ? "UDF" : "ISO9660")
                            + " disc -> "
                            + resolution.playlistName
                            + " ("
                            + resolution.totalBytes
                            + " bytes, "
                            + resolution.files.size()
                            + " clip(s))");
            return lease;
        } finally {
            if (!handedOff) {
                reader.close();
            }
        }
    }

    private static IsoRangeReader createReader(String target, Map<String, String> headers) {
        String trimmed = target.trim();
        String lower = trimmed.toLowerCase(Locale.ROOT);
        if (lower.startsWith("http://") || lower.startsWith("https://")) {
            return new HttpRangeIsoReader(trimmed, headers);
        }
        if (lower.startsWith("file://")) {
            return new LocalFileIsoReader(new File(URI.create(trimmed)));
        }
        return new LocalFileIsoReader(new File(trimmed));
    }

    void releaseLease(String leaseId) {
        if (leaseId == null || leaseId.isEmpty()) return;
        Lease removed = leases.remove(leaseId);
        if (removed != null) removed.revoke();
    }

    void releaseExcept(Set<String> keepIds) {
        for (Map.Entry<String, Lease> entry : new ArrayList<>(leases.entrySet())) {
            if (keepIds != null && keepIds.contains(entry.getKey())) continue;
            Lease removed = leases.remove(entry.getKey());
            if (removed != null) removed.revoke();
        }
    }

    private void serve(Socket socket) {
        try (Socket s = socket) {
            if (s.getInetAddress() == null || !s.getInetAddress().isLoopbackAddress()) return;
            try {
                s.setTcpNoDelay(true);
            } catch (Throwable ignored) {
            }
            s.setSoTimeout(30_000);
            InputStream in = new BufferedInputStream(s.getInputStream(), 8192);
            OutputStream out = new BufferedOutputStream(s.getOutputStream(), 64 * 1024);

            String reqLine = readHttpLine(in, 4096);
            if (reqLine == null || reqLine.isEmpty()) return;
            String[] parts = reqLine.split(" ");
            if (parts.length < 2) return;
            String method = parts[0].trim().toUpperCase(Locale.ROOT);
            if (!"GET".equals(method) && !"HEAD".equals(method)) {
                sendSimpleError(out, 405, "Method Not Allowed");
                return;
            }
            String rawTarget = parts[1].trim();
            int q = rawTarget.indexOf('?');
            String path = q >= 0 ? rawTarget.substring(0, q) : rawTarget;

            Map<String, String> reqHeaders = new HashMap<>();
            for (; ; ) {
                String line = readHttpLine(in, 4096);
                if (line == null || line.isEmpty()) break;
                int colon = line.indexOf(':');
                if (colon > 0) {
                    reqHeaders.put(
                            line.substring(0, colon).trim().toLowerCase(Locale.ROOT),
                            line.substring(colon + 1).trim());
                }
            }
            String origin = reqHeaders.get("origin");
            if (origin != null && !origin.isEmpty()) {
                sendSimpleError(out, 403, "Forbidden");
                return;
            }
            String host = reqHeaders.get("host");
            if (host != null && !host.isEmpty()) {
                String hostOnly =
                        host.startsWith("[") && host.indexOf(']') > 0
                                ? host.substring(0, host.indexOf(']') + 1)
                                : host.split(":", 2)[0];
                if (!ProxyAddress.isLoopbackHost(hostOnly)) {
                    sendSimpleError(out, 403, "Forbidden");
                    return;
                }
            }

            // Expected path: /bluray/<id>/<token>/stream.<ext>
            String[] segs = path.split("/");
            if (segs.length < 5 || !"bluray".equals(segs[1])) {
                sendSimpleError(out, 404, "Not Found");
                return;
            }
            Lease lease = leases.get(segs[2]);
            if (lease == null
                    || lease.revoked.get()
                    || !lease.token.equals(segs[3])
                    || !lease.streamPath.equals(path)) {
                sendSimpleError(out, 410, "Gone");
                return;
            }

            long total = lease.resolution.totalBytes;
            String rawRange = reqHeaders.get("range");
            long[] range = parseByteRange(rawRange, total);
            if (rawRange != null && !rawRange.isEmpty() && range == null) {
                StringBuilder hdr = new StringBuilder();
                hdr.append("HTTP/1.1 416 Range Not Satisfiable\r\n");
                hdr.append("Content-Range: bytes */").append(total).append("\r\n");
                hdr.append("Content-Length: 0\r\n");
                hdr.append("Connection: close\r\n\r\n");
                out.write(hdr.toString().getBytes(StandardCharsets.ISO_8859_1));
                out.flush();
                return;
            }

            boolean isRange = range != null;
            long reqStart = isRange ? range[0] : 0L;
            long reqEnd = isRange ? range[1] : Math.max(0L, total - 1L);
            long contentLen = total == 0L ? 0L : (reqEnd - reqStart + 1L);

            StringBuilder head = new StringBuilder();
            head.append(isRange ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n");
            head.append("Accept-Ranges: bytes\r\n");
            head.append("Content-Type: ").append(lease.resolution.contentType).append("\r\n");
            head.append("Cache-Control: no-store\r\n");
            if (isRange) {
                head.append("Content-Range: bytes ")
                        .append(reqStart)
                        .append('-')
                        .append(reqEnd)
                        .append('/')
                        .append(total)
                        .append("\r\n");
            }
            head.append("Content-Length: ").append(contentLen).append("\r\n");
            head.append("Connection: close\r\n\r\n");
            out.write(head.toString().getBytes(StandardCharsets.ISO_8859_1));
            out.flush();

            if ("HEAD".equals(method) || contentLen <= 0L) {
                return;
            }
            streamVirtualRange(lease, reqStart, reqEnd, out);
            out.flush();
        } catch (IOException ignored) {
            // Client disconnect / seek abort
        } catch (Throwable error) {
            AppLog.w("BlurayIsoProxy", "serve failed", error);
        }
    }

    private static void streamVirtualRange(
            Lease lease, long reqStart, long reqEnd, OutputStream out) throws IOException {
        List<VirtualSegment> segments = lease.segments;
        int lo = 0;
        int hi = segments.size() - 1;
        int segIdx = 0;
        while (lo <= hi) {
            int mid = (lo + hi) >>> 1;
            VirtualSegment seg = segments.get(mid);
            if (reqStart < seg.virtualStart) {
                hi = mid - 1;
            } else if (reqStart > seg.virtualEnd) {
                lo = mid + 1;
            } else {
                segIdx = mid;
                break;
            }
        }

        long cursor = reqStart;
        while (cursor <= reqEnd && segIdx < segments.size() && !lease.revoked.get()) {
            VirtualSegment seg = segments.get(segIdx);
            if (cursor > seg.virtualEnd) {
                segIdx++;
                continue;
            }
            long segEndWant = Math.min(reqEnd, seg.virtualEnd);
            long inFileOffset = cursor - seg.virtualStart;
            long inFileEnd = segEndWant - seg.virtualStart;

            if (seg.file.inlineData != null) {
                int start = (int) Math.min(seg.file.inlineData.length, inFileOffset);
                int len =
                        (int)
                                Math.min(
                                        seg.file.inlineData.length - start,
                                        inFileEnd - inFileOffset + 1L);
                if (len > 0) {
                    out.write(seg.file.inlineData, start, len);
                    cursor += len;
                }
                segIdx++;
                continue;
            }

            long extBaseInFile = 0L;
            for (IsoExtent ext : seg.file.extents) {
                if (cursor > segEndWant || lease.revoked.get()) break;
                long extEndInFile = extBaseInFile + ext.length - 1L;
                if (inFileOffset <= extEndInFile) {
                    long extReadOffset = ext.isoOffset + (inFileOffset - extBaseInFile);
                    long wantLen = Math.min(extEndInFile, inFileEnd) - inFileOffset + 1L;
                    lease.reader.streamRange(
                            extReadOffset, wantLen, out, lease.revoked, lease.activeConns);
                    inFileOffset += wantLen;
                    cursor += wantLen;
                }
                extBaseInFile += ext.length;
            }
            segIdx++;
        }
    }

    static long[] parseByteRange(String raw, long total) {
        if (raw == null || raw.trim().isEmpty() || total <= 0L) return null;
        String trimmed = raw.trim();
        if (!trimmed.toLowerCase(Locale.ROOT).startsWith("bytes=")) return null;
        String spec = trimmed.substring(6).split(",", 2)[0].trim();
        int dash = spec.indexOf('-');
        if (dash < 0) return null;
        String left = spec.substring(0, dash).trim();
        String right = spec.substring(dash + 1).trim();
        try {
            if (left.isEmpty()) {
                long suffix = Long.parseLong(right);
                if (suffix <= 0L) return null;
                long start = Math.max(0L, total - suffix);
                return new long[] {start, total - 1L};
            }
            long start = Long.parseLong(left);
            if (start < 0L || start >= total) return null;
            long end = right.isEmpty() ? total - 1L : Long.parseLong(right);
            if (end < start) return null;
            return new long[] {start, Math.min(end, total - 1L)};
        } catch (NumberFormatException ignored) {
            return null;
        }
    }

    private static String readHttpLine(InputStream in, int maxLen) throws IOException {
        ByteArrayOutputStream bos = new ByteArrayOutputStream(128);
        int b;
        while ((b = in.read()) != -1) {
            if (b == '\n') break;
            if (b != '\r') {
                bos.write(b);
                if (bos.size() > maxLen) throw new IOException("HTTP line too long");
            }
        }
        if (b == -1 && bos.size() == 0) return null;
        return new String(bos.toByteArray(), StandardCharsets.ISO_8859_1);
    }

    private static void sendSimpleError(OutputStream out, int code, String reason)
            throws IOException {
        String resp =
                "HTTP/1.1 "
                        + code
                        + " "
                        + reason
                        + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        out.write(resp.getBytes(StandardCharsets.ISO_8859_1));
        out.flush();
    }

    @Override
    public void close() {
        closed = true;
        for (Lease l : leases.values()) {
            l.revoke();
        }
        leases.clear();
        try {
            server.close();
        } catch (Throwable ignored) {
        }
        connectionPool.shutdownNow();
    }
}
