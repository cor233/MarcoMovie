// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.util.Base64;
import com.pilipala.source.MediaRequestHeaders;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URL;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.GZIPInputStream;
import org.json.JSONObject;

/**
 * Hardened loopback HTTP media proxy for Android 4.x (API 14+) TVs.
 *
 * <p>Bridges modern TLS 1.2/1.3, custom Referer/User-Agent/Cookie headers, gzipped/BOM/extensionless
 * HLS (.m3u8) playlist rewriting, PNG-disguised MPEG-TS stripping, long signed URL short-token
 * routing, and credential-stripped CDN redirects into a local {@code http://127.0.0.1/} stream
 * consumable by legacy Stagefright {@code MediaPlayer} and {@code IjkMediaPlayer}. Never disables
 * certificate or hostname verification and always strips credentials across origins or scheme
 * downgrades.
 */
public final class LiteMediaProxy {
    public static final int MODE_AUTO = 0;
    public static final int MODE_ALWAYS = 1;
    public static final int MODE_OFF = 2;

    private static final int MAX_LINE_BYTES = 16384;
    private static final int LONG_URL_THRESHOLD = 1800;
    private static final int MAX_ROUTE_ENTRIES = 1024;
    private static final int MAX_M3U8_BYTES = 4 * 1024 * 1024;

    private static final class RouteEntry {
        final String url;
        final Map<String, String> headers;

        RouteEntry(String url, Map<String, String> headers) {
            this.url = url;
            this.headers =
                    headers == null || headers.isEmpty()
                            ? Collections.<String, String>emptyMap()
                            : Collections.unmodifiableMap(
                                    new LinkedHashMap<String, String>(headers));
        }
    }

    private static LiteMediaProxy instance;
    private final ServerSocket server;
    private final String token = UUID.randomUUID().toString();
    private final ExecutorService pool = Executors.newFixedThreadPool(16);
    private final Thread acceptThread;
    private final AtomicLong routeSeq = new AtomicLong(1L);
    private final Map<String, RouteEntry> routeTable =
            Collections.synchronizedMap(
                    new LinkedHashMap<String, RouteEntry>(128, 0.75f, true) {
                        @Override
                        protected boolean removeEldestEntry(Map.Entry<String, RouteEntry> eldest) {
                            return size() > MAX_ROUTE_ENTRIES;
                        }
                    });
    private volatile boolean closed;

    private LiteMediaProxy() throws IOException {
        server = new ServerSocket(0, 32, InetAddress.getByName("127.0.0.1"));
        acceptThread =
                new Thread(
                        new Runnable() {
                            public void run() {
                                acceptLoop();
                            }
                        },
                        "LiteMediaProxy-Accept");
        acceptThread.setDaemon(true);
        acceptThread.start();
    }

    public static synchronized LiteMediaProxy get() throws IOException {
        if (instance == null || instance.closed) {
            instance = new LiteMediaProxy();
        }
        return instance;
    }

    public static boolean isActiveProxyPort(int port) {
        LiteMediaProxy current = instance;
        return current != null && !current.closed && port > 0 && current.port() == port;
    }

    public int port() {
        return server.getLocalPort();
    }

    private static boolean isSelfProxyUrl(URL u) {
        LiteMediaProxy current = instance;
        if (current == null || current.closed || u == null) return false;
        String host = u.getHost();
        return "127.0.0.1".equalsIgnoreCase(host) && u.getPort() == current.port();
    }

    public static String wrapIfNeeded(
            String address, Map<String, String> headers, int mode, boolean isIjk) {
        if (address == null || address.length() == 0) return address;
        String unwrapped = LiteCspEngine.unwrapDeadLoopbackUrl(address.trim());
        if (LiteSourceEngine.isNonHttpMediaScheme(unwrapped)) {
            return unwrapped;
        }
        try {
            String normalized = LiteCatalog.http(unwrapped);
            URL u = new URL(normalized);
            if (isSelfProxyUrl(u)) return normalized;
            String host = u.getHost().toLowerCase(Locale.US);
            boolean isLocal =
                    "127.0.0.1".equals(host) || "localhost".equals(host) || "10.0.2.2".equals(host);
            boolean isHttps = "https".equalsIgnoreCase(u.getProtocol());
            boolean hasCustomHeaders = headers != null && !headers.isEmpty();
            boolean looksHls = looksLikeM3u8Url(normalized);
            if (mode == MODE_OFF && !(isIjk && isHttps)) {
                return normalized;
            }
            if (mode == MODE_AUTO) {
                if (isLocal && !hasCustomHeaders && !(isIjk && isHttps)) return normalized;
                if (!isHttps && !hasCustomHeaders && !looksHls) return normalized;
            }
            return get().buildProxyUrl(normalized, headers);
        } catch (Exception ignored) {
            return unwrapped;
        }
    }

    private static boolean looksLikeM3u8Url(String url) {
        if (url == null) return false;
        String lower = url.toLowerCase(Locale.US);
        String path = lower.split("[?#]", 2)[0];
        return path.endsWith(".m3u8") || path.endsWith(".m3u") || lower.contains(".m3u8");
    }

    public String buildProxyUrl(String targetUrl, Map<String, String> headers) throws Exception {
        String lower = targetUrl.toLowerCase(Locale.US);
        String suffix = "/stream";
        if (lower.contains(".m3u8")) suffix = "/stream.m3u8";
        else if (lower.contains(".mp4")) suffix = "/stream.mp4";
        else if (lower.contains(".ts")) suffix = "/stream.ts";
        else if (lower.contains(".flv")) suffix = "/stream.flv";
        else if (lower.contains(".mkv")) suffix = "/stream.mkv";

        String encodedUrl =
                Base64.encodeToString(
                        targetUrl.getBytes("UTF-8"),
                        Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING);
        String encodedHeaders = "";
        if (headers != null && !headers.isEmpty()) {
            JSONObject obj = new JSONObject();
            for (Map.Entry<String, String> e : headers.entrySet()) {
                if (e.getKey() != null && e.getValue() != null) {
                    obj.put(e.getKey(), e.getValue());
                }
            }
            encodedHeaders =
                    Base64.encodeToString(
                            obj.toString().getBytes("UTF-8"),
                            Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING);
        }

        if (encodedUrl.length() + encodedHeaders.length() > LONG_URL_THRESHOLD) {
            String key = Long.toString(routeSeq.getAndIncrement(), 36);
            routeTable.put(key, new RouteEntry(targetUrl, headers));
            return "http://127.0.0.1:" + port() + "/" + token + suffix + "?id=" + key;
        }

        return "http://127.0.0.1:"
                + port()
                + "/"
                + token
                + suffix
                + "?u="
                + URLEncoder.encode(encodedUrl, "UTF-8")
                + (encodedHeaders.length() > 0
                        ? "&h=" + URLEncoder.encode(encodedHeaders, "UTF-8")
                        : "");
    }

    private void acceptLoop() {
        while (!closed) {
            Socket client = null;
            try {
                client = server.accept();
                final Socket accepted = client;
                pool.execute(
                        new Runnable() {
                            public void run() {
                                handleClient(accepted);
                            }
                        });
            } catch (Exception e) {
                if (client != null) {
                    try {
                        client.close();
                    } catch (Exception ignored) {
                    }
                }
                if (closed) break;
            }
        }
    }

    private static String readLine(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream(128);
        int c;
        while ((c = in.read()) != -1) {
            if (c == '\n') return new String(out.toByteArray(), "US-ASCII").trim();
            if (out.size() >= MAX_LINE_BYTES) throw new IOException("Header line too long");
            out.write(c);
        }
        if (out.size() > 0) return new String(out.toByteArray(), "US-ASCII").trim();
        throw new EOFException();
    }

    private void handleClient(Socket client) {
        try {
            client.setSoTimeout(20000);
            InputStream in = client.getInputStream();
            String requestLine = readLine(in);
            String[] parts = requestLine.split(" ");
            if (parts.length < 2) {
                sendSimpleError(client, 400, "Bad Request");
                return;
            }
            String method = parts[0].toUpperCase(Locale.US);
            String pathAndQuery = parts[1];
            String rangeHeader = null;
            for (int i = 0; i < 64; i++) {
                String h = readLine(in);
                if (h.length() == 0) break;
                int colon = h.indexOf(':');
                if (colon > 0) {
                    String k = h.substring(0, colon).trim().toLowerCase(Locale.US);
                    String v = h.substring(colon + 1).trim();
                    if ("range".equals(k)) rangeHeader = v;
                }
            }
            if (!("GET".equals(method) || "HEAD".equals(method))) {
                sendSimpleError(client, 405, "Method Not Allowed");
                return;
            }
            String prefix = "/" + token + "/";
            if (!pathAndQuery.startsWith(prefix)) {
                sendSimpleError(client, 403, "Forbidden");
                return;
            }
            int qIdx = pathAndQuery.indexOf('?');
            if (qIdx < 0) {
                sendSimpleError(client, 400, "Missing query");
                return;
            }
            String query = pathAndQuery.substring(qIdx + 1);
            String uParam = null, hParam = null, idParam = null;
            for (String kv : query.split("&")) {
                int eq = kv.indexOf('=');
                if (eq > 0) {
                    String k = kv.substring(0, eq);
                    String v = URLDecoder.decode(kv.substring(eq + 1), "UTF-8");
                    if ("u".equals(k)) uParam = v;
                    else if ("h".equals(k)) hParam = v;
                    else if ("id".equals(k)) idParam = v;
                }
            }

            String targetUrl;
            Map<String, String> headers = new LinkedHashMap<String, String>();
            if (idParam != null && idParam.length() > 0) {
                RouteEntry entry = routeTable.get(idParam);
                if (entry == null) {
                    sendSimpleError(client, 404, "Route Expired");
                    return;
                }
                targetUrl = LiteCatalog.http(entry.url);
                headers.putAll(entry.headers);
            } else {
                if (uParam == null || uParam.length() == 0) {
                    sendSimpleError(client, 400, "Missing url");
                    return;
                }
                targetUrl =
                        LiteCatalog.http(
                                new String(
                                        Base64.decode(
                                                uParam,
                                                Base64.URL_SAFE
                                                        | Base64.NO_WRAP
                                                        | Base64.NO_PADDING),
                                        "UTF-8"));
                if (hParam != null && hParam.length() > 0) {
                    JSONObject obj =
                            new JSONObject(
                                    new String(
                                            Base64.decode(
                                                    hParam,
                                                    Base64.URL_SAFE
                                                            | Base64.NO_WRAP
                                                            | Base64.NO_PADDING),
                                            "UTF-8"));
                    Iterator<String> it = obj.keys();
                    while (it.hasNext()) {
                        String k = it.next();
                        headers.put(k, obj.optString(k, ""));
                    }
                }
            }
            proxyUpstream(client, "HEAD".equals(method), targetUrl, headers, rangeHeader);
        } catch (Exception err) {
            try {
                sendSimpleError(client, 502, "Bad Gateway");
            } catch (Exception ignored) {
            }
        } finally {
            try {
                client.close();
            } catch (Exception ignored) {
            }
        }
    }

    private void proxyUpstream(
            Socket client,
            boolean headOnly,
            String targetUrl,
            Map<String, String> headers,
            String rangeHeader)
            throws Exception {
        String current = targetUrl;
        Map<String, String> activeHeaders =
                headers == null
                        ? new LinkedHashMap<String, String>()
                        : new LinkedHashMap<String, String>(headers);
        Map<String, LiteCatalog.RedirectCookie> redirectCookies =
                new LinkedHashMap<String, LiteCatalog.RedirectCookie>();

        for (int redirects = 0; redirects < 8; redirects++) {
            boolean urlLooksM3u8 = looksLikeM3u8Url(current);
            HttpURLConnection c = (HttpURLConnection) new URL(current).openConnection();
            if (c instanceof javax.net.ssl.HttpsURLConnection) {
                NetworkTls.configure((javax.net.ssl.HttpsURLConnection) c);
            }
            c.setConnectTimeout(10000);
            c.setReadTimeout(20000);
            c.setInstanceFollowRedirects(false);
            // Send HEAD upstream for binary HEAD requests; use GET when rewriting M3U8 so Content-Length matches
            if (headOnly && !urlLooksM3u8) {
                c.setRequestMethod("HEAD");
            }
            c.setRequestProperty("User-Agent", LiteCatalog.USER_AGENT);
            c.setRequestProperty("Accept-Encoding", "identity");
            if (activeHeaders != null) {
                for (Map.Entry<String, String> e : activeHeaders.entrySet()) {
                    c.setRequestProperty(e.getKey(), e.getValue());
                }
            }
            if (rangeHeader != null && rangeHeader.length() > 0 && !urlLooksM3u8) {
                c.setRequestProperty("Range", rangeHeader);
            }
            try {
                int status = c.getResponseCode();
                List<String> setCookies = c.getHeaderFields().get("Set-Cookie");
                if (setCookies == null) {
                    for (Map.Entry<String, List<String>> entry : c.getHeaderFields().entrySet()) {
                        if ("set-cookie".equalsIgnoreCase(entry.getKey())) {
                            setCookies = entry.getValue();
                            break;
                        }
                    }
                }
                List<LiteCatalog.RedirectCookie> parsedCookies =
                        LiteCatalog.parseSetCookies(setCookies, new URL(current));
                for (int i = 0; i < parsedCookies.size(); i++) {
                    LiteCatalog.RedirectCookie rc = parsedCookies.get(i);
                    redirectCookies.put(
                            rc.domain + "|" + rc.hostOnly + "|" + rc.path + "|" + rc.name, rc);
                }

                if (status >= 300 && status < 400) {
                    String loc = c.getHeaderField("Location");
                    if (loc == null) throw new IOException("Redirect missing Location");
                    String next = LiteCatalog.http(new URL(new URL(current), loc).toString());
                    URL before = new URL(current), after = new URL(next);
                    // MediaRequestHeaders.forTarget strictly strips Authorization/Cookie/tokens on cross-origin or https->http downgrade
                    Map<String, String> nextHeaders =
                            new LinkedHashMap<String, String>(
                                    MediaRequestHeaders.forTarget(activeHeaders, current, next));
                    if (!("https".equalsIgnoreCase(before.getProtocol())
                            && "http".equalsIgnoreCase(after.getProtocol()))) {
                        LiteCatalog.mergeRedirectCookies(
                                nextHeaders, redirectCookies.values(), after);
                    }
                    activeHeaders = nextHeaders;
                    current = next;
                    continue;
                }
                if (status < 200 || status >= 300) {
                    sendSimpleError(client, status, "Upstream Error");
                    return;
                }
                String contentType = c.getContentType();
                if (contentType == null || contentType.length() == 0) {
                    contentType = "application/octet-stream";
                }
                String lowerCt = contentType.toLowerCase(Locale.US);
                boolean isM3u8 = urlLooksM3u8 || lowerCt.contains("mpegurl");
                boolean isGzip = "gzip".equalsIgnoreCase(c.getContentEncoding());
                OutputStream out = client.getOutputStream();

                if (isM3u8) {
                    InputStream in = c.getInputStream();
                    if (isGzip) in = new GZIPInputStream(in);
                    byte[] rawBytes = readBounded(in, MAX_M3U8_BYTES);
                    String text = stripBom(new String(rawBytes, "UTF-8"));
                    if (text.trim().startsWith("#EXTM3U")) {
                        sendRewrittenM3u8(out, headOnly, text, current, activeHeaders);
                        return;
                    }
                    sendRawBuffer(out, headOnly, contentType, rawBytes);
                    return;
                }

                if (headOnly) {
                    writeStreamHeaders(
                            out,
                            status,
                            contentType,
                            c.getHeaderField("Content-Range"),
                            c.getHeaderField("Accept-Ranges"),
                            parseContentLength(c.getHeaderField("Content-Length")));
                    out.flush();
                    return;
                }

                InputStream in = c.getInputStream();
                if (isGzip) in = new GZIPInputStream(in);
                long contentLen = isGzip ? -1L : parseContentLength(c.getHeaderField("Content-Length"));

                // Peek first buffer to detect (1) extensionless M3U8 playlists or (2) PNG/image-disguised MPEG-TS
                byte[] firstChunk = new byte[8192];
                int firstRead = readChunkFully(in, firstChunk);
                if (firstRead <= 0) {
                    writeStreamHeaders(out, status, contentType, null, "bytes", 0L);
                    out.flush();
                    return;
                }

                if (status == 200
                        && rangeHeader == null
                        && looksLikeM3u8HeaderBytes(firstChunk, firstRead)) {
                    ByteArrayOutputStream buf = new ByteArrayOutputStream(firstRead + 4096);
                    buf.write(firstChunk, 0, firstRead);
                    byte[] tmp = new byte[8192];
                    int n;
                    while ((n = in.read(tmp)) != -1) {
                        if (buf.size() + n > MAX_M3U8_BYTES) {
                            throw new IOException("M3U8 playlist too large");
                        }
                        buf.write(tmp, 0, n);
                    }
                    String text = stripBom(new String(buf.toByteArray(), "UTF-8"));
                    sendRewrittenM3u8(out, false, text, current, activeHeaders);
                    return;
                }

                int tsSkip = 0;
                if (status == 200 && rangeHeader == null) {
                    tsSkip = detectDisguisedTsOffset(firstChunk, firstRead);
                }
                if (tsSkip > 0) {
                    contentType = "video/mp2t";
                    if (contentLen >= tsSkip) {
                        contentLen -= tsSkip;
                    }
                }

                writeStreamHeaders(
                        out,
                        status,
                        contentType,
                        c.getHeaderField("Content-Range"),
                        c.getHeaderField("Accept-Ranges"),
                        contentLen);
                out.write(firstChunk, tsSkip, firstRead - tsSkip);
                byte[] buf = new byte[16384];
                int n;
                while ((n = in.read(buf)) != -1) {
                    out.write(buf, 0, n);
                }
                out.flush();
                return;
            } finally {
                c.disconnect();
            }
        }
        sendSimpleError(client, 502, "Too many redirects");
    }

    private void sendRewrittenM3u8(
            OutputStream out,
            boolean headOnly,
            String m3u8Text,
            String currentUrl,
            Map<String, String> activeHeaders)
            throws Exception {
        String rewritten = rewriteM3u8(m3u8Text, currentUrl, activeHeaders);
        byte[] payload = rewritten.getBytes("UTF-8");
        String resp =
                "HTTP/1.1 200 OK\r\n"
                        + "Content-Type: application/vnd.apple.mpegurl\r\n"
                        + "Content-Length: "
                        + payload.length
                        + "\r\n"
                        + "Connection: close\r\n\r\n";
        out.write(resp.getBytes("US-ASCII"));
        if (!headOnly) out.write(payload);
        out.flush();
    }

    private static void sendRawBuffer(
            OutputStream out, boolean headOnly, String contentType, byte[] rawBytes)
            throws IOException {
        String resp =
                "HTTP/1.1 200 OK\r\n"
                        + "Content-Type: "
                        + contentType
                        + "\r\n"
                        + "Content-Length: "
                        + rawBytes.length
                        + "\r\n"
                        + "Connection: close\r\n\r\n";
        out.write(resp.getBytes("US-ASCII"));
        if (!headOnly) out.write(rawBytes);
        out.flush();
    }

    private static void writeStreamHeaders(
            OutputStream out,
            int status,
            String contentType,
            String contentRange,
            String acceptRanges,
            long contentLen)
            throws IOException {
        StringBuilder hdr = new StringBuilder();
        hdr.append("HTTP/1.1 ")
                .append(status == 206 ? "206 Partial Content" : "200 OK")
                .append("\r\n");
        hdr.append("Content-Type: ").append(contentType).append("\r\n");
        if (contentRange != null) {
            hdr.append("Content-Range: ").append(contentRange).append("\r\n");
        }
        hdr.append("Accept-Ranges: ")
                .append(acceptRanges != null ? acceptRanges : "bytes")
                .append("\r\n");
        if (contentLen >= 0L) {
            hdr.append("Content-Length: ").append(contentLen).append("\r\n");
        }
        hdr.append("Connection: close\r\n\r\n");
        out.write(hdr.toString().getBytes("US-ASCII"));
    }

    private static byte[] readBounded(InputStream in, int maxBytes) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        byte[] chunk = new byte[8192];
        int n;
        while ((n = in.read(chunk)) != -1) {
            if (buf.size() + n > maxBytes) {
                throw new IOException("M3U8 playlist too large");
            }
            buf.write(chunk, 0, n);
        }
        return buf.toByteArray();
    }

    private static int readChunkFully(InputStream in, byte[] buf) throws IOException {
        int total = 0;
        while (total < buf.length) {
            int n = in.read(buf, total, buf.length - total);
            if (n == -1) break;
            total += n;
            // For fast streaming, once we have at least 1024 bytes we can inspect headers immediately
            if (total >= 1024) break;
        }
        return total;
    }

    private static String stripBom(String s) {
        if (s != null && s.length() > 0 && s.charAt(0) == '\ufeff') {
            return s.substring(1);
        }
        return s == null ? "" : s;
    }

    private static boolean looksLikeM3u8HeaderBytes(byte[] buf, int len) {
        int pos = 0;
        if (len >= 3
                && (buf[0] & 0xFF) == 0xEF
                && (buf[1] & 0xFF) == 0xBB
                && (buf[2] & 0xFF) == 0xBF) {
            pos = 3;
        }
        while (pos < len
                && (buf[pos] == ' ' || buf[pos] == '\t' || buf[pos] == '\r' || buf[pos] == '\n')) {
            pos++;
        }
        if (len - pos < 7) return false;
        return buf[pos] == '#'
                && buf[pos + 1] == 'E'
                && buf[pos + 2] == 'X'
                && buf[pos + 3] == 'T'
                && buf[pos + 4] == 'M'
                && buf[pos + 5] == '3'
                && buf[pos + 6] == 'U';
    }

    /**
     * Detects fake PNG/GIF/BMP/JPEG headers prepended to MPEG-TS segments (a common anti-hotlink
     * obfuscation in Chinese VOD CDNs). Returns the byte offset of the first real MPEG-TS sync byte
     * ({@code 0x47} repeating at +188 and +376), or {@code 0} if the buffer is not disguised.
     */
    static int detectDisguisedTsOffset(byte[] buf, int len) {
        if (buf == null || len < 380) return 0;
        // Already genuine MPEG-TS at offset 0
        if (buf[0] == 0x47 && buf[188] == 0x47 && buf[376] == 0x47) return 0;
        int b0 = buf[0] & 0xFF;
        int b1 = buf[1] & 0xFF;
        int b2 = buf[2] & 0xFF;
        int b3 = buf[3] & 0xFF;
        boolean fakeImageMagic =
                (b0 == 0x89 && b1 == 0x50 && b2 == 0x4E && b3 == 0x47) // PNG
                        || (b0 == 0xFF && b1 == 0xD8) // JPEG
                        || (b0 == 0x47 && b1 == 0x49 && b2 == 0x46 && b3 == 0x38) // GIF8
                        || (b0 == 0x42 && b1 == 0x4D); // BMP
        if (!fakeImageMagic) return 0;
        int limit = len - 377;
        for (int i = 4; i <= limit; i++) {
            if (buf[i] == 0x47 && buf[i + 188] == 0x47 && buf[i + 376] == 0x47) {
                return i;
            }
        }
        return 0;
    }

    public String rewriteM3u8(String m3u8Text, String baseUrl, Map<String, String> headers)
            throws Exception {
        StringBuilder out = new StringBuilder(m3u8Text.length() + 512);
        URL base = new URL(baseUrl);
        String[] lines = stripBom(m3u8Text).split("\r?\n");
        for (int i = 0; i < lines.length; i++) {
            String line = lines[i].trim();
            if (line.length() == 0) continue;
            if (line.startsWith("#")) {
                line = rewriteAllTagUris(line, base, baseUrl, headers);
                out.append(line).append('\n');
            } else {
                try {
                    String resolved = LiteCatalog.http(new URL(base, line).toString());
                    out.append(childProxyUrl(baseUrl, resolved, headers)).append('\n');
                } catch (Exception invalid) {
                    out.append(line).append('\n');
                }
            }
        }
        return out.toString();
    }

    private String rewriteAllTagUris(
            String line, URL base, String baseUrl, Map<String, String> headers) {
        int searchFrom = 0;
        String current = line;
        while (true) {
            int uriStart = current.indexOf("URI=\"", searchFrom);
            if (uriStart < 0) break;
            int valStart = uriStart + 5;
            int valEnd = current.indexOf('"', valStart);
            if (valEnd <= valStart) break;
            String rawUri = current.substring(valStart, valEnd);
            try {
                String resolved = LiteCatalog.http(new URL(base, rawUri).toString());
                String proxied = childProxyUrl(baseUrl, resolved, headers);
                current = current.substring(0, valStart) + proxied + current.substring(valEnd);
                searchFrom = valStart + proxied.length() + 1;
            } catch (Exception ignored) {
                searchFrom = valEnd + 1;
            }
        }
        return current;
    }

    private String childProxyUrl(String parent, String child, Map<String, String> headers)
            throws Exception {
        // MediaRequestHeaders.forTarget strips Authorization/Cookie/X-Api-Key/tokens whenever
        // origin differs (including cross-host, cross-port, or https->http CDN segment fallback).
        return buildProxyUrl(child, MediaRequestHeaders.forTarget(headers, parent, child));
    }

    private static void sendSimpleError(Socket client, int code, String message)
            throws IOException {
        byte[] body = message.getBytes("UTF-8");
        OutputStream out = client.getOutputStream();
        out.write(
                ("HTTP/1.1 "
                                + code
                                + " "
                                + message
                                + "\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\nContent-Length: "
                                + body.length
                                + "\r\n\r\n")
                        .getBytes("US-ASCII"));
        out.write(body);
        out.flush();
    }

    static long parseContentLength(String raw) {
        if (raw == null) return -1L;
        String trimmed = raw.trim();
        if (trimmed.length() == 0) return -1L;
        try {
            long parsed = Long.parseLong(trimmed);
            return parsed >= 0L ? parsed : -1L;
        } catch (NumberFormatException invalid) {
            return -1L;
        }
    }

    public void close() {
        closed = true;
        routeTable.clear();
        try {
            server.close();
        } catch (Exception ignored) {
        }
        acceptThread.interrupt();
        pool.shutdownNow();
    }
}
