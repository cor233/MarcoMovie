package com.pilipala.marcomovie;

import android.content.SharedPreferences;
import java.io.IOException;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import org.json.JSONObject;

/** Search-only decisions, scoped by the current profile and source definition. */
final class TvSourceCheck {
    static final String SKIPPED = "tv_search_check_skipped_v1";
    static final String RESULT = "tv_search_check_result_v1_";
    static final String PASS = "tv_search_check_pass_v2";
    static final String TERM = "西游记";
    private static final Pattern XML_LIST = Pattern.compile("<list\\b", Pattern.CASE_INSENSITIVE);

    enum State {
        UNTESTED("未测"),
        HIT("有结果"),
        EMPTY("正常 · 无结果"),
        AUTH("需登录或验证"),
        TIMEOUT("超时"),
        FAILED("请求失败"),
        ENGINE_EXIT("扩展进程中断"),
        BUSY("繁忙 · 待重试");
        final String label;

        State(String label) {
            this.label = label;
        }

        boolean responsive() {
            return this == HIT || this == EMPTY;
        }

        boolean failedOrTimedOut() {
            return this == TIMEOUT || this == FAILED || this == ENGINE_EXIT;
        }
    }

    static final class Result {
        final State state;
        final long ms;
        final String pass, evidence;

        Result(State state, long ms) {
            this(state, ms, "", "");
        }

        Result(State state, long ms, String pass, String evidence) {
            this.state = state;
            this.ms = ms;
            this.pass = pass;
            this.evidence = evidence == null ? "" : evidence;
        }

        boolean checkedIn(String token) {
            return !token.isEmpty()
                    && pass.equals(token)
                    && state != State.UNTESTED
                    && state != State.BUSY;
        }

        String encode() {
            return state.name() + ":" + ms + ":" + pass + ":" + evidence;
        }

        static Result read(String saved) {
            if (saved != null) {
                String[] parts = saved.split(":", -1);
                if (parts.length == 2 || parts.length == 4) {
                    try {
                        return new Result(
                                State.valueOf(parts[0]),
                                Long.parseLong(parts[1]),
                                parts.length == 4 ? parts[2] : "",
                                parts.length == 4 ? parts[3] : "");
                    } catch (IllegalArgumentException invalid) {
                        // A stale or incomplete result may be checked again.
                    }
                }
            }
            return new Result(State.UNTESTED, 0);
        }
    }

    // This cache belongs to the activity's UI thread. A new effective config drops old keys.
    private static final long SEARCH_TIMING_TTL_MS = 5 * 60_000L;
    private static final long UNKNOWN_SEARCH_COST_MS = 2000L;
    private final Map<String, SearchTiming> searchTimings = new HashMap<>();
    private TvSearchContext timingContext;

    private static final class SearchTiming {
        final long observedAtMs;
        final long costMs;

        SearchTiming(long observedAtMs, long costMs) {
            this.observedAtMs = observedAtMs;
            this.costMs = costMs;
        }
    }

    private void ensureTimingContext(Cms.Config config, boolean privateMode, int epoch) {
        if (timingContext == null || !timingContext.matches(config, privateMode, epoch)) {
            timingContext = new TvSearchContext(config, privateMode, epoch);
            searchTimings.clear();
        }
    }

    void recordSearchTiming(Cms.Site site, SearchCoordinator.Outcome outcome, long latencyMs, long now) {
        if (outcome == SearchCoordinator.Outcome.RESULT || outcome == SearchCoordinator.Outcome.EMPTY) {
            if (latencyMs > 0) searchTimings.put(site.key, new SearchTiming(now, latencyMs));
        } else if (outcome == SearchCoordinator.Outcome.FAILED
                || outcome == SearchCoordinator.Outcome.TIMEOUT) {
            searchTimings.put(site.key, new SearchTiming(now, 12_000L));
        }
    }

    List<Cms.Site> prioritizeSearch(Cms.Config config, boolean privateMode, int epoch,
            List<Cms.Site> sites, String preferredKey, long now) {
        ensureTimingContext(config, privateMode, epoch);
        List<Cms.Site> ordered = new ArrayList<>(sites);
        Collections.sort(ordered, (left, right) -> {
            boolean leftPreferred = left.key.equals(preferredKey);
            boolean rightPreferred = right.key.equals(preferredKey);
            if (leftPreferred != rightPreferred) return leftPreferred ? -1 : 1;
            return Long.compare(searchCost(left, now), searchCost(right, now));
        });
        return ordered;
    }

    private long searchCost(Cms.Site site, long now) {
        SearchTiming timing = searchTimings.get(site.key);
        return timing == null || now - timing.observedAtMs >= SEARCH_TIMING_TTL_MS
                ? UNKNOWN_SEARCH_COST_MS : timing.costMs;
    }

    private Cms.Config config;
    private final IdentityHashMap<Cms.Site, String> ids = new IdentityHashMap<>();

    String id(Cms.Config current, Cms.Site site) {
        if (current != config) {
            ids.clear();
            config = current;
        }
        String value = ids.get(site);
        if (value != null) return value;
        MessageDigest digest = digest();
        add(digest, current.origin);
        add(digest, site.key);
        add(digest, Integer.toString(site.type));
        add(digest, site.api);
        add(digest, site.jar == null || site.jar.isEmpty() ? current.spider : site.jar);
        add(digest, site.ext == null ? "" : site.ext.toString());
        // Header order is immaterial to source identity.
        List<String> names = new ArrayList<>(site.headers.keySet());
        Collections.sort(names);
        for (String name : names) {
            add(digest, name);
            add(digest, site.headers.get(name));
        }
        value = hex(digest);
        ids.put(site, value);
        return value;
    }

    private static MessageDigest digest() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }

    private static String hex(MessageDigest digest) {
        StringBuilder out = new StringBuilder(64);
        for (byte b : digest.digest()) {
            out.append(Character.forDigit((b & 255) >>> 4, 16));
            out.append(Character.forDigit(b & 15, 16));
        }
        return out.toString();
    }

    static String scope(java.util.Collection<String> ids) {
        List<String> sorted = new ArrayList<>(ids);
        Collections.sort(sorted);
        MessageDigest digest = digest();
        for (String id : sorted) add(digest, id);
        return hex(digest);
    }

    /** For independently configured script instances, require matching non-empty search records too. */
    static String evidence(List<Cms.Video> videos) {
        MessageDigest digest = digest();
        int records = 0;
        for (Cms.Video video : videos) {
            if (video == null
                    || video.id == null
                    || video.id.isEmpty()
                    || video.id.startsWith("msearch:")) continue;
            add(digest, video.id);
            add(digest, video.title);
            records++;
        }
        return records == 0 ? "" : hex(digest);
    }

    private static String route(Cms.Config config, Cms.Site site, Result result) {
        boolean direct = site.supported() || HttpT4Engine.eligible(site);
        if (!direct
                && (site.type != 3
                        || result.state != State.HIT
                        || result.evidence.isEmpty()
                        || site.api.isEmpty()
                        || site.api.startsWith("catpaw://")
                        || site.api.startsWith("emby://")
                        || site.api.startsWith("alist://"))) return "";
        MessageDigest digest = digest();
        add(digest, Integer.toString(site.type));
        add(digest, site.api);
        add(
                digest,
                site.jar == null || site.jar.isEmpty() ? (direct ? "" : config.spider) : site.jar);
        add(digest, site.playUrl);
        add(digest, Boolean.toString(site.requiresParser));
        add(digest, site.ext == null ? "" : site.ext.getClass().getName());
        add(digest, site.ext == null ? "" : site.ext.toString());
        List<String> headers = new ArrayList<>(site.headers.keySet());
        Collections.sort(headers);
        for (String header : headers) {
            add(digest, header);
            add(digest, site.headers.get(header));
        }
        if (!direct) add(digest, result.evidence);
        return hex(digest);
    }

    /** Apply only a complete fresh pass. Leave unrelated subscription decisions intact. */
    static int finishFullPass(
            Cms.Config config,
            List<Cms.Site> sites,
            Map<Cms.Site, String> ids,
            Map<Cms.Site, Result> results,
            String token,
            Set<String> skipped) {
        for (Cms.Site site : sites) {
            Result result = results.get(site);
            if (result == null || !result.checkedIn(token)) return -1;
        }
        Map<String, Cms.Site> winners = new HashMap<>();
        int duplicates = 0;
        for (Cms.Site site : sites) {
            Result result = results.get(site);
            String id = ids.get(site);
            if (!result.state.responsive()) {
                skipped.add(id);
                continue;
            }
            skipped.remove(id);
            String route = route(config, site, result);
            if (route.isEmpty()) continue;
            Cms.Site previous = winners.get(route);
            if (previous == null) {
                winners.put(route, site);
                continue;
            }
            Result prior = results.get(previous);
            boolean better =
                    result.state != prior.state ? result.state == State.HIT : result.ms < prior.ms;
            if (better) winners.put(route, site);
            skipped.add(better ? ids.get(previous) : id);
            duplicates++;
        }
        return duplicates;
    }

    private static void add(MessageDigest digest, String value) {
        byte[] bytes = (value == null ? "" : value).getBytes(StandardCharsets.UTF_8);
        for (int shift = 24; shift >= 0; shift -= 8) digest.update((byte) (bytes.length >>> shift));
        digest.update(bytes);
    }

    static boolean eligible(MainActivity a, Cms.Site site) {
        return site != null
                && site.searchable
                && a.available(site)
                && !SourceController.isDedicatedConfigSite(site)
                && !AccountPanel.isLikelyConfigCenterSite(site);
    }

    static Set<String> skipped(SharedPreferences prefs) {
        return prefs.getStringSet(SKIPPED, Collections.emptySet());
    }

    List<Cms.Site> included(Cms.Config current, List<Cms.Site> sites, Set<String> skipped) {
        if (skipped.isEmpty()) return sites;
        List<Cms.Site> kept = new ArrayList<>(sites.size());
        for (Cms.Site site : sites) if (!skipped.contains(id(current, site))) kept.add(site);
        return kept;
    }

    static State error(Throwable error) {
        for (Throwable e = error; e != null; e = e.getCause()) {
            if (e instanceof SocketTimeoutException
                    || e instanceof java.util.concurrent.TimeoutException) return State.TIMEOUT;
            if (e instanceof SearchCoordinator.VerificationRequiredException
                    || requiresAuth(e.getMessage())) return State.AUTH;
            if (e instanceof com.pilipala.catpaw.CatPawHost.DrpySourceException
                    && "drpy_verification_required"
                            .equals(((com.pilipala.catpaw.CatPawHost.DrpySourceException) e).code))
                return State.AUTH;
            if (e == e.getCause()) break;
        }
        return State.FAILED;
    }

    private static boolean requiresAuth(String text) {
        String s = text == null ? "" : text.toLowerCase(Locale.ROOT);
        return s.contains("未登录")
                || s.contains("请登录")
                || s.contains("先登录")
                || s.contains("需要登录")
                || s.contains("验证码")
                || s.contains("登录过期")
                || s.contains("unauthorized")
                || s.contains("login required")
                || s.contains("http 401");
    }

    static List<Cms.Video> parse(String raw) throws Exception {
        String body = raw == null ? "" : raw.trim();
        if (body.startsWith("{")) {
            JSONObject json = new JSONObject(body);
            String message =
                    json.optString("msg")
                            + " "
                            + json.optString("message")
                            + " "
                            + json.optString("error");
            int code = json.optInt("code");
            if (code == 401 || requiresAuth(message))
                throw new SearchCoordinator.VerificationRequiredException();
            if ((code >= 400 && code < 600) || code < 0 || !json.optBoolean("success", true))
                throw new IOException("搜索接口返回错误状态");
        } else if (body.startsWith("<") && !XML_LIST.matcher(body).find()) {
            throw new IOException("无有效搜索列表");
        }
        if (!body.startsWith("{") && !body.startsWith("<") && requiresAuth(body))
            throw new SearchCoordinator.VerificationRequiredException();
        return Cms.listing(body).videos;
    }
}
