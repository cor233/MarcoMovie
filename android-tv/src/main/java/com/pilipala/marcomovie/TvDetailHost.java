package com.pilipala.marcomovie;

import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * TV-only bridge to detail loading, concurrent multi-source discovery, warehouse switching,
 * favorites, and bookmark playback.
 */
final class TvDetailHost {
    static final int CURATED_MAX_SOURCES = 4;
    static final int CURATED_MAX_CONCURRENCY = 1;

    static final int INLINE_PRE_SEARCH_CONCURRENCY = 5;
    static final int INLINE_PRE_SEARCH_MAX_SOURCES = 16;
    static final int INLINE_PRE_SEARCH_SITE_TIMEOUT_MS = 4500;
    static final int INLINE_PRE_SEARCH_SESSION_TIMEOUT_MS = 12000;
    private static final int INLINE_DETAIL_PREFETCH_CAP = 6;
    private static final int SESSION_CACHE_MAX_ENTRIES = 8;

    interface Valid {
        boolean get();
    }

    static final int MAX_MATCHES_PER_SITE = 3;

    static final class SourceCandidate {
        final Cms.Site site;
        final Cms.Video listing;
        volatile Cms.Video resolvedDetail;
        final int matchScore;
        final long latencyMs;
        final String qualityTag;
        final String deliveryTag;
        volatile boolean detailLoading;

        SourceCandidate(
                Cms.Site site,
                Cms.Video listing,
                Cms.Video resolvedDetail,
                int matchScore,
                long latencyMs) {
            this.site = site;
            this.listing = listing;
            this.resolvedDetail = resolvedDetail;
            this.matchScore = matchScore;
            this.latencyMs = Math.max(0L, latencyMs);
            Cms.Video eff = resolvedDetail != null ? resolvedDetail : listing;
            Cms.Line repLine =
                    eff != null && eff.lines != null && !eff.lines.isEmpty()
                            ? eff.lines.get(0)
                            : null;
            this.qualityTag =
                    TvSeriesScraper.extractLineAndSourceQualityTag(
                            site != null ? site.name : "", eff != null ? eff.remarks : "", repLine);
            this.deliveryTag = TvSeriesScraper.detectSourceDeliveryTag(site, repLine, eff);
        }

        boolean hasIdentity() {
            Cms.Video v = listing != null ? listing : resolvedDetail;
            return v != null && v.id != null && !v.id.trim().isEmpty();
        }

        String key() {
            Cms.Video v = listing != null ? listing : resolvedDetail;
            return TvSearchMatcher.stableKey(site.key, v != null ? v.id : "");
        }

        Cms.Video effectiveVideo() {
            return resolvedDetail != null ? resolvedDetail : listing;
        }

        int episodeCount() {
            Cms.Video eff = effectiveVideo();
            if (eff == null || eff.lines == null) return 0;
            int max = 0;
            for (Cms.Line line : eff.lines) {
                if (line != null && line.episodes != null && line.episodes.size() > max) {
                    max = line.episodes.size();
                }
            }
            return max;
        }

        SourceCandidate withResolvedDetail(Cms.Video detail, long updatedLatencyMs) {
            long lat = updatedLatencyMs > 0 ? updatedLatencyMs : this.latencyMs;
            return new SourceCandidate(this.site, this.listing, detail, this.matchScore, lat);
        }
    }

    private static final Object SESSION_CACHE_LOCK = new Object();
    private static final LinkedHashMap<String, List<SourceCandidate>> SESSION_SOURCE_CACHE =
            new LinkedHashMap<String, List<SourceCandidate>>(16, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(
                        Map.Entry<String, List<SourceCandidate>> eldest) {
                    return size() > SESSION_CACHE_MAX_ENTRIES;
                }
            };

    private static final Pattern SESSION_SEASON_MARKER_PATTERN =
            Pattern.compile(
                    "(?i)(?:第\\s*(?:0*\\d{1,2}|[一二三四五六七八九十两兩]{1,3})\\s*季|season\\s*0*\\d{1,2}|(?<![a-z0-9])s0*\\d{1,2}(?=$|[^a-z0-9]))");
    private static final Pattern TRAILING_SEQUEL_NUMERAL_PATTERN =
            Pattern.compile("^(.*?[^\\d\\s])\\s*([1-9]\\d?)$");

    static String buildSessionSourceKey(MainActivity a, String title) {
        return buildSessionSourceKey(a != null ? a.engineEpoch : 0, title);
    }

    static String buildSessionSourceKey(int engineEpoch, String title) {
        WorkTitle work = new WorkTitle(title);
        return engineEpoch + "|" + work.core + "|S" + work.season;
    }

    private static final class WorkTitle {
        final String core;
        final int season;

        WorkTitle(String title) {
            String raw = title == null ? "" : title;
            String cleaned = TvSeriesScraper.cleanWorkTitle(raw);
            int season = TvSeriesScraper.extractSeasonNumber(cleaned);
            String base = cleaned;
            if (season > 0) {
                String stripped =
                        SESSION_SEASON_MARKER_PATTERN.matcher(cleaned).replaceAll(" ").trim();
                if (!stripped.isEmpty()) {
                    base = stripped;
                }
            } else {
                Matcher m = TRAILING_SEQUEL_NUMERAL_PATTERN.matcher(cleaned);
                if (m.find()) {
                    String candidateBase = m.group(1).trim();
                    int num = Integer.parseInt(m.group(2));
                    if (!candidateBase.isEmpty() && num >= 1 && num <= 20) {
                        base = candidateBase;
                        season = num;
                    }
                }
            }
            String core = TvSeriesScraper.normalizeCoreKey(base);
            if (core.isEmpty()) {
                core = TvSeriesScraper.normalizeCoreKey(cleaned);
            }
            this.core = core;
            this.season = season;
        }
    }

    // Without a year the same display title may identify two remakes. Keep the lookup
    // within the original detail/player model instead of sharing a title-only bucket.
    private static final Map<Cms.Video, Long> UNDATED_WORKS = new WeakHashMap<>();
    private static long undatedWorkSerial;

    private static String workCacheKey(int epoch, String title, Cms.Video work) {
        String key = buildSessionSourceKey(epoch, title) + "|Y";
        int year = TvCuratedHome.extractYearInt(work.year);
        if (year > 0) return key + year;
        synchronized (SESSION_CACHE_LOCK) {
            Long serial = UNDATED_WORKS.get(work);
            if (serial == null) UNDATED_WORKS.put(work, serial = ++undatedWorkSerial);
            return key + "?" + serial;
        }
    }

    static void publishAggregatedSource(MainActivity a, String title, SourceCandidate candidate) {
        publishAggregatedSource(a != null ? a.engineEpoch : 0, title, candidate);
    }

    static void publishAggregatedSource(int engineEpoch, String title, SourceCandidate candidate) {
        publishAggregatedSource(
                engineEpoch,
                title,
                candidate != null ? candidate.effectiveVideo() : null,
                candidate);
    }

    static void publishAggregatedSource(
            int engineEpoch, String title, Cms.Video queryWork, SourceCandidate candidate) {
        if (candidate == null
                || !candidate.hasIdentity()
                || candidate.site == null
                || candidate.site.key == null
                || title == null
                || title.trim().isEmpty()) {
            return;
        }
        if (queryWork == null) return;
        String cacheKey = workCacheKey(engineEpoch, title, queryWork);
        synchronized (SESSION_CACHE_LOCK) {
            List<SourceCandidate> list = SESSION_SOURCE_CACHE.get(cacheKey);
            if (list == null) {
                list = new ArrayList<>();
                SESSION_SOURCE_CACHE.put(cacheKey, list);
            }
            int at = -1, count = 0;
            for (int i = 0; i < list.size(); i++) {
                SourceCandidate old = list.get(i);
                if (!old.site.key.equals(candidate.site.key)) {
                    String alias = candidate.site.siteId();
                    if (!alias.isEmpty() && alias.equals(old.site.siteId())) return;
                    continue;
                }
                count++;
                if (old.key().equals(candidate.key())) at = i;
            }
            if (at >= 0) list.set(at, mergeSameCandidate(list.get(at), candidate));
            else if (count < MAX_MATCHES_PER_SITE) list.add(candidate);
            else {
                // Reserve a slot for a newly confirmed direct user selection.
                int worst = -1;
                for (int i = 0; i < list.size(); i++) {
                    SourceCandidate old = list.get(i);
                    if (old.site.key.equals(candidate.site.key)
                            && (worst < 0 || compareCandidates(old, list.get(worst)) > 0))
                        worst = i;
                }
                if (worst >= 0 && compareCandidates(candidate, list.get(worst)) < 0)
                    list.set(worst, candidate);
            }
            Collections.sort(list, TvDetailHost::compareCandidates);
        }
    }

    static List<SourceCandidate> getCachedAggregatedSources(MainActivity a, Cms.Video target) {
        return getCachedAggregatedSources(a != null ? a.engineEpoch : 0, target);
    }

    static List<SourceCandidate> getCachedAggregatedSources(int epoch, Cms.Video target) {
        if (target == null || target.title == null) return Collections.emptyList();
        String key = workCacheKey(epoch, target.title, target);
        synchronized (SESSION_CACHE_LOCK) {
            List<SourceCandidate> cached = SESSION_SOURCE_CACHE.get(key);
            return cached == null ? Collections.emptyList() : new ArrayList<>(cached);
        }
    }

    static List<SourceCandidate> getCachedAggregatedSources(int epoch, String title) {
        // Title-only diagnostic callers can reuse a single unambiguous edition.
        String prefix = buildSessionSourceKey(epoch, title) + "|Y";
        synchronized (SESSION_CACHE_LOCK) {
            List<SourceCandidate> found = null;
            for (Map.Entry<String, List<SourceCandidate>> e : SESSION_SOURCE_CACHE.entrySet()) {
                if (!e.getKey().startsWith(prefix)) continue;
                if (found != null) return Collections.emptyList();
                found = e.getValue();
            }
            return found == null ? Collections.emptyList() : new ArrayList<>(found);
        }
    }

    private static SourceCandidate mergeSameCandidate(SourceCandidate old, SourceCandidate fresh) {
        SourceCandidate merged =
                new SourceCandidate(
                        fresh.site,
                        fresh.listing != null ? fresh.listing : old.listing,
                        fresh.resolvedDetail != null ? fresh.resolvedDetail : old.resolvedDetail,
                        Math.max(fresh.matchScore, old.matchScore),
                        fresh.latencyMs > 0 ? fresh.latencyMs : old.latencyMs);
        merged.detailLoading = fresh.detailLoading;
        return merged;
    }

    static int compareCandidates(SourceCandidate a, SourceCandidate b) {
        boolean aPending =
                a.effectiveVideo() != null
                        && a.effectiveVideo().hasPendingLinkNotice
                        && !Cms.hasReadyLines(a.effectiveVideo());
        boolean bPending =
                b.effectiveVideo() != null
                        && b.effectiveVideo().hasPendingLinkNotice
                        && !Cms.hasReadyLines(b.effectiveVideo());
        if (aPending != bPending) return aPending ? 1 : -1;
        int score = Integer.compare(b.matchScore, a.matchScore);
        if (score != 0) return score;
        int ready =
                Boolean.compare(
                        Cms.hasReadyLines(b.effectiveVideo()),
                        Cms.hasReadyLines(a.effectiveVideo()));
        if (ready != 0) return ready;
        return Long.compare(
                a.latencyMs > 0 ? a.latencyMs : Long.MAX_VALUE,
                b.latencyMs > 0 ? b.latencyMs : Long.MAX_VALUE);
    }

    static boolean sameEdition(Cms.Video target, Cms.Video candidate) {
        if (target == null || candidate == null) return false;
        int y1 = TvCuratedHome.extractYearInt(target.year),
                y2 = TvCuratedHome.extractYearInt(candidate.year);
        if (y1 > 0 && y2 > 0 && y1 != y2) return false;
        WorkTitle a = new WorkTitle(target.title), b = new WorkTitle(candidate.title);
        if (a.season != b.season && (a.season > 1 || b.season > 1)) return false;
        String[] x = {
            target.doubanId,
            target.tmdbSeriesId,
            target.imdbSeriesId,
            target.tvdbSeriesId,
            target.tvmazeSeriesId
        };
        String[] y = {
            candidate.doubanId,
            candidate.tmdbSeriesId,
            candidate.imdbSeriesId,
            candidate.tvdbSeriesId,
            candidate.tvmazeSeriesId
        };
        boolean sharedId = false;
        for (int i = 0; i < x.length; i++) {
            if (x[i] == null || x[i].isEmpty() || y[i] == null || y[i].isEmpty()) continue;
            if (!x[i].equals(y[i])) return false;
            sharedId = true;
        }
        if (sharedId || (!a.core.isEmpty() && a.core.equals(b.core))) return true;
        return hasAliasKey(target.aliases, b) || hasAliasKey(candidate.aliases, a);
    }

    private static boolean hasAliasKey(List<String> aliases, WorkTitle other) {
        if (other.core.isEmpty()) return false;
        for (String alias : aliases) {
            WorkTitle key = new WorkTitle(alias);
            if (other.core.equals(key.core) && (key.season <= 1 || key.season == other.season))
                return true;
        }
        return false;
    }

    static boolean detailMatchesCandidate(
            SourceCandidate request, Cms.Video detail, Iterable<SourceCandidate> siblings) {
        if (request == null || request.listing == null || detail == null) return false;
        // A provider may convert an opaque path to a canonical ID. A returned ID which
        // identifies another observed row at this site belongs to that row.
        if (detail.id != null && !detail.id.isEmpty() && !detail.id.equals(request.listing.id)) {
            for (SourceCandidate sibling : siblings) {
                if (sibling.site.key.equals(request.site.key)
                        && sibling.listing != null
                        && detail.id.equals(sibling.listing.id)) return false;
            }
        }
        return detailMatchesListing(request.listing, detail);
    }

    static boolean detailMatchesListing(Cms.Video listing, Cms.Video detail) {
        if (listing == null || detail == null) return false;
        if (detail.title == null || detail.title.trim().isEmpty()) {
            if (listing.id == null
                    || listing.id.isEmpty()
                    || (!listing.id.equals(detail.id) && !isGenericPlaceholderVodId(detail.id)))
                return false;
            detail.title = listing.title;
        }
        return sameEdition(listing, detail);
    }

    static List<Cms.Video> rankedSiteMatches(Cms.Site site, Cms.Video target, List<Cms.Video> raw) {
        List<SourceCandidate> top = new ArrayList<>();
        if (raw == null) return Collections.emptyList();
        for (Cms.Video v : raw) {
            if (v == null
                    || v.id == null
                    || v.id.trim().isEmpty()
                    || v.id.startsWith("msearch:")
                    || "folder".equalsIgnoreCase(v.tag)
                    || !sameEdition(target, v)) continue;
            if (ListingRoute.isRedirect(v.action, v.tag, v.id)) continue;
            int score = Math.max(40, TvCuratedHome.scoreSourceMatch(target, v));
            SourceCandidate candidate = new SourceCandidate(site, v, null, score, 0L);
            int duplicate = -1;
            for (int i = 0; i < top.size(); i++)
                if (v.id.equals(top.get(i).listing.id)) duplicate = i;
            if (duplicate >= 0) {
                if (compareCandidates(candidate, top.get(duplicate)) >= 0) continue;
                top.remove(duplicate);
            }
            top.add(candidate);
            Collections.sort(top, TvDetailHost::compareCandidates);
            if (top.size() > MAX_MATCHES_PER_SITE) top.remove(MAX_MATCHES_PER_SITE);
        }
        List<Cms.Video> result = new ArrayList<>();
        for (SourceCandidate c : top) result.add(c.listing);
        return result;
    }

    static void markDetailResolved(MainActivity a, String title, Cms.Site site, Cms.Video detail) {
        if (site == null || detail == null) return;
        String effectiveTitle =
                (title != null && !title.trim().isEmpty())
                        ? title
                        : (detail.title != null ? detail.title : "");
        if (effectiveTitle.trim().isEmpty()) return;
        publishAggregatedSource(
                a, effectiveTitle, new SourceCandidate(site, detail, detail, 1000, 0L));
    }

    static final class PreSearchSession {
        final int sessionSerial;
        final AtomicBoolean cancelled = new AtomicBoolean(false);
        final LinkedHashMap<String, SourceCandidate> byKey = new LinkedHashMap<>();
        final Map<String, String> siteAliases = new LinkedHashMap<>();
        final ConcurrentHashMap<String, Long> latencyBySiteKey = new ConcurrentHashMap<>();
        volatile SearchCoordinator coordinator;
        Cms.Video queryWork;
        int detailPrefetchedCount;
        int completedCount;
        int totalPlanned;
        volatile boolean bindFirstPlayable;
        volatile boolean[] detailBoundFlag;
        volatile Runnable onAutoBindBoundCallback;
        volatile Runnable retryAutoBindRef;
        volatile Set<String> failedBindKeys;
        volatile int inFlightManualSerial = -1;

        PreSearchSession(int sessionSerial) {
            this.sessionSerial = sessionSerial;
        }

        void cancel() {
            cancelled.set(true);
            SearchCoordinator c = coordinator;
            coordinator = null;
            if (c != null) c.close();
        }

        synchronized boolean upsert(SourceCandidate cand) {
            if (cand == null || !cand.hasIdentity() || cand.site == null || cand.site.key == null)
                return false;
            String k = cand.key();
            String alias = cand.site.siteId();
            if (!alias.isEmpty()) {
                String owner = siteAliases.get(alias);
                if (owner != null && !owner.equals(cand.site.key)) return false;
                siteAliases.put(alias, cand.site.key);
            }
            SourceCandidate old = byKey.get(k);
            if (old == null) {
                int count = 0;
                SourceCandidate worst = null;
                for (SourceCandidate existing : byKey.values()) {
                    if (!existing.site.key.equals(cand.site.key)) continue;
                    count++;
                    if (worst == null || compareCandidates(existing, worst) > 0) worst = existing;
                }
                if (count >= MAX_MATCHES_PER_SITE) {
                    if (compareCandidates(cand, worst) >= 0) return false;
                    byKey.remove(worst.key());
                }
            }
            byKey.put(k, old == null ? cand : mergeSameCandidate(old, cand));
            return true;
        }

        synchronized boolean accepts(SourceCandidate request, Cms.Video detail) {
            return detailMatchesCandidate(request, detail, byKey.values());
        }

        synchronized SourceCandidate nextSameSite(SourceCandidate current) {
            if (current == null || failedBindKeys == null) return null;
            for (SourceCandidate c : candidates(current.site.key))
                if (c.site.key.equals(current.site.key)
                        && !c.key().equals(current.key())
                        && !failedBindKeys.contains(c.key())) return c;
            return null;
        }

        synchronized List<SourceCandidate> snapshot(String activeSiteKey) {
            List<SourceCandidate> result = new ArrayList<>();
            Set<String> seen = new HashSet<>();
            List<SourceCandidate> sorted = candidates(activeSiteKey);
            for (SourceCandidate c : sorted) {
                if (failedBindKeys != null && failedBindKeys.contains(c.key())) continue;
                if (seen.add(c.site.key)) result.add(c);
            }
            for (SourceCandidate c : sorted) if (seen.add(c.site.key)) result.add(c);
            return result;
        }

        synchronized List<SourceCandidate> candidates(String activeSiteKey) {
            List<SourceCandidate> out = new ArrayList<>(byKey.values());
            Collections.sort(
                    out,
                    (x, y) -> {
                        boolean xActive =
                                activeSiteKey != null
                                        && !activeSiteKey.isEmpty()
                                        && activeSiteKey.equals(x.site.key);
                        boolean yActive =
                                activeSiteKey != null
                                        && !activeSiteKey.isEmpty()
                                        && activeSiteKey.equals(y.site.key);
                        if (xActive != yActive) return xActive ? -1 : 1;
                        return compareCandidates(x, y);
                    });
            return out;
        }
    }

    static int readyLineIndex(List<Cms.Line> lines, int desired) {
        if (lines == null || lines.isEmpty()) return 0;
        int fallback = Math.max(0, Math.min(lines.size() - 1, desired));
        if (readyLine(lines.get(fallback))) return fallback;
        for (int i = 0; i < lines.size(); i++) if (readyLine(lines.get(i))) return i;
        return fallback; // Keep manually accessible opaque targets when no ready line exists.
    }

    private static boolean readyLine(Cms.Line line) {
        if (line == null || Cms.pendingLine(line)) return false;
        for (Cms.Episode e : line.episodes)
            if (e != null && !Cms.pendingLinkNotice(e.name) && Cms.hasEpisodeTarget(e.url))
                return true;
        return false;
    }

    static int[] initialSelection(
            Cms.Video video,
            WatchHistory.Entry bookmark,
            String preferred,
            EpisodeSelection saved,
            boolean descending) {
        int line = 0, page = 0;
        if (video == null || video.lines == null || video.lines.isEmpty()) {
            return new int[] {0, 0};
        }
        int matchedPref = SourcePreferences.matchPreferredLineIndex(video.lines, preferred);
        line = readyLineIndex(video.lines, matchedPref);
        boolean preferReady = readyLine(video.lines.get(line));
        if (bookmark != null) {
            for (int i = 0; i < video.lines.size(); i++) {
                Cms.Line candidate = video.lines.get(i);
                if (candidate == null
                        || candidate.name == null
                        || !candidate.name.equals(bookmark.line)
                        || (preferReady && !readyLine(candidate))) continue;
                line = i;
                if (candidate.episodes != null) {
                    int foundIdx = -1;
                    int bmEpNum = TvSeriesScraper.extractEpisodeNumber(bookmark.episode);
                    for (int n = 0; n < candidate.episodes.size(); n++) {
                        Cms.Episode ep = candidate.episodes.get(n);
                        if (ep != null && Objects.equals(ep.name, bookmark.episode)) {
                            foundIdx = n;
                            break;
                        }
                    }
                    if (foundIdx < 0 && bmEpNum > 0) {
                        for (int n = 0; n < candidate.episodes.size(); n++) {
                            Cms.Episode ep = candidate.episodes.get(n);
                            if (ep != null
                                    && TvSeriesScraper.extractEpisodeNumber(ep.name) == bmEpNum) {
                                foundIdx = n;
                                break;
                            }
                        }
                    }
                    if (foundIdx >= 0) {
                        page =
                                (descending ? candidate.episodes.size() - 1 - foundIdx : foundIdx)
                                        / 50;
                    }
                }
                break;
            }
        }
        if (saved != null && saved.selected)
            for (int i = 0; i < video.lines.size(); i++) {
                Cms.Line candidate = video.lines.get(i);
                if (candidate != null
                        && candidate.name != null
                        && candidate.name.equals(saved.line)
                        && (!preferReady || readyLine(candidate))) {
                    line = i;
                    int epCount = candidate.episodes == null ? 0 : candidate.episodes.size();
                    page = EpisodeSelection.boundPage(saved.page, epCount);
                    break;
                }
            }
        return new int[] {line, page};
    }

    static String formatHistoryCaption(
            MainActivity a, WatchHistory.Entry bookmark, String episodeFileCaption) {
        if (bookmark == null) return "";
        String progress =
                bookmark.complete()
                        ? "已看完"
                        : PlaybackController.formatTime(bookmark.position)
                                + (bookmark.duration > 0
                                        ? " / " + PlaybackController.formatTime(bookmark.duration)
                                        : "");
        String ep = bookmark.episode == null ? "" : bookmark.episode.trim();
        if (!ep.isEmpty() && episodeFileCaption != null && episodeFileCaption.contains(ep)) {
            return "上次观看进度 · " + progress;
        }
        return "上次观看 · " + a.historyLabel(bookmark);
    }

    static Cms.Episode resolveActiveEpisode(Cms.Line line, WatchHistory.Entry bookmark) {
        if (line == null || line.episodes == null || line.episodes.isEmpty()) return null;
        if (bookmark != null
                && Objects.equals(line.name, bookmark.line)
                && bookmark.episode != null) {
            for (Cms.Episode ep : line.episodes) {
                if (ep != null
                        && !Cms.pendingLinkNotice(ep.name)
                        && Cms.hasEpisodeTarget(ep.url)
                        && bookmark.episode.equals(ep.name)) return ep;
            }
            int bmNum = TvSeriesScraper.extractEpisodeNumber(bookmark.episode);
            if (bmNum > 0) {
                for (Cms.Episode ep : line.episodes) {
                    if (ep != null
                            && !Cms.pendingLinkNotice(ep.name)
                            && Cms.hasEpisodeTarget(ep.url)
                            && TvSeriesScraper.extractEpisodeNumber(ep.name) == bmNum) {
                        return ep;
                    }
                }
            }
        }
        for (Cms.Episode ep : line.episodes)
            if (ep != null && !Cms.pendingLinkNotice(ep.name) && Cms.hasEpisodeTarget(ep.url))
                return ep;
        return line.episodes.get(0);
    }

    static WatchHistory.Entry resolveHistoryFallbackBookmark(
            WatchHistory.Entry matchedBookmark,
            WatchHistory.Entry pendingFallback,
            Cms.Site site,
            Cms.Video video) {
        if (PlaybackController.matchesHistoryFallbackBookmark(matchedBookmark, site, video)) {
            return matchedBookmark;
        }
        if (PlaybackController.matchesHistoryFallbackBookmark(pendingFallback, site, video)) {
            return pendingFallback;
        }
        return null;
    }

    private static WatchHistory.Entry findBookmark(MainActivity a, Cms.Site site, Cms.Video video) {
        if (a == null || site == null || site.key == null || video == null || video.id == null)
            return null;
        WatchHistory.Entry aliasMatch = null;
        for (WatchHistory.Entry entry : a.watchHistory()) {
            if (entry == null || !Objects.equals(video.id, entry.id)) continue;
            if (Objects.equals(site.key, entry.site)) {
                return entry;
            }
            if (aliasMatch == null
                    && TvMultiSourceStore.siteMatchesHistoryKey(a, site, entry.site)) {
                aliasMatch = entry;
            }
        }
        return aliasMatch;
    }

    private static boolean isGenericPlaceholderVodId(String id) {
        if (id == null) return true;
        String trimmed = id.trim();
        return trimmed.isEmpty() || "0".equals(trimmed) || "1".equals(trimmed);
    }

    private static boolean looksLikeNetdiskShareId(String id) {
        if (id == null) return false;
        String lower = id.trim().toLowerCase(Locale.ROOT);
        return lower.startsWith("push://")
                || lower.contains("pan.quark.cn")
                || lower.contains("aliyundrive.com")
                || lower.contains("alipan.com")
                || lower.contains("pan.baidu.com")
                || lower.contains("uc.cn")
                || lower.contains("cloud.189.cn")
                || lower.contains("123pan.com")
                || lower.contains("pan.xunlei.com");
    }

    static void mergeListingFallback(Cms.Video target, Cms.Video fallback) {
        mergeListingFallback(target, fallback, true);
    }

    static void mergeListingFallback(Cms.Video target, Cms.Video fallback, boolean sameSourceItem) {
        if (target == null || fallback == null) return;
        String fallbackId = fallback.id == null ? "" : fallback.id.trim();
        if (sameSourceItem
                && !fallbackId.isEmpty()
                && (isGenericPlaceholderVodId(target.id)
                        || (looksLikeNetdiskShareId(fallbackId)
                                && !looksLikeNetdiskShareId(target.id)))) {
            target.id = fallbackId;
        }
        if (target.title == null || target.title.isEmpty()) target.title = fallback.title;
        if (target.poster == null || target.poster.isEmpty()) target.poster = fallback.poster;
        if (target.year == null || target.year.isEmpty()) target.year = fallback.year;
        if (target.area == null || target.area.isEmpty()) target.area = fallback.area;
        if (target.tag == null || target.tag.isEmpty()) target.tag = fallback.tag;
        if (target.remarks == null || target.remarks.isEmpty()) target.remarks = fallback.remarks;
        if (target.doubanScore == null || target.doubanScore.isEmpty()) {
            target.doubanScore = fallback.doubanScore;
        }
        if (target.description == null || target.description.trim().isEmpty()) {
            target.description = fallback.description;
        }
        if (target.actor == null || target.actor.trim().isEmpty()) target.actor = fallback.actor;
        if (target.director == null || target.director.trim().isEmpty()) {
            target.director = fallback.director;
        }
        if (target.lines != null) {
            for (Iterator<Cms.Line> it = target.lines.iterator(); it.hasNext(); ) {
                Cms.Line line = it.next();
                if (line == null || line.episodes == null || line.episodes.isEmpty()) it.remove();
            }
        }
    }

    static boolean hasPlayableLines(Cms.Video video) {
        return Cms.hasPlayableLines(video);
    }

    static String buildEpisodesButtonLabel(Cms.Video video, int lineIdx) {
        if (video == null || video.lines == null || video.lines.isEmpty()) return "☰ 选集";
        Cms.Line line = video.lines.get(Math.max(0, Math.min(lineIdx, video.lines.size() - 1)));
        int epCount = line == null || line.episodes == null ? 0 : line.episodes.size();
        int lineCount = video.lines.size();
        if (epCount <= 1 && lineCount > 1) return "☰ 选线路 (" + lineCount + ")";
        if (epCount > 1 && lineCount > 1) return "☰ 选集与线路 · " + epCount + " 集";
        if (epCount > 1) return "☰ 选集 · " + epCount + " 集";
        return "☰ 线路与片源";
    }

    static void showEpisodesDialog(
            MainActivity a,
            Cms.Site site,
            Cms.Video video,
            int initialLine,
            int initialPage,
            Runnable onDismiss) {
        if (a == null || video == null || video.lines == null || video.lines.isEmpty()) {
            if (a != null) a.toast("该来源没有可播放线路");
            return;
        }
        int safeLine = Math.max(0, Math.min(initialLine, video.lines.size() - 1));
        Cms.Line targetLine = video.lines.get(safeLine);
        int epCount =
                targetLine == null || targetLine.episodes == null ? 0 : targetLine.episodes.size();
        int safePage = EpisodeSelection.boundPage(initialPage, epCount);

        TvEpisodePickerView picker = new TvEpisodePickerView(a);
        LinearLayout host = picker.grid;
        host.setTag("detail-episodes");
        host.setClipChildren(false);
        host.setClipToPadding(false);
        host.setPadding(0, a.dp(2), 0, a.dp(6));
        if (epCount > 16) {
            host.setMinimumHeight(Math.max(a.dp(280), a.windowHeight() - a.dp(220)));
        }

        boolean playingLine =
                a.playbackControls != null
                        && a.playbackControls.video == video
                        && targetLine != null
                        && targetLine == a.activeLine;
        int playingIndex = playingLine ? a.playbackControls.episodeIndex() : -1;
        String savedEpisodeTag =
                playingIndex >= 0
                        ? "episode:" + targetLine.name + ":" + playingIndex
                        : a.current != null
                                        && targetLine != null
                                        && targetLine.name != null
                                        && targetLine.name.equals(a.current.episodeFocusLine)
                                ? "episode:" + targetLine.name + ":" + a.current.episodeFocus
                                : null;
        AppDialog dialog =
                new AppDialog.Builder(a)
                        .setTitle("选线路与选集")
                        .setWide(true)
                        .setDisableContentScroll(true)
                        .setView(picker)
                        .setNegativeButton("关闭", null)
                        .create();
        dialog.setOnDismissListener(
                d -> {
                    if (onDismiss != null) onDismiss.run();
                });
        dialog.show();
        picker.whenGridMeasured(
                () -> {
                    DetailScreen.renderEpisodes(
                            a, site, video, safeLine, safePage, host, savedEpisodeTag);
                    View firstEp =
                            savedEpisodeTag == null ? null : host.findViewWithTag(savedEpisodeTag);
                    if (firstEp == null) firstEp = picker.firstEpisodeButton(host);
                    if (firstEp == null) firstEp = host.findViewWithTag("detail-line:" + safeLine);
                    if (firstEp != null) firstEp.requestFocus();
                });
    }

    private static void showEpisodesPopup(
            MainActivity a,
            Cms.Site site,
            Cms.Video video,
            WatchHistory.Entry bookmark,
            MainActivity.Screen screen,
            TvV17DetailScreen ui) {
        if (!hasPlayableLines(video)) {
            a.toast("该来源没有可播放线路");
            return;
        }
        int[] selection =
                initialSelection(
                        video,
                        bookmark,
                        a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                        screen.selection,
                        a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false));
        showEpisodesDialog(
                a,
                site,
                video,
                selection[0],
                selection[1],
                () -> {
                    if (!hasPlayableLines(video)) return;
                    int[] updated =
                            initialSelection(
                                    video,
                                    bookmark,
                                    a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                                    screen.selection,
                                    a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false));
                    Cms.Line activeLine = video.lines.get(updated[0]);
                    Cms.Episode activeEp = resolveActiveEpisode(activeLine, bookmark);
                    ui.updateEpisodeCaption(
                            TvV17DetailScreen.formatEpisodeFileCaption(activeLine, activeEp),
                            buildEpisodesButtonLabel(video, updated[0]));
                });
    }

    private static void bindSeasonPopupDiscovery(
            MainActivity a, Cms.Site site, Cms.Video video, TvV17DetailScreen ui) {
        if (a == null || site == null || video == null || ui == null) return;
        ui.setSeasonsAction(null, null);
        DetailScreen.discoverTvRelatedSeasons(
                a,
                site,
                video,
                ui.view,
                seasons -> {
                    ui.setDetectedSeasonCount(seasons.count());
                    ui.setSeasonsAction(
                            "☰ 选季 · 共 " + seasons.count() + " 季",
                            () -> DetailScreen.showTvSeasonsPopup(a, site, video, seasons, false));
                });
    }

    private static void openScrapeAndSkipDialog(
            MainActivity a,
            Valid valid,
            Cms.Site[] activeSite,
            Cms.Video[] activeVideo,
            WatchHistory.Entry[] activeBookmark,
            MainActivity.Screen screen,
            TvV17DetailScreen ui) {
        if (!valid.get() || TvCuratedHome.isCuratedSite(activeSite[0])) {
            a.toast("正在匹配可播放片源，稍后即可设置");
            return;
        }
        final Cms.Site s = activeSite[0];
        final Cms.Video v = activeVideo[0];
        int introSec = PlaybackControls.getVideoIntro(a, s, v);
        int outroSec = PlaybackControls.getVideoOutro(a, s, v);
        String[] items = {
            "✨ 剧集刮削与集数校正",
            "⏭ 设置跳过片头" + (introSec > 0 ? "（当前 " + introSec + " 秒）" : "（未设置）"),
            "⏮ 设置跳过片尾" + (outroSec > 0 ? "（当前 " + outroSec + " 秒）" : "（未设置）")
        };
        new AppDialog.Builder(a)
                .setTitle("片头片尾与剧集刮削")
                .setItems(
                        items,
                        (d, which) -> {
                            if (!valid.get()) return;
                            if (which == 0) {
                                int[] sel =
                                        hasPlayableLines(v)
                                                ? initialSelection(
                                                        v,
                                                        activeBookmark[0],
                                                        a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                                                        screen.selection,
                                                        a.prefs.getBoolean(
                                                                Prefs.EPISODES_DESCENDING, false))
                                                : new int[] {0, 0};
                                Cms.Line curLine = hasPlayableLines(v) ? v.lines.get(sel[0]) : null;
                                TvSeriesScrapeDialog.show(
                                        a,
                                        s,
                                        v,
                                        curLine,
                                        () -> {
                                            if (!valid.get()) return;
                                            SeriesScrapeStore.OverrideRecord ov =
                                                    SeriesScrapeStore.load(
                                                            a,
                                                            s != null ? s.key : "",
                                                            v.id,
                                                            v.title);
                                            if (ov != null) {
                                                TvSeriesScrapeDialog.applyOverrideToVideo(v, ov);
                                            }
                                            Cms.Line updatedLine =
                                                    hasPlayableLines(v)
                                                            ? v.lines.get(sel[0])
                                                            : null;
                                            Cms.Episode updatedEp =
                                                    resolveActiveEpisode(
                                                            updatedLine, activeBookmark[0]);
                                            String fc =
                                                    TvV17DetailScreen.formatEpisodeFileCaption(
                                                            updatedLine, updatedEp);
                                            ui.bindResolvedVideo(
                                                    s,
                                                    v,
                                                    activeBookmark[0],
                                                    Favorites.contains(
                                                            a.prefs.getString(
                                                                    Prefs.FAVORITES, "[]"),
                                                            s != null ? s.key : "",
                                                            v.id),
                                                    activeBookmark[0] == null ? "► 开始播放" : "► 继续播放",
                                                    buildEpisodesButtonLabel(v, sel[0]),
                                                    fc,
                                                    formatHistoryCaption(a, activeBookmark[0], fc));
                                            ui.refreshArtworkAfterScrapeUpdate(ov);
                                        });
                            } else if (which == 1) {
                                PlaybackControls.showSkipAdjuster(a, s, v, true, 0, 0, null);
                            } else if (which == 2) {
                                PlaybackControls.showSkipAdjuster(a, s, v, false, 0, 0, null);
                            }
                        })
                .setNegativeButton("关闭", null)
                .show();
    }

    private static String resolveCurrentWarehouseLabel(MainActivity a) {
        if (a != null && a.multiSourceStore != null && a.configStore != null && !a.privateMode) {
            try {
                return a.multiSourceStore.resolveActiveWarehouseLabel(
                        new ConfigLibrary(a.configStore.directory), a.config);
            } catch (Throwable ignored) {
            }
        }
        return a != null && a.multiSourceStore != null
                ? a.multiSourceStore.resolveActiveWarehouseLabel(null, a.config)
                : "默认片库";
    }

    private static void switchToSourceCandidateInPlace(
            MainActivity a,
            TvV17DetailScreen ui,
            MainActivity.Screen screen,
            Valid valid,
            PreSearchSession session,
            SourceCandidate cand,
            Cms.Site[] activeSite,
            Cms.Video[] activeVideo,
            WatchHistory.Entry[] activeBookmark,
            int[] activeSourceRequestSerial,
            String sessionQuery,
            boolean manualSelection,
            Runnable onBoundCallback,
            Runnable onFailedCallback) {
        if (a == null || ui == null || !valid.get() || cand == null || cand.site == null) {
            if (onFailedCallback != null) onFailedCallback.run();
            return;
        }
        final int expectedSerial = ++activeSourceRequestSerial[0];
        if (Objects.equals(cand.site.key, activeSite[0].key)
                && Cms.hasReadyLines(activeVideo[0])
                && cand.listing != null
                && Objects.equals(cand.listing.id, activeVideo[0].id)) {
            if (onBoundCallback != null) onBoundCallback.run();
            return;
        }
        final Cms.Video prevVideo = activeVideo[0];
        final Cms.Site prevSite = activeSite[0];
        final Cms.Line prevLine =
                hasPlayableLines(prevVideo)
                        ? prevVideo.lines.get(
                                Math.max(
                                        0,
                                        Math.min(
                                                ui.getActiveInlineLineIndex(),
                                                prevVideo.lines.size() - 1)))
                        : null;
        final Cms.Episode prevEp = resolveActiveEpisode(prevLine, activeBookmark[0]);
        final SeriesScrapeStore.OverrideRecord prevOv =
                prevSite != null && prevVideo != null
                        ? SeriesScrapeStore.load(a, prevSite.key, prevVideo.id, prevVideo.title)
                        : null;

        MainActivity.Done<Cms.Video> applyTarget =
                loaded -> {
                    cand.detailLoading = false;
                    if (!valid.get()
                            || session.cancelled.get()
                            || activeSourceRequestSerial[0] != expectedSerial) {
                        return;
                    }
                    if (loaded != null) {
                        if (!session.accepts(cand, loaded) || !sameEdition(prevVideo, loaded)) {
                            if (onFailedCallback != null) onFailedCallback.run();
                            return;
                        }
                        mergeListingFallback(loaded, cand.listing);
                        mergeListingFallback(loaded, prevVideo, false);
                    }
                    if (loaded != null
                            && loaded.hasPendingLinkNotice
                            && !Cms.hasReadyLines(loaded)) {
                        if (manualSelection && session.nextSameSite(cand) == null) {
                            a.open(
                                    new MainActivity.Screen(
                                            () -> a.detail(cand.site, cand.listing, loaded)),
                                    true);
                        } else if (onFailedCallback != null) {
                            onFailedCallback.run();
                        }
                        return;
                    }
                    if (!hasPlayableLines(loaded)) {
                        if (manualSelection && session.nextSameSite(cand) == null)
                            a.toast("「" + cand.site.name + "」暂无可播放线路");
                        ui.updateSourceCandidates(session.snapshot(activeSite[0].key));
                        if (onFailedCallback != null) onFailedCallback.run();
                        return;
                    }
                    SeriesScrapeStore.OverrideRecord targetOv =
                            SeriesScrapeStore.load(a, cand.site.key, loaded.id, loaded.title);
                    if (targetOv != null) {
                        TvSeriesScrapeDialog.applyOverrideToVideo(loaded, targetOv);
                    }
                    cand.resolvedDetail = loaded;
                    SourceCandidate selected =
                            new SourceCandidate(
                                    cand.site, cand.listing, loaded, 1000, cand.latencyMs);
                    session.upsert(selected);
                    if (session.failedBindKeys != null) session.failedBindKeys.remove(cand.key());
                    publishAggregatedSource(a.engineEpoch, loaded.title, loaded, selected);
                    publishAggregatedSource(
                            a.engineEpoch, sessionQuery, session.queryWork, selected);
                    List<SourceCandidate> snapForCache = session.candidates(cand.site.key);
                    String loadedKey = buildSessionSourceKey(a, loaded.title);
                    String queryKey = buildSessionSourceKey(a, sessionQuery);
                    if (loaded.title != null
                            && !loaded.title.trim().isEmpty()
                            && !loadedKey.equals(queryKey)) {
                        for (SourceCandidate sc : snapForCache) {
                            publishAggregatedSource(a.engineEpoch, loaded.title, loaded, sc);
                        }
                    }

                    activeSite[0] = cand.site;
                    activeVideo[0] = loaded;
                    WatchHistory.Entry bm = findBookmark(a, cand.site, loaded);
                    activeBookmark[0] = bm;

                    // Align line + episode cleanly with the previously selected line/episode
                    String prefLine = a.prefs.getString(Prefs.PREFERRED_LINE, "");
                    int targetLineIdx =
                            readyLineIndex(
                                    loaded.lines,
                                    SourcePreferences.matchPreferredLineIndex(
                                            loaded.lines, prefLine));
                    boolean descending = a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false);
                    if (bm != null) {
                        int[] bmSel = initialSelection(loaded, bm, prefLine, null, descending);
                        targetLineIdx = bmSel[0];
                        Cms.Line bmLine = loaded.lines.get(targetLineIdx);
                        int epCnt =
                                bmLine != null && bmLine.episodes != null
                                        ? bmLine.episodes.size()
                                        : 0;
                        screen.selection.select(bmLine != null ? bmLine.name : "", bmSel[1], epCnt);
                    } else if (prevEp != null) {
                        Cms.Line targetLine = loaded.lines.get(targetLineIdx);
                        Cms.Episode matchedEp =
                                TvSeriesScraper.findMatchingEpisodeAcrossSources(
                                        loaded.title,
                                        targetLine,
                                        targetOv,
                                        prevLine,
                                        prevEp,
                                        prevOv);
                        int epIdx =
                                matchedEp != null
                                                && targetLine != null
                                                && targetLine.episodes != null
                                        ? Math.max(0, targetLine.episodes.indexOf(matchedEp))
                                        : 0;
                        int epCount =
                                targetLine != null && targetLine.episodes != null
                                        ? targetLine.episodes.size()
                                        : 0;
                        int page = EpisodeSelection.pageFor(epIdx, epCount, descending);
                        screen.selection.select(
                                targetLine != null ? targetLine.name : "", page, epCount);
                    }

                    int[] sel =
                            initialSelection(loaded, bm, prefLine, screen.selection, descending);
                    Cms.Line activeLine = loaded.lines.get(sel[0]);
                    Cms.Episode activeEp = resolveActiveEpisode(activeLine, bm);
                    String fileCap =
                            TvV17DetailScreen.formatEpisodeFileCaption(activeLine, activeEp);
                    String histCap = formatHistoryCaption(a, bm, fileCap);

                    ui.setLoadingStatus("");
                    ui.setPreSearchStatus("当前片源：" + cand.site.name);
                    ui.updateSourceCandidates(snapForCache);
                    ui.bindResolvedVideo(
                            cand.site,
                            loaded,
                            bm,
                            Favorites.contains(
                                    a.prefs.getString(Prefs.FAVORITES, "[]"),
                                    cand.site.key,
                                    loaded.id),
                            bm == null ? "► 开始播放" : "► 继续播放",
                            buildEpisodesButtonLabel(loaded, sel[0]),
                            fileCap,
                            histCap);
                    bindSeasonPopupDiscovery(a, cand.site, loaded, ui);
                    if (onBoundCallback != null) onBoundCallback.run();
                };

        Cms.Video cached = cand.effectiveVideo();
        if (Cms.hasReadyLines(cached)) {
            try {
                applyTarget.accept(cached);
            } catch (Throwable err) {
                cand.detailLoading = false;
                AppLog.w("TvDetailHost", "applyTarget cached source failed", err);
                if (onFailedCallback != null) onFailedCallback.run();
            }
        } else if (cand.listing == null
                || cand.listing.id == null
                || cand.listing.id.trim().isEmpty()) {
            a.toast("「" + cand.site.name + "」缺少详情标识");
            ui.updateSourceCandidates(session.snapshot(activeSite[0].key));
            if (onFailedCallback != null) onFailedCallback.run();
        } else {
            cand.detailLoading = true;
            ui.setLoadingStatus("正在切换至「" + cand.site.name + "」…");
            ui.updateSourceCandidates(session.snapshot(activeSite[0].key));
            a.loadDetail(
                    cand.site,
                    cand.listing.id,
                    applyTarget,
                    err -> {
                        cand.detailLoading = false;
                        if (!valid.get()
                                || session.cancelled.get()
                                || activeSourceRequestSerial[0] != expectedSerial) {
                            return;
                        }
                        ui.setLoadingStatus("");
                        ui.updateSourceCandidates(session.snapshot(activeSite[0].key));
                        if (manualSelection && session.nextSameSite(cand) == null)
                            a.toast("「" + cand.site.name + "」加载失败：" + a.message(err));
                        if (onFailedCallback != null) onFailedCallback.run();
                    });
        }
    }

    private static void startConcurrentPreSearch(
            final MainActivity a,
            final TvV17DetailScreen ui,
            final Valid valid,
            final TvSearchContext context,
            final Cms.Video targetVideo,
            final String query,
            final PreSearchSession session,
            final Cms.Site[] activeSite,
            final Cms.Video[] activeVideo,
            final WatchHistory.Entry[] activeBookmark,
            final MainActivity.Screen screen,
            final boolean bindFirstPlayable,
            final boolean[] detailBoundFlag,
            final int[] activeSourceRequestSerial,
            final Runnable onBoundCallback) {
        if (a == null
                || ui == null
                || targetVideo == null
                || query == null
                || query.trim().isEmpty()) {
            return;
        }
        session.queryWork = targetVideo;
        final int cacheEpoch = a.engineEpoch;
        List<Cms.Site> allSources = collectUserSearchableSites(a);
        String activeKey =
                activeSite[0] != null && !TvCuratedHome.isCuratedSite(activeSite[0])
                        ? activeSite[0].key
                        : "";
        String excludeKey = bindFirstPlayable ? "" : activeKey;
        String primaryKey =
                !activeKey.isEmpty() ? activeKey : a.prefs.getString(Prefs.SELECTED_SITE, "");
        if (bindFirstPlayable) allSources = cardSearchSites(a, allSources, primaryKey);
        final List<Cms.Site> orderedSites =
                selectPreSearchSources(
                        allSources, primaryKey, excludeKey,
                        bindFirstPlayable ? allSources.size() : INLINE_PRE_SEARCH_MAX_SOURCES);
        final int firstBatchSize = Math.min(INLINE_PRE_SEARCH_MAX_SOURCES, orderedSites.size());
        final List<Cms.Site> targetSites = orderedSites.subList(0, firstBatchSize);
        final List<Cms.Site> remainingSites = orderedSites.subList(firstBatchSize, orderedSites.size());
        if (targetSites.isEmpty()) {
            List<SourceCandidate> cur = session.snapshot(activeKey);
            ui.setPreSearchStatus(cur.isEmpty() ? "当前仓库暂无可搜索片源" : ("已聚合 " + cur.size() + " 个可播片源"));
            if (bindFirstPlayable && !detailBoundFlag[0] && cur.isEmpty()) {
                ui.play.setEnabled(false);
                ui.play.setText("暂未匹配片源");
                ui.setLoadingStatus("当前仓库暂无可搜索片源，可切换其他仓库");
            }
            return;
        }

        final int[] inFlightAutoBindSerial = {-1};
        final Set<String> failedBindKeys = new HashSet<>();
        final Runnable[] tryAutoBindNextRef = new Runnable[1];
        final Runnable[] expandSearch = new Runnable[1];
        final boolean[] expanded = {false};
        final Runnable onBound = () -> {
            if (expanded[0] && session.coordinator != null) {
                session.coordinator.close();
                int count = session.snapshot(activeSite[0].key).size();
                ui.setPreSearchStatus(count == 0 ? "" : ("已聚合 " + count + " 个同名片源"));
            }
            if (onBoundCallback != null) onBoundCallback.run();
        };
        tryAutoBindNextRef[0] =
                () -> {
                    if (inFlightAutoBindSerial[0] >= 0
                            && activeSourceRequestSerial[0] != inFlightAutoBindSerial[0]) {
                        inFlightAutoBindSerial[0] = -1;
                    }
                    if (session.inFlightManualSerial >= 0
                            && activeSourceRequestSerial[0] != session.inFlightManualSerial) {
                        session.inFlightManualSerial = -1;
                    }
                    boolean autoBindInFlight =
                            inFlightAutoBindSerial[0] >= 0
                                    && activeSourceRequestSerial[0] == inFlightAutoBindSerial[0];
                    boolean manualBindInFlight =
                            session.inFlightManualSerial >= 0
                                    && activeSourceRequestSerial[0] == session.inFlightManualSerial;
                    if (!bindFirstPlayable
                            || detailBoundFlag[0]
                            || autoBindInFlight
                            || manualBindInFlight
                            || !valid.get()
                            || session.cancelled.get()
                            || !TvCuratedHome.isCuratedSite(activeSite[0])) {
                        return;
                    }
                    List<SourceCandidate> snap = session.candidates(activeSite[0].key);
                    SourceCandidate nextCand = null;
                    for (SourceCandidate c : snap) {
                        if (c == null || c.site == null || c.site.key == null) continue;
                        if (failedBindKeys.contains(c.key())) continue;
                        if (Cms.hasReadyLines(c.effectiveVideo())) {
                            nextCand = c;
                            break;
                        }
                        if (nextCand == null) nextCand = c;
                    }
                    if (nextCand != null) {
                        final SourceCandidate chosenCand = nextCand;
                        final int expectedAttemptSerial = activeSourceRequestSerial[0] + 1;
                        inFlightAutoBindSerial[0] = expectedAttemptSerial;
                        switchToSourceCandidateInPlace(
                                a,
                                ui,
                                screen,
                                valid,
                                session,
                                chosenCand,
                                activeSite,
                                activeVideo,
                                activeBookmark,
                                activeSourceRequestSerial,
                                query,
                                false,
                                () -> {
                                    if (inFlightAutoBindSerial[0] == expectedAttemptSerial) {
                                        inFlightAutoBindSerial[0] = -1;
                                    }
                                    detailBoundFlag[0] = true;
                                    onBound.run();
                                },
                                () -> {
                                    if (inFlightAutoBindSerial[0] == expectedAttemptSerial) {
                                        inFlightAutoBindSerial[0] = -1;
                                    }
                                    if (chosenCand.site != null && chosenCand.site.key != null) {
                                        failedBindKeys.add(chosenCand.key());
                                    }
                                    if (!valid.get()
                                            || session.cancelled.get()
                                            || activeSourceRequestSerial[0]
                                                    != expectedAttemptSerial) {
                                        return;
                                    }
                                    tryAutoBindNextRef[0].run();
                                });
                    } else if (session.completedCount >= session.totalPlanned
                            && !detailBoundFlag[0]) {
                        if (!expanded[0] && !remainingSites.isEmpty()) {
                            expandSearch[0].run();
                            return;
                        }
                        ui.play.setEnabled(false);
                        ui.play.setText("暂未匹配片源");
                        ui.setLoadingStatus(
                                snap.isEmpty() ? ("已添加的片源中暂未找到《" + query + "》") : "已匹配片源均暂无可用播放线路");
                    }
                };
        session.bindFirstPlayable = bindFirstPlayable;
        session.detailBoundFlag = detailBoundFlag;
        session.onAutoBindBoundCallback = onBound;
        session.failedBindKeys = failedBindKeys;
        session.retryAutoBindRef = tryAutoBindNextRef[0];

        session.totalPlanned = targetSites.size();
        ui.setPreSearchStatus("正在并发匹配 " + targetSites.size() + " 个片源…");
        SearchCoordinator.configureThreads(
                Math.max(
                        4,
                        Math.min(
                                6,
                                a.prefs.getInt(
                                        Prefs.SEARCH_THREADS, INLINE_PRE_SEARCH_CONCURRENCY))));
        final SearchCoordinator.Runner search = (site, q) -> {
            long t0 = System.nanoTime();
            List<Cms.Video> res = bindFirstPlayable
                    ? searchCardMatches(a, context, site, targetVideo, q)
                    : rankedSiteMatches(site, targetVideo,
                            TvNativeCheckClient.fetchPage(a, context, site, q, 1).videos);
            long elapsedMs =
                    Math.max(
                            1L,
                            TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - t0));
            if (site != null && site.key != null) {
                session.latencyBySiteKey.put(site.key, elapsedMs);
            }
            return res;
        };
        final SearchCoordinator.Listener onSource = (site, videos, outcome) ->
            a.ui.post(
                    () -> {
                        if (!valid.get()
                                || session.cancelled.get()
                                || !context.matches(
                                        a.config, a.privateMode, a.engineEpoch))
                            return;
                        if (expanded[0] && detailBoundFlag[0]) return;
                        session.completedCount++;
                        if (videos != null && !videos.isEmpty()) {
                            Long measured =
                                    session.latencyBySiteKey.get(site.key);
                            long latencyMs = measured == null ? 0L : measured;
                            SourceCandidate candObj = null;
                            for (Cms.Video match : videos) {
                                SourceCandidate candidate =
                                        new SourceCandidate(
                                                site,
                                                match,
                                                Cms.hasReadyLines(match)
                                                        ? match
                                                        : null,
                                                Math.max(
                                                        40,
                                                        TvCuratedHome
                                                                .scoreSourceMatch(
                                                                        targetVideo,
                                                                        match)),
                                                latencyMs);
                                if (session.upsert(candidate)) {
                                    publishAggregatedSource(
                                            cacheEpoch,
                                            query,
                                            targetVideo,
                                            candidate);
                                    if (candObj == null) candObj = candidate;
                                }
                            }
                            if (candObj != null) {
                                ui.updateSourceCandidates(
                                        session.snapshot(activeSite[0].key));
                                boolean autoBindInFlight =
                                        inFlightAutoBindSerial[0] >= 0
                                                && activeSourceRequestSerial[0]
                                                        == inFlightAutoBindSerial[
                                                                0];
                                boolean manualBindInFlight =
                                        session.inFlightManualSerial >= 0
                                                && activeSourceRequestSerial[0]
                                                        == session.inFlightManualSerial;
                                if (bindFirstPlayable
                                        && !detailBoundFlag[0]
                                        && !autoBindInFlight
                                        && !manualBindInFlight
                                        && TvCuratedHome.isCuratedSite(
                                                activeSite[0])
                                        && (site == null
                                                || site.key == null
                                                || !failedBindKeys.contains(
                                                        candObj.key()))) {
                                    tryAutoBindNextRef[0].run();
                                } else if (!Cms.hasReadyLines(
                                                candObj.effectiveVideo())
                                        && session.detailPrefetchedCount
                                                < INLINE_DETAIL_PREFETCH_CAP) {
                                    session.detailPrefetchedCount++;
                                    prefetchCandidateDetail(
                                            a,
                                            ui,
                                            valid,
                                            context,
                                            cacheEpoch,
                                            query,
                                            session,
                                            candObj,
                                            activeSite);
                                }
                            }
                        }
                        if (session.completedCount >= session.totalPlanned) {
                            List<SourceCandidate> snap =
                                    session.snapshot(activeSite[0].key);
                            ui.setPreSearchStatus(
                                    snap.isEmpty() && !detailBoundFlag[0]
                                            && bindFirstPlayable && !expanded[0]
                                            && !remainingSites.isEmpty()
                                            ? "正在继续匹配其他片源…"
                                            : snap.isEmpty()
                                            ? "当前仓库暂未匹配到同名片源"
                                            : ("已聚合 "
                                                    + snap.size()
                                                    + " 个同名片源"));
                            boolean autoBindInFlightOnDone =
                                    inFlightAutoBindSerial[0] >= 0
                                            && activeSourceRequestSerial[0]
                                                    == inFlightAutoBindSerial[
                                                            0];
                            boolean manualBindInFlightOnDone =
                                    session.inFlightManualSerial >= 0
                                            && activeSourceRequestSerial[0]
                                                    == session.inFlightManualSerial;
                            if (bindFirstPlayable
                                    && !detailBoundFlag[0]
                                    && !autoBindInFlightOnDone
                                    && !manualBindInFlightOnDone) {
                                tryAutoBindNextRef[0].run();
                            }
                        }
                    });
        expandSearch[0] = () -> {
            expanded[0] = true;
            session.coordinator.close();
            session.totalPlanned = orderedSites.size();
            ui.setLoadingStatus("正在继续匹配其余已启用片源…");
            ui.setPreSearchStatus("正在匹配其余 " + remainingSites.size() + " 个片源…");
            long requestMs = cardSearchRequestMs(a, remainingSites.size());
            session.coordinator = new SearchCoordinator(
                    search, onSource, requestMs,
                    SearchCoordinator.computeSessionTimeoutMs(
                            remainingSites.size(), requestMs, INLINE_PRE_SEARCH_CONCURRENCY),
                    8, INLINE_PRE_SEARCH_CONCURRENCY);
            session.coordinator.start(remainingSites, query);
        };
        long firstRequestMs = bindFirstPlayable
                ? cardSearchRequestMs(a, targetSites.size()) : INLINE_PRE_SEARCH_SITE_TIMEOUT_MS;
        long firstSessionMs = bindFirstPlayable
                ? ((targetSites.size() + 3L) / 4L) * firstRequestMs + 2_000L
                : INLINE_PRE_SEARCH_SESSION_TIMEOUT_MS;
        final SearchCoordinator coordinator = new SearchCoordinator(
                search, onSource, firstRequestMs, firstSessionMs, 8, INLINE_PRE_SEARCH_CONCURRENCY);
        session.coordinator = coordinator;
        coordinator.start(targetSites, query);
    }

    private static void prefetchCandidateDetail(
            final MainActivity a,
            final TvV17DetailScreen ui,
            final Valid valid,
            final TvSearchContext context,
            final int cacheEpoch,
            final String title,
            final PreSearchSession session,
            final SourceCandidate cand,
            final Cms.Site[] activeSite) {
        if (a == null || cand == null || cand.site == null || cand.listing == null) return;
        if (session.cancelled.get()
                || !valid.get()
                || !context.matches(a.config, a.privateMode, a.engineEpoch)) return;
        a.loadDetail(
                cand.site,
                cand.listing.id,
                detail -> {
                    if (session.cancelled.get()
                            || !valid.get()
                            || !context.matches(a.config, a.privateMode, a.engineEpoch)
                            || !Cms.hasReadyLines(detail)
                            || !session.accepts(cand, detail)
                            || !sameEdition(session.queryWork, detail)) return;
                    mergeListingFallback(detail, cand.listing);
                    SourceCandidate resolved = cand.withResolvedDetail(detail, 0L);
                    session.upsert(resolved);
                    publishAggregatedSource(cacheEpoch, title, session.queryWork, resolved);
                    ui.updateSourceCandidates(session.snapshot(activeSite[0].key));
                },
                ignored -> {});
    }

    private static void showWarehouseSwitcher(
            final MainActivity a,
            final TvV17DetailScreen ui,
            final MainActivity.Screen screen,
            final TvSearchContext[] contextRef,
            final Valid valid,
            final PreSearchSession[] sessionRef,
            final int[] sessionSerialRef,
            final int[] activeSourceRequestSerial,
            final Cms.Site[] activeSite,
            final Cms.Video[] activeVideo,
            final WatchHistory.Entry[] activeBookmark,
            final String query) {
        if (a == null || !valid.get()) return;
        if (a.multiSourceStore == null || a.configStore == null) {
            a.toast("当前模式不支持切换仓库");
            return;
        }
        a.worker.execute(
                () -> {
                    final ConfigLibrary lib = new ConfigLibrary(a.configStore.directory);
                    final List<TvMultiSourceStore.WarehouseOption> options =
                            a.multiSourceStore.listSwitchableWarehouses(lib, a.config);
                    a.ui.post(
                            () -> {
                                if (!valid.get()) return;
                                if (options.isEmpty()) {
                                    a.toast("当前没有可切换的多仓订阅或子仓库");
                                    return;
                                }
                                String[] labels = new String[options.size()];
                                for (int i = 0; i < options.size(); i++) {
                                    TvMultiSourceStore.WarehouseOption opt = options.get(i);
                                    String prefix = opt.current ? "● " : "";
                                    String kindTag =
                                            opt.kind
                                                            == TvMultiSourceStore.WarehouseOption
                                                                    .KIND_DEPOT
                                                    ? " [子仓库]"
                                                    : (opt.enabled ? " [已启用]" : " [点击切换]");
                                    labels[i] = prefix + opt.displayLabel() + kindTag;
                                }
                                new AppDialog.Builder(a)
                                        .wrapChoices()
                                        .setTitle("切换片源仓库 / 订阅")
                                        .setItems(
                                                labels,
                                                (dialog, which) -> {
                                                    if (which < 0 || which >= options.size())
                                                        return;
                                                    final TvMultiSourceStore.WarehouseOption
                                                            picked = options.get(which);
                                                    switchWarehouseInPlace(
                                                            a,
                                                            ui,
                                                            screen,
                                                            contextRef,
                                                            valid,
                                                            sessionRef,
                                                            sessionSerialRef,
                                                            activeSourceRequestSerial,
                                                            activeSite,
                                                            activeVideo,
                                                            activeBookmark,
                                                            query,
                                                            picked);
                                                })
                                        .setNegativeButton("取消", null)
                                        .show();
                            });
                });
    }

    private static void switchWarehouseInPlace(
            final MainActivity a,
            final TvV17DetailScreen ui,
            final MainActivity.Screen screen,
            final TvSearchContext[] contextRef,
            final Valid valid,
            final PreSearchSession[] sessionRef,
            final int[] sessionSerialRef,
            final int[] activeSourceRequestSerial,
            final Cms.Site[] activeSite,
            final Cms.Video[] activeVideo,
            final WatchHistory.Entry[] activeBookmark,
            final String query,
            final TvMultiSourceStore.WarehouseOption picked) {
        if (a == null || picked == null || !valid.get()) return;
        final int nextSerial = ++sessionSerialRef[0];

        ui.setPreSearchStatus("正在切换至「" + picked.displayLabel() + "」并搜索《" + query + "》…");

        a.worker.execute(
                () -> {
                    try {
                        ConfigLibrary lib = new ConfigLibrary(a.configStore.directory);
                        if (!a.privateMode && !a.multiSourceStore.readState().initialized) {
                            a.multiSourceStore.ensureMigrated(
                                    lib,
                                    a.config != null ? a.config.raw : "",
                                    a.configOrigin,
                                    a.prefs.getString(Prefs.SELECTED_SITE, ""));
                        }
                        TvMultiSourceStore.EffectiveBuild built;
                        if (picked.kind == TvMultiSourceStore.WarehouseOption.KIND_DEPOT) {
                            String rawLeaf = SourceController.fetchImport(a, picked.depotUrl);
                            Cms.Config leafCfg = Cms.parseConfig(rawLeaf, picked.depotUrl);
                            built =
                                    a.multiSourceStore.switchDepotAndBuild(
                                            lib,
                                            picked.subscriptionId,
                                            picked.warehouseRoot,
                                            leafCfg,
                                            a.prefs.getString(Prefs.PREFERRED_SITE, ""),
                                            (cfg, st) -> SourceController.available(a, cfg, st),
                                            System.currentTimeMillis());
                        } else {
                            built =
                                    a.multiSourceStore.activateSubscriptionAndBuild(
                                            lib,
                                            picked.subscriptionId,
                                            a.prefs.getString(Prefs.PREFERRED_SITE, ""),
                                            (cfg, st) -> SourceController.available(a, cfg, st));
                        }
                        final TvMultiSourceStore.EffectiveBuild finalBuilt = built;
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || !valid.get()
                                            || sessionSerialRef[0] != nextSerial) {
                                        return;
                                    }
                                    if (finalBuilt.stale) {
                                        ui.setPreSearchStatus("仓库配置已变更，保留当前片源");
                                        a.toast("仓库配置已变更，请重试");
                                        return;
                                    }
                                    if (sessionRef[0] != null) sessionRef[0].cancel();
                                    final PreSearchSession nextSession =
                                            new PreSearchSession(nextSerial);
                                    sessionRef[0] = nextSession;
                                    activeSourceRequestSerial[0]++;

                                    a.applyMultiSourceEffectiveBuild(
                                            finalBuilt,
                                            false,
                                            0,
                                            0,
                                            "已切换仓库：" + picked.displayLabel());
                                    // Refresh TvSearchContext after applyMultiSourceEffectiveBuild
                                    // advances engineEpoch
                                    contextRef[0] =
                                            new TvSearchContext(
                                                    a.config, a.privateMode, a.engineEpoch);
                                    if (!valid.get()) return;

                                    activeBookmark[0] = null;
                                    activeSite[0] = TvCuratedHome.curatedSite();
                                    Cms.Video clearedVideo = new Cms.Video();
                                    if (activeVideo[0] != null) {
                                        clearedVideo.id = activeVideo[0].id;
                                        clearedVideo.title = activeVideo[0].title;
                                        clearedVideo.poster = activeVideo[0].poster;
                                        clearedVideo.year = activeVideo[0].year;
                                        clearedVideo.area = activeVideo[0].area;
                                        clearedVideo.tag = activeVideo[0].tag;
                                        clearedVideo.remarks = activeVideo[0].remarks;
                                        clearedVideo.doubanScore = activeVideo[0].doubanScore;
                                        clearedVideo.description = activeVideo[0].description;
                                        clearedVideo.actor = activeVideo[0].actor;
                                        clearedVideo.director = activeVideo[0].director;
                                    }
                                    activeVideo[0] = clearedVideo;
                                    screen.selection.line = "";
                                    screen.selection.page = 0;
                                    screen.selection.selected = false;
                                    ui.setSeasonsAction(null, null);
                                    ui.updateSourceCandidates(Collections.emptyList());
                                    ui.bindResolvedVideo(
                                            activeSite[0],
                                            clearedVideo,
                                            null,
                                            false,
                                            "正在匹配片源…",
                                            "☰ 选集",
                                            "",
                                            "");
                                    ui.play.setEnabled(false);
                                    ui.play.setText("正在匹配片源…");
                                    ui.setLoadingStatus("正在新仓库中并发匹配片源…");
                                    ui.setWarehouseControl(
                                            resolveCurrentWarehouseLabel(a),
                                            () ->
                                                    showWarehouseSwitcher(
                                                            a,
                                                            ui,
                                                            screen,
                                                            contextRef,
                                                            valid,
                                                            sessionRef,
                                                            sessionSerialRef,
                                                            activeSourceRequestSerial,
                                                            activeSite,
                                                            activeVideo,
                                                            activeBookmark,
                                                            query));
                                    final boolean[] boundInNewDepot = {false};
                                    startConcurrentPreSearch(
                                            a,
                                            ui,
                                            valid,
                                            contextRef[0],
                                            clearedVideo,
                                            query,
                                            nextSession,
                                            activeSite,
                                            activeVideo,
                                            activeBookmark,
                                            screen,
                                            true,
                                            boundInNewDepot,
                                            activeSourceRequestSerial,
                                            null);
                                });
                    } catch (Exception e) {
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || !valid.get()
                                            || sessionSerialRef[0] != nextSerial) {
                                        return;
                                    }
                                    ui.setPreSearchStatus("切换仓库失败，保留当前片源");
                                    a.notice("切换仓库失败：" + a.message(e));
                                });
                    }
                });
    }

    private static TvV17DetailScreen.SourceSelectListener buildManualSourceSelectListener(
            final MainActivity a,
            final TvV17DetailScreen ui,
            final MainActivity.Screen screen,
            final Valid valid,
            final PreSearchSession[] sessionRef,
            final Cms.Site[] activeSite,
            final Cms.Video[] activeVideo,
            final WatchHistory.Entry[] activeBookmark,
            final int[] activeSourceRequestSerial,
            final String query) {
        return cand -> {
            final PreSearchSession activeSess = sessionRef[0];
            final int expectedManualSerial = activeSourceRequestSerial[0] + 1;
            if (activeSess != null) {
                activeSess.inFlightManualSerial = expectedManualSerial;
            }
            switchToSourceCandidateInPlace(
                    a,
                    ui,
                    screen,
                    valid,
                    activeSess,
                    cand,
                    activeSite,
                    activeVideo,
                    activeBookmark,
                    activeSourceRequestSerial,
                    query,
                    true,
                    () -> {
                        if (activeSess != null
                                && activeSess.inFlightManualSerial == expectedManualSerial) {
                            activeSess.inFlightManualSerial = -1;
                        }
                        if (activeSess != null) {
                            boolean wasBound =
                                    activeSess.detailBoundFlag != null
                                            && activeSess.detailBoundFlag[0];
                            if (activeSess.detailBoundFlag != null) {
                                activeSess.detailBoundFlag[0] = true;
                            }
                            if (!wasBound && activeSess.onAutoBindBoundCallback != null) {
                                activeSess.onAutoBindBoundCallback.run();
                            }
                        }
                    },
                    () -> {
                        if (activeSess != null
                                && activeSess.inFlightManualSerial == expectedManualSerial) {
                            activeSess.inFlightManualSerial = -1;
                        }
                        if (activeSess != null && !activeSess.cancelled.get()) {
                            if (cand != null
                                    && cand.site != null
                                    && cand.site.key != null
                                    && activeSess.failedBindKeys != null) {
                                activeSess.failedBindKeys.add(cand.key());
                                SourceCandidate next = activeSess.nextSameSite(cand);
                                ui.updateSourceCandidates(activeSess.snapshot(activeSite[0].key));
                                if (next != null) {
                                    buildManualSourceSelectListener(
                                                    a,
                                                    ui,
                                                    screen,
                                                    valid,
                                                    sessionRef,
                                                    activeSite,
                                                    activeVideo,
                                                    activeBookmark,
                                                    activeSourceRequestSerial,
                                                    query)
                                            .onSelect(next);
                                    return;
                                }
                            }
                            if (activeSess.bindFirstPlayable
                                    && activeSess.detailBoundFlag != null
                                    && !activeSess.detailBoundFlag[0]
                                    && TvCuratedHome.isCuratedSite(activeSite[0])
                                    && activeSess.retryAutoBindRef != null) {
                                activeSess.retryAutoBindRef.run();
                            }
                        }
                    });
        };
    }

    static void show(MainActivity a, Cms.Site site, Cms.Video listing, Cms.Video ready) {
        show(a, site, listing, ready, null, null);
    }

    static void show(
            MainActivity a,
            Cms.Site site,
            Cms.Video listing,
            Cms.Video ready,
            String verifiedBackdrop,
            String verifiedLogoUrl) {
        final long paintStart = TvEpisodeFirstPaint.start();
        a.renderPage(listing.title == null ? "详情" : listing.title, "");
        final MainActivity.Screen screen = a.current;
        final int ticket = a.generation;
        final TvSearchContext[] contextRef = {
            new TvSearchContext(a.config, a.privateMode, a.engineEpoch)
        };
        final Valid valid =
                () ->
                        a.current == screen
                                && ticket == a.generation
                                && !a.isFinishing()
                                && contextRef[0].matches(a.config, a.privateMode, a.engineEpoch);

        final Cms.Video initialVideo = ready != null ? ready : listing;
        mergeListingFallback(initialVideo, listing);
        PlaybackController.clearMismatchedHistoryMigration(a, site, initialVideo);
        SeriesScrapeStore.OverrideRecord savedOv =
                SeriesScrapeStore.load(
                        a, site != null ? site.key : "", initialVideo.id, initialVideo.title);
        if (savedOv != null) {
            TvSeriesScrapeDialog.applyOverrideToVideo(initialVideo, savedOv);
        }
        final Cms.Site[] activeSite = {site};
        final Cms.Video[] activeVideo = {initialVideo};
        final boolean[] sameSiteHistoryRetried = {false};
        WatchHistory.Entry initBm =
                resolveHistoryFallbackBookmark(
                        findBookmark(a, site, initialVideo),
                        a.historyFallbackBookmark,
                        site,
                        initialVideo);
        final WatchHistory.Entry[] activeBookmark = {initBm};
        final boolean initiallyPlayable = Cms.hasReadyLines(initialVideo);

        int[] initSel =
                initiallyPlayable
                        ? initialSelection(
                                initialVideo,
                                activeBookmark[0],
                                a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                                screen.selection,
                                a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false))
                        : new int[] {0, 0};
        Cms.Line initLine = initiallyPlayable ? initialVideo.lines.get(initSel[0]) : null;
        Cms.Episode initEp = resolveActiveEpisode(initLine, activeBookmark[0]);
        String initFileCaption = TvV17DetailScreen.formatEpisodeFileCaption(initLine, initEp);
        String initHistoryCaption = formatHistoryCaption(a, activeBookmark[0], initFileCaption);
        String initContinueCaption =
                TvV17DetailScreen.formatContinuePlaySubtitle(
                        activeBookmark[0], initFileCaption, initHistoryCaption);
        String initPlayLabel =
                !initiallyPlayable ? "正在获取线路…" : (activeBookmark[0] == null ? "► 开始播放" : "► 继续播放");

        final int[] sessionSerialRef = {1};
        final int[] activeSourceRequestSerial = {0};
        final int initialRequestSerial = activeSourceRequestSerial[0];
        final PreSearchSession[] sessionRef = {new PreSearchSession(1)};
        final TvV17DetailScreen[] holder = new TvV17DetailScreen[1];
        String resolvedBackdrop = verifiedBackdrop;
        String resolvedLogo = verifiedLogoUrl;
        if (resolvedBackdrop == null
                || resolvedBackdrop.trim().isEmpty()
                || resolvedLogo == null
                || resolvedLogo.trim().isEmpty()) {
            ImmersivePoster.ArtworkBundle pre =
                    ImmersivePoster.peekResolvedArtwork(
                            a, site != null ? site.key : "", initialVideo);
            if (pre != null) {
                if (resolvedBackdrop == null || resolvedBackdrop.trim().isEmpty()) {
                    resolvedBackdrop = pre.backdropUrl;
                }
                if (resolvedLogo == null || resolvedLogo.trim().isEmpty()) {
                    resolvedLogo = pre.logoUrl;
                }
            }
        }

        TvV17DetailScreen ui =
                new TvV17DetailScreen(
                        a,
                        site,
                        initialVideo,
                        resolvedBackdrop,
                        resolvedLogo,
                        Favorites.contains(
                                a.prefs.getString(Prefs.FAVORITES, "[]"),
                                site.key,
                                initialVideo.id),
                        initiallyPlayable,
                        initPlayLabel,
                        buildEpisodesButtonLabel(initialVideo, initSel[0]),
                        !initContinueCaption.isEmpty() ? initContinueCaption : initFileCaption,
                        !initContinueCaption.isEmpty() ? "" : initHistoryCaption,
                        new TvV17DetailScreen.Actions() {
                            public void back() {
                                if (sessionRef[0] != null) sessionRef[0].cancel();
                                if (valid.get()) a.onBackPressed();
                            }

                            public void play() {
                                Cms.Site s = activeSite[0];
                                Cms.Video v = activeVideo[0];
                                if (!valid.get()
                                        || TvCuratedHome.isCuratedSite(s)
                                        || !hasPlayableLines(v)) {
                                    return;
                                }
                                WatchHistory.Entry bm = activeBookmark[0];
                                int[] sel =
                                        initialSelection(
                                                v,
                                                bm,
                                                a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                                                screen.selection,
                                                a.prefs.getBoolean(
                                                        Prefs.EPISODES_DESCENDING, false));
                                Cms.Line line = v.lines.get(sel[0]);
                                Cms.Episode ep = resolveActiveEpisode(line, bm);
                                if (ep == null) return;
                                HistoryResumeMatcher.EpisodeMatch match =
                                        bm == null
                                                ? null
                                                : HistoryResumeMatcher.matchEpisode(v, bm);
                                if (match != null && match.line == line && match.episode == ep)
                                    a.playBookmark(s, v, bm);
                                else a.resolvePlayer(s, v, line, ep);
                            }

                            public void episodes() {
                                if (!valid.get() || TvCuratedHome.isCuratedSite(activeSite[0])) {
                                    return;
                                }
                                showEpisodesPopup(
                                        a,
                                        activeSite[0],
                                        activeVideo[0],
                                        activeBookmark[0],
                                        screen,
                                        holder[0]);
                            }

                            public void favorite() {
                                if (!valid.get()) return;
                                if (TvCuratedHome.isCuratedSite(activeSite[0])) {
                                    a.toast("正在匹配可播放片源，稍后即可收藏");
                                    return;
                                }
                                holder[0].setFavorite(
                                        DetailScreen.toggleFavorite(
                                                a, activeSite[0], activeVideo[0]));
                            }

                            public void synopsis() {
                                if (valid.get())
                                    new AppDialog.Builder(a)
                                            .setTitle(activeVideo[0].title)
                                            .setMessage(
                                                    DetailScreen.buildFullSynopsisMessage(
                                                            activeVideo[0]))
                                            .setPositiveButton("关闭", null)
                                            .show();
                            }
                        });
        holder[0] = ui;
        if (resolvedLogo != null && !resolvedLogo.trim().isEmpty()) {
            ui.setTitleLogoUrl(resolvedLogo);
        }
        if (activeBookmark[0] != null) ui.setBookmark(activeBookmark[0]);
        ui.setScrapeAction(
                () ->
                        openScrapeAndSkipDialog(
                                a, valid, activeSite, activeVideo, activeBookmark, screen, ui));
        ui.setAllSourceSearchAction(
                () -> {
                    if (!valid.get()) return;
                    String q =
                            activeVideo[0] != null && activeVideo[0].title != null
                                    ? activeVideo[0].title
                                    : initialVideo.title;
                    TvDetailAllSourceSearchDialog.show(
                            a,
                            q,
                            (pickedSite, pickedVideo) -> a.openListing(pickedSite, pickedVideo));
                });

        final String query = initialVideo.title != null ? initialVideo.title.trim() : "";
        ui.setWarehouseControl(
                resolveCurrentWarehouseLabel(a),
                () ->
                        showWarehouseSwitcher(
                                a,
                                ui,
                                screen,
                                contextRef,
                                valid,
                                sessionRef,
                                sessionSerialRef,
                                activeSourceRequestSerial,
                                activeSite,
                                activeVideo,
                                activeBookmark,
                                query));
        ui.setSourceSelectListener(
                buildManualSourceSelectListener(
                        a,
                        ui,
                        screen,
                        valid,
                        sessionRef,
                        activeSite,
                        activeVideo,
                        activeBookmark,
                        activeSourceRequestSerial,
                        query));
        ui.view.addOnAttachStateChangeListener(
                new View.OnAttachStateChangeListener() {
                    @Override
                    public void onViewAttachedToWindow(View v) {}

                    @Override
                    public void onViewDetachedFromWindow(View v) {
                        if (sessionRef[0] != null) sessionRef[0].cancel();
                    }
                });

        if (site != null && !TvCuratedHome.isCuratedSite(site)) {
            SourceCandidate primaryCand =
                    new SourceCandidate(
                            site, initialVideo, initiallyPlayable ? initialVideo : null, 1000, 0L);
            sessionRef[0].upsert(primaryCand);
            if (initiallyPlayable) {
                markDetailResolved(a, initialVideo.title, site, initialVideo);
            }
            ui.updateSourceCandidates(sessionRef[0].snapshot(site.key));
        }

        // Mount immediately so entering detail is instant
        mountDetail(a, ui, paintStart, initiallyPlayable);

        if (!initiallyPlayable) {
            ui.setSourceLoading("正在获取播放线路…");
            if (screen.focus == null || "detail-back".equals(screen.focus)) {
                screen.focus = "detail-favorite";
            }
        } else {
            bindSeasonPopupDiscovery(a, site, initialVideo, ui);
            if (screen.focus == null || "detail-back".equals(screen.focus)) {
                screen.focus = "detail-play";
            }
        }
        a.restore(screen);

        if (!query.isEmpty()) {
            startConcurrentPreSearch(
                    a,
                    ui,
                    valid,
                    contextRef[0],
                    initialVideo,
                    query,
                    sessionRef[0],
                    activeSite,
                    activeVideo,
                    activeBookmark,
                    screen,
                    false,
                    new boolean[] {initiallyPlayable},
                    activeSourceRequestSerial,
                    null);
        }

        final MainActivity.Done<Cms.Video>[] bindInPlaceRef = new MainActivity.Done[1];
        MainActivity.Done<Cms.Video> bindInPlace =
                resolved -> {
                    if (!valid.get()
                            || activeSourceRequestSerial[0] != initialRequestSerial
                            || resolved == null) {
                        return;
                    }
                    mergeListingFallback(resolved, listing);
                    SeriesScrapeStore.OverrideRecord ov =
                            SeriesScrapeStore.load(
                                    a, site != null ? site.key : "", resolved.id, resolved.title);
                    if (ov != null) TvSeriesScrapeDialog.applyOverrideToVideo(resolved, ov);
                    activeVideo[0] = resolved;
                    WatchHistory.Entry bm =
                            resolveHistoryFallbackBookmark(
                                    findBookmark(a, site, resolved),
                                    a.historyFallbackBookmark,
                                    site,
                                    resolved);
                    if (bm == null
                            && sameSiteHistoryRetried[0]
                            && activeBookmark[0] != null
                            && Objects.equals(activeBookmark[0].site, site.key)) {
                        bm = activeBookmark[0];
                    }
                    activeBookmark[0] = bm;
                    boolean playable = hasPlayableLines(resolved);
                    int[] sel =
                            playable
                                    ? initialSelection(
                                            resolved,
                                            bm,
                                            a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                                            screen.selection,
                                            a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false))
                                    : new int[] {0, 0};
                    Cms.Line activeLine = playable ? resolved.lines.get(sel[0]) : null;
                    Cms.Episode activeEpisode = resolveActiveEpisode(activeLine, bm);
                    String fileCap =
                            TvV17DetailScreen.formatEpisodeFileCaption(activeLine, activeEpisode);
                    String histCap = formatHistoryCaption(a, bm, fileCap);
                    if (Cms.hasReadyLines(resolved)) {
                        sessionRef[0].upsert(
                                new SourceCandidate(site, resolved, resolved, 1000, 0L));
                        markDetailResolved(a, resolved.title, site, resolved);
                        List<SourceCandidate> snap = sessionRef[0].snapshot(site.key);
                        if (resolved.title != null
                                && !resolved.title.trim().isEmpty()
                                && !buildSessionSourceKey(a, resolved.title)
                                        .equals(buildSessionSourceKey(a, query))) {
                            for (SourceCandidate sc : snap) {
                                publishAggregatedSource(
                                        a.engineEpoch, resolved.title, resolved, sc);
                            }
                        }
                        ui.updateSourceCandidates(snap);
                    }
                    ui.bindResolvedVideo(
                            site,
                            resolved,
                            bm,
                            Favorites.contains(
                                    a.prefs.getString(Prefs.FAVORITES, "[]"),
                                    site.key,
                                    resolved.id),
                            bm == null ? "► 开始播放" : "► 继续播放",
                            buildEpisodesButtonLabel(resolved, sel[0]),
                            fileCap,
                            histCap);
                    if (resolved.hasPendingLinkNotice && !Cms.hasReadyLines(resolved)) {
                        ui.setSourceFailure("该来源标记线路待补链，可重试本源或查找其它片源");
                        return;
                    }
                    if (!playable) {
                        WatchHistory.Entry pendingFallback = a.historyFallbackBookmark;
                        if (pendingFallback != null
                                && !PlaybackController.matchesHistoryFallbackBookmark(
                                        pendingFallback, site, resolved)) {
                            a.historyFallbackBookmark = null;
                            pendingFallback = null;
                        }
                        WatchHistory.Entry fallbackBm =
                                resolveHistoryFallbackBookmark(bm, pendingFallback, site, resolved);
                        if (fallbackBm != null && site.searchable && !sameSiteHistoryRetried[0]) {
                            sameSiteHistoryRetried[0] = true;
                            tryRecoverSameSiteHistoryDetail(
                                    a,
                                    site,
                                    fallbackBm,
                                    contextRef[0],
                                    valid,
                                    activeSourceRequestSerial,
                                    initialRequestSerial,
                                    listing,
                                    ui,
                                    activeBookmark,
                                    bindInPlaceRef[0],
                                    () -> {
                                        if (!a.historyFallbackInFlight
                                                && CatalogScreen.hasAlternativeHistorySources(
                                                        a, site.key)) {
                                            a.historyFallbackBookmark = null;
                                            CatalogScreen.resumeHistoryFromAlternativeSources(
                                                    a, fallbackBm, site.key, "原片源暂无可播放线路", true);
                                            return;
                                        }
                                        ui.setSourceFailure("该来源没有返回可播放线路，可在下方片源轨切换其他片源");
                                    });
                            return;
                        }
                        if (fallbackBm != null
                                && !a.historyFallbackInFlight
                                && CatalogScreen.hasAlternativeHistorySources(a, site.key)) {
                            a.historyFallbackBookmark = null;
                            CatalogScreen.resumeHistoryFromAlternativeSources(
                                    a, fallbackBm, site.key, "原片源暂无可播放线路", true);
                            return;
                        }
                        ui.setSourceFailure("该来源没有返回可播放线路，可在下方片源轨切换其他片源");
                    } else {
                        ui.setLoadingStatus("");
                        bindSeasonPopupDiscovery(a, site, resolved, ui);
                        focusReadyPlayIfAtEntry(a, screen, ui);
                    }
                };
        bindInPlaceRef[0] = bindInPlace;

        MainActivity.Done<Throwable> onDetailError =
                error -> {
                    if (!valid.get() || activeSourceRequestSerial[0] != initialRequestSerial)
                        return;
                    WatchHistory.Entry pendingFallback = a.historyFallbackBookmark;
                    if (pendingFallback != null
                            && !PlaybackController.matchesHistoryFallbackBookmark(
                                    pendingFallback, site, initialVideo)) {
                        a.historyFallbackBookmark = null;
                        pendingFallback = null;
                    }
                    WatchHistory.Entry fallbackBm =
                            resolveHistoryFallbackBookmark(
                                    activeBookmark[0], pendingFallback, site, initialVideo);
                    if (fallbackBm != null && site.searchable && !sameSiteHistoryRetried[0]) {
                        sameSiteHistoryRetried[0] = true;
                        tryRecoverSameSiteHistoryDetail(
                                a,
                                site,
                                fallbackBm,
                                contextRef[0],
                                valid,
                                activeSourceRequestSerial,
                                initialRequestSerial,
                                listing,
                                ui,
                                activeBookmark,
                                bindInPlace,
                                () -> {
                                    if (!a.historyFallbackInFlight
                                            && CatalogScreen.hasAlternativeHistorySources(
                                                    a, site.key)) {
                                        a.historyFallbackBookmark = null;
                                        CatalogScreen.resumeHistoryFromAlternativeSources(
                                                a, fallbackBm, site.key, "原片源加载失败", true);
                                        return;
                                    }
                                    ui.setSourceFailure(a.message(error));
                                });
                        return;
                    }
                    if (fallbackBm != null
                            && !a.historyFallbackInFlight
                            && CatalogScreen.hasAlternativeHistorySources(a, site.key)) {
                        a.historyFallbackBookmark = null;
                        CatalogScreen.resumeHistoryFromAlternativeSources(
                                a, fallbackBm, site.key, "原片源加载失败", true);
                        return;
                    }
                    ui.setSourceFailure(a.message(error));
                };

        if (ready != null) {
            try {
                bindInPlace.accept(ready);
            } catch (Throwable e) {
                AppLog.w("TvDetailHost", "bindInPlace ready detail failed", e);
                a.notice("详情数据无法显示，请返回后重试。");
            }
        } else if (initiallyPlayable) {
            if (!a.reduced
                    && (listing.description == null || listing.description.trim().isEmpty())) {
                ui.setLoadingStatus("正在补全详情…");
                a.loadDetail(site, listing.id, bindInPlace, onDetailError);
            }
        } else if (activeBookmark[0] != null
                && site.searchable
                && isGenericPlaceholderVodId(listing.id)) {
            sameSiteHistoryRetried[0] = true;
            WatchHistory.Entry placeholderBm = activeBookmark[0];
            tryRecoverSameSiteHistoryDetail(
                    a,
                    site,
                    placeholderBm,
                    contextRef[0],
                    valid,
                    activeSourceRequestSerial,
                    initialRequestSerial,
                    listing,
                    ui,
                    activeBookmark,
                    bindInPlace,
                    () -> {
                        if (!a.historyFallbackInFlight
                                && CatalogScreen.hasAlternativeHistorySources(a, site.key)) {
                            a.historyFallbackBookmark = null;
                            CatalogScreen.resumeHistoryFromAlternativeSources(
                                    a, placeholderBm, site.key, "原片源暂无可播放线路", true);
                            return;
                        }
                        ui.setSourceFailure("该来源没有返回可播放线路");
                    });
        } else {
            if (a.historyFallbackBookmark != null
                    && site != null
                    && site.key != null
                    && listing != null
                    && listing.id != null
                    && !listing.id.trim().isEmpty()) {
                String staleKey =
                        a.engineEpoch + ":" + site.key.length() + ":" + site.key + listing.id;
                a.detailCache.remove(staleKey);
                SourceController.invalidateDetailDiskCache(a, site, listing.id);
            }
            a.loadDetail(site, listing.id, bindInPlace, onDetailError);
        }
    }

    private static void tryRecoverSameSiteHistoryDetail(
            final MainActivity a,
            final Cms.Site site,
            final WatchHistory.Entry fallbackBm,
            final TvSearchContext context,
            final Valid valid,
            final int[] activeSourceRequestSerial,
            final int expectedRequestSerial,
            final Cms.Video listingFallback,
            final TvV17DetailScreen ui,
            final WatchHistory.Entry[] activeBookmark,
            final MainActivity.Done<Cms.Video> bindInPlace,
            final Runnable onRecoverFailed) {
        if (a == null
                || site == null
                || fallbackBm == null
                || fallbackBm.title == null
                || fallbackBm.title.trim().isEmpty()) {
            if (onRecoverFailed != null) onRecoverFailed.run();
            return;
        }
        ui.setSourceLoading("正在从「" + site.name + "」恢复剧集与上次进度…");
        a.details.execute(
                () -> {
                    Cms.Video recovered = null;
                    try {
                        String cleanKw = HistoryResumeMatcher.cleanSearchTitle(fallbackBm.title);
                        List<Cms.Video> cands =
                                TvNativeCheckClient.fetchPage(a, context, site, cleanKw, 1).videos;
                        Cms.Video bestCand = null;
                        int bestScore = 54;
                        if (cands != null) {
                            for (Cms.Video cand : cands) {
                                if (cand == null) continue;
                                int sc = HistoryResumeMatcher.scoreTitleMatch(fallbackBm, cand);
                                if (fallbackBm.id != null && fallbackBm.id.equals(cand.id)) {
                                    sc += 20;
                                }
                                if (sc > bestScore) {
                                    bestScore = sc;
                                    bestCand = cand;
                                }
                            }
                        }
                        if (bestCand != null) {
                            if (Cms.hasReadyLines(bestCand)) {
                                recovered = bestCand;
                            } else {
                                Cms.Listing det =
                                        Cms.listing(
                                                SourceController.engine(a, site, context)
                                                        .detail(bestCand.id));
                                if (det != null && !det.videos.isEmpty()) {
                                    recovered = det.videos.get(0);
                                }
                            }
                            if (recovered != null) {
                                mergeListingFallback(recovered, bestCand);
                                mergeListingFallback(recovered, listingFallback);
                                if (isGenericPlaceholderVodId(recovered.id)
                                        && !isGenericPlaceholderVodId(bestCand.id)) {
                                    recovered.id = bestCand.id;
                                }
                            }
                        }
                    } catch (Throwable ignored) {
                        recovered = null;
                    }
                    final Cms.Video finalVideo = recovered;
                    final boolean playable = Cms.hasReadyLines(finalVideo);
                    a.ui.post(
                            () -> {
                                if (!valid.get()
                                        || activeSourceRequestSerial[0] != expectedRequestSerial) {
                                    return;
                                }
                                if (playable) {
                                    WatchHistory.Entry rebound =
                                            WatchHistory.cloneEntry(fallbackBm);
                                    if (rebound != null) {
                                        if (!isGenericPlaceholderVodId(finalVideo.id)) {
                                            rebound.id = finalVideo.id;
                                        }
                                        if (!a.privateMode
                                                && !isGenericPlaceholderVodId(rebound.id)
                                                && !Objects.equals(
                                                        fallbackBm.key(), rebound.key())) {
                                            a.pendingHistoryMigration =
                                                    new WatchHistory.PendingMigration(
                                                            fallbackBm.key(), site.key, rebound.id);
                                        }
                                        a.historyFallbackBookmark = rebound;
                                        activeBookmark[0] = rebound;
                                    }
                                    try {
                                        bindInPlace.accept(finalVideo);
                                    } catch (Throwable e) {
                                        AppLog.w("TvDetailHost", "bindInPlace recovered failed", e);
                                        if (onRecoverFailed != null) onRecoverFailed.run();
                                    }
                                } else if (onRecoverFailed != null) {
                                    onRecoverFailed.run();
                                }
                            });
                });
    }

    static void openCurated(MainActivity a, Cms.Video curated) {
        openCurated(a, curated, true, null, null);
    }

    static void openCurated(MainActivity a, Cms.Video curated, boolean pushHistory) {
        openCurated(a, curated, pushHistory, null, null);
    }

    static void openCurated(
            MainActivity a, Cms.Video curated, String verifiedBackdrop, String verifiedLogoUrl) {
        openCurated(a, curated, true, verifiedBackdrop, verifiedLogoUrl);
    }

    static void openCurated(
            MainActivity a,
            Cms.Video curated,
            boolean pushHistory,
            String verifiedBackdrop,
            String verifiedLogoUrl) {
        if (a == null
                || curated == null
                || curated.title == null
                || curated.title.trim().isEmpty()) {
            return;
        }
        a.open(
                new MainActivity.Screen(
                        () -> showCurated(a, curated, verifiedBackdrop, verifiedLogoUrl)),
                pushHistory);
    }

    private static boolean isHeavyRuntimeSite(Cms.Site site) {
        if (site == null) return false;
        String api = site.api == null ? "" : site.api;
        return api.startsWith("catpaw://")
                || DrpyEngine.eligible(site)
                || GuardEngine.eligible(site)
                || JsEngine.eligible(site);
    }

    private static boolean isLightweightSite(Cms.Site site) {
        if (site == null) return false;
        String api = site.api == null ? "" : site.api;
        return site.supported()
                || HttpT4Engine.eligible(site)
                || api.startsWith(com.pilipala.emby.EmbyLibrary.PREFIX)
                || api.startsWith(AlistEngine.PREFIX);
    }

    /**
     * Bounds automatic curated-home background matching so low-RAM Android TVs never fan out into
     * 16 simultaneous Node/WebView/CSP plugin runtimes on a single poster click.
     */
    static List<Cms.Site> selectCuratedSearchSources(
            List<Cms.Site> prioritizedSources, String selectedSiteKey, int maxCount) {
        List<Cms.Site> out = new ArrayList<>();
        if (prioritizedSources == null || prioritizedSources.isEmpty() || maxCount <= 0) return out;
        List<Cms.Site> selectedTier = new ArrayList<>();
        List<Cms.Site> lightTier = new ArrayList<>();
        List<Cms.Site> standardTier = new ArrayList<>();
        List<Cms.Site> heavyFallbackTier = new ArrayList<>();
        for (Cms.Site site : prioritizedSources) {
            if (site == null || site.key == null) continue;
            if (SearchCoordinator.isSiteWedged(site.key)) continue;
            boolean isSelected = selectedSiteKey != null && selectedSiteKey.equals(site.key);
            if (isSelected) {
                selectedTier.add(site);
            } else if (isLightweightSite(site)) {
                lightTier.add(site);
            } else if (isHeavyRuntimeSite(site)) {
                heavyFallbackTier.add(site);
            } else {
                standardTier.add(site);
            }
        }
        for (Cms.Site s : selectedTier) {
            if (out.size() < maxCount) out.add(s);
        }
        for (Cms.Site s : lightTier) {
            if (out.size() < maxCount) out.add(s);
        }
        for (Cms.Site s : standardTier) {
            if (out.size() < maxCount) out.add(s);
        }
        if (out.isEmpty() && !heavyFallbackTier.isEmpty()) {
            out.add(heavyFallbackTier.get(0));
        }
        return out;
    }

    static List<Cms.Site> selectPreSearchSources(
            List<Cms.Site> prioritizedSources,
            String primarySiteKey,
            String excludeSiteKey,
            int maxCount) {
        List<Cms.Site> out = new ArrayList<>();
        if (prioritizedSources == null || prioritizedSources.isEmpty() || maxCount <= 0) return out;
        List<Cms.Site> primaryTier = new ArrayList<>();
        List<Cms.Site> lightTier = new ArrayList<>();
        List<Cms.Site> standardTier = new ArrayList<>();
        List<Cms.Site> heavyTier = new ArrayList<>();
        Set<String> seenKeys = new HashSet<>();
        for (Cms.Site site : prioritizedSources) {
            if (site == null || site.key == null || site.key.trim().isEmpty()) continue;
            if (excludeSiteKey != null && excludeSiteKey.equals(site.key)) continue;
            if (SearchCoordinator.isSiteWedged(site.key)) continue;
            if (!seenKeys.add(site.key)) continue;
            if (primarySiteKey != null && primarySiteKey.equals(site.key)) {
                primaryTier.add(site);
            } else if (isLightweightSite(site)) {
                lightTier.add(site);
            } else if (isHeavyRuntimeSite(site)) {
                heavyTier.add(site);
            } else {
                standardTier.add(site);
            }
        }
        for (Cms.Site s : primaryTier) if (out.size() < maxCount) out.add(s);
        for (Cms.Site s : lightTier) if (out.size() < maxCount) out.add(s);
        for (Cms.Site s : standardTier) if (out.size() < maxCount) out.add(s);
        for (Cms.Site s : heavyTier) if (out.size() < maxCount) out.add(s);
        return out;
    }

    static List<Cms.Site> collectUserSearchableSites(MainActivity a) {
        List<Cms.Site> sources = new ArrayList<>();
        if (a == null || a.config == null || a.config.sites == null) return sources;
        for (Cms.Site site : SourcePreferences.prioritized(a, a.config.sites)) {
            if (site == null || !site.searchable || !a.available(site)) continue;
            if (SourceController.isConfigOrNetdiskSite(site)) continue;
            sources.add(site);
        }
        final String selected = a.prefs.getString(Prefs.SELECTED_SITE, "");
        Collections.sort(
                sources,
                (x, y) ->
                        Boolean.compare(
                                !(SourcePreferences.isPreferred(a, x)
                                        || Objects.equals(x.key, selected)),
                                !(SourcePreferences.isPreferred(a, y)
                                        || Objects.equals(y.key, selected))));
        return sources;
    }

    static List<Cms.Site> cardSearchSites(
            MainActivity a, List<Cms.Site> sites, String preferredKey) {
        List<Cms.Site> eligible = new ArrayList<>();
        for (Cms.Site site : sites) {
            if (TvSourceCheck.eligible(a, site)) eligible.add(site);
        }
        if (!a.isTvDevice()) return eligible;
        return a.tvSourceCheck.prioritizeSearch(
                a.config, a.privateMode, a.engineEpoch,
                a.tvSourceCheck.included(a.config, eligible, TvSourceCheck.skipped(a.prefs)),
                preferredKey, android.os.SystemClock.elapsedRealtime());
    }

    static long cardSearchRequestMs(MainActivity a, int siteCount) {
        long configured =
                Prefs.clampSearchTimeoutSeconds(a.prefs.getInt(Prefs.SEARCH_TIMEOUT, 20)) * 1000L;
        return Math.min(configured, siteCount >= 80 ? 8_000L : 10_000L);
    }

    static List<Cms.Video> searchCardMatches(
            MainActivity a, TvSearchContext context, Cms.Site site, Cms.Video target, String query)
            throws Exception {
        List<Cms.Video> matches = rankedSiteMatches(
                site, target, TvNativeCheckClient.fetchPage(a, context, site, query, 1).videos);
        if (!matches.isEmpty()) return matches;
        String fallback = HistoryResumeMatcher.cleanSearchTitle(query);
        if (fallback.equals(query)) fallback = TvSeriesScraper.cleanWorkTitle(query);
        if (!fallback.isEmpty() && !fallback.equals(query)) {
            return rankedSiteMatches(
                    site, target, TvNativeCheckClient.fetchPage(a, context, site, fallback, 1).videos);
        }
        return matches;
    }

    private static void showCurated(
            MainActivity a, Cms.Video curated, String verifiedBackdrop, String verifiedLogoUrl) {
        final long paintStart = TvEpisodeFirstPaint.start();
        final String query = curated.title == null ? "" : curated.title.trim();
        a.renderPage(query.isEmpty() ? "热门推荐" : query, "");
        final MainActivity.Screen screen = a.current;
        final int ticket = a.generation;
        final TvSearchContext[] contextRef = {
            new TvSearchContext(a.config, a.privateMode, a.engineEpoch)
        };
        final Valid valid =
                () ->
                        a.current == screen
                                && ticket == a.generation
                                && !a.isFinishing()
                                && contextRef[0].matches(a.config, a.privateMode, a.engineEpoch);

        final Cms.Site[] activeSite = {TvCuratedHome.curatedSite()};
        final Cms.Video[] activeVideo = {curated};
        final WatchHistory.Entry[] activeBookmark = {null};
        final boolean[] detailBound = {false};
        final int[] sessionSerialRef = {1};
        final int[] activeSourceRequestSerial = {0};
        final PreSearchSession[] sessionRef = {new PreSearchSession(1)};
        final TvV17DetailScreen[] holder = new TvV17DetailScreen[1];
        String resolvedBackdrop = verifiedBackdrop;
        String resolvedLogo = verifiedLogoUrl;
        if (resolvedBackdrop == null
                || resolvedBackdrop.trim().isEmpty()
                || resolvedLogo == null
                || resolvedLogo.trim().isEmpty()) {
            ImmersivePoster.ArtworkBundle pre = ImmersivePoster.peekResolvedArtwork(a, curated);
            if (pre != null) {
                if (resolvedBackdrop == null || resolvedBackdrop.trim().isEmpty()) {
                    resolvedBackdrop = pre.backdropUrl;
                }
                if (resolvedLogo == null || resolvedLogo.trim().isEmpty()) {
                    resolvedLogo = pre.logoUrl;
                }
            }
        }

        TvV17DetailScreen ui =
                new TvV17DetailScreen(
                        a,
                        activeSite[0],
                        curated,
                        resolvedBackdrop,
                        resolvedLogo,
                        false,
                        false,
                        "正在匹配片源…",
                        "☰ 选集",
                        "",
                        "",
                        new TvV17DetailScreen.Actions() {
                            public void back() {
                                if (sessionRef[0] != null) sessionRef[0].cancel();
                                if (valid.get()) a.onBackPressed();
                            }

                            public void play() {
                                Cms.Video v = activeVideo[0];
                                Cms.Site s = activeSite[0];
                                if (!valid.get()
                                        || TvCuratedHome.isCuratedSite(s)
                                        || !hasPlayableLines(v)) {
                                    return;
                                }
                                WatchHistory.Entry bm = activeBookmark[0];
                                int[] sel =
                                        initialSelection(
                                                v,
                                                bm,
                                                a.prefs.getString(Prefs.PREFERRED_LINE, ""),
                                                screen.selection,
                                                a.prefs.getBoolean(
                                                        Prefs.EPISODES_DESCENDING, false));
                                Cms.Line line = v.lines.get(sel[0]);
                                Cms.Episode ep = resolveActiveEpisode(line, bm);
                                if (ep == null) return;
                                HistoryResumeMatcher.EpisodeMatch match =
                                        bm == null
                                                ? null
                                                : HistoryResumeMatcher.matchEpisode(v, bm);
                                if (match != null && match.line == line && match.episode == ep)
                                    a.playBookmark(s, v, bm);
                                else a.resolvePlayer(s, v, line, ep);
                            }

                            public void episodes() {
                                if (!valid.get() || TvCuratedHome.isCuratedSite(activeSite[0])) {
                                    return;
                                }
                                showEpisodesPopup(
                                        a,
                                        activeSite[0],
                                        activeVideo[0],
                                        activeBookmark[0],
                                        screen,
                                        holder[0]);
                            }

                            public void favorite() {
                                if (!valid.get()) return;
                                if (TvCuratedHome.isCuratedSite(activeSite[0])) {
                                    a.toast("正在匹配可播放片源，稍后即可收藏");
                                    return;
                                }
                                holder[0].setFavorite(
                                        DetailScreen.toggleFavorite(
                                                a, activeSite[0], activeVideo[0]));
                            }

                            public void synopsis() {
                                if (valid.get()) {
                                    new AppDialog.Builder(a)
                                            .setTitle(activeVideo[0].title)
                                            .setMessage(
                                                    DetailScreen.buildFullSynopsisMessage(
                                                            activeVideo[0]))
                                            .setPositiveButton("关闭", null)
                                            .show();
                                }
                            }
                        });
        holder[0] = ui;
        if (resolvedLogo != null && !resolvedLogo.trim().isEmpty()) {
            ui.setTitleLogoUrl(resolvedLogo);
        }
        ui.setScrapeAction(
                () ->
                        openScrapeAndSkipDialog(
                                a, valid, activeSite, activeVideo, activeBookmark, screen, ui));
        ui.setAllSourceSearchAction(
                () -> {
                    if (!valid.get()) return;
                    String q =
                            activeVideo[0] != null && activeVideo[0].title != null
                                    ? activeVideo[0].title
                                    : curated.title;
                    TvDetailAllSourceSearchDialog.show(
                            a,
                            q,
                            (pickedSite, pickedVideo) -> a.openListing(pickedSite, pickedVideo));
                });
        ui.setWarehouseControl(
                resolveCurrentWarehouseLabel(a),
                () ->
                        showWarehouseSwitcher(
                                a,
                                ui,
                                screen,
                                contextRef,
                                valid,
                                sessionRef,
                                sessionSerialRef,
                                activeSourceRequestSerial,
                                activeSite,
                                activeVideo,
                                activeBookmark,
                                query));
        ui.setSourceSelectListener(
                buildManualSourceSelectListener(
                        a,
                        ui,
                        screen,
                        valid,
                        sessionRef,
                        activeSite,
                        activeVideo,
                        activeBookmark,
                        activeSourceRequestSerial,
                        query));

        ui.view.addOnAttachStateChangeListener(
                new View.OnAttachStateChangeListener() {
                    @Override
                    public void onViewAttachedToWindow(View v) {}

                    @Override
                    public void onViewDetachedFromWindow(View v) {
                        if (sessionRef[0] != null) sessionRef[0].cancel();
                    }
                });

        mountDetail(a, ui, paintStart, false);
        screen.focus = "detail-favorite";
        a.restore(screen);

        List<Cms.Site> allSources = collectUserSearchableSites(a);
        if (allSources.isEmpty()) {
            ui.play.setText("暂无片源");
            ui.setLoadingStatus("尚未配置可用片源，可点击下方「换仓」或前往设置导入");
            ui.setPreSearchStatus("当前仓库暂无可搜索片源");
            return;
        }

        ui.setLoadingStatus("正在并发匹配片源…");
        startConcurrentPreSearch(
                a,
                ui,
                valid,
                contextRef[0],
                curated,
                query,
                sessionRef[0],
                activeSite,
                activeVideo,
                activeBookmark,
                screen,
                true,
                detailBound,
                activeSourceRequestSerial,
                () -> focusReadyPlayIfAtEntry(a, screen, ui));
    }

    private static void mountDetail(
            MainActivity a, TvV17DetailScreen ui, long started, boolean playable) {
        a.root.removeView(a.scroll);
        a.root.addView(ui.view, new FrameLayout.LayoutParams(-1, -1));
        TvEpisodeFirstPaint.attach(ui.view, started, playable);
        a.scroll = ui.scroll;
        a.body = ui.content;
    }

    private static void focusReadyPlayIfAtEntry(
            MainActivity a, MainActivity.Screen screen, TvV17DetailScreen ui) {
        View focused = a.getCurrentFocus();
        if (focused != null && !isPendingEntryFocusTag(focused.getTag())) return;
        screen.focus = "detail-play";
        ui.play.requestFocus();
    }

    static boolean isPendingEntryFocusTag(Object tag) {
        return "detail-play".equals(tag)
                || "detail-back".equals(tag)
                || "detail-favorite".equals(tag);
    }
}
