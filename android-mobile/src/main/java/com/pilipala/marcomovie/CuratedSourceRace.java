package com.pilipala.marcomovie;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.*;

/**
 * High-concurrency prioritized source racer for curated gallery &amp; discovery cards with adaptive
 * grace-window early exit, smart subtitle query planning, site health ranking, and in-memory match
 * caching.
 */
final class CuratedSourceRace {
    static final int MAX_CONCURRENCY = 10;
    static final int SCORE_IMMEDIATE = 90;
    static final int SCORE_HIGH = 80;
    static final int SCORE_GOOD = 60;
    static final long GRACE_HIGH_MS = 260L;
    static final long GRACE_GOOD_MS = 600L;

    private static final long MATCH_CACHE_TTL_MS = 30L * 60L * 1000L;
    private static final int MATCH_CACHE_MAX = 128;

    static final class Match {
        final Cms.Site site;
        final Cms.Video video;
        final int score;

        Match(Cms.Site site, Cms.Video video, int score) {
            this.site = site;
            this.video = video;
            this.score = score;
        }
    }

    private static final class CachedEntry {
        final String siteKey;
        final Cms.Video video;
        final int score;
        final long savedAtMs;

        CachedEntry(String siteKey, Cms.Video video, int score, long savedAtMs) {
            this.siteKey = siteKey;
            this.video = video;
            this.score = score;
            this.savedAtMs = savedAtMs;
        }
    }

    private static final class SiteHealth {
        long emaLatencyMs;
        int consecutiveFails;
        long lastSuccessMs;
    }

    private static final Map<String, CachedEntry> MATCH_CACHE =
            new LinkedHashMap<String, CachedEntry>(64, 0.75f, true);
    private static final ConcurrentHashMap<String, SiteHealth> SITE_HEALTH =
            new ConcurrentHashMap<>();

    interface Probe {
        Match run(Cms.Site site) throws Exception;
    }

    static void clearCache() {
        synchronized (MATCH_CACHE) {
            MATCH_CACHE.clear();
        }
        SITE_HEALTH.clear();
    }

    private static String cacheKey(int engineEpoch, String title) {
        String norm = MobileCuratedDiscovery.normalizeMatchKey(title);
        if (norm.isEmpty()) return "";
        return engineEpoch + "|" + norm;
    }

    static Match getCached(int engineEpoch, String title, Cms.Config config) {
        if (config == null || config.sites == null || title == null) return null;
        String key = cacheKey(engineEpoch, title);
        if (key.isEmpty()) return null;
        CachedEntry entry;
        synchronized (MATCH_CACHE) {
            entry = MATCH_CACHE.get(key);
            if (entry == null) return null;
            if (System.currentTimeMillis() - entry.savedAtMs >= MATCH_CACHE_TTL_MS) {
                MATCH_CACHE.remove(key);
                return null;
            }
        }
        for (Cms.Site s : config.sites) {
            if (s != null && entry.siteKey.equals(s.key)) {
                return new Match(s, entry.video, entry.score);
            }
        }
        return null;
    }

    static void putCached(int engineEpoch, String title, Match match) {
        if (match == null || match.site == null || match.video == null || title == null) return;
        String key = cacheKey(engineEpoch, title);
        if (key.isEmpty() || match.site.key == null || match.site.key.isEmpty()) return;
        synchronized (MATCH_CACHE) {
            MATCH_CACHE.put(
                    key,
                    new CachedEntry(
                            match.site.key, match.video, match.score, System.currentTimeMillis()));
            while (MATCH_CACHE.size() > MATCH_CACHE_MAX) {
                Iterator<String> it = MATCH_CACHE.keySet().iterator();
                if (!it.hasNext()) break;
                it.next();
                it.remove();
            }
        }
    }

    static void recordOutcome(String siteKey, boolean matchedOrOk, long latencyMs) {
        if (siteKey == null || siteKey.isEmpty()) return;
        SiteHealth h = SITE_HEALTH.get(siteKey);
        if (h == null) {
            h = new SiteHealth();
            SiteHealth prev = SITE_HEALTH.putIfAbsent(siteKey, h);
            if (prev != null) h = prev;
        }
        synchronized (h) {
            long clamped = Math.max(10L, Math.min(10000L, latencyMs));
            if (matchedOrOk) {
                h.consecutiveFails = 0;
                h.lastSuccessMs = System.currentTimeMillis();
                h.emaLatencyMs =
                        h.emaLatencyMs <= 0L ? clamped : ((h.emaLatencyMs * 3L + clamped) / 4L);
            } else {
                h.consecutiveFails = Math.min(10, h.consecutiveFails + 1);
            }
        }
    }

    static List<Cms.Site> prioritizeHealthy(List<Cms.Site> ordered) {
        if (ordered == null || ordered.size() <= 1 || SITE_HEALTH.isEmpty()) {
            return ordered == null ? Collections.<Cms.Site>emptyList() : ordered;
        }
        final Map<String, Integer> origIdx = new LinkedHashMap<>();
        for (int i = 0; i < ordered.size(); i++) {
            Cms.Site s = ordered.get(i);
            if (s != null && s.key != null) origIdx.put(s.key, i);
        }
        List<Cms.Site> out = new ArrayList<>(ordered);
        Collections.sort(
                out,
                new Comparator<Cms.Site>() {
                    @Override
                    public int compare(Cms.Site a, Cms.Site b) {
                        int ra = rankOf(a);
                        int rb = rankOf(b);
                        if (ra != rb) return Integer.compare(ra, rb);
                        long la = latencyOf(a);
                        long lb = latencyOf(b);
                        if (la != lb) return Long.compare(la, lb);
                        Integer ia = a != null && a.key != null ? origIdx.get(a.key) : null;
                        Integer ib = b != null && b.key != null ? origIdx.get(b.key) : null;
                        return Integer.compare(
                                ia == null ? 999 : ia, ib == null ? 999 : ib);
                    }

                    private int rankOf(Cms.Site s) {
                        if (s == null || s.key == null) return 2;
                        SiteHealth h = SITE_HEALTH.get(s.key);
                        if (h == null) return 1;
                        synchronized (h) {
                            if (h.consecutiveFails >= 2) return 3;
                            if (h.lastSuccessMs > 0L) return 0;
                            return 1;
                        }
                    }

                    private long latencyOf(Cms.Site s) {
                        if (s == null || s.key == null) return Long.MAX_VALUE;
                        SiteHealth h = SITE_HEALTH.get(s.key);
                        if (h == null) return 2000L;
                        synchronized (h) {
                            return h.emaLatencyMs > 0L ? h.emaLatencyMs : 2000L;
                        }
                    }
                });
        return out;
    }

    /**
     * Builds 1-2 smart CMS search queries for a curated title (e.g. {@code "复仇者联盟4：终局之战"} ->
     * {@code ["复仇者联盟4", "复仇者联盟4：终局之战"]}, {@code "蜘蛛侠：英雄无归"} -> {@code ["英雄无归",
     * "蜘蛛侠：英雄无归"]}) so Chinese CMS sources with varying subtitle punctuation or sequel numbers
     * match on the very first request.
     */
    static List<String> buildSearchQueries(String rawTitle) {
        List<String> queries = new ArrayList<>(2);
        if (rawTitle == null) return queries;
        String cleaned =
                rawTitle.replaceAll("\\s+第[一二三四五六七八九十0-9]+季$", "").trim();
        if (cleaned.isEmpty()) cleaned = rawTitle.trim();
        if (cleaned.isEmpty()) return queries;

        int splitIdx = -1;
        for (int i = 0; i < cleaned.length(); i++) {
            char c = cleaned.charAt(i);
            if (c == '：' || c == ':' || c == '·') {
                splitIdx = i;
                break;
            }
        }
        if (splitIdx > 0 && splitIdx < cleaned.length() - 1) {
            String prefix = cleaned.substring(0, splitIdx).trim();
            String suffix = cleaned.substring(splitIdx + 1).trim();
            if (prefix.length() >= 4) {
                queries.add(prefix);
                if (!cleaned.equals(prefix)) queries.add(cleaned);
                return queries;
            }
            if (suffix.length() >= 4) {
                queries.add(suffix);
                if (!cleaned.equals(suffix)) queries.add(cleaned);
                return queries;
            }
            queries.add(cleaned);
            if (prefix.length() >= 2 && !prefix.equals(cleaned)) {
                queries.add(prefix);
            }
            return queries;
        }
        queries.add(cleaned);
        return queries;
    }

    static Match find(List<Cms.Site> sites, ExecutorService executor, Probe probe, long timeoutMs) {
        return find(sites, executor, probe, timeoutMs, GRACE_HIGH_MS, GRACE_GOOD_MS);
    }

    static Match find(
            List<Cms.Site> sites,
            ExecutorService executor,
            Probe probe,
            long timeoutMs,
            long graceHighMs,
            long graceGoodMs) {
        if (sites == null || sites.isEmpty()) return null;
        ExecutorCompletionService<Match> queue = new ExecutorCompletionService<>(executor);
        List<RequestScope> scopes = new ArrayList<>();
        List<Future<Match>> futures = new ArrayList<>();
        Match best = null;
        int next = 0, pending = 0;
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(Math.max(200L, timeoutMs));
        long probeBudgetMs = Math.min(3500L, Math.max(1500L, timeoutMs / 3L));
        try {
            while (pending > 0 || next < sites.size()) {
                RequestScope.checkCurrent();
                while (pending < MAX_CONCURRENCY && next < sites.size()) {
                    // Once we already hold a strong playable hit, avoid spawning cold trailing
                    // sites — only collect already-running probes inside the grace window.
                    if (best != null && best.score >= SCORE_HIGH) break;
                    Cms.Site site = sites.get(next++);
                    RequestScope scope = new RequestScope();
                    scope.configureSearchBudget(probeBudgetMs);
                    scopes.add(scope);
                    futures.add(queue.submit(() -> scope.call(() -> probe.run(site))));
                    pending++;
                }
                if (pending <= 0) break;
                long remainingNs = deadline - System.nanoTime();
                if (remainingNs <= 0L) break;
                Future<Match> done = queue.poll(remainingNs, TimeUnit.NANOSECONDS);
                if (done == null) break;
                pending--;
                try {
                    Match result = done.get();
                    if (result != null
                            && (best == null
                                    || result.score > best.score
                                    || (result.score == best.score
                                            && sites.indexOf(result.site)
                                                    < sites.indexOf(best.site)))) {
                        best = result;
                        if (best.score >= SCORE_IMMEDIATE) {
                            break;
                        }
                        long graceMs =
                                best.score >= SCORE_HIGH
                                        ? graceHighMs
                                        : (best.score >= SCORE_GOOD ? graceGoodMs : -1L);
                        if (graceMs >= 0L) {
                            long graceDeadline =
                                    System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(graceMs);
                            if (graceDeadline < deadline) {
                                deadline = graceDeadline;
                            }
                        }
                    }
                } catch (ExecutionException ignored) {
                    /* Another source can still match. */
                }
            }
        } catch (InterruptedException | java.io.InterruptedIOException interrupted) {
            Thread.currentThread().interrupt();
            return null;
        } finally {
            for (RequestScope scope : scopes) scope.cancel();
            for (Future<?> f : futures) f.cancel(true);
        }
        return best;
    }
}
