package com.pilipala.marcomovie;

import java.io.*;
import java.net.*;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;

/** Short-lived, token-scoped LAN configuration and sync receiver; separate from playback proxy. */
final class ConfigTransferServer implements Closeable {
    static final int MAX_SYNC_BYTES = 8 * 1024 * 1024;

    interface Importer {
        void apply(String address) throws Exception;
    }

    interface BatchImporter {
        void apply(String address, boolean appendMerge) throws Exception;
    }

    interface FileImporter {
        void apply(String json) throws Exception;
    }

    volatile FileImporter fileImporter;

    ConfigTransferServer withFileImporter(FileImporter handler) {
        fileImporter = handler;
        return this;
    }

    interface DocumentImporter {
        void add(String name, byte[] bytes) throws Exception;

        void finish() throws Exception;
    }

    volatile DocumentImporter documentImporter;
    static final int MAX_FILE_BYTES = 28 * 1024 * 1024;

    ConfigTransferServer withDocuments(DocumentImporter handler) {
        documentImporter = handler;
        return this;
    }

    interface SyncHandler {
        String sync(String remotePayloadJson) throws Exception;
    }

    interface BindHandler {
        String handleBind(String method, byte[] bindKey, String requestBody) throws Exception;
    }

    final ServerSocket socket;
    final String path;
    final byte[] bindKey;
    final long expires;
    final BatchImporter importer;
    final SyncHandler syncHandler;
    volatile BindHandler bindHandler;
    volatile boolean closed;
    final AtomicBoolean importing = new AtomicBoolean(), applied = new AtomicBoolean();
    final ThreadPoolExecutor requests =
            new ThreadPoolExecutor(
                    0,
                    2,
                    10,
                    TimeUnit.SECONDS,
                    new SynchronousQueue<>(),
                    r -> {
                        Thread t = new Thread(r, "movie-config-request");
                        t.setDaemon(true);
                        return t;
                    });

    private static BatchImporter wrapImporter(final Importer handler) {
        if (handler == null) return null;
        return new BatchImporter() {
            @Override
            public void apply(String address, boolean appendMerge) throws Exception {
                handler.apply(address);
            }
        };
    }

    ConfigTransferServer(Importer handler) throws IOException {
        this(
                wrapImporter(handler),
                null,
                TimeUnit.MINUTES.toMillis(5),
                new InetSocketAddress("0.0.0.0", 0),
                true);
    }

    ConfigTransferServer(Importer handler, SyncHandler sync) throws IOException {
        this(
                wrapImporter(handler),
                sync,
                TimeUnit.MINUTES.toMillis(5),
                new InetSocketAddress("0.0.0.0", 0),
                true);
    }

    static ConfigTransferServer withBatchImporter(BatchImporter handler, SyncHandler sync)
            throws IOException {
        return new ConfigTransferServer(
                handler,
                sync,
                TimeUnit.MINUTES.toMillis(5),
                new InetSocketAddress("0.0.0.0", 0),
                true);
    }

    ConfigTransferServer(Importer handler, long ttl, InetSocketAddress bind) throws IOException {
        this(wrapImporter(handler), null, ttl, bind, true);
    }

    ConfigTransferServer(Importer handler, SyncHandler sync, long ttl, InetSocketAddress bind)
            throws IOException {
        this(wrapImporter(handler), sync, ttl, bind, true);
    }

    private ConfigTransferServer(
            BatchImporter handler,
            SyncHandler sync,
            long ttl,
            InetSocketAddress bind,
            boolean internal)
            throws IOException {
        importer = handler;
        syncHandler = sync;
        expires = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(ttl);
        byte[] bytes = new byte[16];
        new SecureRandom().nextBytes(bytes);
        StringBuilder key = new StringBuilder();
        for (byte b : bytes) key.append(String.format(Locale.ROOT, "%02x", b & 255));
        path = "/configure/" + key;
        bindKey = com.pilipala.source.WebdavBindCrypto.generateKey();
        socket = new ServerSocket();
        socket.bind(bind);
        Thread accept =
                new Thread(
                        () -> {
                            while (!closed)
                                try {
                                    Socket client = socket.accept();
                                    try {
                                        requests.execute(() -> serve(client));
                                    } catch (RejectedExecutionException full) {
                                        client.close();
                                    }
                                } catch (IOException error) {
                                    if (!closed) close();
                                }
                        },
                        "movie-config-listener");
        accept.setDaemon(true);
        accept.start();
    }

    ConfigTransferServer withBindHandler(BindHandler handler) {
        this.bindHandler = handler;
        return this;
    }

    String address(String host) {
        return "http://" + host + ":" + socket.getLocalPort() + path;
    }

    String bindQrAddress(String host) {
        return com.pilipala.source.WebdavBindCrypto.buildBindQrUrl(address(host), bindKey);
    }

    boolean expired() {
        return closed || System.nanoTime() >= expires;
    }

    static boolean isAllowedLanPeer(InetAddress peer) {
        if (peer == null) return false;
        if (peer.isSiteLocalAddress() || peer.isLoopbackAddress() || peer.isLinkLocalAddress())
            return true;
        byte[] raw = peer.getAddress();
        if (raw != null && raw.length == 4) {
            int b0 = raw[0] & 0xff, b1 = raw[1] & 0xff;
            if (b0 == 100 && b1 >= 64 && b1 <= 127) return true;
        }
        return false;
    }

    void serve(Socket client) {
        try (Socket s = client) {
            s.setSoTimeout(20000);
            InputStream in = new BufferedInputStream(s.getInputStream(), 4096);
            OutputStream out = s.getOutputStream();
            InetAddress peer = s.getInetAddress();
            if (!isAllowedLanPeer(peer)) {
                reply(out, 403, "text/plain", "仅允许局域网连接");
                return;
            }
            String[] first = line(in, 4096).split(" ");
            if (first.length != 3) return;
            Map<String, String> headers = new HashMap<>();
            int total = 0;
            for (; ; ) {
                String row = line(in, 4096);
                total += row.length();
                if (total > 16384) throw new IOException("Header limit");
                if (row.isEmpty()) break;
                int colon = row.indexOf(':');
                if (colon > 0)
                    headers.put(
                            row.substring(0, colon).trim().toLowerCase(Locale.ROOT),
                            row.substring(colon + 1).trim());
            }
            String reqPath = first[1];
            int qIdx = reqPath.indexOf('?');
            if (qIdx >= 0) reqPath = reqPath.substring(0, qIdx);
            boolean isSyncRequest = syncHandler != null && reqPath.equals(path + "/sync");
            boolean isBindRequest = bindHandler != null && reqPath.equals(path + "/bind");
            boolean uploadScript = documentImporter != null && reqPath.equals(path + "/upload.js");
            boolean batch = documentImporter != null && reqPath.equals(path + "/files");
            if (!reqPath.equals(path)
                    && !isSyncRequest
                    && !isBindRequest
                    && !uploadScript
                    && !batch) {
                reply(out, 404, "text/plain", "页面不存在");
                return;
            }
            if (expired()) {
                reply(out, 410, "text/plain", "二维码已过期，请在设备上重新打开");
                return;
            }
            String host = headers.containsKey("host") ? headers.get("host") : "";
            String expected = s.getLocalAddress().getHostAddress() + ":" + socket.getLocalPort();
            if (!host.equals(expected)) {
                reply(out, 403, "text/plain", "请使用设备上的二维码地址");
                return;
            }
            if (isBindRequest) {
                serveBind(first[0], headers, in, out);
                return;
            }
            if (isSyncRequest) {
                serveSync(first[0], headers, host, in, out);
                return;
            }
            if (uploadScript) {
                if ("GET".equals(first[0]))
                    reply(out, 200, "application/javascript", uploadScript());
                else reply(out, 405, "text/plain", "请求方式不支持");
                return;
            }
            if (!batch && first[0].equals("GET")) {
                reply(out, 200, "text/html", importer == null ? syncOnlyPage() : page(""));
                return;
            }
            if (importer == null) {
                reply(out, 405, "text/plain", "此接收码仅用于局域网多端同步");
                return;
            }
            if (!first[0].equals("POST")) {
                reply(out, 405, "text/plain", "请求方式不支持");
                return;
            }
            String origin = headers.get("origin");
            if (origin != null && !origin.equals("http://" + host)) {
                reply(out, 403, "text/plain", "页面来源不匹配");
                return;
            }
            String contentType =
                    headers.containsKey("content-type") ? headers.get("content-type") : "";
            if (batch) {
                receiveDocuments(headers, in, out);
                return;
            }
            boolean file = fileImporter != null && "application/json".equalsIgnoreCase(contentType);
            if ((!file && !contentType.startsWith("application/x-www-form-urlencoded"))
                    || headers.containsKey("transfer-encoding")) {
                reply(out, 415, "text/plain", "请使用配置页面提交");
                return;
            }
            int length;
            try {
                String lenVal =
                        headers.containsKey("content-length")
                                ? headers.get("content-length")
                                : "-1";
                length = Integer.parseInt(lenVal);
            } catch (NumberFormatException e) {
                length = -1;
            }
            if (length <= 0 || length > (file ? 4 * 1024 * 1024 : 32768)) {
                reply(out, 413, "text/plain", "内容为空或超出大小限制");
                return;
            }
            byte[] body = new byte[length];
            for (int n = 0; n < length; ) {
                int got = in.read(body, n, length - n);
                if (got < 0) throw new EOFException();
                n += got;
            }
            String address = "";
            boolean appendMerge = false;
            if (!file) {
                for (String pair : new String(body, "UTF-8").split("&")) {
                    String[] p = pair.split("=", 2);
                    String field = URLDecoder.decode(p[0], "UTF-8");
                    if (field.equals("address") && p.length == 2) {
                        address = URLDecoder.decode(p[1], "UTF-8").trim();
                    } else if (field.equals("merge") && p.length == 2) {
                        String mv = URLDecoder.decode(p[1], "UTF-8").trim();
                        appendMerge =
                                "1".equals(mv)
                                        || "true".equalsIgnoreCase(mv)
                                        || "on".equalsIgnoreCase(mv);
                    }
                }
                try {
                    address = SubscriptionManager.validateTransferAddressInput(address);
                } catch (Exception bad) {
                    reply(out, 400, "text/html", page("请输入有效的 HTTP 或 HTTPS 配置地址（多源请每行粘贴一个地址）"));
                    return;
                }
            }
            if (applied.get()) {
                reply(out, 409, "text/html", page("电视已完成导入，请关闭此页面"));
                return;
            }
            if (!importing.compareAndSet(false, true)) {
                reply(out, 409, "text/html", page("正在导入，请稍候查看电视"));
                return;
            }
            try {
                if (applied.get()) {
                    reply(out, 409, "text/html", page("电视已完成导入，请关闭此页面"));
                    return;
                }
                if (expired()) throw new IOException();
                if (file) fileImporter.apply(new String(body, "UTF-8"));
                else importer.apply(address, appendMerge);
                applied.set(true);
                reply(out, 200, "text/html", page("配置已导入电视，可以关闭此页面"));
            } catch (Exception error) {
                reply(out, 400, "text/html", page("导入未完成，请检查配置地址与电视网络后重试"));
            } finally {
                importing.set(false);
            }
        } catch (Exception ignored) {
        }
    }

    /** Length-prefixed documents let the phone send one selection and the TV buffer one file. */
    private void receiveDocuments(Map<String, String> headers, InputStream in, OutputStream out)
            throws IOException {
        if (!"application/octet-stream".equalsIgnoreCase(headers.get("content-type"))
                || headers.containsKey("transfer-encoding")) {
            reply(out, 415, "text/plain", "请使用配置页面选择文件");
            return;
        }
        long remaining;
        try {
            remaining = Long.parseLong(headers.get("content-length"));
        } catch (NumberFormatException bad) {
            remaining = -1;
        }
        if (remaining <= 0) {
            reply(out, 400, "text/plain", "请选择文件");
            return;
        }
        if (applied.get() || !importing.compareAndSet(false, true)) {
            reply(out, 409, "text/plain", "本次扫码已导入或正在导入文件");
            return;
        }
        int good = 0, total = 0;
        StringBuilder details = new StringBuilder();
        try {
            if (applied.get() || expired()) {
                reply(out, 409, "text/plain", "本次扫码已结束");
                return;
            }
            while (remaining > 0) {
                if (expired()) throw new IOException("扫码已过期");
                String row = line(in, 4096);
                remaining -= row.length() + 1L;
                int space = row.indexOf(' ');
                if (space <= 0) throw new IOException("文件信息不完整");
                int size = Integer.parseInt(row.substring(0, space));
                String name = URLDecoder.decode(row.substring(space + 1), "UTF-8");
                if (name.isEmpty()
                        || name.length() > 255
                        || size <= 0
                        || size > MAX_FILE_BYTES
                        || size > remaining
                        || name.matches("(?s).*[\\p{Cntrl}/\\\\].*"))
                    throw new IOException("文件名称或大小无效");
                byte[] bytes = new byte[size];
                new DataInputStream(in).readFully(bytes);
                remaining -= size;
                total++;
                try {
                    documentImporter.add(name, bytes);
                    good++;
                } catch (Exception error) {
                    details.append("\n")
                            .append(name)
                            .append("：")
                            .append(error.getMessage() == null ? "无法导入" : error.getMessage());
                }
            }
        } catch (Exception bad) {
            details.append("\n").append("传输未完成，请重新选择剩余文件");
        } finally {
            if (good > 0) {
                applied.set(true);
                try {
                    documentImporter.finish();
                } catch (Exception failure) {
                    details.append("\n片源已保存，刷新失败");
                }
            }
            importing.set(false);
        }
        reply(
                out,
                good == 0 ? 400 : 200,
                "text/plain",
                "已导入 " + good + "/" + total + " 个文件" + details);
    }

    private void serveSync(
            String method,
            Map<String, String> headers,
            String host,
            InputStream in,
            OutputStream out)
            throws IOException {
        String origin = headers.get("origin");
        if (origin != null && !origin.equals("http://" + host)) {
            reply(out, 403, "text/plain", "来源不匹配");
            return;
        }
        if ("GET".equals(method)) {
            if (!importing.compareAndSet(false, true)) {
                reply(out, 409, "text/plain", "正在同步中，请稍候");
                return;
            }
            try {
                if (expired()) throw new IOException("Session expired");
                String payload = syncHandler.sync(null);
                reply(out, 200, "application/json", payload == null ? "{}" : payload);
            } catch (Exception error) {
                reply(out, 500, "text/plain", "读取本机同步数据失败");
            } finally {
                importing.set(false);
            }
            return;
        }
        if (!"POST".equals(method)) {
            reply(out, 405, "text/plain", "请求方式不支持");
            return;
        }
        String contentType =
                headers.containsKey("content-type")
                        ? headers.get("content-type").toLowerCase(Locale.ROOT)
                        : "";
        if (!contentType.startsWith("application/json")
                || headers.containsKey("transfer-encoding")) {
            reply(out, 415, "text/plain", "仅接受 JSON 同步数据");
            return;
        }
        int length;
        try {
            length =
                    Integer.parseInt(
                            headers.containsKey("content-length")
                                    ? headers.get("content-length")
                                    : "-1");
        } catch (NumberFormatException e) {
            length = -1;
        }
        if (length < 0 || length > MAX_SYNC_BYTES) {
            reply(out, 413, "text/plain", "同步数据超出大小限制");
            return;
        }
        byte[] body = new byte[length];
        for (int n = 0; n < length; ) {
            int got = in.read(body, n, length - n);
            if (got < 0) throw new EOFException();
            n += got;
        }
        if (!importing.compareAndSet(false, true)) {
            reply(out, 409, "text/plain", "正在同步中，请稍候");
            return;
        }
        try {
            if (expired()) throw new IOException("Session expired");
            String merged = syncHandler.sync(new String(body, "UTF-8"));
            reply(out, 200, "application/json", merged == null ? "{}" : merged);
        } catch (Exception error) {
            reply(out, 400, "text/plain", "同步合并失败");
        } finally {
            importing.set(false);
        }
    }

    private void serveBind(
            String method, Map<String, String> headers, InputStream in, OutputStream out)
            throws IOException {
        String origin = headers.get("origin");
        if (origin != null && !origin.isEmpty()) {
            reply(out, 403, "text/plain", "禁止跨站绑定");
            return;
        }
        String bodyStr = "";
        if ("POST".equals(method)) {
            String contentType =
                    headers.containsKey("content-type")
                            ? headers.get("content-type").toLowerCase(Locale.ROOT)
                            : "";
            if (!contentType.startsWith("application/json")
                    || headers.containsKey("transfer-encoding")) {
                reply(out, 415, "text/plain", "仅接受 JSON 绑定请求");
                return;
            }
            int length;
            try {
                length =
                        Integer.parseInt(
                                headers.containsKey("content-length")
                                        ? headers.get("content-length")
                                        : "-1");
            } catch (NumberFormatException e) {
                length = -1;
            }
            if (length < 2 || length > 65536) {
                reply(out, 413, "text/plain", "绑定请求大小不合法");
                return;
            }
            byte[] body = new byte[length];
            for (int n = 0; n < length; ) {
                int got = in.read(body, n, length - n);
                if (got < 0) throw new EOFException();
                n += got;
            }
            bodyStr = new String(body, "UTF-8");
        } else if (!"GET".equals(method)) {
            reply(out, 405, "text/plain", "请求方式不支持");
            return;
        }
        try {
            if (expired()) throw new IOException("Session expired");
            String resp = bindHandler.handleBind(method, bindKey, bodyStr);
            reply(out, 200, "application/json", resp == null ? "{}" : resp);
        } catch (Exception error) {
            reply(out, 400, "text/plain", "绑定处理失败");
        }
    }

    static String syncOnlyPage() {
        return "<!doctype html><html lang=zh-CN><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><title>Marco Movie 局域网同步</title><style>body{margin:0;background:#101013;color:#f5f5f7;font:17px system-ui;padding:28px}main{max-width:520px;margin:8vh auto}h1{font-size:28px}p{line-height:1.7;color:#bfbfc7}code{display:block;background:#22232a;padding:14px;border-radius:12px;color:#5ac8fa;word-break:break-all}</style><main><h1>Marco Movie 局域网同步已就绪</h1><p>请复制当前浏览器地址栏链接，在另一台设备的 Marco Movie「设置 → 多端网络同步 → 连接局域网其他设备」中粘贴并点击同步。</p></main></html>";
    }

    static String line(InputStream in, int max) throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        for (int c; (c = in.read()) != -1; ) {
            if (c == '\n') break;
            if (c != '\r') b.write(c);
            if (b.size() > max) throw new IOException("Line limit");
        }
        return b.toString("ISO-8859-1");
    }

    static void reply(OutputStream out, int code, String type, String text) throws IOException {
        byte[] body = text.getBytes("UTF-8");
        String head =
                "HTTP/1.1 "
                        + code
                        + " Response\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: same-origin\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; connect-src 'self'; form-action 'self'; frame-ancestors 'none'\r\nContent-Type: "
                        + type
                        + "; charset=utf-8\r\nContent-Length: "
                        + body.length
                        + "\r\n\r\n";
        out.write(head.getBytes("US-ASCII"));
        out.write(body);
        out.flush();
    }

    String page(String note) {
        return "<!doctype html><html lang=zh-CN><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><title>Marco Movie 配置</title><style>body{margin:0;background:#101013;color:#f5f5f7;font:17px system-ui;padding:28px}main{max-width:520px;margin:8vh auto}h1{font-size:30px}p{line-height:1.7;color:#bfbfc7}textarea,button{box-sizing:border-box;width:100%;border:0;border-radius:18px;padding:16px;font:inherit;margin:10px 0}textarea{background:#292930;color:white;min-height:124px;resize:vertical}button{background:#f5f5f7;color:#101013;font-weight:600}label.opt{display:flex;align-items:center;gap:10px;color:#d8e8ff;font-size:15px;margin:6px 2px 12px}label.opt input{width:20px;height:20px}.note{color:#d8e8ff}</style><main><h1>Marco Movie</h1><p>粘贴 1 个或多个自行获取的配置地址到下方（每行一个，可选「分组名,网址」格式），多源导入将自动按源分组。</p><p class=note>"
                + note
                + "</p><form method=post accept-charset=UTF-8><textarea name=address required maxlength=16384 autocomplete=off autocapitalize=off spellcheck=false placeholder='粘贴配置地址，支持多行导入多个源，如：&#10;源A,https://source-a.example/a.json&#10;源B,https://source-b.example/b.json'></textarea><label class=opt><input type=checkbox name=merge value=1>追加到电视已有片源并按源自动分组</label><button>导入到电视</button></form><label>选择本地配置、ZIP 包或 PY 脚本，可多选（每个最大 28 MB）<input type=file id=cfg multiple accept='.zip,.py,.json,.js,.mjs,.txt,.m3u,.m3u8'></label><button type=button id=send>追加所选文件</button><pre id=result role=status style='white-space:pre-wrap'></pre>"
                + "<script src='"
                + path
                + "/upload.js"
                + "'></script><p>本产品仅为工具，不内置影视资源。此页面只在本次扫码配置期间可用。</p></main></html>";
    }

    static String uploadScript() {
        return "document.getElementById('send').onclick=function(){"
                + "var files=document.getElementById('cfg').files,s=document.getElementById('result'),b=this,parts=[],errors=[];"
                + "for(var i=0;i<files.length;i++){var f=files[i];if(!f.size||f.size>"
                + MAX_FILE_BYTES
                + "){errors.push(f.name+'：文件为空或超过 28 MB');continue;}parts.push(f.size+' '+encodeURIComponent(f.name)+'\\n',f);}"
                + "if(!parts.length){s.textContent=errors.join('\\n')||'请选择文件';return;}"
                + "b.disabled=true;s.textContent='正在导入…';var x=new XMLHttpRequest();"
                + "x.open('POST',location.pathname+'/files');x.setRequestHeader('Content-Type','application/octet-stream');"
                + "x.onloadend=function(){b.disabled=x.status===200;s.textContent=[x.responseText||'传输中断'].concat(errors).join('\\n');};"
                + "x.send(new Blob(parts));};";
    }

    public void close() {
        closed = true;
        try {
            socket.close();
        } catch (IOException ignored) {
        }
        requests.shutdownNow();
    }
}
