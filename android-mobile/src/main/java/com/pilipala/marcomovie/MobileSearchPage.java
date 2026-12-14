package com.pilipala.marcomovie;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Mobile multi-source concurrent Search Page (Day/Night {@link MobileTheme} + {@link MobileIcons} +
 * {@link MobileMotion}):
 * - Native soft-keyboard borderless search bar ({@link MobileSectionGroup#searchBar}) with
 *   auto-focus on fresh empty entry, {@link MobileMotion#shakeInvalid} on empty submit, 1-tap
 *   clipboard paste, and {@link MobileBottomSheet#showConfirm}-guarded search history
 * - Reversible site filter pills (tapping the active site filter toggles back to {@code 全部}) and
 *   helpful 0-hit recovery CTA
 * - Isolates every query inside a dedicated {@link SearchSession} verified against space, config,
 *   engine epoch, generation, and page validity before updating results or cache.
 * - Optional title purification ({@link EpisodeNameCleaner#cleanSearchTitle}).
 */
final class MobileSearchPage {
    private static final int RESULTS_PER_PAGE = 24;

    static final class Hit {
        final Cms.Site site;
        final Cms.Video video;

        Hit(Cms.Site site, Cms.Video video) {
            this.site = site;
            this.video = video;
        }
    }

    /** Per-query isolated state preventing late callbacks from mixing into newer queries. */
    static final class SearchSession {
        final long querySeq;
        final long pageToken;
        final String keyword;
        final boolean privateMode;
        final Object config;
        final int engineEpoch;
        final int generation;
        final int totalSites;
        final boolean exactMode;
        private final List<Hit> hits = new ArrayList<>();
        private int doneCount;
        private String status = "";
        private String selectedSiteFilter = "";
        private int resultPage;
        private final Map<String, SearchRanking.TitleRank> titleRanks = new LinkedHashMap<>();
        volatile boolean cancelled;
        volatile boolean preservedOnExit;
        volatile boolean paused;
        volatile boolean stopped;
        volatile ExecutorService pool;
        volatile SearchCoordinator coordinator;

        SearchSession(
                long querySeq,
                long pageToken,
                String keyword,
                boolean privateMode,
                Object config,
                int engineEpoch,
                int generation,
                int totalSites) {
            this(
                    querySeq,
                    pageToken,
                    keyword,
                    privateMode,
                    config,
                    engineEpoch,
                    generation,
                    totalSites,
                    false);
        }

        SearchSession(
                long querySeq,
                long pageToken,
                String keyword,
                boolean privateMode,
                Object config,
                int engineEpoch,
                int generation,
                int totalSites,
                boolean exactMode) {
            this.querySeq = querySeq;
            this.pageToken = pageToken;
            this.keyword = keyword == null ? "" : keyword;
            this.privateMode = privateMode;
            this.config = config;
            this.engineEpoch = engineEpoch;
            this.generation = generation;
            this.totalSites = Math.max(0, totalSites);
            this.exactMode = exactMode;
            this.status = (exactMode ? "精准匹配：正在并发检索 " : "正在并发检索 ") + this.totalSites + " 个片源…";
        }

        synchronized boolean isComplete() {
            return stopped || doneCount >= totalSites;
        }

        synchronized boolean isActive() {
            return !cancelled && !stopped && doneCount < totalSites;
        }

        synchronized boolean pause() {
            if (cancelled || stopped || paused || doneCount >= totalSites) {
                return false;
            }
            paused = true;
            SearchCoordinator c = coordinator;
            if (c != null) c.pause();
            status = buildStatusLocked();
            return true;
        }

        synchronized boolean resume() {
            if (cancelled || stopped || !paused || doneCount >= totalSites) {
                return false;
            }
            paused = false;
            SearchCoordinator c = coordinator;
            if (c != null) c.resume();
            status = buildStatusLocked();
            return true;
        }

        synchronized boolean stop() {
            if (cancelled || stopped || doneCount >= totalSites) {
                return false;
            }
            stopped = true;
            paused = false;
            SearchCoordinator c = coordinator;
            coordinator = null;
            if (c != null) c.close();
            ExecutorService p = pool;
            pool = null;
            if (p != null) p.shutdownNow();
            status = buildStatusLocked();
            return true;
        }

        private String buildStatusLocked() {
            String prefix = exactMode ? "精准匹配 · " : "";
            if (stopped) {
                return prefix
                        + "已结束检索 · 已完成 "
                        + doneCount
                        + "/"
                        + totalSites
                        + " 个片源 · 命中 "
                        + hits.size()
                        + " 条结果";
            }
            if (paused) {
                return prefix
                        + "已暂停 · 已检索 "
                        + doneCount
                        + "/"
                        + totalSites
                        + " 个片源 · 命中 "
                        + hits.size()
                        + " 条结果";
            }
            if (doneCount >= totalSites) {
                return prefix
                        + "检索完成 "
                        + doneCount
                        + "/"
                        + totalSites
                        + " 个片源 · 共命中 "
                        + hits.size()
                        + " 条结果";
            }
            return prefix
                    + "已检索 "
                    + doneCount
                    + "/"
                    + totalSites
                    + " 个片源 · 命中 "
                    + hits.size()
                    + " 条结果";
        }

        synchronized boolean matchesContext(boolean curPrivate, Object curConfig, int curEpoch) {
            return privateMode == curPrivate && config == curConfig && engineEpoch == curEpoch;
        }

        synchronized boolean acceptSiteBatch(
                long activeSeq,
                long activePageToken,
                boolean curPrivate,
                Object curConfig,
                int curEpoch,
                int curGeneration,
                List<Hit> batch) {
            if (cancelled
                    || stopped
                    || querySeq != activeSeq
                    || pageToken != activePageToken
                    || privateMode != curPrivate
                    || config != curConfig
                    || engineEpoch != curEpoch
                    || generation != curGeneration) {
                return false;
            }
            if (batch != null && !batch.isEmpty()) {
                if (exactMode) {
                    for (int i = 0; i < batch.size(); i++) {
                        Hit h = batch.get(i);
                        if (h != null
                                && h.video != null
                                && SearchRanking.isExactTitleMatch(h.video.title, keyword)) {
                            hits.add(h);
                        }
                    }
                } else {
                    hits.addAll(batch);
                }
            }
            doneCount = Math.min(totalSites, doneCount + 1);
            if (doneCount >= totalSites) {
                paused = false;
            }
            status = buildStatusLocked();
            return true;
        }

        synchronized List<Hit> snapshotHits() {
            return new ArrayList<>(hits);
        }

        synchronized List<Hit> filteredHits() {
            if (selectedSiteFilter.isEmpty()) {
                return new ArrayList<>(hits);
            }
            List<Hit> out = new ArrayList<>();
            for (Hit h : hits) {
                if (selectedSiteFilter.equals(h.site.key)) {
                    out.add(h);
                }
            }
            return out;
        }

        synchronized Map<String, Integer> siteCounts() {
            Map<String, Integer> counts = new LinkedHashMap<>();
            for (Hit h : hits) {
                Integer prev = counts.get(h.site.key);
                counts.put(h.site.key, (prev == null ? 0 : prev) + 1);
            }
            return counts;
        }

        synchronized String status() {
            return status;
        }

        synchronized String selectedSiteFilter() {
            return selectedSiteFilter;
        }

        synchronized void setSelectedSiteFilter(String siteKey) {
            resultPage = 0;
            this.selectedSiteFilter = siteKey == null ? "" : siteKey;
        }

        synchronized boolean canRenderResults(boolean curPrivate, Object curConfig, int curEpoch) {
            return (!cancelled || preservedOnExit)
                    && matchesContext(curPrivate, curConfig, curEpoch);
        }

        synchronized void markPreservedOnExit() {
            preservedOnExit = true;
            status =
                    (exactMode ? "精准匹配 · " : "")
                            + "已保留 "
                            + hits.size()
                            + " 条结果（已完成 "
                            + doneCount
                            + "/"
                            + totalSites
                            + " 源）";
        }

        synchronized boolean hasHits() {
            return !hits.isEmpty();
        }

        void cancelPool() {
            cancelled = true;
            ExecutorService p = pool;
            pool = null;
            if (p != null) {
                p.shutdownNow();
            }
            SearchCoordinator c = coordinator;
            coordinator = null;
            if (c != null) {
                c.close();
            }
        }
    }

    /**
     * Pure incremental-append planner used by {@link #render} to avoid tearing down the
     * {@link ScrollView} and rebuilding already-visible result cards when additional concurrent
     * sources arrive (#45). Preserves scroll position and click-target view identity across batches.
     */
    static final class IncrementalResultPlan {
        static final class Diff {
            final boolean fullRebuild;
            final int appendFromIndex;

            Diff(boolean fullRebuild, int appendFromIndex) {
                this.fullRebuild = fullRebuild;
                this.appendFromIndex = appendFromIndex;
            }
        }

        private long boundQuerySeq = -1L;
        private String boundFilter = "";
        private boolean boundSidebar;
        private boolean boundExactMode;
        private int processedHitCount;
        int fullRebuildCount;
        int incrementalUpdateCount;

        void reset() {
            boundQuerySeq = -1L;
            boundFilter = "";
            boundExactMode = false;
            processedHitCount = 0;
        }

        Diff planUpdate(long querySeq, String filter, boolean useSidebar, int totalHits) {
            return planUpdate(querySeq, filter, useSidebar, boundExactMode, totalHits);
        }

        Diff planUpdate(
                long querySeq,
                String filter,
                boolean useSidebar,
                boolean exactMode,
                int totalHits) {
            String f = filter == null ? "" : filter;
            boolean needFull =
                    boundQuerySeq != querySeq
                            || !boundFilter.equals(f)
                            || boundSidebar != useSidebar
                            || boundExactMode != exactMode
                            || totalHits < processedHitCount;
            if (needFull) {
                boundQuerySeq = querySeq;
                boundFilter = f;
                boundSidebar = useSidebar;
                boundExactMode = exactMode;
                processedHitCount = totalHits;
                fullRebuildCount++;
                return new Diff(true, 0);
            }
            int from = processedHitCount;
            processedHitCount = totalHits;
            incrementalUpdateCount++;
            return new Diff(false, from);
        }
    }

    static final boolean DEFAULT_SEARCH_SIDEBAR = true;

    private interface SiteListCallback {
        void onReady(List<Cms.Site> sites);
    }

    private static final Map<String, Cms.Config> DEPOT_CONFIG_CACHE =
            Collections.synchronizedMap(new LinkedHashMap<String, Cms.Config>());
    private static final Set<String> SELECTED_DEPOT_URLS = new LinkedHashSet<>();
    private static final Set<String> SELECTED_SITE_KEYS = new LinkedHashSet<>();

    /** Short-TTL per-site search cache so re-searching or toggling modes is instant. */
    private static final long SITE_SEARCH_CACHE_TTL_MS = 180_000L;

    private static final int SITE_SEARCH_CACHE_MAX = 256;

    private static final class CachedSiteVideos {
        final long storedAtMs;
        final List<Cms.Video> videos;

        CachedSiteVideos(long storedAtMs, List<Cms.Video> videos) {
            this.storedAtMs = storedAtMs;
            this.videos = videos;
        }
    }

    private static final Map<String, CachedSiteVideos> SITE_SEARCH_CACHE =
            Collections.synchronizedMap(
                    new LinkedHashMap<String, CachedSiteVideos>(64, 0.75f, true) {
                        @Override
                        protected boolean removeEldestEntry(
                                Map.Entry<String, CachedSiteVideos> eldest) {
                            return size() > SITE_SEARCH_CACHE_MAX;
                        }
                    });

    /** Runtime per-site speed & health tracker to schedule fast, healthy sites first. */
    static final class SiteSearchStats {
        long emaMs;
        int consecutiveFailures;
        long lastFailureAtMs;
    }

    private static final java.util.concurrent.ConcurrentHashMap<String, SiteSearchStats>
            SITE_STATS = new java.util.concurrent.ConcurrentHashMap<>();

    static void recordSiteSearchMetric(String siteKey, long elapsedMs, boolean succeeded) {
        if (siteKey == null || siteKey.isEmpty()) return;
        SiteSearchStats st = SITE_STATS.get(siteKey);
        if (st == null) {
            SiteSearchStats created = new SiteSearchStats();
            SiteSearchStats prev = SITE_STATS.putIfAbsent(siteKey, created);
            st = prev != null ? prev : created;
        }
        synchronized (st) {
            if (succeeded) {
                long clamped = Math.max(20L, Math.min(30_000L, elapsedMs));
                st.emaMs = st.emaMs <= 0L ? clamped : ((st.emaMs * 2L + clamped) / 3L);
                st.consecutiveFailures = 0;
            } else {
                st.consecutiveFailures = Math.min(10, st.consecutiveFailures + 1);
                st.lastFailureAtMs = System.currentTimeMillis();
            }
        }
    }

    static boolean isNonMediaUtilitySite(Cms.Site s) {
        if (s == null) return true;
        String api = s.api == null ? "" : s.api.toLowerCase(java.util.Locale.ROOT);
        String name = s.name == null ? "" : s.name.toLowerCase(java.util.Locale.ROOT);
        if (api.contains("csp_config")
                || api.contains("csp_push")
                || api.contains("csp_localfile")
                || api.contains("csp_douban")
                || api.contains("csp_home")
                || api.contains("csp_market")
                || api.contains("csp_setting")) {
            return true;
        }
        return name.contains("配置中心")
                || name.contains("推送")
                || name.contains("本地文件")
                || name.contains("豆瓣推荐");
    }

    private static boolean isLightweightHttpSite(Cms.Site s) {
        if (s == null) return false;
        return s.supported()
                || HttpT4Engine.eligible(s)
                || (s.api != null
                        && (s.api.startsWith("emby://account/")
                                || s.api.startsWith("alist://mount/")));
    }

    /**
     * Pure-JVM site priority ordering matching & outperforming 影视仓 / OK影视:
     * Tier 0 = preferred site; Tier 1 = healthy fast HTTP/T4 or warm engines (quickSearch=1);
     * Tier 2 = healthy quickSearch=1 plugin sites; Tier 3 = non-quickSearch sites;
     * Tier 4 = repeatedly failing/timed-out sites pushed to the tail.
     */
    static List<Cms.Site> orderSitesForFastSearch(
            List<Cms.Site> sites,
            String preferredSiteKey,
            Set<String> warmSiteKeys,
            boolean skipUtilitySites) {
        if (sites == null || sites.isEmpty()) return Collections.emptyList();
        List<Cms.Site> filtered = new ArrayList<>(sites.size());
        for (Cms.Site s : sites) {
            if (s == null || !s.searchable) continue;
            if (skipUtilitySites && isNonMediaUtilitySite(s)) continue;
            filtered.add(s);
        }
        if (filtered.isEmpty() && skipUtilitySites) {
            for (Cms.Site s : sites) {
                if (s != null && s.searchable) filtered.add(s);
            }
        }
        final long now = System.currentTimeMillis();
        final Map<Cms.Site, Integer> origOrder = new java.util.IdentityHashMap<>();
        for (int i = 0; i < filtered.size(); i++) origOrder.put(filtered.get(i), i);
        Collections.sort(
                filtered,
                (a, b) -> {
                    int tierA = siteSearchTier(a, preferredSiteKey, warmSiteKeys, now);
                    int tierB = siteSearchTier(b, preferredSiteKey, warmSiteKeys, now);
                    if (tierA != tierB) return Integer.compare(tierA, tierB);
                    long emaA = siteEmaLatency(a);
                    long emaB = siteEmaLatency(b);
                    if (emaA != emaB) return Long.compare(emaA, emaB);
                    Integer ia = origOrder.get(a);
                    Integer ib = origOrder.get(b);
                    return Integer.compare(ia == null ? 0 : ia, ib == null ? 0 : ib);
                });
        return filtered;
    }

    private static int siteSearchTier(
            Cms.Site s, String preferredSiteKey, Set<String> warmSiteKeys, long now) {
        SiteSearchStats st = s.key == null ? null : SITE_STATS.get(s.key);
        boolean coolingDown = false;
        if (st != null) {
            synchronized (st) {
                coolingDown = st.consecutiveFailures >= 2 && (now - st.lastFailureAtMs) < 120_000L;
            }
        }
        if (coolingDown) return 4;
        if (preferredSiteKey != null
                && !preferredSiteKey.isEmpty()
                && preferredSiteKey.equals(s.key)) {
            return 0;
        }
        if (!s.quickSearch) return 3;
        boolean warm = warmSiteKeys != null && s.key != null && warmSiteKeys.contains(s.key);
        if (warm || isLightweightHttpSite(s)) return 1;
        return 2;
    }

    private static long siteEmaLatency(Cms.Site s) {
        SiteSearchStats st = s.key == null ? null : SITE_STATS.get(s.key);
        if (st == null) return 4000L;
        synchronized (st) {
            return st.emaMs > 0L ? st.emaMs : 4000L;
        }
    }

    /**
     * Ranks a single arriving site's hits locally (exact matches first) and optionally drops
     * zero-overlap spam returned by misbehaving spiders during multi-site aggregate search, while
     * never touching or reordering previously rendered results from earlier sites.
     */
    static List<Hit> prepareIncomingSiteBatch(
            List<Hit> rawBatch, String keyword, boolean exactMode, boolean filterSpam) {
        if (rawBatch == null || rawBatch.isEmpty()) return Collections.emptyList();
        if (exactMode) {
            List<Hit> exact = new ArrayList<>();
            for (Hit h : rawBatch) {
                if (h != null
                        && h.video != null
                        && SearchRanking.isExactTitleMatch(h.video.title, keyword)) {
                    exact.add(h);
                }
            }
            return exact;
        }
        List<Hit> kept = new ArrayList<>(rawBatch.size());
        for (Hit h : rawBatch) {
            if (h == null || h.video == null) continue;
            if (filterSpam && !hasAnyKeywordOverlap(h.video.title, keyword)) {
                continue;
            }
            kept.add(h);
        }
        if (kept.isEmpty()) return Collections.emptyList();
        return SearchRanking.rankAndFilter(kept, keyword, false);
    }

    /**
     * Conservative relevance guard matching 影视仓/OK影视: filters unrelated hot-list spam when a
     * spider ignores the query, while retaining all genuine fuzzy, sequel, and acronym matches.
     */
    static boolean hasAnyKeywordOverlap(String title, String keyword) {
        String q = keyword == null ? "" : keyword.trim();
        if (q.isEmpty()) return true;
        String t = title == null ? "" : title.trim();
        if (t.isEmpty()) return false;
        String nq = SearchRanking.normalizeFuzzyTitle(q);
        String nt = SearchRanking.normalizeFuzzyTitle(t);
        if (nq.isEmpty()) return true;
        if (nt.contains(nq)) return true;
        String cq = SearchVariants.canonicalSearchKey(q);
        String ct = SearchVariants.canonicalSearchKey(t);
        if (!cq.isEmpty() && ct.contains(cq)) return true;
        // Pure short ASCII/pinyin queries (e.g. "st", "qyn") may match Chinese titles via
        // server-side
        // pinyin search; never drop them locally.
        boolean hasCjk = false;
        int cjkMatched = 0;
        int cjkTotal = 0;
        for (int i = 0; i < nq.length(); i++) {
            char ch = nq.charAt(i);
            if (ch >= 0x4E00 && ch <= 0x9FFF) {
                hasCjk = true;
                cjkTotal++;
                if (nt.indexOf(ch) >= 0) cjkMatched++;
            }
        }
        if (hasCjk) {
            if (cjkTotal <= 2) return cjkMatched >= 1;
            return cjkMatched >= 2;
        }
        if (nq.length() <= 4) return true;
        for (String token : q.toLowerCase(java.util.Locale.ROOT).split("[\\s·:：\\-_]+")) {
            if (token.length() >= 2 && nt.contains(token)) return true;
        }
        return false;
    }

    private static final Object SESSION_LOCK = new Object();
    private static final AtomicLong QUERY_SEQ = new AtomicLong(0L);
    private static final AtomicLong PAGE_TOKEN = new AtomicLong(0L);
    private static SearchSession activeSession;

    private MobileSearchPage() {}

    static Map<String, Cms.Config> snapshotCachedDepotConfigs() {
        synchronized (DEPOT_CONFIG_CACHE) {
            return new LinkedHashMap<String, Cms.Config>(DEPOT_CONFIG_CACHE);
        }
    }

    static void putCachedDepotConfig(String url, Cms.Config cfg) {
        if (url == null || url.trim().isEmpty() || cfg == null) return;
        synchronized (DEPOT_CONFIG_CACHE) {
            DEPOT_CONFIG_CACHE.put(url.trim(), cfg);
        }
    }

    static int resolveSearchGridColumns(float rightPaneWidthDp) {
        if (rightPaneWidthDp >= 560f) return 4;
        if (rightPaneWidthDp >= 380f) return 3;
        return 2;
    }

    /** Pure-JVM reversible site filter toggle: tapping the active site returns {@code ""} (全部). */
    static String toggleSiteFilter(String currentFilter, String tappedSiteKey) {
        String cur = currentFilter == null ? "" : currentFilter;
        String tapped = tappedSiteKey == null ? "" : tappedSiteKey;
        if (tapped.isEmpty() || tapped.equals(cur)) {
            return "";
        }
        return tapped;
    }

    static long beginPage() {
        return PAGE_TOKEN.incrementAndGet();
    }

    static boolean shouldFreezeVisiblePageDuringStream(
            boolean sessionComplete,
            int renderedItemsOnPage,
            int pageSize,
            boolean sameQueryAndFilterAndPage) {
        return !sessionComplete
                && sameQueryAndFilterAndPage
                && renderedItemsOnPage >= Math.max(1, pageSize);
    }

    static boolean isCustomScopeSelected(
            int selectedDepotCount, int selectedSiteCount, int totalDepotCount) {
        if (selectedSiteCount > 0) return true;
        if (selectedDepotCount <= 0) return false;
        return totalDepotCount <= 1 || selectedDepotCount < totalDepotCount;
    }

    static void onPageExit() {
        PAGE_TOKEN.incrementAndGet();
        synchronized (SESSION_LOCK) {
            if (activeSession != null && !activeSession.isComplete()) {
                activeSession.cancelPool();
                if (activeSession.hasHits()) {
                    activeSession.markPreservedOnExit();
                } else {
                    activeSession = null;
                }
            }
        }
    }

    static void invalidateSession() {
        PAGE_TOKEN.incrementAndGet();
        QUERY_SEQ.incrementAndGet();
        SITE_SEARCH_CACHE.clear();
        synchronized (SESSION_LOCK) {
            if (activeSession != null) {
                activeSession.preservedOnExit = false;
                activeSession.cancelPool();
                activeSession = null;
            }
        }
    }

    static void clearCachedResults() {
        invalidateSession();
    }

    static SearchSession startSession(
            long pageToken,
            String keyword,
            boolean privateMode,
            Object config,
            int engineEpoch,
            int generation,
            int totalSites) {
        return startSession(
                pageToken,
                keyword,
                privateMode,
                config,
                engineEpoch,
                generation,
                totalSites,
                false);
    }

    static SearchSession startSession(
            long pageToken,
            String keyword,
            boolean privateMode,
            Object config,
            int engineEpoch,
            int generation,
            int totalSites,
            boolean exactMode) {
        synchronized (SESSION_LOCK) {
            if (activeSession != null) {
                activeSession.cancelPool();
            }
            long currentToken = PAGE_TOKEN.get();
            long effectivePageToken =
                    pageToken == currentToken ? pageToken : PAGE_TOKEN.incrementAndGet();
            long seq = QUERY_SEQ.incrementAndGet();
            activeSession =
                    new SearchSession(
                            seq,
                            effectivePageToken,
                            keyword,
                            privateMode,
                            config,
                            engineEpoch,
                            generation,
                            totalSites,
                            exactMode);
            return activeSession;
        }
    }

    static boolean acceptBatchIfCurrent(
            SearchSession session,
            boolean curPrivate,
            Object curConfig,
            int curEpoch,
            int curGeneration,
            List<Hit> batch) {
        synchronized (SESSION_LOCK) {
            if (session == null || session != activeSession) {
                return false;
            }
            return session.acceptSiteBatch(
                    QUERY_SEQ.get(),
                    PAGE_TOKEN.get(),
                    curPrivate,
                    curConfig,
                    curEpoch,
                    curGeneration,
                    batch);
        }
    }

    static SearchSession cachedSessionFor(boolean curPrivate, Object curConfig, int curEpoch) {
        synchronized (SESSION_LOCK) {
            if (activeSession != null
                    && activeSession.canRenderResults(curPrivate, curConfig, curEpoch)) {
                return activeSession;
            }
            return null;
        }
    }

    static void render(final MobileRootShell shell, final FrameLayout container) {
        final MainActivity a = shell.a;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final long[] pageTokenHolder = {beginPage()};
        final Runnable[] onReattachSync = {null};

        LinearLayout page = a.vertical();
        page.setPadding(a.dp(16), a.statusBarHeight() + a.dp(10), a.dp(16), 0);
        page.addOnAttachStateChangeListener(
                new View.OnAttachStateChangeListener() {
                    @Override
                    public void onViewAttachedToWindow(View v) {
                        if (PAGE_TOKEN.get() != pageTokenHolder[0]) {
                            pageTokenHolder[0] = beginPage();
                        }
                        if (onReattachSync[0] != null) {
                            onReattachSync[0].run();
                        }
                    }

                    @Override
                    public void onViewDetachedFromWindow(View v) {
                        if (PAGE_TOKEN.get() == pageTokenHolder[0]) {
                            onPageExit();
                        }
                    }
                });
        container.addView(page, new FrameLayout.LayoutParams(-1, -1));

        // 1. Borderless Search Input Row (MobileSectionGroup.searchBar + Paste + Search CTA)
        LinearLayout searchRow = a.row();
        searchRow.setGravity(Gravity.CENTER_VERTICAL);

        final EditText input = new EditText(a);
        LinearLayout searchBar = MobileSectionGroup.searchBar(a, input, "搜索电影、剧集、动漫、演员…", null);
        searchRow.addView(searchBar, new LinearLayout.LayoutParams(0, a.dp(42), 1f));

        FrameLayout pasteChip = new FrameLayout(a);
        pasteChip.setBackground(MobileTheme.subtleBg(a, 14));
        pasteChip.setContentDescription("粘贴剪贴板");
        MobileIcons.IconView pasteIcon =
                MobileIcons.create(a, MobileIcons.IC_CLIPBOARD, 17f, p.textSecondary);
        pasteChip.addView(
                pasteIcon, new FrameLayout.LayoutParams(a.dp(17), a.dp(17), Gravity.CENTER));
        MobileMotion.bindPress(pasteChip, 0.92f);
        LinearLayout.LayoutParams pLp = new LinearLayout.LayoutParams(a.dp(40), a.dp(42));
        pLp.leftMargin = a.dp(8);
        searchRow.addView(pasteChip, pLp);

        TextView goBtn = a.text("搜索", 13.5f, p.accentOnFill);
        goBtn.setTypeface(null, Typeface.BOLD);
        goBtn.setGravity(Gravity.CENTER);
        goBtn.setPadding(a.dp(16), 0, a.dp(16), 0);
        goBtn.setBackground(MobileTheme.accentPillBg(a, 14));
        MobileMotion.bindPress(goBtn, 0.94f);
        LinearLayout.LayoutParams goLp = new LinearLayout.LayoutParams(-2, a.dp(42));
        goLp.leftMargin = a.dp(8);
        searchRow.addView(goBtn, goLp);

        page.addView(searchRow, new LinearLayout.LayoutParams(-1, -2));

        // 1b. Fuzzy vs Exact Match mode toggle row (原 7: 精准搜索模式)
        final boolean[] exactMode = {
            a.mobilePrefs().getBoolean(Prefs.MOBILE_SEARCH_EXACT_MODE, false)
        };
        LinearLayout modeRow = a.row();
        modeRow.setGravity(Gravity.CENTER_VERTICAL);
        modeRow.setPadding(0, a.dp(10), 0, a.dp(2));

        final TextView fuzzyPill = a.text("模糊聚合", 12.5f, p.textPrimary);
        fuzzyPill.setSingleLine(true);
        fuzzyPill.setPadding(a.dp(13), a.dp(6), a.dp(13), a.dp(6));
        MobileMotion.bindPress(fuzzyPill, 0.94f);
        LinearLayout.LayoutParams fLp = new LinearLayout.LayoutParams(-2, -2);
        fLp.rightMargin = a.dp(8);
        modeRow.addView(fuzzyPill, fLp);

        final TextView exactPill = a.text("精准匹配", 12.5f, p.textPrimary);
        exactPill.setSingleLine(true);
        exactPill.setPadding(a.dp(13), a.dp(6), a.dp(13), a.dp(6));
        MobileMotion.bindPress(exactPill, 0.94f);
        LinearLayout.LayoutParams eLp = new LinearLayout.LayoutParams(-2, -2);
        eLp.rightMargin = a.dp(8);
        modeRow.addView(exactPill, eLp);

        final TextView modeHint = a.text("", 11.5f, p.textTertiary);
        modeHint.setSingleLine(true);
        modeHint.setEllipsize(TextUtils.TruncateAt.END);
        modeRow.addView(modeHint, new LinearLayout.LayoutParams(0, -2, 1f));

        final TextView aiDiscoverPill;
        if (AiBetaGate.isUnlocked(a)) {
            aiDiscoverPill = a.text("AI 找片", 12f, p.accent);
            aiDiscoverPill.setTypeface(null, Typeface.BOLD);
            aiDiscoverPill.setSingleLine(true);
            aiDiscoverPill.setPadding(a.dp(11), a.dp(6), a.dp(11), a.dp(6));
            aiDiscoverPill.setBackground(
                    a.bg(MobileTheme.withAlpha(p.accent, p.isDark ? 0x26 : 0x16), 999));
            MobileMotion.bindPress(aiDiscoverPill, 0.94f);
            LinearLayout.LayoutParams aiLp = new LinearLayout.LayoutParams(-2, -2);
            aiLp.leftMargin = a.dp(8);
            modeRow.addView(aiDiscoverPill, aiLp);
        } else {
            aiDiscoverPill = null;
        }
        page.addView(modeRow, new LinearLayout.LayoutParams(-1, -2));

        // 1c. Multi-depot / Multi-source scope selector + One-Tap Search All (多仓多源选源 & 一键全搜)
        LinearLayout scopeRow = a.row();
        scopeRow.setGravity(Gravity.CENTER_VERTICAL);
        scopeRow.setPadding(0, a.dp(6), 0, a.dp(2));

        final TextView multiScopeBtn = a.text("多仓选源", 12f, p.textPrimary);
        multiScopeBtn.setTag("search-multi-source-btn");
        multiScopeBtn.setTypeface(null, Typeface.BOLD);
        multiScopeBtn.setSingleLine(true);
        multiScopeBtn.setEllipsize(TextUtils.TruncateAt.END);
        multiScopeBtn.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
        multiScopeBtn.setBackground(MobileTheme.subtleBg(a, 999));
        MobileMotion.bindPress(multiScopeBtn, 0.94f);
        LinearLayout.LayoutParams msLp = new LinearLayout.LayoutParams(-2, -2);
        msLp.rightMargin = a.dp(8);
        scopeRow.addView(multiScopeBtn, msLp);

        final boolean hasMultiDepots =
                a.config != null && a.config.depots != null && a.config.depots.length() > 1;
        final TextView allDepotsBtn = a.text(hasMultiDepots ? "一键全搜 (全仓)" : "一键全搜", 12f, p.accent);
        allDepotsBtn.setTag("search-all-depots-btn");
        allDepotsBtn.setTypeface(null, Typeface.BOLD);
        allDepotsBtn.setSingleLine(true);
        allDepotsBtn.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
        allDepotsBtn.setBackground(
                a.bg(MobileTheme.withAlpha(p.accent, p.isDark ? 0x24 : 0x16), 999));
        MobileMotion.bindPress(allDepotsBtn, 0.94f);
        LinearLayout.LayoutParams adLp = new LinearLayout.LayoutParams(-2, -2);
        adLp.rightMargin = a.dp(8);
        scopeRow.addView(allDepotsBtn, adLp);

        final TextView scopeSummaryTv = a.text("", 11f, p.textTertiary);
        scopeSummaryTv.setSingleLine(true);
        scopeSummaryTv.setEllipsize(TextUtils.TruncateAt.END);
        scopeRow.addView(scopeSummaryTv, new LinearLayout.LayoutParams(0, -2, 1f));
        if (a.config != null && (!a.config.sites.isEmpty() || hasMultiDepots)) {
            page.addView(scopeRow, new LinearLayout.LayoutParams(-1, -2));
        }

        final Runnable updateScopeSummary =
                () -> {
                    int depCount = SELECTED_DEPOT_URLS.size();
                    int siteCount = SELECTED_SITE_KEYS.size();
                    int totalDepots =
                            a.config != null && a.config.depots != null
                                    ? a.config.depots.length()
                                    : 0;
                    boolean customActive = isCustomScopeSelected(depCount, siteCount, totalDepots);
                    if (depCount > 0 && siteCount > 0) {
                        multiScopeBtn.setText("已选 " + depCount + "仓+" + siteCount + "源");
                        scopeSummaryTv.setText("将同步跨仓检索已勾选资源");
                    } else if (depCount > 0 && customActive) {
                        multiScopeBtn.setText("多仓 · " + depCount + " 个子仓");
                        scopeSummaryTv.setText("同步搜索多个多仓子仓库");
                    } else if (siteCount > 0) {
                        multiScopeBtn.setText("多源 · " + siteCount + " 条线路");
                        scopeSummaryTv.setText("仅搜索勾选线路");
                    } else {
                        multiScopeBtn.setText(hasMultiDepots ? "多仓选源" : "勾选片源");
                        scopeSummaryTv.setText(
                                hasMultiDepots ? ("当前仓库 · 共" + totalDepots + "子仓") : "当前全部可用线路");
                    }
                    // Issue #214: Mutually exclusive active pill styling matching 模糊/精准模式
                    multiScopeBtn.setTextColor(customActive ? p.accent : p.textSecondary);
                    multiScopeBtn.setTypeface(null, customActive ? Typeface.BOLD : Typeface.NORMAL);
                    multiScopeBtn.setBackground(MobileTheme.pillBg(a, customActive, 999));

                    allDepotsBtn.setTextColor(!customActive ? p.accent : p.textSecondary);
                    allDepotsBtn.setTypeface(null, !customActive ? Typeface.BOLD : Typeface.NORMAL);
                    allDepotsBtn.setBackground(MobileTheme.pillBg(a, !customActive, 999));
                };
        updateScopeSummary.run();

        final Runnable updateModePills =
                () -> {
                    boolean exact = exactMode[0];
                    fuzzyPill.setTextColor(!exact ? p.accent : p.textSecondary);
                    fuzzyPill.setTypeface(null, !exact ? Typeface.BOLD : Typeface.NORMAL);
                    fuzzyPill.setBackground(MobileTheme.pillBg(a, !exact, 999));
                    exactPill.setTextColor(exact ? p.accent : p.textSecondary);
                    exactPill.setTypeface(null, exact ? Typeface.BOLD : Typeface.NORMAL);
                    exactPill.setBackground(MobileTheme.pillBg(a, exact, 999));
                    modeHint.setText(exact ? "仅保留原始完整片名完全一致的结果" : "精确命中优先 · 跨源聚合");
                };
        updateModePills.run();

        // 2. History chips + status row
        final LinearLayout historySection = a.vertical();
        historySection.setPadding(0, a.dp(10), 0, a.dp(4));
        page.addView(historySection, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout statusRow = a.row();
        statusRow.setGravity(Gravity.CENTER_VERTICAL);
        statusRow.setPadding(a.dp(2), a.dp(6), a.dp(2), a.dp(6));

        final TextView statusText = a.text("", 12.5f, p.textSecondary);
        statusText.setMaxLines(2);
        statusText.setEllipsize(TextUtils.TruncateAt.END);
        statusRow.addView(statusText, new LinearLayout.LayoutParams(0, -2, 1f));

        final TextView pauseResumeBtn = a.text("暂停", 11.5f, p.accent);
        pauseResumeBtn.setTag("search-pause-resume-btn");
        pauseResumeBtn.setTypeface(null, Typeface.BOLD);
        pauseResumeBtn.setSingleLine(true);
        pauseResumeBtn.setPadding(a.dp(11), a.dp(4.5f), a.dp(11), a.dp(4.5f));
        pauseResumeBtn.setBackground(
                a.bg(MobileTheme.withAlpha(p.accent, p.isDark ? 0x28 : 0x16), 999));
        pauseResumeBtn.setVisibility(View.GONE);
        MobileMotion.bindPress(pauseResumeBtn, 0.93f);
        LinearLayout.LayoutParams prLp = new LinearLayout.LayoutParams(-2, -2);
        prLp.leftMargin = a.dp(6);
        statusRow.addView(pauseResumeBtn, prLp);

        final TextView stopBtn = a.text("结束", 11.5f, p.danger);
        stopBtn.setTag("search-stop-btn");
        stopBtn.setTypeface(null, Typeface.BOLD);
        stopBtn.setSingleLine(true);
        stopBtn.setPadding(a.dp(11), a.dp(4.5f), a.dp(11), a.dp(4.5f));
        stopBtn.setBackground(a.bg(MobileTheme.withAlpha(p.danger, p.isDark ? 0x2A : 0x16), 999));
        stopBtn.setVisibility(View.GONE);
        MobileMotion.bindPress(stopBtn, 0.93f);
        LinearLayout.LayoutParams stBtnLp = new LinearLayout.LayoutParams(-2, -2);
        stBtnLp.leftMargin = a.dp(6);
        statusRow.addView(stopBtn, stBtnLp);

        page.addView(statusRow, new LinearLayout.LayoutParams(-1, -2));

        // 3. Results area (either Top Filter Pills + Vertical Scroll, or Left Sidebar + Right List)
        final FrameLayout resultsStage = new FrameLayout(a);
        page.addView(resultsStage, new LinearLayout.LayoutParams(-1, 0, 1f));

        final SearchSession[] displayedSession = {null};
        final IncrementalResultPlan renderPlan = new IncrementalResultPlan();
        final LinearLayout[] filterContainerRef = {null};
        final LinearLayout[] listContainerRef = {null};
        final ScrollView[] listScrollRef = {null};
        final LinearLayout[] pagerRowRef = {null};
        final long[] renderedQuerySeq = {-1L};
        final String[] renderedFilterKey = {""};
        final int[] renderedPageIdx = {-1};
        final int[] renderedPageItemCount = {0};
        final TextView[] allFilterChipRef = {null};
        final Map<String, TextView> siteFilterChips = new LinkedHashMap<>();
        final long[] mountedStageQuerySeq = {-1L};
        final boolean[] mountedStageSidebar = {DEFAULT_SEARCH_SIDEBAR};
        final Runnable[] runSearch = new Runnable[1];
        final int bottomPad = a.navigationBarHeight() + a.dp(106);

        final Runnable syncSearchControls =
                () -> {
                    SearchSession s = displayedSession[0];
                    if (s == null || s.cancelled || !s.isActive()) {
                        pauseResumeBtn.setVisibility(View.GONE);
                        stopBtn.setVisibility(View.GONE);
                        return;
                    }
                    pauseResumeBtn.setVisibility(View.VISIBLE);
                    stopBtn.setVisibility(View.VISIBLE);
                    if (s.paused) {
                        pauseResumeBtn.setText("继续");
                        pauseResumeBtn.setTextColor(p.accentOnFill);
                        pauseResumeBtn.setBackground(MobileTheme.accentPillBg(a, 999));
                    } else {
                        pauseResumeBtn.setText("暂停");
                        pauseResumeBtn.setTextColor(p.accent);
                        pauseResumeBtn.setBackground(
                                a.bg(MobileTheme.withAlpha(p.accent, p.isDark ? 0x28 : 0x16), 999));
                    }
                };

        pauseResumeBtn.setOnClickListener(
                v -> {
                    SearchSession s = displayedSession[0];
                    if (s == null || !s.isActive()) return;
                    if (s.paused) {
                        s.resume();
                    } else {
                        s.pause();
                    }
                    statusText.setText(s.status());
                    syncSearchControls.run();
                });

        final Runnable rebuildResults =
                new Runnable() {
                    @Override
                    public void run() {
                        final SearchSession session = displayedSession[0];
                        syncSearchControls.run();
                        if (session == null
                                || !session.canRenderResults(
                                        a.privateMode, a.config, a.engineEpoch)) {
                            renderPlan.reset();
                            mountedStageQuerySeq[0] = -1L;
                            filterContainerRef[0] = null;
                            listContainerRef[0] = null;
                            listScrollRef[0] = null;
                            pagerRowRef[0] = null;
                            renderedQuerySeq[0] = -1L;
                            renderedFilterKey[0] = "";
                            renderedPageIdx[0] = -1;
                            renderedPageItemCount[0] = 0;
                            allFilterChipRef[0] = null;
                            siteFilterChips.clear();
                            resultsStage.removeAllViews();
                            return;
                        }
                        statusText.setText(session.status());
                        // Append-only snapshot: preserve arrival order so already-displayed cards
                        // and scroll positions NEVER jump back to the top when new sources finish!
                        List<Hit> snapshot = session.snapshotHits();
                        if (snapshot.isEmpty()) {
                            renderPlan.reset();
                            mountedStageQuerySeq[0] = -1L;
                            filterContainerRef[0] = null;
                            listContainerRef[0] = null;
                            listScrollRef[0] = null;
                            pagerRowRef[0] = null;
                            renderedQuerySeq[0] = -1L;
                            renderedFilterKey[0] = "";
                            renderedPageIdx[0] = -1;
                            renderedPageItemCount[0] = 0;
                            allFilterChipRef[0] = null;
                            siteFilterChips.clear();
                            resultsStage.removeAllViews();
                            if (session.isComplete()) {
                                renderZeroHitsEmpty(shell, resultsStage, session.keyword);
                            }
                            return;
                        }

                        Map<String, Integer> siteCounts = new LinkedHashMap<>();
                        Map<String, String> siteNames = new LinkedHashMap<>();
                        for (Hit h : snapshot) {
                            Integer prev = siteCounts.get(h.site.key);
                            siteCounts.put(h.site.key, (prev == null ? 0 : prev) + 1);
                            siteNames.put(h.site.key, h.site.name);
                        }
                        String curFilter = session.selectedSiteFilter();
                        if (!curFilter.isEmpty() && !siteCounts.containsKey(curFilter)) {
                            session.setSelectedSiteFilter("");
                            curFilter = "";
                        }

                        boolean useSidebar =
                                a.mobilePrefs()
                                        .getBoolean(
                                                Prefs.SEARCH_PLATFORM_SIDEBAR,
                                                DEFAULT_SEARCH_SIDEBAR);
                        float density = Math.max(1f, a.getResources().getDisplayMetrics().density);
                        float pageInnerDp = (a.windowWidth() / density) - 32f;
                        int gridCols =
                                useSidebar
                                        ? resolveSearchGridColumns(
                                                Math.max(180f, pageInnerDp - 104f))
                                        : resolveSearchGridColumns(Math.max(220f, pageInnerDp));
                        IncrementalResultPlan.Diff diff =
                                renderPlan.planUpdate(
                                        session.querySeq,
                                        curFilter,
                                        useSidebar,
                                        session.exactMode,
                                        snapshot.size());
                        boolean sameQueryAndPage =
                                !diff.fullRebuild
                                        && renderedQuerySeq[0] == session.querySeq
                                        && renderedFilterKey[0].equals(curFilter)
                                        && renderedPageIdx[0] == session.resultPage;
                        boolean userScrolledCurrentFullPage =
                                sameQueryAndPage
                                        && renderedPageItemCount[0] >= RESULTS_PER_PAGE
                                        && listScrollRef[0] != null
                                        && listScrollRef[0].getScrollY() > a.dp(8);
                        boolean freezeCurrentPage =
                                listContainerRef[0] != null
                                        && (shouldFreezeVisiblePageDuringStream(
                                                        session.isComplete(),
                                                        renderedPageItemCount[0],
                                                        RESULTS_PER_PAGE,
                                                        sameQueryAndPage)
                                                || userScrolledCurrentFullPage
                                                || (sameQueryAndPage
                                                        && renderedPageItemCount[0]
                                                                >= RESULTS_PER_PAGE));

                        // Always stream incrementally in BOTH fuzzy and exact modes so scrolling
                        // either the site sidebar or the results grid NEVER snaps back to top.
                        boolean allowIncremental = !diff.fullRebuild;
                        boolean stageMountedForQuery =
                                mountedStageQuerySeq[0] == session.querySeq
                                        && mountedStageSidebar[0] == useSidebar
                                        && filterContainerRef[0] != null
                                        && listContainerRef[0] != null;

                        if (stageMountedForQuery) {
                            // Keep BOTH ScrollViews alive: update site counts & highlights
                            // in-place,
                            // append new routes to the bottom of leftSv, and stream new hits to the
                            // bottom of rightSv without ever jumping back to top.
                            updateFilterChipsInPlace(
                                    a,
                                    allFilterChipRef[0],
                                    filterContainerRef[0],
                                    siteFilterChips,
                                    siteCounts,
                                    siteNames,
                                    snapshot.size(),
                                    curFilter,
                                    useSidebar,
                                    session,
                                    this);
                            int filteredTotal = countFilteredHits(snapshot, curFilter);
                            if (freezeCurrentPage) {
                                updatePaginationFooterInPlace(
                                        a,
                                        listContainerRef[0],
                                        pagerRowRef,
                                        filteredTotal,
                                        session,
                                        this);
                                return;
                            }
                            if (allowIncremental && sameQueryAndPage && session.resultPage == 0) {
                                int remainingRoom =
                                        Math.max(0, RESULTS_PER_PAGE - renderedPageItemCount[0]);
                                if (remainingRoom > 0) {
                                    if (pagerRowRef[0] != null) {
                                        listContainerRef[0].removeView(pagerRowRef[0]);
                                        pagerRowRef[0] = null;
                                    }
                                    int appended =
                                            populateHitRowsRange(
                                                    a,
                                                    listContainerRef[0],
                                                    snapshot,
                                                    diff.appendFromIndex,
                                                    curFilter,
                                                    gridCols,
                                                    remainingRoom);
                                    renderedPageItemCount[0] += appended;
                                }
                                if (filteredTotal > RESULTS_PER_PAGE) {
                                    updatePaginationFooterInPlace(
                                            a,
                                            listContainerRef[0],
                                            pagerRowRef,
                                            filteredTotal,
                                            session,
                                            this);
                                }
                                return;
                            }
                            // User explicitly switched site filter or pagination page: keep leftSv
                            // scroll intact and update only the right list pane.
                            listContainerRef[0].removeAllViews();
                            pagerRowRef[0] = null;
                            renderedPageItemCount[0] =
                                    populateResultPage(
                                            a,
                                            listContainerRef[0],
                                            snapshot,
                                            curFilter,
                                            gridCols,
                                            session,
                                            pagerRowRef,
                                            this);
                            renderedQuerySeq[0] = session.querySeq;
                            renderedFilterKey[0] = curFilter;
                            renderedPageIdx[0] = session.resultPage;
                            if (listScrollRef[0] != null) {
                                listScrollRef[0].scrollTo(0, 0);
                            }
                            return;
                        }

                        final int preservedScrollY =
                                sameQueryAndPage && listScrollRef[0] != null
                                        ? listScrollRef[0].getScrollY()
                                        : 0;
                        resultsStage.removeAllViews();
                        siteFilterChips.clear();
                        pagerRowRef[0] = null;
                        mountedStageQuerySeq[0] = session.querySeq;
                        mountedStageSidebar[0] = useSidebar;
                        if (useSidebar) {
                            LinearLayout split = a.row();
                            resultsStage.addView(split, new FrameLayout.LayoutParams(-1, -1));

                            ScrollView leftSv = new ScrollView(a);
                            leftSv.setTag("search-site-scroll");
                            leftSv.setVerticalScrollBarEnabled(false);
                            LinearLayout leftCol = a.vertical();
                            leftCol.setPadding(0, a.dp(4), a.dp(8), bottomPad);
                            allFilterChipRef[0] =
                                    addPlatformFilterItem(
                                            a,
                                            leftCol,
                                            "全部 (" + snapshot.size() + ")",
                                            curFilter.isEmpty(),
                                            true,
                                            () -> {
                                                session.setSelectedSiteFilter("");
                                                run();
                                            });
                            for (Map.Entry<String, Integer> e : siteCounts.entrySet()) {
                                final String sKey = e.getKey();
                                TextView chip =
                                        addPlatformFilterItem(
                                                a,
                                                leftCol,
                                                siteNames.get(sKey) + " (" + e.getValue() + ")",
                                                sKey.equals(curFilter),
                                                true,
                                                () -> {
                                                    session.setSelectedSiteFilter(
                                                            toggleSiteFilter(
                                                                    session.selectedSiteFilter(),
                                                                    sKey));
                                                    run();
                                                });
                                siteFilterChips.put(sKey, chip);
                            }
                            leftSv.addView(leftCol);
                            split.addView(leftSv, new LinearLayout.LayoutParams(a.dp(96), -1));

                            ScrollView rightSv = new ScrollView(a);
                            rightSv.setTag("search-result-scroll");
                            rightSv.setVerticalScrollBarEnabled(false);
                            shell.bindScrollBehavior(rightSv);
                            LinearLayout rightCol = a.vertical();
                            rightCol.setPadding(a.dp(4), a.dp(4), 0, bottomPad);
                            renderedPageItemCount[0] =
                                    populateResultPage(
                                            a,
                                            rightCol,
                                            snapshot,
                                            curFilter,
                                            gridCols,
                                            session,
                                            pagerRowRef,
                                            this);
                            rightSv.addView(rightCol);
                            split.addView(rightSv, new LinearLayout.LayoutParams(0, -1, 1f));
                            filterContainerRef[0] = leftCol;
                            listContainerRef[0] = rightCol;
                            listScrollRef[0] = rightSv;
                        } else {
                            LinearLayout vBox = a.vertical();
                            resultsStage.addView(vBox, new FrameLayout.LayoutParams(-1, -1));

                            HorizontalScrollView topHsv = new HorizontalScrollView(a);
                            topHsv.setHorizontalScrollBarEnabled(false);
                            topHsv.setPadding(0, a.dp(2), 0, a.dp(8));
                            LinearLayout chipRow = a.row();
                            allFilterChipRef[0] =
                                    addPlatformFilterItem(
                                            a,
                                            chipRow,
                                            "全部 (" + snapshot.size() + ")",
                                            curFilter.isEmpty(),
                                            false,
                                            () -> {
                                                session.setSelectedSiteFilter("");
                                                run();
                                            });
                            for (Map.Entry<String, Integer> e : siteCounts.entrySet()) {
                                final String sKey = e.getKey();
                                TextView chip =
                                        addPlatformFilterItem(
                                                a,
                                                chipRow,
                                                siteNames.get(sKey) + " · " + e.getValue(),
                                                sKey.equals(curFilter),
                                                false,
                                                () -> {
                                                    session.setSelectedSiteFilter(
                                                            toggleSiteFilter(
                                                                    session.selectedSiteFilter(),
                                                                    sKey));
                                                    run();
                                                });
                                siteFilterChips.put(sKey, chip);
                            }
                            topHsv.addView(chipRow);
                            vBox.addView(topHsv, new LinearLayout.LayoutParams(-1, -2));

                            ScrollView listSv = new ScrollView(a);
                            listSv.setTag("search-result-scroll");
                            listSv.setVerticalScrollBarEnabled(false);
                            shell.bindScrollBehavior(listSv);
                            LinearLayout listCol = a.vertical();
                            listCol.setPadding(0, a.dp(2), 0, bottomPad);
                            renderedPageItemCount[0] =
                                    populateResultPage(
                                            a,
                                            listCol,
                                            snapshot,
                                            curFilter,
                                            gridCols,
                                            session,
                                            pagerRowRef,
                                            this);
                            listSv.addView(listCol);
                            vBox.addView(listSv, new LinearLayout.LayoutParams(-1, 0, 1f));
                            filterContainerRef[0] = chipRow;
                            listContainerRef[0] = listCol;
                            listScrollRef[0] = listSv;
                        }
                        renderedQuerySeq[0] = session.querySeq;
                        renderedFilterKey[0] = curFilter;
                        renderedPageIdx[0] = session.resultPage;
                        if (preservedScrollY > 0 && listScrollRef[0] != null) {
                            final ScrollView svTarget = listScrollRef[0];
                            svTarget.post(() -> svTarget.scrollTo(0, preservedScrollY));
                        }
                    }
                };

        stopBtn.setOnClickListener(
                v -> {
                    SearchSession s = displayedSession[0];
                    if (s == null || !s.isActive()) return;
                    s.stop();
                    statusText.setText(s.status());
                    syncSearchControls.run();
                    if (s.snapshotHits().isEmpty()) {
                        rebuildResults.run();
                    }
                });

        final Runnable renderHistory =
                new Runnable() {
                    @Override
                    public void run() {
                        historySection.removeAllViews();
                        if (a.privateMode) return;
                        List<String> hist = readSearchHistory(a);
                        if (hist.isEmpty()) return;
                        LinearLayout hRow = a.row();
                        hRow.setGravity(Gravity.CENTER_VERTICAL);
                        TextView hTitle = a.text("最近搜索", 12.5f, p.textSecondary);
                        hTitle.setTypeface(null, Typeface.BOLD);
                        hRow.addView(hTitle, new LinearLayout.LayoutParams(0, -2, 1f));

                        TextView clear = a.text("清空", 12.5f, p.danger);
                        clear.setTypeface(null, Typeface.BOLD);
                        MobileMotion.bindPress(clear, 0.94f);
                        clear.setOnClickListener(
                                v ->
                                        MobileBottomSheet.showConfirm(
                                                a,
                                                "清空搜索历史？",
                                                "将移除全部 " + hist.size() + " 条最近搜索记录。",
                                                "清空历史",
                                                true,
                                                () -> {
                                                    if (!a.privateMode && a.prefs != null) {
                                                        a.prefs
                                                                .edit()
                                                                .remove(Prefs.GLOBAL_SEARCH_HISTORY)
                                                                .apply();
                                                    }
                                                    run();
                                                }));
                        hRow.addView(clear);
                        historySection.addView(hRow);

                        HorizontalScrollView hsv = new HorizontalScrollView(a);
                        hsv.setHorizontalScrollBarEnabled(false);
                        hsv.setPadding(0, a.dp(8), 0, 0);
                        LinearLayout pills = a.row();
                        for (final String kw : hist) {
                            TextView chip = a.text(kw, 12.5f, p.textPrimary);
                            chip.setPadding(a.dp(13), a.dp(6), a.dp(13), a.dp(6));
                            chip.setBackground(MobileTheme.subtleBg(a, 999));
                            MobileMotion.bindPress(chip, 0.94f);
                            chip.setOnClickListener(
                                    v -> {
                                        input.setText(kw);
                                        input.setSelection(kw.length());
                                        runSearch[0].run();
                                    });
                            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
                            lp.rightMargin = a.dp(8);
                            pills.addView(chip, lp);
                        }
                        hsv.addView(pills);
                        historySection.addView(hsv);
                    }
                };

        final ResolvedSearchRunner runWithSites =
                (q, activeConfig, sites) -> {
                    if (a.isFinishing()
                            || a.isDestroyed()
                            || a.config != activeConfig
                            || pageTokenHolder[0] != PAGE_TOKEN.get()) {
                        return;
                    }
                    final boolean skipUtility = SELECTED_SITE_KEYS.isEmpty();
                    final Set<String> warmKeys = new LinkedHashSet<>();
                    for (Cms.Site cand : sites) {
                        if (SourceController.hasWarmEngine(a, cand)) {
                            warmKeys.add(cand.key);
                        }
                    }
                    final String prefSiteKey =
                            a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "";
                    final List<Cms.Site> searchable =
                            orderSitesForFastSearch(
                                    SourcePreferences.prioritized(a, sites),
                                    prefSiteKey,
                                    warmKeys,
                                    skipUtility);
                    if (searchable.isEmpty()) {
                        invalidateSession();
                        displayedSession[0] = null;
                        statusText.setText("当前勾选的仓库/片源中没有可搜索的线路");
                        syncSearchControls.run();
                        renderZeroHitsEmpty(shell, resultsStage, q);
                        return;
                    }

                    final SearchSession session =
                            startSession(
                                    pageTokenHolder[0],
                                    q,
                                    a.privateMode,
                                    a.config,
                                    a.engineEpoch,
                                    a.generation,
                                    searchable.size(),
                                    exactMode[0]);
                    pageTokenHolder[0] = session.pageToken;
                    displayedSession[0] = session;
                    statusText.setText(session.status());
                    syncSearchControls.run();

                    final boolean lowHeap = SourceController.isConstrainedHeap(a);
                    final int configuredThreads =
                            Math.max(
                                    2,
                                    Math.min(
                                            lowHeap ? 6 : 14,
                                            a.prefs.getInt(Prefs.SEARCH_THREADS, 10)));
                    final int poolCap = lowHeap ? 10 : 22;
                    SearchCoordinator.onLowMemoryHook =
                            () -> {
                                ImmersivePoster.trimMemory(
                                        android.content.ComponentCallbacks2
                                                .TRIM_MEMORY_RUNNING_CRITICAL);
                                SourceController.trimIdleSearchEngines(a);
                            };
                    SearchCoordinator.configureMaxPoolThreads(poolCap);
                    SearchCoordinator.configureThreads(configuredThreads);
                    final int timeoutSec =
                            Prefs.clampSearchTimeoutSeconds(
                                    a.prefs.getInt(Prefs.SEARCH_TIMEOUT, 12));
                    final long perSourceTimeoutMs =
                            searchable.size() >= 30
                                    ? Math.min(timeoutSec * 1000L, 8000L)
                                    : Math.min(timeoutSec * 1000L, 10000L);
                    final long sessionTimeoutMs =
                            SearchCoordinator.computeSessionTimeoutMs(
                                    searchable.size(), perSourceTimeoutMs, poolCap);
                    final TvSearchContext searchCtx =
                            new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
                    final boolean filterSpam = searchable.size() > 1;
                    final String normalizedCacheQuery = SearchRanking.normalizeFuzzyTitle(q);
                    final boolean[] uiRefreshPending = {false};
                    final long[] lastUiRefreshMs = {0L};
                    final Runnable flushUi =
                            () -> {
                                uiRefreshPending[0] = false;
                                if (a.isFinishing() || a.isDestroyed() || a.switchingPrivacy) {
                                    return;
                                }
                                if (displayedSession[0] != session || session.cancelled) {
                                    return;
                                }
                                lastUiRefreshMs[0] = android.os.SystemClock.uptimeMillis();
                                statusText.setText(session.status());
                                rebuildResults.run();
                            };

                    final SearchCoordinator coordinator =
                            new SearchCoordinator(
                                    (site, query) -> {
                                        boolean quick = site.quickSearch;
                                        String cacheKey =
                                                searchCtx.engineEpoch
                                                        + ":"
                                                        + (session.privateMode ? "1" : "0")
                                                        + ":"
                                                        + site.key
                                                        + ":"
                                                        + (quick ? "q" : "f")
                                                        + ":"
                                                        + normalizedCacheQuery;
                                        CachedSiteVideos cached = SITE_SEARCH_CACHE.get(cacheKey);
                                        long nowMs = System.currentTimeMillis();
                                        if (cached != null
                                                && (nowMs - cached.storedAtMs)
                                                        < SITE_SEARCH_CACHE_TTL_MS) {
                                            return cached.videos;
                                        }
                                        long startNs = System.nanoTime();
                                        String prevExtSite =
                                                MainActivity.ACTIVE_EXTENSION_SITE_KEY.get();
                                        MainActivity.ACTIVE_EXTENSION_SITE_KEY.set(site.key);
                                        a.beginBackgroundRace();
                                        try {
                                            List<Cms.Video> vids =
                                                    Cms.listing(
                                                                    SourceController.engine(
                                                                                    a, site,
                                                                                    searchCtx)
                                                                            .search(
                                                                                    query, 1,
                                                                                    quick))
                                                            .videos;
                                            long elapsedMs =
                                                    TimeUnit.NANOSECONDS.toMillis(
                                                            System.nanoTime() - startNs);
                                            recordSiteSearchMetric(site.key, elapsedMs, true);
                                            List<Cms.Video> immutable =
                                                    vids == null || vids.isEmpty()
                                                            ? Collections.<Cms.Video>emptyList()
                                                            : Collections.unmodifiableList(
                                                                    new ArrayList<>(vids));
                                            SITE_SEARCH_CACHE.put(
                                                    cacheKey,
                                                    new CachedSiteVideos(
                                                            System.currentTimeMillis(), immutable));
                                            return immutable;
                                        } catch (Exception err) {
                                            long elapsedMs =
                                                    TimeUnit.NANOSECONDS.toMillis(
                                                            System.nanoTime() - startNs);
                                            recordSiteSearchMetric(site.key, elapsedMs, false);
                                            throw err;
                                        } finally {
                                            a.endBackgroundRace();
                                            if (prevExtSite == null) {
                                                MainActivity.ACTIVE_EXTENSION_SITE_KEY.remove();
                                            } else {
                                                MainActivity.ACTIVE_EXTENSION_SITE_KEY.set(
                                                        prevExtSite);
                                            }
                                        }
                                    },
                                    (site, videos, outcome) -> {
                                        if (outcome == SearchCoordinator.Outcome.TIMEOUT
                                                || outcome == SearchCoordinator.Outcome.FAILED) {
                                            recordSiteSearchMetric(
                                                    site.key, perSourceTimeoutMs, false);
                                        }
                                        final List<Hit> preparedHits;
                                        if (videos != null && !videos.isEmpty()) {
                                            List<Hit> rawHits = new ArrayList<>(videos.size());
                                            for (Cms.Video v : videos) {
                                                rawHits.add(new Hit(site, v));
                                            }
                                            preparedHits =
                                                    prepareIncomingSiteBatch(
                                                            rawHits,
                                                            session.keyword,
                                                            session.exactMode,
                                                            filterSpam);
                                        } else {
                                            preparedHits = Collections.emptyList();
                                        }
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()
                                                            || a.isDestroyed()
                                                            || a.switchingPrivacy) {
                                                        return;
                                                    }
                                                    if (!acceptBatchIfCurrent(
                                                            session,
                                                            a.privateMode,
                                                            a.config,
                                                            a.engineEpoch,
                                                            a.generation,
                                                            preparedHits)) {
                                                        return;
                                                    }
                                                    displayedSession[0] = session;
                                                    statusText.setText(session.status());
                                                    syncSearchControls.run();
                                                    if (searchable.size() < 40
                                                            || session.isComplete()) {
                                                        a.ui.removeCallbacks(flushUi);
                                                        uiRefreshPending[0] = false;
                                                        lastUiRefreshMs[0] =
                                                                android.os.SystemClock
                                                                        .uptimeMillis();
                                                        rebuildResults.run();
                                                    } else if (!uiRefreshPending[0]) {
                                                        long elapsed =
                                                                android.os.SystemClock
                                                                                .uptimeMillis()
                                                                        - lastUiRefreshMs[0];
                                                        if (elapsed >= 90L) {
                                                            lastUiRefreshMs[0] =
                                                                    android.os.SystemClock
                                                                            .uptimeMillis();
                                                            rebuildResults.run();
                                                        } else {
                                                            uiRefreshPending[0] = true;
                                                            a.ui.postDelayed(
                                                                    flushUi,
                                                                    Math.max(16L, 90L - elapsed));
                                                        }
                                                    }
                                                });
                                    },
                                    perSourceTimeoutMs,
                                    sessionTimeoutMs,
                                    32,
                                    poolCap);
                    session.coordinator = coordinator;
                    if (session.cancelled) {
                        coordinator.close();
                        return;
                    }
                    coordinator.start(searchable, q);
                };

        runSearch[0] =
                () -> {
                    final String q = input.getText().toString().trim();
                    if (q.isEmpty()) {
                        MobileMotion.shakeInvalid(input);
                        a.toast("请输入搜索关键词");
                        return;
                    }
                    if (a.config == null || a.config.sites.isEmpty()) {
                        UiWidgets.showMobileImportDialog(a);
                        return;
                    }
                    hideSoftKeyboard(a, input);
                    saveSearchHistory(a, q);
                    renderHistory.run();

                    renderPlan.reset();
                    mountedStageQuerySeq[0] = -1L;
                    filterContainerRef[0] = null;
                    listContainerRef[0] = null;
                    listScrollRef[0] = null;
                    pagerRowRef[0] = null;
                    renderedQuerySeq[0] = -1L;
                    renderedFilterKey[0] = "";
                    renderedPageIdx[0] = -1;
                    renderedPageItemCount[0] = 0;
                    allFilterChipRef[0] = null;
                    siteFilterChips.clear();
                    resultsStage.removeAllViews();

                    final Cms.Config activeConfig = a.config;
                    if (!SELECTED_DEPOT_URLS.isEmpty() && activeConfig.depots != null) {
                        statusText.setText("正在同步加载勾选的 " + SELECTED_DEPOT_URLS.size() + " 个子仓库…");
                    } else {
                        statusText.setText("正在准备片源列表…");
                    }
                    resolveSearchTargetsAsync(
                            a, activeConfig, sites -> runWithSites.start(q, activeConfig, sites));
                };

        View.OnClickListener switchMode =
                v -> {
                    boolean nextExact = v == exactPill;
                    if (exactMode[0] == nextExact) return;
                    exactMode[0] = nextExact;
                    a.mobilePrefs()
                            .edit()
                            .putBoolean(Prefs.MOBILE_SEARCH_EXACT_MODE, nextExact)
                            .apply();
                    updateModePills.run();
                    String curKeyword = input.getText().toString().trim();
                    if (!curKeyword.isEmpty()) {
                        // Cancel any in-flight query from the previous mode immediately so stale
                        // batches can never mix into the newly selected mode.
                        runSearch[0].run();
                    } else {
                        invalidateSession();
                        displayedSession[0] = null;
                        statusText.setText("");
                        rebuildResults.run();
                    }
                };
        fuzzyPill.setOnClickListener(switchMode);
        exactPill.setOnClickListener(switchMode);
        multiScopeBtn.setOnClickListener(
                v ->
                        showMultiSourceSelectorSheet(
                                a,
                                updateScopeSummary,
                                () -> {
                                    // Issue #214: Immediately run search after confirming selected
                                    // sources when keyword is non-empty.
                                    String curKeyword = input.getText().toString().trim();
                                    if (!curKeyword.isEmpty()) {
                                        runSearch[0].run();
                                    }
                                }));
        allDepotsBtn.setOnClickListener(
                v -> {
                    SELECTED_SITE_KEYS.clear();
                    SELECTED_DEPOT_URLS.clear();
                    if (a.config != null && a.config.depots != null) {
                        for (int i = 0; i < a.config.depots.length(); i++) {
                            JSONObject dep = a.config.depots.optJSONObject(i);
                            String u = dep == null ? "" : dep.optString("url", "").trim();
                            if (!u.isEmpty()) SELECTED_DEPOT_URLS.add(u);
                        }
                    }
                    updateScopeSummary.run();
                    String curKeyword = input.getText().toString().trim();
                    if (curKeyword.isEmpty()) {
                        a.toast("已选中全部仓库，输入关键词后立即全搜");
                        input.requestFocus();
                        showSoftKeyboard(a, input);
                    } else {
                        runSearch[0].run();
                    }
                });
        if (aiDiscoverPill != null) {
            aiDiscoverPill.setOnClickListener(
                    v ->
                            AiCinemaCopilot.showDiscoverySheet(
                                    a,
                                    pickedTitle -> {
                                        if (pickedTitle == null || pickedTitle.trim().isEmpty()) {
                                            return;
                                        }
                                        String cleanTitle = pickedTitle.trim();
                                        input.setText(cleanTitle);
                                        input.setSelection(cleanTitle.length());
                                        runSearch[0].run();
                                    }));
        }

        goBtn.setOnClickListener(v -> runSearch[0].run());
        input.setOnEditorActionListener(
                (v, actionId, event) -> {
                    if (actionId == EditorInfo.IME_ACTION_SEARCH
                            || (event != null
                                    && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                                    && event.getAction() == KeyEvent.ACTION_DOWN)) {
                        runSearch[0].run();
                        return true;
                    }
                    return false;
                });
        pasteChip.setOnClickListener(
                v -> {
                    ClipboardManager cm =
                            (ClipboardManager) a.getSystemService(Context.CLIPBOARD_SERVICE);
                    if (cm != null && cm.hasPrimaryClip()) {
                        ClipData clip = cm.getPrimaryClip();
                        if (clip != null
                                && clip.getItemCount() > 0
                                && clip.getItemAt(0).getText() != null) {
                            String txt = clip.getItemAt(0).getText().toString().trim();
                            if (!txt.isEmpty()) {
                                input.setText(txt);
                                input.setSelection(txt.length());
                                runSearch[0].run();
                                return;
                            }
                        }
                    }
                    MobileMotion.shakeInvalid(pasteChip);
                    a.toast("剪贴板为空");
                });

        renderHistory.run();
        onReattachSync[0] =
                () -> {
                    SearchSession cur = displayedSession[0];
                    if (cur != null
                            && cur.canRenderResults(a.privateMode, a.config, a.engineEpoch)) {
                        statusText.setText(cur.status());
                    }
                };

        if (!MobileRootShell.pendingSearchKeyword.isEmpty()) {
            String kw = MobileRootShell.pendingSearchKeyword;
            MobileRootShell.pendingSearchKeyword = "";
            input.setText(kw);
            input.setSelection(kw.length());
            runSearch[0].run();
        } else {
            SearchSession cached = cachedSessionFor(a.privateMode, a.config, a.engineEpoch);
            if (cached != null && !cached.keyword.isEmpty() && cached.exactMode == exactMode[0]) {
                displayedSession[0] = cached;
                input.setText(cached.keyword);
                statusText.setText(cached.status());
                rebuildResults.run();
            } else {
                // Fresh empty Search tab: auto-focus input so user can start typing immediately
                input.post(
                        () -> {
                            if (!a.isFinishing() && UiCompat.isAttached(input)) {
                                input.requestFocus();
                                showSoftKeyboard(a, input);
                            }
                        });
            }
        }
    }

    private static void renderZeroHitsEmpty(
            MobileRootShell shell, FrameLayout stage, String keyword) {
        MainActivity a = shell.a;
        MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout box = a.vertical();
        box.setGravity(Gravity.CENTER_HORIZONTAL);
        box.setPadding(a.dp(24), a.dp(48), a.dp(24), a.dp(48));

        FrameLayout badge = MobileIcons.badge(a, MobileIcons.IC_SEARCH, p.textSecondary, 50, 24);
        box.addView(badge, new LinearLayout.LayoutParams(a.dp(50), a.dp(50)));
        a.gap(box, 14);

        String titleStr =
                (keyword == null || keyword.isEmpty())
                        ? "暂未找到匹配影片"
                        : ("未找到与「" + keyword + "」相关的影片");
        TextView head = a.text(titleStr, 15.5f, p.textPrimary);
        head.setTypeface(null, Typeface.BOLD);
        head.setGravity(Gravity.CENTER);
        box.addView(head);
        a.gap(box, 6);

        TextView hint = a.text("可尝试缩短关键词，或切换其他片源后再试", 13f, p.textSecondary);
        hint.setGravity(Gravity.CENTER);
        box.addView(hint);
        a.gap(box, 18);

        TextView switchBtn = a.text("切换片源", 13.5f, p.accentOnFill);
        switchBtn.setTypeface(null, Typeface.BOLD);
        switchBtn.setGravity(Gravity.CENTER);
        switchBtn.setPadding(a.dp(22), a.dp(10), a.dp(22), a.dp(10));
        switchBtn.setBackground(MobileTheme.accentPillBg(a, 999));
        MobileMotion.bindPress(switchBtn, 0.94f);
        switchBtn.setOnClickListener(v -> shell.showQuickSourceAndModeSheet());
        box.addView(switchBtn, new LinearLayout.LayoutParams(-2, -2));

        stage.addView(box, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));
    }

    private static void stylePlatformFilterChip(
            MainActivity a, TextView tv, boolean active, boolean verticalSidebar) {
        if (tv == null) return;
        MobileTheme.Palette p = MobileTheme.of(a);
        tv.setTextColor(active ? p.accent : p.textSecondary);
        tv.setTypeface(null, active ? Typeface.BOLD : Typeface.NORMAL);
        tv.setBackground(MobileTheme.pillBg(a, active, verticalSidebar ? 12 : 999));
    }

    private static TextView addPlatformFilterItem(
            MainActivity a,
            LinearLayout parent,
            String text,
            boolean active,
            boolean verticalSidebar,
            Runnable onTap) {
        MobileTheme.Palette p = MobileTheme.of(a);
        TextView tv = a.text(text, 12.5f, active ? p.accent : p.textSecondary);
        tv.setTypeface(null, active ? Typeface.BOLD : Typeface.NORMAL);
        tv.setSingleLine(!verticalSidebar);
        if (verticalSidebar) tv.setMaxLines(2);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setPadding(
                a.dp(12), a.dp(verticalSidebar ? 9 : 6), a.dp(12), a.dp(verticalSidebar ? 9 : 6));
        tv.setBackground(MobileTheme.pillBg(a, active, verticalSidebar ? 12 : 999));
        MobileMotion.bindPress(tv, 0.94f);
        tv.setOnClickListener(v -> onTap.run());
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(verticalSidebar ? -1 : -2, -2);
        if (verticalSidebar) lp.bottomMargin = a.dp(7);
        else lp.rightMargin = a.dp(8);
        parent.addView(tv, lp);
        return tv;
    }

    private static int countFilteredHits(List<Hit> ranked, String filter) {
        if (filter == null || filter.isEmpty()) return ranked.size();
        int count = 0;
        for (Hit hit : ranked) {
            if (filter.equals(hit.site.key)) count++;
        }
        return count;
    }

    private static void updateFilterChipsInPlace(
            MainActivity a,
            TextView allChip,
            LinearLayout filterContainer,
            Map<String, TextView> siteFilterChips,
            Map<String, Integer> siteCounts,
            Map<String, String> siteNames,
            int totalSnapshotSize,
            String curFilter,
            boolean useSidebar,
            SearchSession session,
            Runnable redraw) {
        if (allChip != null) {
            allChip.setText("全部 (" + totalSnapshotSize + ")");
            stylePlatformFilterChip(a, allChip, curFilter.isEmpty(), useSidebar);
        }
        if (filterContainer == null) return;
        for (Map.Entry<String, Integer> e : siteCounts.entrySet()) {
            final String sKey = e.getKey();
            String label =
                    useSidebar
                            ? (siteNames.get(sKey) + " (" + e.getValue() + ")")
                            : (siteNames.get(sKey) + " · " + e.getValue());
            TextView existingChip = siteFilterChips.get(sKey);
            if (existingChip != null) {
                existingChip.setText(label);
                stylePlatformFilterChip(a, existingChip, sKey.equals(curFilter), useSidebar);
            } else {
                TextView added =
                        addPlatformFilterItem(
                                a,
                                filterContainer,
                                label,
                                sKey.equals(curFilter),
                                useSidebar,
                                () -> {
                                    session.setSelectedSiteFilter(
                                            toggleSiteFilter(session.selectedSiteFilter(), sKey));
                                    redraw.run();
                                });
                siteFilterChips.put(sKey, added);
            }
        }
    }

    private static void updatePaginationFooterInPlace(
            MainActivity a,
            LinearLayout parent,
            LinearLayout[] pagerRowRef,
            int totalFilteredHits,
            SearchSession session,
            Runnable redraw) {
        int lastPage = Math.max(0, (totalFilteredHits - 1) / RESULTS_PER_PAGE);
        int page = Math.max(0, Math.min(session.resultPage, lastPage));
        if (pagerRowRef[0] != null) {
            parent.removeView(pagerRowRef[0]);
            pagerRowRef[0] = null;
        }
        if (lastPage == 0) return;
        LinearLayout controls = buildPaginationControls(a, page, lastPage, session, redraw);
        pagerRowRef[0] = controls;
        parent.addView(controls);
    }

    private static LinearLayout buildPaginationControls(
            MainActivity a, int page, int lastPage, SearchSession session, Runnable redraw) {
        LinearLayout controls = a.row();
        controls.setGravity(Gravity.CENTER);
        controls.setPadding(0, a.dp(8), 0, a.dp(8));
        if (page > 0) {
            addPlatformFilterItem(
                    a,
                    controls,
                    "上一页",
                    false,
                    false,
                    () -> {
                        session.resultPage = page - 1;
                        redraw.run();
                    });
        }
        TextView pageTv =
                a.text((page + 1) + " / " + (lastPage + 1), 13, MobileTheme.of(a).textSecondary);
        pageTv.setPadding(a.dp(10), 0, a.dp(10), 0);
        controls.addView(pageTv);
        if (page < lastPage) {
            addPlatformFilterItem(
                    a,
                    controls,
                    "下一页",
                    false,
                    false,
                    () -> {
                        session.resultPage = page + 1;
                        redraw.run();
                    });
        }
        return controls;
    }

    private static int populateResultPage(
            MainActivity a,
            LinearLayout parent,
            List<Hit> ranked,
            String filter,
            int columns,
            SearchSession session,
            LinearLayout[] pagerRowRef,
            Runnable redraw) {
        List<Hit> matches = ranked;
        if (!filter.isEmpty()) {
            matches = new ArrayList<>();
            for (Hit hit : ranked) {
                if (filter.equals(hit.site.key)) matches.add(hit);
            }
        }
        int lastPage = Math.max(0, (matches.size() - 1) / RESULTS_PER_PAGE);
        int page = Math.max(0, Math.min(session.resultPage, lastPage));
        session.resultPage = page;
        int start = page * RESULTS_PER_PAGE;
        int end = Math.min(start + RESULTS_PER_PAGE, matches.size());
        populateHitRowsRange(a, parent, matches.subList(start, end), 0, "", columns);
        if (lastPage > 0) {
            LinearLayout controls = buildPaginationControls(a, page, lastPage, session, redraw);
            if (pagerRowRef != null) pagerRowRef[0] = controls;
            parent.addView(controls);
        }
        return Math.max(0, end - start);
    }

    private static int populateHitRowsRange(
            MainActivity a,
            LinearLayout parent,
            List<Hit> hits,
            int fromIndex,
            String selectedSiteFilter,
            int columns) {
        return populateHitRowsRange(
                a, parent, hits, fromIndex, selectedSiteFilter, columns, Integer.MAX_VALUE);
    }

    private static int populateHitRowsRange(
            MainActivity a,
            LinearLayout parent,
            List<Hit> hits,
            int fromIndex,
            String selectedSiteFilter,
            int columns,
            int maxToAppend) {
        MobileTheme.Palette p = MobileTheme.of(a);
        boolean cleanTitle =
                AiBetaGate.isUnlocked(a)
                        && a.mobilePrefs().getBoolean(Prefs.AI_CLEAN_SEARCH, false);
        boolean animateBatch = fromIndex > 0 && !MobileMotion.isReduced(a);
        int cols = Math.max(2, columns);
        int gapPx = a.dp(8);

        LinearLayout currentRow = null;
        if (fromIndex > 0 && parent.getChildCount() > 0) {
            View last = parent.getChildAt(parent.getChildCount() - 1);
            if (last instanceof LinearLayout) {
                LinearLayout candidate = (LinearLayout) last;
                // Remove placeholder spacer views before appending to trailing incomplete grid row
                for (int c = candidate.getChildCount() - 1; c >= 0; c--) {
                    View ch = candidate.getChildAt(c);
                    if (!(ch instanceof LinearLayout)) {
                        candidate.removeViewAt(c);
                    }
                }
                if (candidate.getChildCount() < cols) {
                    currentRow = candidate;
                }
            }
        }

        int appended = 0;
        int start = Math.max(0, fromIndex);
        for (int i = start; i < hits.size() && appended < maxToAppend; i++) {
            final Hit h = hits.get(i);
            if (selectedSiteFilter != null
                    && !selectedSiteFilter.isEmpty()
                    && !selectedSiteFilter.equals(h.site.key)) {
                continue;
            }
            if (currentRow == null || currentRow.getChildCount() >= cols) {
                currentRow = a.row();
                currentRow.setBaselineAligned(false);
                LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                rlp.bottomMargin = gapPx;
                parent.addView(currentRow, rlp);
            }
            LinearLayout card = buildCompactHitCard(a, p, h, cleanTitle);
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
            if (currentRow.getChildCount() + 1 < cols) {
                clp.rightMargin = gapPx;
            }
            currentRow.addView(card, clp);
            appended++;

            if (animateBatch) {
                card.setAlpha(0f);
                card.animate()
                        .alpha(1f)
                        .setDuration(MotionTokens.DURATION_FAST_MS)
                        .setInterpolator(MotionTokens.createDecelerateInterpolator())
                        .start();
            }
        }
        if (currentRow != null
                && currentRow.getChildCount() > 0
                && currentRow.getChildCount() < cols) {
            int existing = currentRow.getChildCount();
            for (int pad = existing; pad < cols; pad++) {
                LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, 1, 1f);
                if (pad + 1 < cols) plp.rightMargin = gapPx;
                currentRow.addView(new View(a), plp);
            }
        }
        return appended;
    }

    private static LinearLayout buildCompactHitCard(
            final MainActivity a, MobileTheme.Palette p, final Hit h, boolean cleanTitle) {
        LinearLayout card = a.vertical();
        card.setPadding(a.dp(6), a.dp(6), a.dp(6), a.dp(8));
        card.setBackground(MobileTheme.cardBg(a, 14));
        if (!p.isDark) UiCompat.setElevation(card, a.dp(1.2f));
        MobileMotion.bindPress(card, 0.96f);

        FrameLayout posterWrap = new FrameLayout(a);
        posterWrap.setBackground(MobileTheme.subtleBg(a, 10));
        posterWrap.setClipToOutline(true);

        final ImageView pic =
                new ImageView(a) {
                    @Override
                    protected void onMeasure(int wSpec, int hSpec) {
                        int w = MeasureSpec.getSize(wSpec);
                        int hPx = Math.max(a.dp(110), Math.round(w * 1.40f));
                        super.onMeasure(
                                wSpec, MeasureSpec.makeMeasureSpec(hPx, MeasureSpec.EXACTLY));
                    }
                };
        pic.setScaleType(ImageView.ScaleType.CENTER_CROP);
        if (h.video.poster != null && !h.video.poster.isEmpty()) {
            a.poster(h.video.poster, pic);
        }
        posterWrap.addView(pic, new FrameLayout.LayoutParams(-1, -2));

        TextView siteTag = a.text(h.site.name, 9.5f, 0xFFFFFFFF);
        siteTag.setTypeface(null, Typeface.BOLD);
        siteTag.setSingleLine(true);
        siteTag.setEllipsize(TextUtils.TruncateAt.END);
        siteTag.setMaxWidth(a.dp(92));
        siteTag.setPadding(a.dp(6), a.dp(2), a.dp(6), a.dp(2));
        siteTag.setBackground(a.bg(0xB80F172A, 999));
        FrameLayout.LayoutParams stLp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.LEFT);
        stLp.setMargins(a.dp(5), a.dp(5), a.dp(5), 0);
        posterWrap.addView(siteTag, stLp);

        if (h.video.remarks != null && !h.video.remarks.trim().isEmpty()) {
            TextView rem = a.text(h.video.remarks.trim(), 9.5f, 0xFFF3F5F9);
            rem.setSingleLine(true);
            rem.setEllipsize(TextUtils.TruncateAt.END);
            rem.setMaxWidth(a.dp(92));
            rem.setPadding(a.dp(6), a.dp(2), a.dp(6), a.dp(2));
            rem.setBackground(a.bg(0xB8000000, 999));
            FrameLayout.LayoutParams rmLp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.RIGHT);
            rmLp.setMargins(a.dp(5), 0, a.dp(5), a.dp(5));
            posterWrap.addView(rem, rmLp);
        }

        card.addView(posterWrap, new LinearLayout.LayoutParams(-1, -2));

        String displayTitle =
                cleanTitle ? EpisodeNameCleaner.cleanSearchTitle(h.video.title) : h.video.title;
        TextView t = a.text(displayTitle, 12.5f, p.textPrimary);
        t.setTypeface(null, Typeface.BOLD);
        t.setMaxLines(2);
        t.setEllipsize(TextUtils.TruncateAt.END);
        t.setPadding(a.dp(2), a.dp(6), a.dp(2), 0);
        card.addView(t, new LinearLayout.LayoutParams(-1, -2));

        card.setOnClickListener(
                v ->
                        MobilePosterTransition.openDetailFromCard(
                                a, h.site, h.video, pic, 10f, false));
        return card;
    }

    private static void showMultiSourceSelectorSheet(
            final MainActivity a, final Runnable onUpdated, final Runnable onConfirmed) {
        if (a == null || a.config == null) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final MobileBottomSheet.SheetHandle[] handleRef = new MobileBottomSheet.SheetHandle[1];
        final boolean[] selectionDirty = {false};
        final boolean[] confirmedExplicitly = {false};
        final Runnable markChanged =
                () -> {
                    selectionDirty[0] = true;
                    if (onUpdated != null) onUpdated.run();
                };
        LinearLayout content = a.vertical();
        content.setPadding(0, a.dp(2), 0, a.dp(6));

        final JSONArray depots = a.config.depots;
        final boolean hasDepots = depots != null && depots.length() > 1;
        final int[] activeTab = {hasDepots ? 0 : 1};
        final LinearLayout bodyHost = a.vertical();

        final List<Cms.Site> scopeSites = new ArrayList<>();
        for (Cms.Site site : a.config.sites) {
            if (site != null && a.available(site) && site.searchable) scopeSites.add(site);
        }
        final int[] pageIndex = {0};
        final int pageSize = 12;
        final Runnable[] renderCards = new Runnable[1];
        renderCards[0] =
                () -> {
                    bodyHost.removeAllViews();
                    int cols = 2;
                    int gap = a.dp(8);
                    LinearLayout row = null;
                    int colIdx = 0;
                    boolean showDepots = activeTab[0] == 0 && hasDepots;
                    int count = showDepots ? depots.length() : scopeSites.size();
                    int pages = Math.max(1, (count + pageSize - 1) / pageSize);
                    int start = pageIndex[0] * pageSize;
                    int end = Math.min(count, start + pageSize);
                    if (pages > 1) {
                        LinearLayout pager = a.row();
                        for (int delta : new int[] {-1, 0, 1}) {
                            TextView button =
                                    a.text(
                                            delta < 0
                                                    ? "上一页"
                                                    : delta > 0
                                                            ? "下一页"
                                                            : (pageIndex[0] + 1) + " / " + pages,
                                            13,
                                            p.textPrimary);
                            button.setGravity(Gravity.CENTER);
                            pager.addView(button, new LinearLayout.LayoutParams(0, a.dp(44), 1f));
                            if (delta == 0) continue;
                            int target = pageIndex[0] + delta;
                            button.setEnabled(target >= 0 && target < pages);
                            button.setAlpha(button.isEnabled() ? 1f : 0.35f);
                            button.setOnClickListener(
                                    v -> {
                                        pageIndex[0] = target;
                                        renderCards[0].run();
                                    });
                        }
                        bodyHost.addView(pager);
                    }
                    if (showDepots) {
                        for (int i = start; i < end; i++) {
                            JSONObject dep = depots.optJSONObject(i);
                            if (dep == null) continue;
                            final String dUrl = dep.optString("url", "").trim();
                            if (dUrl.isEmpty()) continue;
                            final String dName = dep.optString("name", "子仓库 " + (i + 1)).trim();
                            final boolean checked = SELECTED_DEPOT_URLS.contains(dUrl);
                            if (row == null || colIdx >= cols) {
                                row = a.row();
                                LinearLayout.LayoutParams rlp =
                                        new LinearLayout.LayoutParams(-1, -2);
                                rlp.bottomMargin = gap;
                                bodyHost.addView(row, rlp);
                                colIdx = 0;
                            }
                            LinearLayout card =
                                    buildScopeCheckCard(
                                            a,
                                            p,
                                            dName,
                                            checked ? "已加入同步搜索" : "点击勾选",
                                            checked,
                                            () -> {
                                                if (checked) SELECTED_DEPOT_URLS.remove(dUrl);
                                                else SELECTED_DEPOT_URLS.add(dUrl);
                                                renderCards[0].run();
                                                markChanged.run();
                                            });
                            LinearLayout.LayoutParams clp =
                                    new LinearLayout.LayoutParams(0, -2, 1f);
                            if (colIdx + 1 < cols) clp.rightMargin = gap;
                            row.addView(card, clp);
                            colIdx++;
                        }
                    } else {
                        for (int i = start; i < end; i++) {
                            final Cms.Site s = scopeSites.get(i);
                            final boolean checked = SELECTED_SITE_KEYS.contains(s.key);
                            if (row == null || colIdx >= cols) {
                                row = a.row();
                                LinearLayout.LayoutParams rlp =
                                        new LinearLayout.LayoutParams(-1, -2);
                                rlp.bottomMargin = gap;
                                bodyHost.addView(row, rlp);
                                colIdx = 0;
                            }
                            LinearLayout card =
                                    buildScopeCheckCard(
                                            a,
                                            p,
                                            s.name,
                                            SourcePicker.siteGroup(s),
                                            checked,
                                            () -> {
                                                if (checked) SELECTED_SITE_KEYS.remove(s.key);
                                                else SELECTED_SITE_KEYS.add(s.key);
                                                renderCards[0].run();
                                                markChanged.run();
                                            });
                            LinearLayout.LayoutParams clp =
                                    new LinearLayout.LayoutParams(0, -2, 1f);
                            if (colIdx + 1 < cols) clp.rightMargin = gap;
                            row.addView(card, clp);
                            colIdx++;
                        }
                    }
                    if (row != null && colIdx > 0 && colIdx < cols) {
                        for (int pad = colIdx; pad < cols; pad++) {
                            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, 1, 1f);
                            if (pad + 1 < cols) plp.rightMargin = gap;
                            row.addView(new View(a), plp);
                        }
                    }
                };

        if (hasDepots) {
            LinearLayout seg =
                    MobileSectionGroup.segmentedControl(
                            a,
                            new String[] {"多仓子库 (" + depots.length() + ")", "当前仓库线路"},
                            activeTab[0],
                            idx -> {
                                activeTab[0] = idx;
                                pageIndex[0] = 0;
                                renderCards[0].run();
                            });
            LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(-1, -2);
            slp.bottomMargin = a.dp(10);
            content.addView(seg, slp);
        }
        renderCards[0].run();
        content.addView(bodyHost, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout footer = a.row();
        footer.setPadding(0, a.dp(6), 0, 0);
        TextView clearBtn = a.text("恢复全部默认", 12.5f, p.textPrimary);
        clearBtn.setTypeface(null, Typeface.BOLD);
        clearBtn.setGravity(Gravity.CENTER);
        clearBtn.setBackground(MobileTheme.subtleBg(a, 999));
        MobileMotion.bindPress(clearBtn, 0.95f);
        clearBtn.setOnClickListener(
                v -> {
                    SELECTED_DEPOT_URLS.clear();
                    SELECTED_SITE_KEYS.clear();
                    renderCards[0].run();
                    markChanged.run();
                });
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        clp.rightMargin = a.dp(8);
        footer.addView(clearBtn, clp);

        TextView selectAllBtn = a.text(hasDepots ? "全选多仓" : "全选当前", 12.5f, p.textPrimary);
        selectAllBtn.setTypeface(null, Typeface.BOLD);
        selectAllBtn.setGravity(Gravity.CENTER);
        selectAllBtn.setBackground(MobileTheme.subtleBg(a, 999));
        MobileMotion.bindPress(selectAllBtn, 0.95f);
        selectAllBtn.setOnClickListener(
                v -> {
                    if (activeTab[0] == 0 && hasDepots) {
                        for (int i = 0; i < depots.length(); i++) {
                            JSONObject dep = depots.optJSONObject(i);
                            String u = dep == null ? "" : dep.optString("url", "").trim();
                            if (!u.isEmpty()) SELECTED_DEPOT_URLS.add(u);
                        }
                    } else {
                        for (Cms.Site s : scopeSites) SELECTED_SITE_KEYS.add(s.key);
                    }
                    renderCards[0].run();
                    markChanged.run();
                });
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        slp.rightMargin = a.dp(8);
        footer.addView(selectAllBtn, slp);

        TextView doneBtn = a.text("完成并搜索", 12.5f, p.accentOnFill);
        doneBtn.setTypeface(null, Typeface.BOLD);
        doneBtn.setGravity(Gravity.CENTER);
        doneBtn.setBackground(MobileTheme.accentPillBg(a, 999));
        MobileMotion.bindPress(doneBtn, 0.95f);
        doneBtn.setOnClickListener(
                v -> {
                    confirmedExplicitly[0] = true;
                    if (handleRef[0] != null) handleRef[0].dismiss();
                });
        footer.addView(doneBtn, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
        content.addView(footer, new LinearLayout.LayoutParams(-1, -2));

        handleRef[0] =
                MobileBottomSheet.showHandle(
                        a,
                        "多仓与多源同步搜索",
                        "勾选需要并发检索的仓库或线路，未勾选时默认检索当前全部可用线路",
                        null,
                        null,
                        content,
                        true);
        if (handleRef[0] != null && handleRef[0].dialog != null) {
            handleRef[0].dialog.setOnDismissListener(
                    d -> {
                        if ((confirmedExplicitly[0] || selectionDirty[0]) && onConfirmed != null) {
                            onConfirmed.run();
                        }
                    });
        }
    }

    private static LinearLayout buildScopeCheckCard(
            MainActivity a,
            MobileTheme.Palette p,
            String title,
            String subtitle,
            boolean checked,
            Runnable onTap) {
        LinearLayout card = a.row();
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(a.dp(10), a.dp(9), a.dp(10), a.dp(9));
        android.graphics.drawable.GradientDrawable bg =
                a.bg(
                        checked
                                ? MobileTheme.withAlpha(p.accent, p.isDark ? 0x2E : 0x1A)
                                : p.bgSubtle,
                        12);
        bg.setStroke(
                checked ? a.dp(1.2f) : MobileTheme.hairlinePx(a), checked ? p.accent : p.hairline);
        card.setBackground(bg);

        LinearLayout textCol = a.vertical();
        TextView t = a.text(title, 12.5f, checked ? p.accent : p.textPrimary);
        t.setTypeface(null, Typeface.BOLD);
        t.setSingleLine(true);
        t.setEllipsize(TextUtils.TruncateAt.END);
        textCol.addView(t);

        TextView sub = a.text(subtitle, 10.5f, p.textSecondary);
        sub.setSingleLine(true);
        sub.setEllipsize(TextUtils.TruncateAt.END);
        textCol.addView(sub);
        card.addView(textCol, new LinearLayout.LayoutParams(0, -2, 1f));

        MobileIcons.IconView chk =
                MobileIcons.create(
                        a,
                        MobileIcons.IC_CHECK,
                        14f,
                        checked ? p.accent : MobileTheme.withAlpha(p.textTertiary, 0x55));
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
        clp.leftMargin = a.dp(6);
        card.addView(chk, clp);

        MobileMotion.bindPress(card, 0.96f);
        card.setOnClickListener(v -> onTap.run());
        return card;
    }

    private static void resolveSearchTargetsAsync(
            final MainActivity a, final Cms.Config activeConfig, final SiteListCallback cb) {
        final List<Cms.Site> baseSites = new ArrayList<>();
        if (activeConfig != null) {
            for (Cms.Site s : activeConfig.sites) {
                if (s == null || !SourceController.available(a, activeConfig, s) || !s.searchable) {
                    continue;
                }
                if (SELECTED_SITE_KEYS.isEmpty() || SELECTED_SITE_KEYS.contains(s.key)) {
                    baseSites.add(s);
                }
            }
        }
        final List<String> depotUrls = new ArrayList<>();
        final List<String> depotNames = new ArrayList<>();
        if (activeConfig != null && activeConfig.depots != null && !SELECTED_DEPOT_URLS.isEmpty()) {
            for (int i = 0; i < activeConfig.depots.length(); i++) {
                JSONObject dep = activeConfig.depots.optJSONObject(i);
                if (dep == null) continue;
                String u = dep.optString("url", "").trim();
                String n = dep.optString("name", "仓库" + (i + 1)).trim();
                if (!u.isEmpty() && SELECTED_DEPOT_URLS.contains(u)) {
                    depotUrls.add(u);
                    depotNames.add(n);
                }
            }
        }
        if (depotUrls.isEmpty()) {
            cb.onReady(baseSites);
            return;
        }
        final List<Cms.Site> combined = new ArrayList<>();
        if (!SELECTED_SITE_KEYS.isEmpty()) {
            combined.addAll(baseSites);
        }
        final int total = depotUrls.size();
        final List<List<Cms.Site>> perDepot = new ArrayList<>(total);
        for (int i = 0; i < total; i++) perDepot.add(null);
        final AtomicInteger remaining = new AtomicInteger(total);
        for (int i = 0; i < total; i++) {
            final int dIdx = i;
            final String dUrl = depotUrls.get(i);
            final String dName = depotNames.get(i);
            a.worker.execute(
                    () -> {
                        List<Cms.Site> resolved = Collections.emptyList();
                        try {
                            Cms.Config depotCfg = DEPOT_CONFIG_CACHE.get(dUrl);
                            if (depotCfg == null) {
                                depotCfg =
                                        Cms.parseConfig(
                                                SourceController.fetchImport(a, dUrl), dUrl);
                                SourcePicker.applyEdits(a, depotCfg, dUrl);
                                DEPOT_CONFIG_CACHE.put(dUrl, depotCfg);
                            }
                            List<Cms.Site> cloned = new ArrayList<>();
                            for (Cms.Site s : depotCfg.sites) {
                                if (s != null
                                        && SourceController.available(a, depotCfg, s)
                                        && s.searchable) {
                                    cloned.add(cloneDepotSite(s, dIdx, dName, depotCfg));
                                }
                            }
                            resolved = cloned;
                        } catch (Exception ignored) {
                        }
                        synchronized (perDepot) {
                            perDepot.set(dIdx, resolved);
                        }
                        if (remaining.decrementAndGet() == 0) {
                            a.ui.post(
                                    () -> {
                                        for (List<Cms.Site> list : perDepot) {
                                            if (list != null) combined.addAll(list);
                                        }
                                        if (combined.isEmpty()) {
                                            combined.addAll(baseSites);
                                        }
                                        cb.onReady(combined);
                                    });
                        }
                    });
        }
    }

    private static Cms.Site cloneDepotSite(
            Cms.Site src, int depotIdx, String depotName, Cms.Config ownerConfig) {
        Cms.Site c = new Cms.Site();
        c.key = "d" + depotIdx + ":" + src.key;
        c.name =
                (depotName != null && !depotName.isEmpty() ? ("[" + depotName + "] ") : "")
                        + src.name;
        c.api = src.api;
        c.playUrl = src.playUrl;
        c.jar = src.jar;
        c.originalKey = src.originalKey;
        c.originalApi = src.originalApi;
        c.group = src.group;
        c.sourceOrigin = src.sourceOrigin;
        c.type = src.type;
        c.headers.putAll(src.headers);
        c.requiresParser = src.requiresParser;
        c.searchable = src.searchable;
        c.quickSearch = src.quickSearch;
        c.changeable = src.changeable;
        c.timeout = src.timeout;
        c.ext = src.ext;
        c.extTooLarge = src.extTooLarge;
        c.ownerConfig = ownerConfig;
        return c;
    }

    static List<String> readSearchHistory(SharedPreferences prefs, boolean privateMode) {
        if (privateMode || prefs == null) {
            return Collections.emptyList();
        }
        List<String> list = new ArrayList<>();
        try {
            JSONArray arr = new JSONArray(prefs.getString(Prefs.GLOBAL_SEARCH_HISTORY, "[]"));
            for (int i = 0; i < Math.min(12, arr.length()); i++) {
                String s = arr.optString(i, "").trim();
                if (!s.isEmpty()) list.add(s);
            }
        } catch (Exception ignored) {
        }
        return list;
    }

    static void saveSearchHistory(SharedPreferences prefs, boolean privateMode, String kw) {
        if (privateMode || prefs == null || kw == null) {
            return;
        }
        String trimmed = kw.trim();
        if (trimmed.isEmpty()) return;
        try {
            List<String> cur = new ArrayList<>(readSearchHistory(prefs, false));
            cur.remove(trimmed);
            cur.add(0, trimmed);
            JSONArray arr = new JSONArray();
            for (int i = 0; i < Math.min(15, cur.size()); i++) arr.put(cur.get(i));
            prefs.edit().putString(Prefs.GLOBAL_SEARCH_HISTORY, arr.toString()).apply();
        } catch (Exception ignored) {
        }
    }

    private static List<String> readSearchHistory(MainActivity a) {
        if (a == null) return Collections.emptyList();
        return readSearchHistory(a.prefs, a.privateMode);
    }

    private static void saveSearchHistory(MainActivity a, String kw) {
        if (a == null) return;
        saveSearchHistory(a.prefs, a.privateMode, kw);
    }

    private interface ResolvedSearchRunner {
        void start(String q, Cms.Config activeConfig, List<Cms.Site> sites);
    }

    private static void showSoftKeyboard(MainActivity a, View v) {
        try {
            InputMethodManager imm =
                    (InputMethodManager) a.getSystemService(Context.INPUT_METHOD_SERVICE);
            if (imm != null) imm.showSoftInput(v, InputMethodManager.SHOW_IMPLICIT);
        } catch (Exception ignored) {
        }
    }

    private static void hideSoftKeyboard(MainActivity a, View v) {
        try {
            InputMethodManager imm =
                    (InputMethodManager) a.getSystemService(Context.INPUT_METHOD_SERVICE);
            if (imm != null) imm.hideSoftInputFromWindow(v.getWindowToken(), 0);
        } catch (Exception ignored) {
        }
    }
}
