package com.github.catvod.crawler;

import android.content.Context;
import com.pilipala.marcomovie.lite.NetworkTls;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.IDN;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorCompletionService;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.X509TrustManager;
import okhttp3.ConnectionPool;
import okhttp3.ConnectionSpec;
import okhttp3.Dispatcher;
import okhttp3.Dns;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONObject;

/** API 14+ compatible CatVod Spider base ABI for Marco Movie Lite. */
public class Spider {
    public String siteKey = "";
    private String token = "";

    private static final String[] DEFAULT_DOH_ENDPOINTS = {
        "https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"
    };
    private static volatile String[] dohEndpoints = DEFAULT_DOH_ENDPOINTS;

    private static final int DNS_CACHE_MAX_ENTRIES = 256;
    private static final long MIN_DNS_TTL_SECONDS = 60L;
    private static final long MAX_DNS_TTL_SECONDS = 600L;
    private static final long DEFAULT_DNS_TTL_SECONDS = 300L;
    private static final long DOH_RACE_TIMEOUT_MS = 3500L;

    private static final Map<String, DnsCacheEntry> DNS_CACHE =
            new ConcurrentHashMap<String, DnsCacheEntry>();

    private static final AtomicInteger DOH_THREAD_ID = new AtomicInteger(1);
    private static final ExecutorService DOH_EXECUTOR =
            Executors.newCachedThreadPool(
                    new ThreadFactory() {
                        @Override
                        public Thread newThread(Runnable r) {
                            Thread t =
                                    new Thread(
                                            r, "lite-spider-doh-" + DOH_THREAD_ID.getAndIncrement());
                            t.setDaemon(true);
                            return t;
                        }
                    });

    private static final Dns SAFE_DNS =
            new Dns() {
                @Override
                public List<InetAddress> lookup(String hostname) throws UnknownHostException {
                    return resolveSafeDns(hostname);
                }
            };

    private static final class DnsCacheEntry {
        final List<InetAddress> addresses;
        final long expiresAtNanos;

        DnsCacheEntry(List<InetAddress> addresses, long ttlSeconds) {
            this.addresses = Collections.unmodifiableList(new ArrayList<InetAddress>(addresses));
            long clamped =
                    Math.max(MIN_DNS_TTL_SECONDS, Math.min(MAX_DNS_TTL_SECONDS, ttlSeconds));
            this.expiresAtNanos = System.nanoTime() + TimeUnit.SECONDS.toNanos(clamped);
        }

        boolean valid() {
            return System.nanoTime() - expiresAtNanos < 0;
        }
    }

    private static final class DohAnswer {
        final List<InetAddress> addresses;
        final long ttlSeconds;

        DohAnswer(List<InetAddress> addresses, long ttlSeconds) {
            this.addresses = addresses;
            this.ttlSeconds = ttlSeconds;
        }
    }

    private static final class DohClientHolder {
        static final OkHttpClient INSTANCE = buildDohClient();

        private static OkHttpClient buildDohClient() {
            Dispatcher dispatcher =
                    new Dispatcher(
                            Executors.newCachedThreadPool(
                                    new ThreadFactory() {
                                        @Override
                                        public Thread newThread(Runnable r) {
                                            Thread t = new Thread(r, "lite-doh-http");
                                            t.setDaemon(true);
                                            return t;
                                        }
                                    }));
            dispatcher.setMaxRequests(16);
            dispatcher.setMaxRequestsPerHost(6);
            OkHttpClient.Builder b =
                    new OkHttpClient.Builder()
                            .dispatcher(dispatcher)
                            .dns(Dns.SYSTEM)
                            .connectionPool(new ConnectionPool(4, 2, TimeUnit.MINUTES))
                            .connectTimeout(3, TimeUnit.SECONDS)
                            .readTimeout(3, TimeUnit.SECONDS)
                            .writeTimeout(3, TimeUnit.SECONDS)
                            .followRedirects(false)
                            .retryOnConnectionFailure(true);
            configureTls(b);
            return b.build();
        }
    }

    private static final class SharedClientHolder {
        static final OkHttpClient INSTANCE = buildSharedClient();

        private static OkHttpClient buildSharedClient() {
            Dispatcher dispatcher =
                    new Dispatcher(
                            Executors.newCachedThreadPool(
                                    new ThreadFactory() {
                                        @Override
                                        public Thread newThread(Runnable r) {
                                            Thread t = new Thread(r, "lite-spider-http");
                                            t.setDaemon(true);
                                            return t;
                                        }
                                    }));
            dispatcher.setMaxRequests(32);
            dispatcher.setMaxRequestsPerHost(10);
            OkHttpClient.Builder builder =
                    new OkHttpClient.Builder()
                            .dispatcher(dispatcher)
                            .dns(safeDns())
                            .connectionPool(new ConnectionPool(10, 5, TimeUnit.MINUTES))
                            .connectTimeout(15, TimeUnit.SECONDS)
                            .readTimeout(25, TimeUnit.SECONDS)
                            .writeTimeout(25, TimeUnit.SECONDS)
                            .followRedirects(true)
                            .followSslRedirects(true)
                            .retryOnConnectionFailure(true)
                            .connectionSpecs(
                                    Arrays.asList(
                                            ConnectionSpec.MODERN_TLS,
                                            ConnectionSpec.COMPATIBLE_TLS,
                                            ConnectionSpec.CLEARTEXT));
            configureTls(builder);
            return builder.build();
        }
    }

    private static void configureTls(OkHttpClient.Builder builder) {
        try {
            SSLSocketFactory sf = NetworkTls.socketFactory();
            X509TrustManager tm = NetworkTls.primaryTrustManager();
            if (sf != null && tm != null) {
                builder.sslSocketFactory(sf, tm);
            }
        } catch (Throwable ignored) {
        }
    }

    public Spider() {}

    public void initApi(SpiderApi api) {}

    public void init(Context context, String extend) throws Exception {
        init(context);
    }

    public void init(Context context) throws Exception {}

    public String homeContent(boolean filter) throws Exception {
        return "{}";
    }

    public String homeVideoContent() throws Exception {
        return "{}";
    }

    public String categoryContent(
            String tid, String pg, boolean filter, HashMap<String, String> extend)
            throws Exception {
        return "{}";
    }

    public String detailContent(List<String> ids) throws Exception {
        return "{}";
    }

    public String searchContent(String key, boolean quick) throws Exception {
        return "{}";
    }

    public String searchContent(String key, boolean quick, String pg) throws Exception {
        return searchContent(key, quick);
    }

    public String playerContent(String flag, String id, List<String> vipFlags) throws Exception {
        return "{}";
    }

    public String liveContent(String url) throws Exception {
        return "";
    }

    public boolean manualVideoCheck() throws Exception {
        return false;
    }

    public boolean isVideoFormat(String url) throws Exception {
        return false;
    }

    public Object[] proxyLocal(Map<String, String> params) throws Exception {
        return null;
    }

    public String action(String action) throws Exception {
        return "";
    }

    public void destroy() {}

    public String getToken() {
        return token;
    }

    public void setToken(String token) {
        this.token = token == null ? "" : token;
    }

    public static OkHttpClient client() {
        return SharedClientHolder.INSTANCE;
    }

    public static Dns safeDns() {
        return SAFE_DNS;
    }

    public static void setDohEndpoints(String[] endpoints) {
        if (endpoints == null || endpoints.length == 0) {
            dohEndpoints = DEFAULT_DOH_ENDPOINTS;
            return;
        }
        List<String> valid = new ArrayList<String>();
        for (int i = 0; i < endpoints.length; i++) {
            String ep = endpoints[i];
            if (ep != null && ep.trim().toLowerCase(Locale.ROOT).startsWith("https://")) {
                valid.add(ep.trim());
            }
        }
        dohEndpoints = valid.isEmpty() ? DEFAULT_DOH_ENDPOINTS : valid.toArray(new String[0]);
    }

    static List<InetAddress> resolveSafeDns(String hostname) throws UnknownHostException {
        if (hostname == null || hostname.trim().isEmpty()) {
            throw new UnknownHostException("Empty hostname");
        }
        final String host = hostname.trim().toLowerCase(Locale.ROOT);
        if ("localhost".equals(host) || host.endsWith(".local") || isIpLiteral(host)) {
            return Dns.SYSTEM.lookup(host);
        }
        DnsCacheEntry cached = DNS_CACHE.get(host);
        if (cached != null && cached.valid()) {
            return cached.addresses;
        }
        List<InetAddress> sysResult = null;
        UnknownHostException sysError = null;
        try {
            sysResult = Dns.SYSTEM.lookup(host);
            if (sysResult != null && !sysResult.isEmpty() && !looksPoisoned(sysResult)) {
                cacheDns(host, sysResult, DEFAULT_DNS_TTL_SECONDS);
                return sysResult;
            }
        } catch (UnknownHostException e) {
            sysError = e;
        }
        DohAnswer doh = resolveViaDoh(host);
        if (doh != null && doh.addresses != null && !doh.addresses.isEmpty()) {
            cacheDns(host, doh.addresses, doh.ttlSeconds);
            return doh.addresses;
        }
        if (sysResult != null && !sysResult.isEmpty()) {
            return sysResult;
        }
        if (sysError != null) throw sysError;
        throw new UnknownHostException("Unable to resolve host: " + host);
    }

    private static void cacheDns(String host, List<InetAddress> addrs, long ttlSeconds) {
        if (DNS_CACHE.size() >= DNS_CACHE_MAX_ENTRIES) {
            Iterator<Map.Entry<String, DnsCacheEntry>> it = DNS_CACHE.entrySet().iterator();
            while (it.hasNext()) {
                Map.Entry<String, DnsCacheEntry> e = it.next();
                if (e.getValue() == null || !e.getValue().valid()) it.remove();
            }
            if (DNS_CACHE.size() >= DNS_CACHE_MAX_ENTRIES) {
                DNS_CACHE.clear();
            }
        }
        DNS_CACHE.put(host, new DnsCacheEntry(addrs, ttlSeconds));
    }

    private static boolean isIpLiteral(String host) {
        if (host.indexOf(':') >= 0) return true;
        int dots = 0;
        for (int i = 0; i < host.length(); i++) {
            char c = host.charAt(i);
            if (c == '.') {
                dots++;
            } else if (c < '0' || c > '9') {
                return false;
            }
        }
        return dots == 3;
    }

    private static boolean looksPoisoned(List<InetAddress> addrs) {
        for (int i = 0; i < addrs.size(); i++) {
            InetAddress a = addrs.get(i);
            if (a == null) continue;
            if (a.isAnyLocalAddress() || a.isLoopbackAddress() || a.isLinkLocalAddress()) {
                return true;
            }
            String s = a.getHostAddress();
            if ("0.0.0.0".equals(s) || "127.0.0.1".equals(s) || "::".equals(s) || "::1".equals(s)) {
                return true;
            }
        }
        return false;
    }

    private static DohAnswer resolveViaDoh(final String host) {
        String[] eps = dohEndpoints;
        if (eps == null || eps.length == 0) return null;
        final String asciiHost;
        try {
            asciiHost = IDN.toASCII(host);
        } catch (Exception e) {
            return null;
        }
        ExecutorCompletionService<DohAnswer> ecs =
                new ExecutorCompletionService<DohAnswer>(DOH_EXECUTOR);
        List<Future<DohAnswer>> futures = new ArrayList<Future<DohAnswer>>(eps.length);
        for (int i = 0; i < eps.length; i++) {
            final String endpoint = eps[i];
            futures.add(
                    ecs.submit(
                            new Callable<DohAnswer>() {
                                @Override
                                public DohAnswer call() {
                                    return queryDohJson(endpoint, asciiHost);
                                }
                            }));
        }
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(DOH_RACE_TIMEOUT_MS);
        try {
            for (int i = 0; i < futures.size(); i++) {
                long rem = TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime());
                if (rem <= 0) break;
                Future<DohAnswer> done = ecs.poll(rem, TimeUnit.MILLISECONDS);
                if (done == null) break;
                try {
                    DohAnswer ans = done.get();
                    if (ans != null && ans.addresses != null && !ans.addresses.isEmpty()) {
                        return ans;
                    }
                } catch (Exception ignored) {
                }
            }
        } catch (InterruptedException ie) {
            Thread.currentThread().interrupt();
        } finally {
            for (int i = 0; i < futures.size(); i++) {
                futures.get(i).cancel(true);
            }
        }
        return null;
    }

    private static DohAnswer queryDohJson(String endpoint, String host) {
        try {
            String url = endpoint + (endpoint.indexOf('?') >= 0 ? "&" : "?") + "name=" + host + "&type=A";
            Request req =
                    new Request.Builder()
                            .url(url)
                            .header("Accept", "application/dns-json")
                            .build();
            Response resp = DohClientHolder.INSTANCE.newCall(req).execute();
            try {
                if (!resp.isSuccessful()) return null;
                ResponseBody body = resp.body();
                if (body == null) return null;
                byte[] bytes = readBoundedBytes(body.byteStream(), 32 * 1024);
                JSONObject json = new JSONObject(new String(bytes, "UTF-8"));
                JSONArray answers = json.optJSONArray("Answer");
                if (answers == null || answers.length() == 0) return null;
                List<InetAddress> out = new ArrayList<InetAddress>();
                long minTtl = DEFAULT_DNS_TTL_SECONDS;
                for (int i = 0; i < answers.length(); i++) {
                    JSONObject rec = answers.optJSONObject(i);
                    if (rec == null || rec.optInt("type", 0) != 1) continue;
                    String ip = rec.optString("data", "").trim();
                    if (!isIpLiteral(ip)) continue;
                    InetAddress addr = InetAddress.getByName(ip);
                    if (!addr.isAnyLocalAddress() && !addr.isLoopbackAddress()) {
                        out.add(addr);
                        long ttl = rec.optLong("TTL", DEFAULT_DNS_TTL_SECONDS);
                        if (ttl > 0 && ttl < minTtl) minTtl = ttl;
                    }
                }
                return out.isEmpty() ? null : new DohAnswer(out, minTtl);
            } finally {
                resp.close();
            }
        } catch (Throwable ignored) {
            return null;
        }
    }

    static byte[] readBoundedBytes(InputStream in, int maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) != -1) {
            if (out.size() + n > maxBytes) {
                throw new IOException("Response exceeds limit: " + maxBytes);
            }
            out.write(buf, 0, n);
        }
        return out.toByteArray();
    }
}
