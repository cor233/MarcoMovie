package com.pilipala.marcomovie;

import android.app.Application;
import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import org.json.JSONObject;

/** Independent loopback-only implementation of the observed CSP HTTP response ABI. */
public final class LocalProxy implements Closeable {
    static boolean loopbackHost(String host) {
        return ProxyAddress.isLoopbackHost(host);
    }

    final Application app;
    final Cms.Config config;
    final ServerSocket server;
    final String token = UUID.randomUUID().toString().replace("-", "");
    final ThreadPoolExecutor requests = createRequestExecutor();
    final Map<Socket, RequestScope> activeRequests = new ConcurrentHashMap<>();
    private final Map<String, RequestScope> activeRangeStreams = new ConcurrentHashMap<>();

    private static ThreadPoolExecutor createRequestExecutor() {
        ThreadPoolExecutor pool =
                new ThreadPoolExecutor(
                        8, 96, 45, TimeUnit.SECONDS, new SynchronousQueue<Runnable>());
        pool.allowCoreThreadTimeOut(true);
        return pool;
    }

    interface ScriptResolver {
        Object[] resolve(Map<String, String> params) throws Exception;
    }

    interface SourceResolver {
        Object[] resolve(Application app, Cms.Config config, Map<String, String> params)
                throws Exception;
    }

    interface DanmakuConsumer {
        void accept(String path);
    }

    interface RouteHandler {
        boolean handle(
                String path,
                String method,
                Map<String, String> queryParams,
                Map<String, String> headers,
                OutputStream out)
                throws IOException;
    }

    static volatile ScriptResolver nativePythonProxy;
    static volatile ScriptResolver webViewJsProxy;
    static volatile RouteHandler hlsRouteHandler;
    static volatile RouteHandler diskCacheRouteHandler;

    private static Object[] resolveDefaultScript(Map<String, String> params) throws Exception {
        if ("py".equalsIgnoreCase(params.get("do")) && nativePythonProxy != null) {
            Object[] nativeRes = nativePythonProxy.resolve(params);
            if (nativeRes != null) return nativeRes;
        }
        if (webViewJsProxy != null) {
            Object[] webRes = webViewJsProxy.resolve(params);
            if (webRes != null) return webRes;
        }
        return JsEngine.proxyFor(params);
    }

    private final ScriptResolver scripts;
    private final SourceResolver sources;

    interface SiteAccounts {
        Map<String, String> authorized(String scope);
    }

    private final SiteAccounts siteAccounts;
    volatile DanmakuConsumer danmakuConsumer = CspEngine::onPluginDanmaku;
    volatile boolean closed;

    public LocalProxy(Application application, Cms.Config source) throws IOException {
        this(application, source, LocalProxy::resolveDefaultScript, CspEngine::proxy);
    }

    LocalProxy(Application application, Cms.Config source, ScriptResolver scripts)
            throws IOException {
        this(application, source, scripts, CspEngine::proxy);
    }

    LocalProxy(
            Application application,
            Cms.Config source,
            ScriptResolver scripts,
            SourceResolver sources)
            throws IOException {
        this(
                application,
                source,
                scripts,
                sources,
                scope ->
                        application == null
                                ? Collections.emptyMap()
                                : NetdiskCookieSync.authorizedSiteAccounts(application, scope));
    }

    LocalProxy(
            Application application,
            Cms.Config source,
            ScriptResolver scripts,
            SourceResolver sources,
            SiteAccounts siteAccounts)
            throws IOException {
        ProxyAddress.ensureLoopbackDirectProxySelector();
        app = application;
        config = source;
        this.scripts = scripts;
        this.sources = sources;
        this.siteAccounts = siteAccounts;
        server = bind();
        ProxyAddress.port = server.getLocalPort();
        ProxyAddress.token = token;
        Thread accept =
                new Thread(
                        () -> {
                            int consecutiveAcceptErrors = 0;
                            while (!closed)
                                try {
                                    Socket socket = server.accept();
                                    try {
                                        socket.setTcpNoDelay(true);
                                        socket.setSendBufferSize(256 * 1024);
                                    } catch (Throwable ignored) {
                                    }
                                    consecutiveAcceptErrors = 0;
                                    RequestScope scope = new RequestScope();
                                    activeRequests.put(socket, scope);
                                    try {
                                        if (closed) throw new RejectedExecutionException();
                                        requests.execute(
                                                () -> {
                                                    try {
                                                        scope.call(
                                                                () -> {
                                                                    serve(socket);
                                                                    return null;
                                                                });
                                                    } catch (Exception ignored) {
                                                    } finally {
                                                        scope.cancel();
                                                        activeRequests.remove(socket);
                                                        try {
                                                            socket.close();
                                                        } catch (IOException ignored) {
                                                        }
                                                    }
                                                });
                                    } catch (RejectedExecutionException full) {
                                        activeRequests.remove(socket);
                                        scope.cancel();
                                        socket.close();
                                    }
                                } catch (IOException e) {
                                    if (closed || server.isClosed()) {
                                        if (!closed) close();
                                        break;
                                    }
                                    consecutiveAcceptErrors++;
                                    AppLog.w(
                                            "LocalProxy",
                                            "transient accept error #" + consecutiveAcceptErrors,
                                            e);
                                    if (consecutiveAcceptErrors >= 16) {
                                        close();
                                        break;
                                    }
                                    try {
                                        Thread.sleep(Math.min(500L, 40L * consecutiveAcceptErrors));
                                    } catch (InterruptedException ie) {
                                        Thread.currentThread().interrupt();
                                        break;
                                    }
                                }
                        },
                        "movie-loopback-proxy");
        accept.setDaemon(true);
        accept.start();
    }

    static ServerSocket bind() throws IOException {
        ServerSocket socket = new ServerSocket();
        try {
            socket.setReuseAddress(true);
            socket.bind(new InetSocketAddress("0.0.0.0", 9978));
            return socket;
        } catch (BindException occupied) {
            socket.close();
            ServerSocket fallback = new ServerSocket();
            try {
                fallback.setReuseAddress(true);
                fallback.bind(new InetSocketAddress("0.0.0.0", 0));
                return fallback;
            } catch (IOException failure) {
                fallback.close();
                throw failure;
            }
        } catch (IOException error) {
            socket.close();
            throw error;
        }
    }

    static String address() {
        return ProxyAddress.base();
    }

    /** Only the CSP host's reserved /proxy URLs are relocated, never arbitrary loopback services. */
    static String rewrite(String value) {
        return ProxyAddress.rewrite(value, ProxyAddress.port, ProxyAddress.token);
    }

    static String line(InputStream in, int limit) throws IOException {
        String s = lineOrNull(in, limit);
        return s == null ? "" : s;
    }

    private static String lineOrNull(InputStream in, int limit) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) != -1) {
            if (c == '\n') break;
            if (c != '\r') b.write(c);
            if (b.size() > limit) throw new IOException("HTTP line too large");
        }
        if (c == -1 && b.size() == 0) return null;
        return b.toString("UTF-8");
    }

    private static final class BodyPayload {
        final InputStream stream;
        final byte[] fixedBytes;

        BodyPayload(InputStream stream, byte[] fixedBytes) {
            this.stream = stream;
            this.fixedBytes = fixedBytes;
        }
    }

    private static BodyPayload extractBody(Object raw) throws UnsupportedEncodingException {
        if (raw instanceof InputStream) {
            return new BodyPayload((InputStream) raw, null);
        }
        if (raw instanceof byte[]) {
            byte[] b = (byte[]) raw;
            return new BodyPayload(new ByteArrayInputStream(b), b);
        }
        if (raw instanceof java.nio.ByteBuffer) {
            java.nio.ByteBuffer buf = ((java.nio.ByteBuffer) raw).slice();
            byte[] b = new byte[buf.remaining()];
            buf.get(b);
            return new BodyPayload(new ByteArrayInputStream(b), b);
        }
        byte[] b = raw == null ? new byte[0] : raw.toString().getBytes("UTF-8");
        return new BodyPayload(new ByteArrayInputStream(b), b);
    }

    private static String extractHeaderIgnoreCase(Object headersObj, String targetKey) {
        if (!(headersObj instanceof Map)) return null;
        for (Map.Entry<?, ?> e : ((Map<?, ?>) headersObj).entrySet()) {
            if (e.getKey() != null
                    && String.valueOf(e.getKey()).equalsIgnoreCase(targetKey)
                    && e.getValue() != null) {
                return String.valueOf(e.getValue());
            }
        }
        return null;
    }

    private static String reasonPhrase(int code) {
        switch (code) {
            case 200:
                return "OK";
            case 206:
                return "Partial Content";
            case 301:
                return "Moved Permanently";
            case 302:
                return "Found";
            case 303:
                return "See Other";
            case 307:
                return "Temporary Redirect";
            case 308:
                return "Permanent Redirect";
            case 400:
                return "Bad Request";
            case 403:
                return "Forbidden";
            case 404:
                return "Not Found";
            case 416:
                return "Range Not Satisfiable";
            case 502:
                return "Bad Gateway";
            default:
                return "Response";
        }
    }

    static long[] parseContentRange(String contentRange) {
        if (contentRange == null) return null;
        // e.g. "bytes 0-1048575/4582918231"
        String s = contentRange.trim();
        if (!s.regionMatches(true, 0, "bytes ", 0, 6)) return null;
        int slash = s.indexOf('/');
        String rangePart = (slash > 6 ? s.substring(6, slash) : s.substring(6)).trim();
        String totalPart = slash > 6 ? s.substring(slash + 1).trim() : "*";
        int dash = rangePart.indexOf('-');
        if (dash <= 0 || dash >= rangePart.length() - 1) return null;
        try {
            long start = Long.parseLong(rangePart.substring(0, dash).trim());
            long end = Long.parseLong(rangePart.substring(dash + 1).trim());
            long total = "*".equals(totalPart) ? -1L : Long.parseLong(totalPart);
            if (end >= start && start >= 0) return new long[] {start, end, total};
        } catch (NumberFormatException ignored) {
        }
        return null;
    }

    /**
     * Parses a single HTTP Range header into {@code [start, end, isSuffix(1/0), suffixLen]}.
     * Returns {@code null} when header is absent or malformed.
     */
    static long[] parseClientRangeSpec(String rangeHeader) {
        if (rangeHeader == null) return null;
        String s = rangeHeader.trim();
        if (!s.regionMatches(true, 0, "bytes=", 0, 6)) return null;
        String spec = s.substring(6).trim();
        int comma = spec.indexOf(',');
        if (comma >= 0) spec = spec.substring(0, comma).trim();
        int dash = spec.indexOf('-');
        if (dash < 0) return null;
        String startPart = spec.substring(0, dash).trim();
        String endPart = spec.substring(dash + 1).trim();
        try {
            if (startPart.isEmpty()) {
                if (endPart.isEmpty()) return null;
                long suffixLen = Long.parseLong(endPart);
                if (suffixLen <= 0L) return null;
                return new long[] {-1L, -1L, 1L, suffixLen};
            }
            long start = Long.parseLong(startPart);
            if (start < 0L) return null;
            long end = endPart.isEmpty() ? -1L : Long.parseLong(endPart);
            if (end >= 0L && end < start) return null;
            return new long[] {start, end, 0L, -1L};
        } catch (NumberFormatException ignored) {
            return null;
        }
    }

    void serve(Socket socket) {
        try (Socket connection = socket) {
            InetAddress peer = connection.getInetAddress();
            if (peer == null || !ProxyAddress.isPrivateLanAddress(peer)) return;
            boolean isLoopbackPeer = peer.isLoopbackAddress();
            String remoteIp = peer.getHostAddress();
            try {
                connection.setTcpNoDelay(true);
            } catch (SocketException ignored) {
            }
            connection.setSoTimeout(30000);
            InputStream in = new BufferedInputStream(connection.getInputStream(), 8192);
            OutputStream out = new BufferedOutputStream(connection.getOutputStream(), 64 * 1024);
            boolean firstRequest = true;
            int emptyLeadingLines = 0;
            while (!closed) {
                if (!firstRequest) {
                    connection.setSoTimeout(5000);
                }
                String requestLine = lineOrNull(in, 8192);
                if (requestLine == null) break;
                if (requestLine.isEmpty()) {
                    if (++emptyLeadingLines > 2) break;
                    continue;
                }
                emptyLeadingLines = 0;
                if (!firstRequest) {
                    connection.setSoTimeout(30000);
                }
                firstRequest = false;
                if (!serveSingleRequest(requestLine, in, out, isLoopbackPeer, remoteIp)) {
                    break;
                }
            }
        } catch (Exception ignored) {
        }
    }

    static File resolveSandboxedTvFile(String requestPath, List<File> allowedTvRoots) {
        if (requestPath == null || allowedTvRoots == null || allowedTvRoots.isEmpty()) return null;
        if (!requestPath.startsWith("/file/")) return null;
        String rel = requestPath.substring("/file/".length());
        try {
            rel = URLDecoder.decode(rel, "UTF-8");
        } catch (Exception ignored) {
        }
        rel = rel.trim();
        while (rel.startsWith("/")) rel = rel.substring(1);
        if (rel.isEmpty() || rel.contains("..") || rel.contains("\\") || rel.indexOf('\0') >= 0) {
            return null;
        }
        if (rel.regionMatches(true, 0, "TV/", 0, 3)) {
            rel = rel.substring(3);
        }
        if (rel.isEmpty() || rel.startsWith("/")) return null;
        String lower = rel.toLowerCase(Locale.ROOT);
        if (!NetdiskCookieSync.isAccountFileName(lower)) return null;
        for (File root : allowedTvRoots) {
            if (root == null || !root.isDirectory()) continue;
            try {
                String rootCanon = root.getCanonicalPath();
                File candidate = new File(root, rel);
                String candCanon = candidate.getCanonicalPath();
                if (candCanon.startsWith(rootCanon + File.separator)
                        && candidate.isFile()
                        && candidate.length() <= 512L * 1024L) {
                    return candidate;
                }
            } catch (Throwable ignored) {
            }
        }
        return null;
    }

    private boolean serveLocalTvFile(
            String path, String method, String requestToken, OutputStream out) throws IOException {
        if (!NetdiskCookieSync.hasFileGrant(path, requestToken)) {
            simple(out, 403, "Forbidden");
            return false;
        }
        if (path.startsWith(NetdiskCookieSync.SCOPED_ACCOUNT_PATH)) {
            String[] parts =
                    path.substring(NetdiskCookieSync.SCOPED_ACCOUNT_PATH.length()).split("/", -1);
            String payload = null;
            if (parts.length == 2) {
                try {
                    Map<String, String> accounts = siteAccounts.authorized(parts[0]);
                    if ("cloud-drive.json".equals(parts[1])) {
                        AppLog.i(
                                "CloudPlayback",
                                "plugin read Cloud-drive, quarkShared="
                                        + accounts.containsKey("quark"));
                    }
                    payload = NetdiskCookieSync.scopedAccountPayload(parts[1], accounts);
                } catch (org.json.JSONException ignored) {
                }
            }
            if (payload == null) {
                simple(out, 403, "Account unavailable");
                return false;
            }
            return sendAccountFile(
                    method,
                    out,
                    payload.getBytes(java.nio.charset.StandardCharsets.UTF_8),
                    parts[1].endsWith(".json"));
        }
        List<File> roots = new ArrayList<>();
        if (app != null) {
            if (app.getFilesDir() != null) roots.add(new File(app.getFilesDir(), "TV"));
            File extFiles = app.getExternalFilesDir(null);
            if (extFiles != null) roots.add(new File(extFiles, "TV"));
            if (app.getCacheDir() != null) roots.add(new File(app.getCacheDir(), "TV"));
        }
        File target = resolveSandboxedTvFile(path, roots);
        if (target == null) {
            simple(out, 404, "Not found");
            return false;
        }
        byte[] data = new byte[(int) target.length()];
        try (FileInputStream fis = new FileInputStream(target)) {
            int off = 0;
            while (off < data.length) {
                int r = fis.read(data, off, data.length - off);
                if (r < 0) break;
                off += r;
            }
            if (off < data.length) data = Arrays.copyOf(data, off);
        }
        return sendAccountFile(
                method, out, data, target.getName().toLowerCase(Locale.ROOT).endsWith(".json"));
    }

    private boolean sendAccountFile(String method, OutputStream out, byte[] data, boolean json)
            throws IOException {
        String contentType = json ? "application/json; charset=utf-8" : "text/plain; charset=utf-8";
        out.write(
                ("HTTP/1.1 200 OK\r\nContent-Type: "
                                + contentType
                                + "\r\nContent-Length: "
                                + data.length
                                + "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n")
                        .getBytes("US-ASCII"));
        if (!"HEAD".equalsIgnoreCase(method)) {
            out.write(data);
        }
        out.flush();
        return false;
    }

    private boolean serveSingleRequest(
            String requestLine,
            InputStream in,
            OutputStream out,
            boolean isLoopbackPeer,
            String remoteIp)
            throws Exception {
        String[] request = requestLine.split(" ");
        if (request.length < 2) return false;
        String method = request[0];
        String rawTarget = request[1];
        String protocol = request.length >= 3 ? request[2] : "HTTP/1.1";
        int qAt = rawTarget.indexOf('?');
        String path = qAt >= 0 ? rawTarget.substring(0, qAt) : rawTarget;
        String query = qAt >= 0 ? rawTarget.substring(qAt + 1) : null;
        boolean isActionRoute =
                "/action".equals(path) && (method.equals("GET") || method.equals("POST"));
        boolean isProxyRoute =
                "/proxy".equals(path)
                        && (method.equals("GET") || method.equals("HEAD") || method.equals("POST"));
        boolean isHlsRoute =
                ("/hls".equals(path) || "/seg".equals(path))
                        && (method.equals("GET") || method.equals("HEAD"));
        boolean isDiskCacheRoute =
                path.startsWith("/kcache/") && (method.equals("GET") || method.equals("HEAD"));
        boolean isLocalTvFileRoute =
                path.startsWith("/file/") && (method.equals("GET") || method.equals("HEAD"));
        if (!isProxyRoute
                && !isActionRoute
                && !isHlsRoute
                && !isDiskCacheRoute
                && !isLocalTvFileRoute) {
            AppLog.w("LocalProxy", "404 route method=" + method + " path=" + path, null);
            simple(out, 404, "Not found");
            return false;
        }
        Map<String, String> headers = new LinkedHashMap<>();
        Map<String, String> params = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        Map<String, String> queryParams = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        boolean duplicateQuery = false;
        int size = 0;
        for (; ; ) {
            String h = lineOrNull(in, 8192);
            if (h == null) return false;
            size += h.length();
            if (size > 32768) throw new IOException("Headers too large");
            if (h.isEmpty()) break;
            int at = h.indexOf(':');
            if (at > 0) {
                String rawKey = h.substring(0, at).trim();
                String lowerKey = rawKey.toLowerCase(Locale.ROOT);
                String val = h.substring(at + 1).trim();
                headers.put(lowerKey, val);
                params.put(rawKey, val);
            }
        }
        byte[] postBody = null;
        if ("POST".equals(method)) {
            int contentLen = 0;
            String rawLen = headers.get("content-length");
            if (rawLen != null && !rawLen.isEmpty()) {
                try {
                    contentLen = Integer.parseInt(rawLen.trim());
                } catch (NumberFormatException badLen) {
                    simple(out, 400, "Invalid Content-Length");
                    return false;
                }
            }
            int maxPostLen = isProxyRoute ? (256 * 1024) : 16384;
            if (contentLen < 0 || contentLen > maxPostLen) {
                simple(out, 400, "Payload too large");
                return false;
            }
            postBody = new byte[contentLen];
            int off = 0;
            while (off < contentLen) {
                int r = in.read(postBody, off, contentLen - off);
                if (r < 0) break;
                off += r;
            }
            if (off < contentLen) {
                postBody = Arrays.copyOf(postBody, off);
            }
        }
        boolean chunkedClient = "1".equals(headers.remove("x-movie-chunked-client"));
        params.remove("x-movie-chunked-client");
        String connHeader = headers.get("connection");
        boolean clientWantsClose =
                "close".equalsIgnoreCase(connHeader)
                        || ("HTTP/1.0".equalsIgnoreCase(protocol)
                                && !"keep-alive".equalsIgnoreCase(connHeader));

        if (query != null) {
            for (String pair : query.split("&")) {
                if (pair.isEmpty()) continue;
                String[] p = pair.split("=", 2);
                try {
                    String key = URLDecoder.decode(p[0], "UTF-8");
                    String value = p.length == 2 ? URLDecoder.decode(p[1], "UTF-8") : "";
                    if (queryParams.containsKey(key)
                            && Arrays.asList("do", "site", "sitekey", "_mm_token", "grant")
                                    .contains(key.toLowerCase(Locale.ROOT))) duplicateQuery = true;
                    queryParams.put(key, value);
                    params.put(key, value);
                } catch (Exception ignored) {
                    params.put(p[0], p.length == 2 ? p[1] : "");
                }
            }
        }
        if ((isActionRoute || isProxyRoute) && postBody != null && postBody.length > 0) {
            String bodyText = new String(postBody, "UTF-8").trim();
            if (isProxyRoute) {
                params.put("post-body", bodyText);
                params.put("http-method", method);
            }
            if (bodyText.startsWith("{")) {
                try {
                    JSONObject bodyJson = new JSONObject(bodyText);
                    Iterator<String> keys = bodyJson.keys();
                    while (keys.hasNext()) {
                        String k = keys.next();
                        if (!bodyJson.isNull(k)) params.put(k, String.valueOf(bodyJson.opt(k)));
                    }
                } catch (Exception ignored) {
                }
            } else {
                for (String pair : bodyText.split("&")) {
                    if (pair.isEmpty()) continue;
                    String[] p = pair.split("=", 2);
                    try {
                        String key = URLDecoder.decode(p[0], "UTF-8");
                        String value = p.length == 2 ? URLDecoder.decode(p[1], "UTF-8") : "";
                        params.put(key, value);
                    } catch (Exception ignored) {
                    }
                }
            }
        }
        String requestToken = params.remove("_mm_token");
        boolean isJs =
                "js".equalsIgnoreCase(params.get("do")) || "py".equalsIgnoreCase(params.get("do"));
        if (isJs && "POST".equals(method)) {
            simple(out, 404, "Not found");
            return false;
        }
        if (isJs) {
            String route = queryParams.get("do");
            String key = queryParams.get("py".equalsIgnoreCase(route) ? "siteKey" : "site");
            if (duplicateQuery
                    || !("js".equalsIgnoreCase(route) || "py".equalsIgnoreCase(route))
                    || key == null
                    || !key.matches("[a-f0-9]{32}")) {
                simple(out, 400, "Invalid script route");
                return false;
            }
            requestToken = queryParams.get("_mm_token");
        }
        boolean requireToken = isJs || isHlsRoute || isDiskCacheRoute;
        boolean allowLanConfigRoute = !isJs && (isProxyRoute || isActionRoute);
        if (!isLoopbackPeer && !allowLanConfigRoute) {
            AppLog.w(
                    "LocalProxy",
                    "403 rejected non-loopback route method=" + method + " path=" + path,
                    null);
            simple(out, 403, "Forbidden");
            return false;
        }
        if (!ProxyAddress.isAllowedRequest(
                headers.get("host"),
                headers.get("origin"),
                headers.get("sec-fetch-site"),
                requestToken,
                token,
                requireToken,
                allowLanConfigRoute)) {
            AppLog.w("LocalProxy", "403 rejected method=" + method + " path=" + path, null);
            simple(out, 403, "Forbidden");
            return false;
        }
        if (!isJs && remoteIp != null && !remoteIp.isEmpty()) {
            if (!params.containsKey("remote-addr")) params.put("remote-addr", remoteIp);
            if (!params.containsKey("http-client-ip")) params.put("http-client-ip", remoteIp);
        }
        if (isHlsRoute) {
            RouteHandler handler = hlsRouteHandler;
            if (handler == null) {
                simple(out, 404, "HLS proxy unavailable");
                return false;
            }
            TrackingOutputStream tracked = new TrackingOutputStream(out);
            try {
                return handler.handle(path, method, queryParams, headers, tracked);
            } catch (Throwable t) {
                AppLog.w("LocalProxy", "HLS route failed path=" + path, t);
                if (!tracked.hasWritten()) {
                    try {
                        simple(out, 502, "HLS proxy error");
                    } catch (IOException ignored) {
                    }
                }
                return false;
            }
        }
        if (isDiskCacheRoute) {
            RouteHandler handler = diskCacheRouteHandler;
            if (handler == null) {
                simple(out, 404, "Disk cache unavailable");
                return false;
            }
            TrackingOutputStream tracked = new TrackingOutputStream(out);
            try {
                return handler.handle(path, method, queryParams, headers, tracked);
            } catch (Throwable t) {
                AppLog.w("LocalProxy", "Disk cache route failed path=" + path, t);
                if (!tracked.hasWritten()) {
                    try {
                        simple(out, 502, "Disk cache error");
                    } catch (IOException ignored) {
                    }
                }
                return false;
            }
        }
        if (isLocalTvFileRoute) {
            return serveLocalTvFile(
                    path, method, duplicateQuery ? null : queryParams.get("grant"), out);
        }
        if (isActionRoute
                || (("danmaku".equalsIgnoreCase(params.get("do"))
                                || "danmu".equalsIgnoreCase(params.get("do")))
                        && (requestToken == null || requestToken.isEmpty())
                        && (params.get("path") != null || params.get("danmaku") != null))) {
            String actionDo = params.get("do");
            String actionType = params.get("type");
            String mediaPath = params.get("path");
            if (mediaPath == null || mediaPath.trim().isEmpty()) mediaPath = params.get("url");
            if (mediaPath == null || mediaPath.trim().isEmpty()) mediaPath = params.get("danmaku");
            boolean isDanmakuPush =
                    "danmaku".equalsIgnoreCase(actionDo)
                            || "danmu".equalsIgnoreCase(actionDo)
                            || ("refresh".equalsIgnoreCase(actionDo)
                                    && ("danmaku".equalsIgnoreCase(actionType)
                                            || "danmu".equalsIgnoreCase(actionType)))
                            || (actionDo == null
                                    && ("danmaku".equalsIgnoreCase(actionType)
                                            || "danmu".equalsIgnoreCase(actionType)));
            if (isDanmakuPush && mediaPath != null && !mediaPath.trim().isEmpty()) {
                DanmakuConsumer consumer = danmakuConsumer;
                if (consumer != null) consumer.accept(mediaPath.trim());
                simple(out, 200, "ok");
                return false;
            }
            if ("refresh".equalsIgnoreCase(actionDo)
                    && "subtitle".equalsIgnoreCase(actionType)
                    && mediaPath != null
                    && !mediaPath.trim().isEmpty()) {
                CspEngine.onPluginSubtitle(mediaPath.trim());
                simple(out, 200, "ok");
                return false;
            }
            if (("refresh".equalsIgnoreCase(actionDo) && "config".equalsIgnoreCase(actionType))
                    || "config".equalsIgnoreCase(actionDo)
                    || "panconfig".equalsIgnoreCase(actionDo)) {
                notifyPluginConfigRefresh();
                simple(out, 200, "ok");
                return false;
            }
            if (isActionRoute) {
                simple(out, 404, "Not found");
                return false;
            }
        }
        if ("ck".equalsIgnoreCase(params.get("do"))) {
            simple(out, 200, "ok");
            return false;
        }
        String upstreamOrigin = headers.remove("x-movie-origin");
        params.remove("x-movie-origin");
        if (upstreamOrigin != null && !upstreamOrigin.isEmpty()) {
            headers.put("origin", upstreamOrigin);
            params.put("Origin", upstreamOrigin);
        }
        String upstreamHost = headers.remove("x-movie-host");
        params.remove("x-movie-host");
        if (upstreamHost != null && !upstreamHost.isEmpty()) {
            headers.put("host", upstreamHost);
            params.put("Host", upstreamHost);
        }
        if (headers.containsKey("range")) {
            headers.put("Range", headers.get("range"));
        }
        if (headers.containsKey("user-agent")) {
            headers.put("User-Agent", headers.get("user-agent"));
        }
        if (headers.containsKey("cookie")) {
            headers.put("Cookie", headers.get("cookie"));
        }
        if (headers.containsKey("referer")) {
            headers.put("Referer", headers.get("referer"));
        }
        params.put("request-headers", new JSONObject(headers).toString());
        if (isJs) {
            // Python/JS dictionaries are case-sensitive even though HTTP names are not.
            Map<String, String> scriptParams = new LinkedHashMap<>(params);
            for (Map.Entry<String, String> header : headers.entrySet()) {
                String key = header.getKey().toLowerCase(Locale.ROOT);
                if (!Arrays.asList("do", "site", "sitekey", "_mm_token", "grant").contains(key))
                    scriptParams.put(key, header.getValue());
            }
            scriptParams.put("do", queryParams.get("do").toLowerCase(Locale.ROOT));
            String routeKey = "py".equals(scriptParams.get("do")) ? "siteKey" : "site";
            scriptParams.put(routeKey, queryParams.get(routeKey));
            params = scriptParams;
        }
        Object[] response;
        String doKey = params.get("do");
        boolean isDanmuRoute = doKey != null && doKey.toLowerCase(Locale.ROOT).contains("danm");
        Map<String, String> resolveParams = params;
        if (isDanmuRoute && !isJs) {
            // Match standard TVBox/FongMi Proxy.proxy(HashMap) contract without leaking local
            // Host: 127.0.0.1:9978 or synthetic request-headers into upstream danmaku requests.
            Map<String, String> cleanDanmuParams = new HashMap<>();
            cleanDanmuParams.put("remote-addr", "127.0.0.1");
            cleanDanmuParams.put("http-client-ip", "127.0.0.1");
            if (headers.containsKey("user-agent")) {
                cleanDanmuParams.put("user-agent", headers.get("user-agent"));
            }
            for (Map.Entry<String, String> qe : queryParams.entrySet()) {
                if ("_mm_token".equalsIgnoreCase(qe.getKey())) continue;
                cleanDanmuParams.put(qe.getKey(), qe.getValue());
            }
            resolveParams = cleanDanmuParams;
        }
        try {
            if (FtyBaiduStream.ACTION.equals(queryParams.get("do"))) {
                response = FtyBaiduStream.resolve(queryParams.get("stream"), headers);
            } else {
                response =
                        isJs
                                ? scripts.resolve(params)
                                : sources.resolve(app, config, resolveParams);
            }
        } catch (Throwable e) {
            AppLog.w("LocalProxy", "source proxy failed", e);
            simple(out, 502, "Source proxy failed");
            return false;
        }
        if (response == null || response.length < 3 || !(response[0] instanceof Number)) {
            simple(out, 502, "Invalid source response");
            return false;
        }
        int code = ((Number) response[0]).intValue();
        if (code < 100 || code > 599) code = 502;
        String mime = String.valueOf(response[1]);
        BodyPayload bodyPayload = extractBody(response[2]);
        byte[] fixedBytes = bodyPayload.fixedBytes;
        InputStream body = bodyPayload.stream;

        long contentLength = fixedBytes != null ? fixedBytes.length : -1L;
        String contentRange = null;
        boolean hasAcceptRanges = false;
        Map<String, String> extraHeaders = new LinkedHashMap<>();
        if (response.length > 3 && response[3] instanceof Map) {
            Set<String> scriptHopHeaders =
                    new HashSet<>(
                            Arrays.asList(
                                    "connection",
                                    "keep-alive",
                                    "proxy-authenticate",
                                    "proxy-authorization",
                                    "te",
                                    "trailer",
                                    "transfer-encoding",
                                    "upgrade",
                                    "set-cookie",
                                    "set-cookie2"));
            if (isJs)
                for (Map.Entry<?, ?> e : ((Map<?, ?>) response[3]).entrySet())
                    if (String.valueOf(e.getKey()).equalsIgnoreCase("Connection"))
                        for (String name : String.valueOf(e.getValue()).split(","))
                            scriptHopHeaders.add(name.trim().toLowerCase(Locale.ROOT));
            for (Object item : ((Map<?, ?>) response[3]).entrySet()) {
                Map.Entry<?, ?> e = (Map.Entry<?, ?>) item;
                String k = String.valueOf(e.getKey());
                String v = String.valueOf(e.getValue());
                if (!safe(k) || !safe(v)) continue;
                if (isJs
                        && (scriptHopHeaders.contains(k.toLowerCase(Locale.ROOT))
                                || k.toLowerCase(Locale.ROOT).startsWith("access-control-")))
                    continue;
                if (k.equalsIgnoreCase("Content-Length")) {
                    if (isJs) {
                        if (method.equals("HEAD")) {
                            try {
                                long declared = Long.parseLong(v.trim());
                                if (declared < 0 || declared > 9007199254740991L)
                                    throw new NumberFormatException();
                                contentLength = declared;
                            } catch (NumberFormatException invalid) {
                                simple(out, 502, "Invalid script HEAD length");
                                return false;
                            }
                        }
                        continue; // GET always uses the buffered body's exact byte length.
                    }
                    try {
                        long parsed = Long.parseLong(v.trim());
                        if (parsed >= 0) contentLength = parsed;
                    } catch (NumberFormatException ignored) {
                    }
                } else if (k.equalsIgnoreCase("Content-Range")) {
                    contentRange = v.trim();
                    extraHeaders.put("Content-Range", contentRange);
                } else if (k.equalsIgnoreCase("Accept-Ranges")) {
                    hasAcceptRanges = true;
                    extraHeaders.put("Accept-Ranges", v.trim());
                } else if (!k.equalsIgnoreCase("Transfer-Encoding")
                        && !k.equalsIgnoreCase("Connection")
                        && !k.equalsIgnoreCase("Content-Type")) {
                    extraHeaders.put(k, v);
                }
            }
        }
        long[] cr = parseContentRange(contentRange);
        if (isJs
                && code == 206
                && (cr == null
                        || fixedBytes == null
                        || !contentRange.matches("bytes [0-9]+-[0-9]+/([0-9]+|\\*)")
                        || (!contentRange.endsWith("/*") && (cr[2] <= 0 || cr[1] >= cr[2]))
                        || (!method.equals("HEAD") && cr[1] - cr[0] + 1 != fixedBytes.length))) {
            simple(out, 502, "Invalid script byte range");
            return false;
        }
        if (isJs && code == 206 && method.equals("HEAD")) contentLength = cr[1] - cr[0] + 1;
        if (isJs && code == 200) extraHeaders.remove("Content-Range");

        long[] reqRange = parseClientRangeSpec(headers.get("range"));
        boolean isSuffixReq = reqRange != null && reqRange[2] == 1L;
        long clientReqStart = reqRange != null && !isSuffixReq ? reqRange[0] : -1L;
        long clientReqEnd = reqRange != null && !isSuffixReq ? reqRange[1] : -1L;
        long suffixLen = isSuffixReq ? reqRange[3] : -1L;
        long desiredStart = cr != null ? cr[0] : 0L;
        long desiredEnd = -1L;
        long initialSkip = 0L;
        long firstChunkCap = -1L;
        boolean chainChunks = false;

        if (!isJs && isSuffixReq && code == 200 && cr == null && fixedBytes != null) {
            if (fixedBytes.length == 0) {
                simple(out, 416, "Range Not Satisfiable");
                return false;
            }
            long total = fixedBytes.length;
            long sStart = Math.max(0L, total - suffixLen);
            long sEnd = total - 1L;
            byte[] slice = Arrays.copyOfRange(fixedBytes, (int) sStart, (int) total);
            fixedBytes = slice;
            body = new ByteArrayInputStream(slice);
            code = 206;
            cr = new long[] {sStart, sEnd, total};
            contentRange = "bytes " + sStart + "-" + sEnd + "/" + total;
            extraHeaders.put("Content-Range", contentRange);
            contentLength = slice.length;
        }

        if (!isJs && reqRange != null && code == 206) {
            if (cr == null) {
                simple(out, 502, "Missing Content-Range on 206");
                return false;
            }
            if (isSuffixReq) {
                if (cr[2] <= 0L) {
                    simple(out, 502, "Missing total length on suffix 206");
                    return false;
                }
                long expectedStart = Math.max(0L, cr[2] - suffixLen);
                if (cr[0] > expectedStart || cr[1] < expectedStart) {
                    simple(out, 502, "Misaligned suffix Content-Range");
                    return false;
                }
                initialSkip = expectedStart - cr[0];
                desiredStart = expectedStart;
                desiredEnd = cr[2] - 1L;
            } else {
                if (cr[0] > clientReqStart || cr[1] < clientReqStart) {
                    simple(out, 502, "Misaligned Content-Range");
                    return false;
                }
                initialSkip = clientReqStart - cr[0];
                desiredStart = clientReqStart;
                if (clientReqEnd >= desiredStart) {
                    desiredEnd = cr[2] > 0L ? Math.min(clientReqEnd, cr[2] - 1L) : clientReqEnd;
                } else if (cr[2] > 0L) {
                    desiredEnd = cr[2] - 1L;
                } else {
                    desiredEnd = cr[1];
                }
            }
            if (cr[1] > desiredEnd) {
                long clampedAvailable = (desiredEnd - cr[0]) + 1L;
                if (fixedBytes == null || fixedBytes.length >= clampedAvailable) {
                    cr[1] = desiredEnd;
                }
            }
            firstChunkCap = (cr[1] - desiredStart) + 1L;
            if (!chunkedClient && cr[1] < desiredEnd) {
                chainChunks = true;
            }
            long advertisedEnd = chainChunks ? desiredEnd : Math.min(cr[1], desiredEnd);
            contentRange =
                    "bytes "
                            + desiredStart
                            + "-"
                            + advertisedEnd
                            + "/"
                            + (cr[2] > 0L ? String.valueOf(cr[2]) : "*");
            extraHeaders.put("Content-Range", contentRange);
            contentLength = (advertisedEnd - desiredStart) + 1L;
        } else if (cr != null) {
            if (contentLength < 0) {
                contentLength = (cr[1] - cr[0]) + 1L;
            }
            firstChunkCap = (cr[1] - cr[0]) + 1L;
            desiredStart = cr[0];
            if (!chunkedClient && !isJs && code == 206 && cr[2] > 0L) {
                desiredEnd = cr[2] - 1L;
                if (cr[1] < desiredEnd) {
                    chainChunks = true;
                    extraHeaders.put(
                            "Content-Range", "bytes " + cr[0] + "-" + desiredEnd + "/" + cr[2]);
                    contentLength = (desiredEnd - cr[0]) + 1L;
                }
            }
        }

        byte[] prefetched = null;
        int prefetchedLen = 0;
        if (fixedBytes == null
                && (contentLength == 0L || isDanmuRoute)
                && code == 200
                && !method.equals("HEAD")) {
            byte[] probe = new byte[8192];
            int r;
            try {
                r = body.read(probe);
            } catch (IOException e) {
                try {
                    body.close();
                } catch (Throwable ignored) {
                }
                AppLog.w("LocalProxy", "Upstream probe read failed path=" + path, e);
                simple(out, 502, "Upstream stream read failed");
                return false;
            }
            if (r > 0) {
                prefetched = probe;
                prefetchedLen = r;
                if (contentLength == 0L) {
                    contentLength = -1L; // Spider returned bogus Content-Length: 0 for live stream
                }
            } else if (isDanmuRoute) {
                // Spider's do=danmu proxy returned 0 bytes; if query url= is an external direct
                // danmaku XML/JSON endpoint, fetch and return it cleanly.
                byte[] fallbackBytes = tryDirectDanmuFallback(queryParams.get("url"));
                if (fallbackBytes != null && fallbackBytes.length > 0) {
                    try {
                        body.close();
                    } catch (Throwable ignored) {
                    }
                    body = new ByteArrayInputStream(fallbackBytes);
                    fixedBytes = fallbackBytes;
                    contentLength = fallbackBytes.length;
                }
            }
        }
        boolean keepAlive =
                !closed && !clientWantsClose && !chainChunks && requests.getActiveCount() < 28;

        try (InputStream payload = body) {
            StringBuilder head =
                    new StringBuilder("HTTP/1.1 ")
                            .append(code)
                            .append(' ')
                            .append(reasonPhrase(code))
                            .append("\r\nConnection: ")
                            .append(keepAlive ? "keep-alive" : "close")
                            .append("\r\n");
            if (safe(mime)) head.append("Content-Type: ").append(mime).append("\r\n");
            if (!hasAcceptRanges && (!isJs || code == 206) && (code == 200 || code == 206)) {
                head.append("Accept-Ranges: bytes\r\n");
            }
            for (Map.Entry<String, String> e : extraHeaders.entrySet()) {
                head.append(e.getKey()).append(": ").append(e.getValue()).append("\r\n");
            }
            boolean useChunked = contentLength < 0;
            if (useChunked) {
                head.append("Transfer-Encoding: chunked\r\n\r\n");
            } else {
                head.append("Content-Length: ").append(contentLength).append("\r\n\r\n");
            }
            out.write(head.toString().getBytes("ISO-8859-1"));
            if (!method.equals("HEAD")) {
                byte[] buffer = new byte[64 * 1024];
                int n;
                if (useChunked) {
                    if (prefetched != null && prefetchedLen > 0) {
                        out.write(
                                (Integer.toHexString(prefetchedLen) + "\r\n").getBytes("US-ASCII"));
                        out.write(prefetched, 0, prefetchedLen);
                        out.write(new byte[] {13, 10});
                    }
                    while ((n = payload.read(buffer)) != -1) {
                        if (n == 0) continue;
                        out.write((Integer.toHexString(n) + "\r\n").getBytes("US-ASCII"));
                        out.write(buffer, 0, n);
                        out.write(new byte[] {13, 10});
                    }
                    out.write("0\r\n\r\n".getBytes("US-ASCII"));
                } else {
                    long remaining = contentLength;
                    long currentOffset = desiredStart;
                    while (initialSkip > 0L) {
                        int skipped =
                                payload.read(
                                        buffer,
                                        0,
                                        (int) Math.min((long) buffer.length, initialSkip));
                        if (skipped < 0) break;
                        initialSkip -= skipped;
                    }
                    if (prefetched != null && prefetchedLen > 0 && remaining > 0) {
                        int firstWrite = (int) Math.min(prefetchedLen, remaining);
                        out.write(prefetched, 0, firstWrite);
                        remaining -= firstWrite;
                        currentOffset += firstWrite;
                    }
                    long firstRemaining =
                            firstChunkCap >= 0L ? Math.min(remaining, firstChunkCap) : remaining;
                    while (initialSkip == 0L
                            && firstRemaining > 0L
                            && (n =
                                            payload.read(
                                                    buffer,
                                                    0,
                                                    (int) Math.min(buffer.length, firstRemaining)))
                                    != -1) {
                        if (n == 0) continue;
                        out.write(buffer, 0, n);
                        remaining -= n;
                        firstRemaining -= n;
                        currentOffset += n;
                    }
                    while (chainChunks && remaining > 0L && !closed) {
                        String nextRange =
                                "bytes="
                                        + currentOffset
                                        + "-"
                                        + (desiredEnd >= currentOffset ? desiredEnd : "");
                        headers.put("range", nextRange);
                        headers.put("Range", nextRange);
                        params.put("Range", nextRange);
                        params.put("request-headers", new JSONObject(headers).toString());
                        Object[] nextResp =
                                isJs
                                        ? scripts.resolve(params)
                                        : sources.resolve(app, config, params);
                        if (nextResp == null
                                || nextResp.length < 3
                                || !(nextResp[0] instanceof Number)) {
                            keepAlive = false;
                            break;
                        }
                        int nextCode = ((Number) nextResp[0]).intValue();
                        // Strictly reject HTTP 200 (or anything other than 206) on continuation
                        // ranges so byte 0 can NEVER be silently concatenated at currentOffset.
                        if (nextCode != 206) {
                            keepAlive = false;
                            break;
                        }
                        long[] nextCr =
                                nextResp.length > 3
                                        ? parseContentRange(
                                                extractHeaderIgnoreCase(
                                                        nextResp[3], "Content-Range"))
                                        : null;
                        if (nextCr == null
                                || nextCr[0] > currentOffset
                                || nextCr[1] < currentOffset
                                || (cr != null
                                        && cr[2] > 0L
                                        && nextCr[2] > 0L
                                        && nextCr[2] != cr[2])) {
                            keepAlive = false;
                            break;
                        }
                        long skipBytes = currentOffset - nextCr[0];
                        long maxChunkRead = Math.min(remaining, (nextCr[1] - currentOffset) + 1L);
                        BodyPayload nextPayload = extractBody(nextResp[2]);
                        long chunkRead = 0L;
                        try (InputStream nextStream = nextPayload.stream) {
                            while (skipBytes > 0L) {
                                int skipped =
                                        nextStream.read(
                                                buffer,
                                                0,
                                                (int) Math.min((long) buffer.length, skipBytes));
                                if (skipped < 0) break;
                                skipBytes -= skipped;
                            }
                            if (skipBytes > 0L) {
                                keepAlive = false;
                                break;
                            }
                            while (maxChunkRead > 0L
                                    && (n =
                                                    nextStream.read(
                                                            buffer,
                                                            0,
                                                            (int)
                                                                    Math.min(
                                                                            buffer.length,
                                                                            maxChunkRead)))
                                            != -1) {
                                if (n == 0) continue;
                                out.write(buffer, 0, n);
                                remaining -= n;
                                maxChunkRead -= n;
                                currentOffset += n;
                                chunkRead += n;
                            }
                        }
                        if (chunkRead <= 0L) {
                            keepAlive = false;
                            break;
                        }
                    }
                    if (remaining > 0L) {
                        keepAlive = false;
                    }
                }
            }
            out.flush();
            if (!isJs
                    && code >= 200
                    && code < 400
                    && looksLikeConfigWriteRequest(method, doKey, params)) {
                notifyPluginConfigRefresh();
            }
            return keepAlive;
        }
    }

    private static boolean looksLikeConfigWriteRequest(
            String method, String doKey, Map<String, String> params) {
        if ("POST".equalsIgnoreCase(method)) return true;
        String lowerDo = doKey == null ? "" : doKey.toLowerCase(Locale.ROOT);
        if (lowerDo.contains("config") || lowerDo.contains("pan") || lowerDo.contains("set")) {
            return params != null
                    && (params.containsKey("cookie")
                            || params.containsKey("token")
                            || params.containsKey("quark")
                            || params.containsKey("uc")
                            || params.containsKey("baidu")
                            || params.containsKey("ali")
                            || params.containsKey("quark_cookie")
                            || params.containsKey("uc_cookie")
                            || params.containsKey("baidu_cookie")
                            || params.containsKey("ali_token")
                            || "set".equalsIgnoreCase(params.get("type")));
        }
        return false;
    }

    private static void notifyPluginConfigRefresh() {
        try {
            CspEngine.class.getDeclaredMethod("onPluginConfigRefresh").invoke(null);
        } catch (Throwable ignored) {
        }
    }

    static String encodeDanmakuUrl(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        String sanitized = ProxyAddress.sanitizePathAndQuery(raw.trim());
        int schemeEnd = sanitized.indexOf("://");
        if (schemeEnd < 0) return sanitized;
        int pathStart = sanitized.indexOf('/', schemeEnd + 3);
        if (pathStart < 0) return sanitized;
        String prefix = sanitized.substring(0, pathStart);
        String tail = sanitized.substring(pathStart);
        StringBuilder sb = new StringBuilder(sanitized.length() + 16);
        sb.append(prefix);
        for (int i = 0; i < tail.length(); i++) {
            char ch = tail.charAt(i);
            if (ch < 0x80 && ch > 0x20) {
                sb.append(ch);
            } else {
                byte[] utf8 = String.valueOf(ch).getBytes(java.nio.charset.StandardCharsets.UTF_8);
                for (byte b : utf8) {
                    sb.append(String.format(Locale.ROOT, "%%%02X", b & 0xff));
                }
            }
        }
        return sb.toString();
    }

    static String decodeDanmakuResponseStream(InputStream rawStream, String encoding)
            throws IOException {
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        byte[] chunk = new byte[8192];
        int total = 0, read;
        while ((read = rawStream.read(chunk)) != -1) {
            total += read;
            if (total > 8 * 1024 * 1024) throw new IOException("弹幕文件过大");
            buffer.write(chunk, 0, read);
        }
        byte[] bytes = buffer.toByteArray();
        if (bytes.length == 0) return "";
        String enc = encoding == null ? "" : encoding.toLowerCase(Locale.ROOT);
        if (enc.contains("gzip")
                || (bytes.length >= 2 && (bytes[0] & 0xff) == 0x1f && (bytes[1] & 0xff) == 0x8b)) {
            try (InputStream gz =
                    new java.util.zip.GZIPInputStream(new ByteArrayInputStream(bytes))) {
                return Cms.read(gz, 8 * 1024 * 1024);
            } catch (Exception ignored) {
            }
        }
        byte firstNonSpace = 0;
        for (byte b : bytes) {
            if (b != ' ' && b != '\t' && b != '\r' && b != '\n') {
                firstNonSpace = b;
                break;
            }
        }
        if (enc.contains("deflate")
                || (firstNonSpace != '<' && firstNonSpace != '{' && firstNonSpace != '[')) {
            for (boolean nowrap : new boolean[] {true, false}) {
                try (InputStream inf =
                        new java.util.zip.InflaterInputStream(
                                new ByteArrayInputStream(bytes),
                                new java.util.zip.Inflater(nowrap))) {
                    String inflated = Cms.read(inf, 8 * 1024 * 1024);
                    String trimmed = inflated.trim();
                    if (trimmed.startsWith("<")
                            || trimmed.startsWith("{")
                            || trimmed.startsWith("[")) {
                        return inflated;
                    }
                } catch (Exception ignored) {
                }
            }
        }
        return new String(bytes, "UTF-8");
    }

    private static byte[] tryDirectDanmuFallback(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return null;
        String candidate = rawUrl.trim();
        if (!Cms.isHttp(candidate)) return null;
        try {
            URL u = new URL(encodeDanmakuUrl(candidate));
            if (loopbackHost(u.getHost())) {
                return null;
            }
            HttpURLConnection conn = ProxyAddress.openHttpConnection(u);
            try {
                conn.setConnectTimeout(8000);
                conn.setReadTimeout(12000);
                conn.setInstanceFollowRedirects(true);
                conn.setRequestProperty("User-Agent", Cms.USER_AGENT);
                conn.setRequestProperty("Accept", "*/*");
                conn.setRequestProperty("Accept-Encoding", "gzip, deflate");
                int status = conn.getResponseCode();
                if (status < 200 || status >= 300) {
                    return null;
                }
                String text;
                try (InputStream in = conn.getInputStream()) {
                    text = decodeDanmakuResponseStream(in, conn.getContentEncoding());
                }
                String trimmed = text == null ? "" : text.trim();
                boolean looksLikeDanmaku =
                        trimmed.startsWith("<?xml")
                                || trimmed.startsWith("<i")
                                || trimmed.startsWith("<d ")
                                || trimmed.startsWith("<danmaku")
                                || trimmed.startsWith("{")
                                || trimmed.startsWith("[");
                if (looksLikeDanmaku && !trimmed.isEmpty()) {
                    return text.getBytes("UTF-8");
                }
                return null;
            } finally {
                conn.disconnect();
            }
        } catch (Throwable ignored) {
            return null;
        }
    }

    static boolean safe(String s) {
        return s != null && s.indexOf('\r') < 0 && s.indexOf('\n') < 0;
    }

    static void simple(OutputStream o, int status, String message) throws IOException {
        byte[] b = message.getBytes("UTF-8");
        o.write(
                ("HTTP/1.1 "
                                + status
                                + " "
                                + reasonPhrase(status)
                                + "\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\nContent-Length: "
                                + b.length
                                + "\r\n\r\n")
                        .getBytes("US-ASCII"));
        o.write(b);
        o.flush();
    }

    static final class TrackingOutputStream extends OutputStream {
        private final OutputStream delegate;
        private boolean written;

        TrackingOutputStream(OutputStream delegate) {
            this.delegate = delegate;
        }

        boolean hasWritten() {
            return written;
        }

        @Override
        public void write(int b) throws IOException {
            written = true;
            delegate.write(b);
        }

        @Override
        public void write(byte[] b, int off, int len) throws IOException {
            if (len > 0) written = true;
            delegate.write(b, off, len);
        }

        @Override
        public void flush() throws IOException {
            delegate.flush();
        }

        @Override
        public void close() throws IOException {
            delegate.close();
        }
    }

    public void close() {
        closed = true;
        try {
            server.close();
        } catch (IOException ignored) {
        }
        for (Map.Entry<Socket, RequestScope> request : activeRequests.entrySet()) {
            request.getValue().cancel();
            try {
                request.getKey().close();
            } catch (IOException ignored) {
            }
        }
        requests.shutdownNow();
    }
}
