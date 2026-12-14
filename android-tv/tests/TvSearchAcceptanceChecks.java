package com.pilipala.marcomovie;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.*;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Offline acceptance suite for Android TV source order, identity, pagination, query isolation,
 * and keyboard suggestions.
 *
 * <p>Uses synthetic records only and executes production {@link TvSearchMatcher}, {@link
 * TvSearchPages}, {@link SearchVariants}, {@link Cms#listing(String)}, and {@link
 * PhoneticSearchIndex}.
 */
public final class TvSearchAcceptanceChecks {
    private static int checks;

    private static void check(boolean ok, String label) {
        if (!ok) throw new AssertionError("FAIL: " + label);
        checks++;
        System.out.println("PASS " + label);
    }

    private static Cms.Site site(String key, String name) {
        Cms.Site s = new Cms.Site();
        s.key = key;
        s.name = name;
        s.type = 1;
        s.searchable = true;
        return s;
    }

    private static Cms.Video parseRecordViaCms(JSONObject rec) throws Exception {
        JSONObject item = new JSONObject();
        item.put("vod_id", rec.getString("id"));
        item.put("vod_name", rec.getString("title"));
        item.put("vod_year", rec.optString("year", ""));
        if (rec.has("explicit_aliases")) {
            item.put("explicit_aliases", rec.getJSONArray("explicit_aliases"));
        }
        String json =
                new JSONObject()
                        .put("page", 1)
                        .put("pagecount", 1)
                        .put("list", new JSONArray().put(item))
                        .toString();
        Cms.Listing listing = Cms.listing(json);
        if (listing.videos.size() != 1) {
            throw new AssertionError(
                    "Cms.listing failed for synthetic record " + rec.optString("key"));
        }
        return listing.videos.get(0);
    }

    private static JSONObject defaultSyntheticCases() throws Exception {
        String raw =
                "{\n"
                        + "  \"records\": [\n"
                        + "    {\"key\":\"A/1\",\"site\":\"A\",\"id\":\"1\",\"title\":\"三体\",\"year\":\"2023\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"A/2\",\"site\":\"A\",\"id\":\"2\",\"title\":\"三体2\",\"year\":\"\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"B/3\",\"site\":\"B\",\"id\":\"3\",\"title\":\"三体\",\"year\":\"2008\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"A/4\",\"site\":\"A\",\"id\":\"4\",\"title\":\"三体：花絮\",\"year\":\"\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"B/5\",\"site\":\"B\",\"id\":\"5\",\"title\":\"流浪地球\",\"year\":\"\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"B/6\",\"site\":\"B\",\"id\":\"6\",\"title\":\"三体广播剧\",\"year\":\"\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"B/7\",\"site\":\"B\",\"id\":\"7\",\"title\":\"无关推荐\",\"year\":\"\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"C/8\",\"site\":\"C\",\"id\":\"8\",\"title\":\"Interstellar\",\"year\":\"2014\",\"explicit_aliases\":[\"星际穿越\"]},\n"
                        + "    {\"key\":\"C/9\",\"site\":\"C\",\"id\":\"9\",\"title\":\"Alien\",\"year\":\"1979\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"C/10\",\"site\":\"C\",\"id\":\"10\",\"title\":\"Aliens\",\"year\":\"1986\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"C/11\",\"site\":\"C\",\"id\":\"11\",\"title\":\"C++\",\"year\":\"\",\"explicit_aliases\":[]},\n"
                        + "    {\"key\":\"C/12\",\"site\":\"C\",\"id\":\"12\",\"title\":\"C\",\"year\":\"\",\"explicit_aliases\":[]}\n"
                        + "  ]\n"
                        + "}";
        return new JSONObject(raw);
    }

    private static void sourceChecks() throws Exception {
        Cms.Site first = site("alpha", "同名源");
        Cms.Site second = site("beta", "同名源");
        Cms.Config config = new Cms.Config();
        config.origin = "fixture:subscription-a";
        List<Cms.Site> both = Arrays.asList(first, second);
        TvSourceCheck store = new TvSourceCheck();
        String key = store.id(config, first);
        Set<String> skipped = Collections.singleton(key);
        check(key.matches("[0-9a-f]{64}"), "check identities omit raw source data");
        check(
                store.included(config, both, skipped).equals(Collections.singletonList(second)),
                "filter by source identity even when two sources have the same display name");
        check(
                store.included(config, Collections.singletonList(first), skipped).isEmpty(),
                "an entirely excluded group stays empty");
        check(
                store.included(config, both, Collections.emptySet()).equals(both),
                "restoring an exclusion makes the source searchable again");
        Cms.Config other = new Cms.Config();
        other.origin = "fixture:subscription-b";
        check(!store.id(other, first).equals(key), "subscription switch isolates probe state");
        Cms.Site replacement = site("alpha", "同名源");
        replacement.api = "fixture:replacement";
        check(!store.id(config, replacement).equals(key), "edited endpoint starts untested");
        check(
                TvSourceCheck.parse("{\"list\":[]}").isEmpty(),
                "empty search list is a valid response");
        check(
                TvSourceCheck.parse("{\"list\":[{\"vod_id\":\"1\",\"vod_name\":\"西游记\"}]}").size()
                        == 1,
                "normal source returns a parsed playable-title record");
        for (String raw :
                Arrays.asList("<html>bad gateway</html>", "{\"error\":\"bad gateway\"}")) {
            try {
                TvSourceCheck.parse(raw);
                throw new AssertionError("invalid payload accepted");
            } catch (Exception failure) {
                check(
                        TvSourceCheck.error(failure) == TvSourceCheck.State.FAILED,
                        "invalid HTML or JSON does not qualify as a responsive listing");
            }
        }
        try {
            TvSourceCheck.parse("{\"code\":401,\"list\":[]}");
            throw new AssertionError("401 accepted");
        } catch (Exception auth) {
            check(
                    TvSourceCheck.error(auth) == TvSourceCheck.State.AUTH,
                    "an authentication response with an empty list stays distinct");
        }
        check(
                TvSourceCheck.error(new java.io.IOException(new java.net.SocketTimeoutException()))
                        == TvSourceCheck.State.TIMEOUT,
                "nested socket timeout stays retryable");
        check(
                !TvSourceCheck.State.AUTH.failedOrTimedOut()
                        && !TvSourceCheck.State.EMPTY.failedOrTimedOut()
                        && TvSourceCheck.State.TIMEOUT.failedOrTimedOut(),
                "bulk skip preserves login and empty responses");
        check(
                TvSourceCheck.Result.read(
                                                new TvSourceCheck.Result(
                                                                TvSourceCheck.State.EMPTY, 34)
                                                        .encode())
                                        .ms
                                == 34
                        && TvSourceCheck.Result.read("bad").state == TvSourceCheck.State.UNTESTED,
                "stored result round trip and corrupt record recovery");

        testFullSourcePass();
        for (String bad :
                Arrays.asList("{\"code\":503,\"list\":[]}", "{\"success\":false,\"list\":[]}")) {
            try {
                TvSourceCheck.parse(bad);
                throw new AssertionError("error envelope accepted");
            } catch (Exception failure) {
                check(
                        TvSourceCheck.error(failure) == TvSourceCheck.State.FAILED,
                        "an error response with a list does not pass one-click verification");
            }
        }

        List<String> called = Collections.synchronizedList(new ArrayList<String>());
        CountDownLatch done = new CountDownLatch(1);
        try (SearchCoordinator search =
                new SearchCoordinator(
                        (s, term) -> {
                            called.add(s.key);
                            return Collections.emptyList();
                        },
                        (s, videos, result) -> done.countDown())) {
            search.start(store.included(config, both, skipped), "西游记");
            check(
                    done.await(4, TimeUnit.SECONDS)
                            && called.equals(Collections.singletonList(second.key)),
                    "the search worker never invokes the excluded source");
        }
    }

    private static void testFullSourcePass() {
        Cms.Config config = new Cms.Config();
        config.spider = "fixture:shared-plugin";
        Map<Cms.Site, String> ids = new IdentityHashMap<>();
        Map<Cms.Site, TvSourceCheck.Result> results = new IdentityHashMap<>();
        Set<String> skipped = new HashSet<>(Arrays.asList("outside", "source-0"));
        String pass = "test-pass";
        for (int i = 0; i < 1510; i++) {
            Cms.Site s = site("source-" + i, "同名");
            s.api = i < 5 ? "https://example.invalid/search" : "https://example.invalid/" + i;
            if (i == 2) s.headers.put("Cookie", "fixture-other-account");
            if (i == 3) s.ext = "fixture-other-rule";
            if (i == 4) s.playUrl = "fixture:other-parser";
            if (i >= 5 && i <= 8) {
                s.type = 3;
                s.api = "csp_fixture";
            }
            TvSourceCheck.State state =
                    i == 0 || i == 8
                            ? TvSourceCheck.State.EMPTY
                            : i == 9 ? TvSourceCheck.State.TIMEOUT : TvSourceCheck.State.HIT;
            String evidence = i == 5 || i == 6 ? "recordsA" : i == 7 ? "recordsB" : "";
            config.sites.add(s);
            ids.put(s, s.key);
            results.put(s, new TvSourceCheck.Result(state, 50, pass, evidence));
        }
        Cms.Site emptyNative = config.sites.get(8);
        results.put(
                emptyNative,
                new TvSourceCheck.Result(TvSourceCheck.State.EMPTY, 8, pass, "native-empty-v1"));
        check(
                new TvSourceCheck.Result(TvSourceCheck.State.ENGINE_EXIT, 1, pass, "")
                                .checkedIn(pass)
                        && TvSourceCheck.State.ENGINE_EXIT.failedOrTimedOut()
                        && !TvSourceCheck.State.ENGINE_EXIT.responsive(),
                "an acknowledged interrupted native request is retryable and excluded");
        Cms.Site tail = config.sites.get(1509);
        TvSourceCheck.Result last = results.get(tail);
        results.put(tail, new TvSourceCheck.Result(TvSourceCheck.State.BUSY, 0, pass, ""));
        check(
                TvSourceCheck.finishFullPass(config, config.sites, ids, results, pass, skipped)
                                == -1
                        && skipped.size() == 2,
                "a queued but unattempted source prevents applying a partial pass");
        results.put(tail, new TvSourceCheck.Result(TvSourceCheck.State.HIT, 20, "older-pass", ""));
        check(
                TvSourceCheck.finishFullPass(config, config.sites, ids, results, pass, skipped)
                        == -1,
                "stale results cannot complete a fresh pass");
        results.put(tail, TvSourceCheck.Result.read(last.encode()));
        check(
                TvSourceCheck.finishFullPass(config, config.sites, ids, results, pass, skipped)
                        == 2,
                "all 1510 entries are assessed before two duplicate routes are dropped");
        check(
                skipped.equals(
                        new HashSet<>(
                                Arrays.asList("outside", "source-0", "source-6", "source-9"))),
                "keeps distinct credentials, playback parsers, extension rules and script results");
        results.put(
                config.sites.get(0),
                new TvSourceCheck.Result(TvSourceCheck.State.HIT, 8, pass, ""));
        TvSourceCheck.finishFullPass(config, config.sites, ids, results, pass, skipped);
        check(
                !skipped.contains("source-0") && skipped.contains("source-1"),
                "recovered faster duplicate becomes the representative");
        check(
                TvSourceCheck.Result.read("HIT:27").state == TvSourceCheck.State.HIT
                        && !TvSourceCheck.Result.read("HIT:27").checkedIn(pass),
                "legacy health remains visible without proving this pass");
    }

    private static void testAllMergedSitesAreProbed() throws Exception {
        List<SubscriptionManager.SourceBundle> bundles = new ArrayList<>();
        for (String group : Arrays.asList("a", "b")) {
            JSONArray sites = new JSONArray();
            for (int i = 0; i < 1500; i++) {
                sites.put(
                        new JSONObject()
                                .put("key", group + i)
                                .put("name", group + i)
                                .put("type", 1)
                                .put("api", "https://fixture.invalid/search/" + i));
            }
            bundles.add(
                    new SubscriptionManager.SourceBundle(
                            group,
                            "https://fixture.invalid/" + group,
                            new JSONObject().put("sites", sites).toString(),
                            1L));
        }
        Cms.Config config = SubscriptionManager.mergeSources(bundles).config;
        check(
                config.sites.size() == 3000,
                "both imported subscriptions reach the check list in full");
        TvSourceCheck store = new TvSourceCheck();
        Map<Cms.Site, String> ids = new IdentityHashMap<>();
        Map<Cms.Site, TvSourceCheck.Result> seen =
                Collections.synchronizedMap(new IdentityHashMap<>());
        for (Cms.Site site : config.sites) ids.put(site, store.id(config, site));
        CountDownLatch done = new CountDownLatch(ids.size());
        AtomicInteger started = new AtomicInteger();
        String pass = "complete-3000";
        try (SearchCoordinator runner =
                new SearchCoordinator(
                        (site, term) -> {
                            started.incrementAndGet();
                            return Collections.emptyList();
                        },
                        (site, videos, status) -> {
                            TvSourceCheck.State state =
                                    status == SearchCoordinator.Outcome.EMPTY
                                            ? TvSourceCheck.State.EMPTY
                                            : TvSourceCheck.State.BUSY;
                            seen.put(site, new TvSourceCheck.Result(state, 1, pass, ""));
                            done.countDown();
                        },
                        8000,
                        120000,
                        1,
                        3)) {
            runner.start(config.sites, TvSourceCheck.TERM);
            check(
                    done.await(60, TimeUnit.SECONDS)
                            && started.get() == 3000
                            && seen.size() == 3000,
                    "bounded workers actually invoke all 3000 sites before filtering");
        }
        Set<String> skipped = new HashSet<>();
        check(
                TvSourceCheck.finishFullPass(config, config.sites, ids, seen, pass, skipped) == 1500
                        && store.included(config, config.sites, skipped).size() == 1500,
                "one representative per matching imported endpoint remains searchable");
    }

    private static void testOriginalSourceResults() throws Exception {
        List<String> terms = Collections.singletonList("哥斯拉2");
        Cms.Video original = new Cms.Video();
        original.id = "raw";
        original.title = "Godzilla: King of the Monsters";
        Cms.Video exact = new Cms.Video();
        exact.id = "local";
        exact.title = "哥斯拉2";
        List<Cms.Video> videos =
                SearchVariants.runVideos(
                        "哥斯拉2",
                        terms,
                        TvSearchMatcher.SOURCE_VIDEOS,
                        term -> Arrays.asList(original, exact, original));
        check(
                videos.equals(Arrays.asList(original, exact)),
                "source results preserve order, alternative titles and unique IDs");
        Cms.Video comic = new Cms.Video();
        comic.id = "anime";
        comic.title = "动漫版";
        comic.tag = "动漫";
        check(
                SearchVariants.runVideos(
                                "哥斯拉2",
                                terms,
                                TvSearchMatcher.SOURCE_VIDEOS,
                                term -> Arrays.asList(comic, original))
                        .equals(Arrays.asList(comic, original)),
                "on-site order survives the paging pipeline's default ranking for mixed genres");
        Cms.Site a = site("first", "片源甲"), b = site("later", "片源乙");
        GlobalSearchScreen.SourceResult first =
                new GlobalSearchScreen.SourceResult(a, videos, SearchCoordinator.Outcome.RESULT);
        GlobalSearchScreen.SourceResult later =
                new GlobalSearchScreen.SourceResult(
                        b, Collections.singletonList(exact), SearchCoordinator.Outcome.RESULT);
        List<TvSearchMatcher.Hit> hits =
                TvSearchMatcher.sourceHits(Arrays.asList(first, later), "");
        check(
                hits.size() == 3
                        && hits.get(0).video == original
                        && hits.get(1).site == a
                        && hits.get(2).site == b,
                "late sources append without reranking an earlier native result set");
        check(
                GlobalSearchScreen.pendingSources(
                                Arrays.asList(a, b), Collections.singletonMap(a.key, first))
                        .equals(Collections.singletonList(b)),
                "returning from details resumes only unfinished sites");
        check(
                TvSearchMatcher.sourceHits(Arrays.asList(first, later), b.key).size() == 1,
                "source filters keep equally named editions from separate sites distinct");
        List<String> requests = new ArrayList<>();
        TvSearchPages page1 =
                TvSearchPages.firstVideos(
                        "哥斯拉Ⅱ",
                        Collections.singletonList("哥斯拉Ⅱ"),
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            requests.add(term + ":" + page);
                            Cms.Listing result = new Cms.Listing();
                            result.page = page;
                            result.pageCount = 2;
                            result.videos.add(original);
                            return result;
                        },
                        24,
                        0);
        TvSearchPages page2 =
                page1.nextVideos(
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            requests.add(term + ":" + page);
                            Cms.Listing result = new Cms.Listing();
                            result.page = page;
                            result.pageCount = 2;
                            result.videos.add(exact);
                            return result;
                        },
                        24,
                        48);
        check(
                requests.equals(Arrays.asList("哥斯拉Ⅱ:1", "哥斯拉Ⅱ:2"))
                        && page2.videos.equals(Arrays.asList(original, exact)),
                "one unchanged keyword per page, preserving alternative titles and page order");
    }

    private static void testSearchDispatchOrder() {
        TvSourceCheck check = new TvSourceCheck();
        Cms.Config config = new Cms.Config();
        Cms.Site slow = new Cms.Site(), fast = new Cms.Site(), unknown = new Cms.Site();
        slow.key = "slow";
        fast.key = "fast";
        unknown.key = "unknown";
        List<Cms.Site> declared = Arrays.asList(slow, unknown, fast);
        check.prioritizeSearch(config, false, 0, declared, "", 100L);
        check.recordSearchTiming(slow, SearchCoordinator.Outcome.TIMEOUT, 0L, 101L);
        check.recordSearchTiming(fast, SearchCoordinator.Outcome.RESULT, 25L, 101L);
        if (!check.prioritizeSearch(config, false, 0, declared, "", 102L)
                .equals(Arrays.asList(fast, unknown, slow)))
            throw new AssertionError("recent responsive source dispatches first without deleting slow ones");
        if (!check.prioritizeSearch(config, false, 0, declared, "unknown", 103L)
                .equals(Arrays.asList(unknown, fast, slow)))
            throw new AssertionError("explicit focus takes precedence over recent latency");
        if (!check.prioritizeSearch(config, false, 0, declared, "", 360_000L).equals(declared)
                || !check.prioritizeSearch(config, true, 0, declared, "", 103L).equals(declared))
            throw new AssertionError("dispatch samples expire and stay inside their privacy scope");
        System.out.println("PASS recent search dispatch ordering, expiry and privacy isolation");
    }

    public static void main(String[] args) throws Exception {
        testSearchDispatchOrder();
        sourceChecks();
        testAllMergedSitesAreProbed();
        testOriginalSourceResults();
        Path repoRoot = Paths.get(args.length > 0 ? args[0] : ".");
        Path casesPath =
                args.length > 1 && !args[1].isEmpty()
                        ? Paths.get(args[1])
                        : repoRoot.resolve(
                                "dist/reviews/tv-rc-twelfth-recheck-2026-11-26/search_acceptance_cases.json");
        Path outJsonPath = args.length > 2 && !args[2].isEmpty() ? Paths.get(args[2]) : null;

        JSONObject spec =
                Files.isRegularFile(casesPath)
                        ? new JSONObject(
                                new String(Files.readAllBytes(casesPath), StandardCharsets.UTF_8))
                        : defaultSyntheticCases();

        // Build local phonetic index from real TV assets
        PhoneticSearchIndex phonetic =
                new PhoneticSearchIndex(
                        Files.newInputStream(
                                repoRoot.resolve(
                                        "android-tv/src/main/assets/search/pinyin-characters.tsv")),
                        Files.newInputStream(
                                repoRoot.resolve(
                                        "android-tv/src/main/assets/search/pinyin-phrases.dict.yaml")),
                        Files.newInputStream(
                                repoRoot.resolve(
                                        "android-tv/src/main/assets/search/title-phrases.txt")));
        phonetic.learn("三体");

        // Polyphonic initials, mixed pinyin+initials, and subtitle-boundary suggestion precision
        {
            PhoneticSearchIndex polySession = phonetic.newSession(true);
            String[] polyTitles = {
                "长相思", "漫长的季节", "凡人修仙传", "凡人修仙传：星海飞驰", "甄嬛传", "藏海传", "爱乐之城", "重生之门", "庆余年"
            };
            for (String pt : polyTitles) {
                polySession.learn(pt);
            }
            check(
                    polySession.suggestTitles("cxs", 8).contains("长相思"),
                    "polyphonic initials: cxs suggests 长相思");
            check(
                    polySession.suggestTitles("mcdjj", 8).contains("漫长的季节"),
                    "polyphonic initials: mcdjj suggests 漫长的季节");
            check(
                    polySession.suggestTitles("frxxz", 8).contains("凡人修仙传"),
                    "polyphonic initials: frxxz suggests 凡人修仙传");
            check(
                    polySession.suggestTitles("xhfc", 8).contains("凡人修仙传：星海飞驰"),
                    "subtitle boundary initials: xhfc suggests 凡人修仙传：星海飞驰");
            List<String> zhzSugs = polySession.suggestTitles("zhz", 8);
            check(
                    zhzSugs.contains("甄嬛传") && zhzSugs.contains("藏海传"),
                    "polyphonic initials: zhz suggests both 甄嬛传 and 藏海传");
            check(
                    polySession.suggestTitles("ayzc", 8).contains("爱乐之城"),
                    "polyphonic initials: ayzc suggests 爱乐之城");
            check(
                    polySession.suggestTitles("qingyn", 8).contains("庆余年"),
                    "mixed pinyin+initials: qingyn suggests 庆余年");
            check(
                    polySession.matches("长相思", "cxs")
                            && polySession.matches("凡人修仙传", "frxxz")
                            && polySession.matches("庆余年", "qingyn"),
                    "PhoneticSearchIndex.matches accepts polyphonic initials and mixed pinyin+initials");
        }

        // Parse synthetic records through real Cms.listing() so alias mapping is exercised
        // end-to-end
        Map<String, Cms.Site> sitesByKey = new LinkedHashMap<>();
        Map<String, List<Cms.Video>> corpusBySite = new LinkedHashMap<>();
        JSONArray records = spec.getJSONArray("records");
        for (int i = 0; i < records.length(); i++) {
            JSONObject rec = records.getJSONObject(i);
            String sk = rec.getString("site");
            sitesByKey.computeIfAbsent(sk, k -> site(k, "合成源" + k));
            corpusBySite.computeIfAbsent(sk, k -> new ArrayList<>()).add(parseRecordViaCms(rec));
        }

        JSONArray reportCases = new JSONArray();
        List<GlobalSearchScreen.SourceResult> nativeRows = new ArrayList<>();
        for (Map.Entry<String, List<Cms.Video>> row : corpusBySite.entrySet()) {
            nativeRows.add(
                    new GlobalSearchScreen.SourceResult(
                            sitesByKey.get(row.getKey()),
                            row.getValue(),
                            SearchCoordinator.Outcome.RESULT));
        }
        for (String key : sitesByKey.keySet()) {
            List<TvSearchMatcher.Hit> displayed = TvSearchMatcher.sourceHits(nativeRows, key);
            List<Cms.Video> expected = new ArrayList<>();
            Set<String> seen = new LinkedHashSet<>();
            for (Cms.Video item : corpusBySite.get(key)) {
                if (TvSearchMatcher.isSourceVideo(item) && seen.add(item.id)) expected.add(item);
            }
            check(displayed.size() == expected.size(), "full site results: " + key);
            for (int i = 0; i < expected.size(); i++) {
                check(
                        displayed.get(i).video == expected.get(i),
                        "source order: " + key + " item " + i);
            }
            reportCases.put(new JSONObject().put("site", key).put("displayed", displayed.size()));
        }

        // CMS alias parsing remains independent of native result admission.
        JSONObject noAliasItem =
                new JSONObject()
                        .put("vod_id", "8")
                        .put("vod_name", "Interstellar")
                        .put("vod_year", "2014")
                        .put("vod_content", "星际穿越 科幻电影")
                        .put("vod_actor", "星际穿越")
                        .put("vod_remarks", "星际穿越 4K蓝光");
        Cms.Video parsedNoAlias =
                Cms.listing(
                                new JSONObject()
                                        .put("page", 1)
                                        .put("pagecount", 1)
                                        .put("list", new JSONArray().put(noAliasItem))
                                        .toString())
                        .videos
                        .get(0);
        check(
                parsedNoAlias.aliases.isEmpty() && TvSearchMatcher.isSourceVideo(parsedNoAlias),
                "display an original title even without a local-language alias");

        // Unusable records must never block a later playable page.
        AtomicInteger pagedCalls = new AtomicInteger();
        TvSearchPages paged =
                TvSearchPages.firstVideos(
                        "三体",
                        Collections.singletonList("三体"),
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            pagedCalls.incrementAndGet();
                            Cms.Listing l = new Cms.Listing();
                            l.page = page;
                            l.pageCount = 3;
                            if (page == 1) {
                                Cms.Video n1 = new Cms.Video();
                                n1.id = "n1";
                                n1.title = "";
                                Cms.Video n2 = new Cms.Video();
                                n2.id = "n2";
                                n2.title = "";
                                l.videos.add(n1);
                                l.videos.add(n2);
                            } else if (page == 2) {
                                Cms.Video hit = new Cms.Video();
                                hit.id = "hit2";
                                hit.title = "三体";
                                hit.year = "2023";
                                l.videos.add(hit);
                            } else if (page == 3) {
                                Cms.Video hit3 = new Cms.Video();
                                hit3.id = "hit3";
                                hit3.title = "三体";
                                hit3.year = "2008";
                                l.videos.add(hit3);
                            }
                            return l;
                        },
                        TvSearchPages.MAX_RESULTS);
        check(
                pagedCalls.get() == 2
                        && paged.videos.size() == 1
                        && "hit2".equals(paged.videos.get(0).id)
                        && paged.hasMore(),
                "transition 1: page 1 all-noise advances to page 2 valid hit and preserves page 3 cursor");
        TvSearchPages pagedNext =
                paged.nextVideos(
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            Cms.Listing l = new Cms.Listing();
                            l.page = page;
                            l.pageCount = 3;
                            Cms.Video dup = new Cms.Video();
                            dup.id = "hit2";
                            dup.title = "三体";
                            Cms.Video hit3 = new Cms.Video();
                            hit3.id = "hit3";
                            hit3.title = "三体";
                            hit3.year = "2008";
                            l.videos.add(dup);
                            l.videos.add(hit3);
                            return l;
                        },
                        TvSearchPages.MAX_RESULTS,
                        TvSearchPages.MAX_RESULTS);
        check(
                pagedNext.videos.size() == 2
                        && "hit2".equals(pagedNext.videos.get(0).id)
                        && "hit3".equals(pagedNext.videos.get(1).id)
                        && !pagedNext.hasMore(),
                "transition 2: cross-page duplicate siteKey+vodId deduped while distinct year/id preserved");

        // Transition 2b: Same siteKey+vodId deduped across retries/batches; distinct sites &
        // distinct years kept
        Cms.Site siteA = site("A", "星海源");
        Cms.Site siteB = site("B", "远航源");
        Cms.Video a1 = new Cms.Video();
        a1.id = "1";
        a1.title = "三体";
        a1.year = "2023";
        Cms.Video a1Dup = new Cms.Video();
        a1Dup.id = "1";
        a1Dup.title = "三体";
        a1Dup.year = "2023";
        Cms.Video b1 = new Cms.Video();
        b1.id = "1";
        b1.title = "三体";
        b1.year = "2008";
        List<TvSearchMatcher.Hit> dedupHits =
                TvSearchMatcher.sourceHits(
                        Arrays.asList(
                                new GlobalSearchScreen.SourceResult(
                                        siteA,
                                        Arrays.asList(a1, a1Dup),
                                        SearchCoordinator.Outcome.RESULT),
                                new GlobalSearchScreen.SourceResult(
                                        siteB,
                                        Collections.singletonList(b1),
                                        SearchCoordinator.Outcome.RESULT)),
                        "");
        check(
                dedupHits.size() == 2
                        && "A:1".equals(dedupHits.get(0).stableKey())
                        && "B:1".equals(dedupHits.get(1).stableKey()),
                "transition 2b: same siteKey+vodId deduplicated; different site same vodId & title preserved");

        // Subsequent queries supersede unfinished requests.
        final AtomicInteger currentSerial = new AtomicInteger(1);
        final List<String> published = Collections.synchronizedList(new ArrayList<>());
        CountDownLatch slowEntered = new CountDownLatch(1);
        CountDownLatch releaseSlow = new CountDownLatch(1);
        CountDownLatch firstDelivered = new CountDownLatch(1);
        final int firstSerial = currentSerial.incrementAndGet();
        SearchCoordinator firstQuery =
                new SearchCoordinator(
                        (s, q) -> {
                            slowEntered.countDown();
                            releaseSlow.await(2, TimeUnit.SECONDS);
                            Cms.Video v = new Cms.Video();
                            v.id = "late_result";
                            v.title = "三体2";
                            return Collections.singletonList(v);
                        },
                        (s, videos, o) -> {
                            if (currentSerial.get() == firstSerial) {
                                for (Cms.Video v : videos) published.add(v.id);
                            }
                            firstDelivered.countDown();
                        });
        firstQuery.start(Collections.singletonList(siteA), "三体");
        check(slowEntered.await(2, TimeUnit.SECONDS), "transition 3: slow source worker entered");
        currentSerial.incrementAndGet();
        releaseSlow.countDown();
        firstDelivered.await(2, TimeUnit.SECONDS);
        firstQuery.close();
        check(
                published.isEmpty(),
                "transition 3: old query callback is ignored after submitting a new one");

        // Responsive column layout policy check (720p / 1080p / 1.3x / wide)
        check(
                GlobalSearchScreen.computeTvSearchColumns(740f, 1.0f) == 5
                        && GlobalSearchScreen.computeTvSearchColumns(599f, 1.0f) == 4
                        && GlobalSearchScreen.computeTvSearchColumns(599f, 1.3f) == 3
                        && GlobalSearchScreen.computeTvSearchColumns(440f, 1.0f) == 3,
                "responsive Apple TV search wall columns adapt cleanly to width and 1.3x fontScale");

        // Bounded paging across repeated missing-title rows.
        AtomicInteger r13ThirdPageCalls = new AtomicInteger();
        TvSearchPages r13ThirdPage =
                TvSearchPages.firstVideos(
                        "三体",
                        Collections.singletonList("三体"),
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            r13ThirdPageCalls.incrementAndGet();
                            Cms.Listing l = new Cms.Listing();
                            l.page = page;
                            l.pageCount = 3;
                            Cms.Video v = new Cms.Video();
                            if (page < 3) {
                                v.id = "pinned";
                                v.title = "";
                            } else {
                                v.id = "found";
                                v.title = "三体";
                            }
                            l.videos.add(v);
                            return l;
                        },
                        TvSearchPages.MAX_RESULTS);
        check(
                r13ThirdPageCalls.get() == 3
                        && r13ThirdPage.videos.size() == 1
                        && "found".equals(r13ThirdPage.videos.get(0).id),
                "R13 #1a: skips repeated unusable page 1-2 and finds valid hit on page 3");

        // R13 #1a-bounded: Endless repeating server still stops boundedly
        AtomicInteger r13EndlessCalls = new AtomicInteger();
        TvSearchPages r13Endless =
                TvSearchPages.firstVideos(
                        "三体",
                        Collections.singletonList("三体"),
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            r13EndlessCalls.incrementAndGet();
                            Cms.Listing l = new Cms.Listing();
                            l.page = page;
                            l.pageCount = 99;
                            Cms.Video v = new Cms.Video();
                            v.id = "pinned";
                            v.title = "";
                            l.videos.add(v);
                            return l;
                        },
                        TvSearchPages.MAX_RESULTS);
        check(
                r13Endless.videos.isEmpty() && r13EndlessCalls.get() <= 3 && !r13Endless.hasMore(),
                "R13 #1a-bounded: endless repeating irrelevant source terminates boundedly");

        // A later page can fill in a missing on-site title for an earlier ID.
        TvSearchPages r13Enriched =
                TvSearchPages.firstVideos(
                        "三体",
                        Collections.singletonList("三体"),
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            Cms.Listing l = new Cms.Listing();
                            l.page = page;
                            l.pageCount = 2;
                            Cms.Video v = new Cms.Video();
                            v.id = "same";
                            v.title = page == 2 ? "Three Body" : "";
                            l.videos.add(v);
                            return l;
                        },
                        TvSearchPages.MAX_RESULTS);
        check(
                r13Enriched.videos.size() == 1 && "same".equals(r13Enriched.videos.get(0).id),
                "R13 #1b: same video ID enriched with title on page 2 is re-evaluated and admitted once");

        // The CMS retains punctuation in alias metadata.
        Cms.Listing faceOffListing =
                Cms.listing(
                        "{\"page\":1,\"pagecount\":1,\"list\":[{\"vod_id\":\"f1\",\"vod_name\":\"变脸\",\"alias\":\"Face/Off\"}]}");
        Cms.Video faceOff = faceOffListing.videos.get(0);
        check(
                faceOff.aliases.size() == 1 && "Face/Off".equals(faceOff.aliases.get(0)),
                "CMS preserves a slash in an alias");

        // Source order survives truncation on low-memory televisions.
        int lowRamCap = TvSearchBudget.initialPerSourceCap(200, true, true);
        TvSearchPages r13NativeCap =
                TvSearchPages.firstVideos(
                        "三体",
                        Collections.singletonList("三体"),
                        TvSearchMatcher.SOURCE_VIDEOS,
                        (term, page) -> {
                            Cms.Listing l = new Cms.Listing();
                            l.page = 1;
                            l.pageCount = 1;
                            String[][] raw = {
                                {"p1", "三体：花絮", ""},
                                {"p2", "三体2", ""},
                                {"p3", "三体前传", ""},
                                {"p4", "三体广播剧", ""},
                                {"exact-alias", "Three Body", "三体"},
                            };
                            for (String[] row : raw) {
                                Cms.Video v = new Cms.Video();
                                v.id = row[0];
                                v.title = row[1];
                                if (!row[2].isEmpty()) v.aliases.add(row[2]);
                                l.videos.add(v);
                            }
                            return l;
                        },
                        lowRamCap);
        check(
                lowRamCap == 4
                        && r13NativeCap.videos.size() == 4
                        && "p1".equals(r13NativeCap.videos.get(0).id),
                "low-RAM cap=4 retains the first four records from the site");

        // R13 #3: Pagination focus resolution stays on first newly added card (#25) or anchor,
        // never 0
        List<TvSearchMatcher.Hit> hits48 = new ArrayList<>();
        Set<String> prev24 = new LinkedHashSet<>();
        for (int i = 0; i < 48; i++) {
            Cms.Video v = new Cms.Video();
            v.id = "v" + i;
            v.title = "三体" + i;
            TvSearchMatcher.Hit rh = new TvSearchMatcher.Hit(siteA, v);
            hits48.add(rh);
            if (i < 24) prev24.add(rh.stableKey());
        }
        int localTarget =
                GlobalSearchScreen.resolvePaginationFocusIndex(hits48, prev24, 24, "A:v23");
        int noNewTarget =
                GlobalSearchScreen.resolvePaginationFocusIndex(
                        hits48.subList(0, 24), prev24, 24, "A:v23");
        check(
                localTarget == 24 && noNewTarget == 23,
                "R13 #3: pagination focus advances to index 24 (card #25) or keeps anchor 23, never jumps to 0");

        // R13 #4: Unicode blank queries (ASCII space, U+3000, U+00A0) -> 0 recall terms & 0 source
        // calls
        for (String blankQ : new String[] {"   ", "\u3000", "\u00a0", " \u3000\u00a0 "}) {
            AtomicInteger blankCalls = new AtomicInteger();
            List<String> terms = Collections.singletonList(blankQ);
            TvSearchPages blankPages =
                    TvSearchPages.firstVideos(
                            blankQ,
                            terms,
                            TvSearchMatcher.SOURCE_VIDEOS,
                            (term, page) -> {
                                blankCalls.incrementAndGet();
                                return new Cms.Listing();
                            },
                            TvSearchPages.MAX_RESULTS);
            check(
                    TvSearchMatcher.isBlankQuery(blankQ)
                            && blankCalls.get() == 0
                            && blankPages.videos.isEmpty(),
                    "R13 #4: Unicode blank query produces 0 recall terms and 0 source calls");
        }

        // Trending shows discovery (offline/seed check with 0 CMS source calls)
        TvCuratedHome.Catalog hotSeed = TvCuratedHome.peekOrSeed(null);
        check(
                hotSeed != null && !hotSeed.hotDramas.isEmpty() && !hotSeed.hotMovies.isEmpty(),
                "Search empty-state hot recommendations available instantaneously with 0 CMS source calls");

        // R14 #1: 200-site low-RAM cap=4 auto-advance MUST preserve remainder on page 2 and page 3
        // cursor
        int r14LowRamCap = TvSearchBudget.initialPerSourceCap(200, true, true);
        SearchVariants.VideoMatch sourceVideos = TvSearchMatcher.SOURCE_VIDEOS;
        for (int[] r14Spec : new int[][] {{1, 5, 6}, {1, 4, 5}, {0, 5, 11}}) {
            final boolean noiseFirst = r14Spec[0] == 1;
            final int secondPageMatches = r14Spec[1];
            final int expectedTotal = r14Spec[2];
            TvSearchPages.Fetch budgetFetch =
                    (term, pageNum) -> {
                        Cms.Listing l = new Cms.Listing();
                        l.page = pageNum;
                        l.pageCount = 3;
                        int cnt =
                                pageNum == 1
                                        ? (noiseFirst ? 1 : 5)
                                        : pageNum == 2 ? secondPageMatches : 1;
                        for (int i = 1; i <= cnt; i++) {
                            Cms.Video v = new Cms.Video();
                            v.id = "p" + pageNum + "-" + i;
                            v.title = (pageNum == 1 && noiseFirst) ? "" : "三体";
                            l.videos.add(v);
                        }
                        return l;
                    };
            TvSearchPages pg =
                    TvSearchPages.firstVideos(
                            "三体",
                            Collections.singletonList("三体"),
                            sourceVideos,
                            budgetFetch,
                            r14LowRamCap);
            check(
                    pg.videos.size() == r14LowRamCap && pg.hasMore() && !pg.limited,
                    "R14 #1: initial cap="
                            + r14LowRamCap
                            + " preserves hasMore (noiseFirst="
                            + noiseFirst
                            + ", p2="
                            + secondPageMatches
                            + ")");
            for (int step = 0; step < 4 && pg.hasMore(); step++) {
                pg = pg.nextVideos(sourceVideos, budgetFetch, 16, 100);
            }
            Set<String> uniqueIds = new LinkedHashSet<>();
            for (Cms.Video v : pg.videos) uniqueIds.add(v.id);
            check(
                    pg.videos.size() == expectedTotal && uniqueIds.size() == expectedTotal,
                    "R14 #1: manual load more recovers all "
                            + expectedTotal
                            + " unique hits (got "
                            + pg.videos.size()
                            + ")");
        }

        // R14 #3: Late single-source pagination callback MUST NOT hijack "全部" or another source
        check(
                GlobalSearchScreen.shouldApplyPaginationViewUpdate("star_a", "star_a", 3, 3),
                "R14 #3: staying on original source applies pagination limit/focus");
        check(
                !GlobalSearchScreen.shouldApplyPaginationViewUpdate("star_a", "", 3, 4),
                "R14 #3: switching from single source to 全部 blocks stale pagination focus/limit");
        check(
                !GlobalSearchScreen.shouldApplyPaginationViewUpdate("star_a", "star_b", 3, 4),
                "R14 #3: switching from single source to another source blocks stale pagination focus/limit");
        check(
                !GlobalSearchScreen.shouldApplyPaginationViewUpdate("star_a", "star_a", 3, 5),
                "R14 #3: switching away and back blocks stale pagination from prior epoch");
        check(
                GlobalSearchScreen.shouldApplyPaginationViewUpdate("", "", 1, 1),
                "R14 #3: staying on 全部 applies pagination limit/focus");

        // Later pages append while preserving the active card and filter focus.
        {
            List<Cms.Video> aInit = new ArrayList<>();
            for (int i = 1; i <= 24; i++) {
                Cms.Video v = new Cms.Video();
                v.id = "p" + i;
                v.title = "三体前传" + i;
                aInit.add(v);
            }
            Cms.Video bBonus = new Cms.Video();
            bBonus.id = "bonus";
            bBonus.title = "三体其他";
            GlobalSearchScreen.SourceResult otherB =
                    new GlobalSearchScreen.SourceResult(
                            siteB,
                            Collections.singletonList(bBonus),
                            SearchCoordinator.Outcome.RESULT);
            SearchVariants.VideoMatch nativeOrder = TvSearchMatcher.SOURCE_VIDEOS;
            TvSearchPages.Fetch strongLateFetch =
                    (term, page) -> {
                        Cms.Listing l = new Cms.Listing();
                        l.page = page;
                        l.pageCount = 2;
                        if (page == 1) {
                            l.videos.addAll(aInit);
                        } else {
                            Cms.Video late = new Cms.Video();
                            late.id = "late_exact";
                            late.title = "三体";
                            l.videos.add(late);
                        }
                        return l;
                    };
            TvSearchPages firstA =
                    TvSearchPages.firstVideos(
                            "三体",
                            Collections.singletonList("三体"),
                            nativeOrder,
                            strongLateFetch,
                            24);
            List<TvSearchMatcher.Hit> beforeRanked =
                    TvSearchMatcher.sourceHits(
                            Arrays.asList(
                                    new GlobalSearchScreen.SourceResult(
                                            siteA,
                                            firstA.videos,
                                            SearchCoordinator.Outcome.RESULT,
                                            firstA),
                                    otherB),
                            "");
            List<TvSearchMatcher.Hit> beforeVis =
                    GlobalSearchScreen.projectVisibleHits(
                            beforeRanked, 24, Collections.emptyList(), "", false);
            List<String> prevKeys24 = new ArrayList<>();
            for (TvSearchMatcher.Hit h : beforeVis) prevKeys24.add(h.stableKey());
            String focused24 = prevKeys24.get(23);

            // 1) Late higher-tier valid hit while user switched to "全部" and focused A:p24
            TvSearchPages secondA = firstA.nextVideos(nativeOrder, strongLateFetch, 16, 100);
            List<TvSearchMatcher.Hit> afterStrongRanked =
                    TvSearchMatcher.sourceHits(
                            Arrays.asList(
                                    new GlobalSearchScreen.SourceResult(
                                            siteA,
                                            secondA.videos,
                                            SearchCoordinator.Outcome.RESULT,
                                            secondA),
                                    otherB),
                            "");
            List<TvSearchMatcher.Hit> afterStrongVis =
                    GlobalSearchScreen.projectVisibleHits(
                            afterStrongRanked, 24, prevKeys24, focused24, true);
            List<String> afterStrongKeys = new ArrayList<>();
            for (TvSearchMatcher.Hit h : afterStrongVis) afterStrongKeys.add(h.stableKey());
            check(
                    "A:p24".equals(focused24)
                            && secondA.videos.size() == 25
                            && "A:late_exact".equals(afterStrongRanked.get(24).stableKey())
                            && afterStrongVis.size() == 24
                            && afterStrongKeys.indexOf("A:p24") == 23
                            && "A:p1".equals(afterStrongKeys.get(0)),
                    "later native result appends after A:p24, which retains focus");

            List<TvSearchMatcher.Hit> activeResearchVis =
                    GlobalSearchScreen.projectVisibleHits(
                            afterStrongRanked, 24, Collections.emptyList(), "", false);
            check(
                    activeResearchVis.size() == 24
                            && "A:p1".equals(activeResearchVis.get(0).stableKey()),
                    "filter refresh keeps the first on-site result");

            // 3) Staying on source A (pendingPaginationFocus -> preserveFocusedPosition=false,
            // limit=48)
            // reveals and focuses newly added full match A:late_exact!
            List<TvSearchMatcher.Hit> stayOnARanked =
                    TvSearchMatcher.sourceHits(
                            Collections.singletonList(
                                    new GlobalSearchScreen.SourceResult(
                                            siteA,
                                            secondA.videos,
                                            SearchCoordinator.Outcome.RESULT,
                                            secondA)),
                            "A");
            List<TvSearchMatcher.Hit> stayOnAVis =
                    GlobalSearchScreen.projectVisibleHits(
                            stayOnARanked, 48, prevKeys24, focused24, false);
            int stayTargetIdx =
                    GlobalSearchScreen.resolvePaginationFocusIndex(
                            stayOnAVis, new LinkedHashSet<>(prevKeys24), 24, focused24);
            check(
                    stayOnAVis.size() == 25
                            && "A:late_exact".equals(stayOnAVis.get(24).stableKey())
                            && stayTargetIdx == 24,
                    "explicit next page focuses the first newly added card");

            // 4) Late same-tier prefix hit keeps A:p24 at index 23 cleanly
            TvSearchPages.Fetch sameTierFetch =
                    (term, page) -> {
                        Cms.Listing l = new Cms.Listing();
                        l.page = page;
                        l.pageCount = 2;
                        if (page == 1) {
                            l.videos.addAll(aInit);
                        } else {
                            Cms.Video late = new Cms.Video();
                            late.id = "late_same";
                            late.title = "三体番外";
                            l.videos.add(late);
                        }
                        return l;
                    };
            TvSearchPages secondSame = firstA.nextVideos(nativeOrder, sameTierFetch, 16, 100);
            List<TvSearchMatcher.Hit> afterSameRanked =
                    TvSearchMatcher.sourceHits(
                            Arrays.asList(
                                    new GlobalSearchScreen.SourceResult(
                                            siteA,
                                            secondSame.videos,
                                            SearchCoordinator.Outcome.RESULT,
                                            secondSame),
                                    otherB),
                            "");
            List<TvSearchMatcher.Hit> afterSameVis =
                    GlobalSearchScreen.projectVisibleHits(
                            afterSameRanked, 24, prevKeys24, focused24, true);
            List<String> afterSameKeys = new ArrayList<>();
            for (TvSearchMatcher.Hit h : afterSameVis) afterSameKeys.add(h.stableKey());
            check(
                    secondSame.videos.size() == 25
                            && afterSameVis.size() == 24
                            && afterSameKeys.indexOf("A:p24") == 23
                            && "A:p1".equals(afterSameKeys.get(0)),
                    "R15 P2d: late same-tier hit updates cache while keeping A:p24 stable at index 23");
        }

        // R16 P2: Low-RAM TV 900-item global budget eviction protects active filter, visible cards
        // and focused card #24 across full_last_A, headroom_last_A_control, full_early_A_control,
        // 2-source-only cap (trimming incoming B with resumable cursor), and "全部" tab visible
        // protection.
        {
            final String q = "三体";
            final SearchVariants.VideoMatch nativeOrder = TvSearchMatcher.SOURCE_VIDEOS;
            final int cap = TvSearchBudget.globalCap(true, true);
            final int step = TvSearchBudget.pageStepCap(true, true);
            final int perSource = TvSearchBudget.initialPerSourceCap(15, true, true);
            check(
                    cap == 900 && step == 60 && perSource == 60,
                    "R16 P2 precheck: low-RAM TV budget constants (cap=900, step=60, 15-source initial=60)");

            final boolean[][] scenarios = {
                {true, true}, // full_last_A (exact R16 failure case!)
                {false, true}, // headroom_last_A_control
                {true, false}, // full_early_A_control
            };
            final String[] scenarioNames = {
                "full_last_A", "headroom_last_A_control", "full_early_A_control",
            };
            for (int sc = 0; sc < scenarios.length; sc++) {
                final boolean fullBudget = scenarios[sc][0];
                final boolean aCompletedLast = scenarios[sc][1];
                final String scName = scenarioNames[sc];
                Map<String, GlobalSearchScreen.SourceResult> sources = new LinkedHashMap<>();
                List<String> arrival = new ArrayList<>();
                arrival.add("B");
                if (!aCompletedLast) arrival.add("A");
                for (int i = 0; i < 13; i++) arrival.add("background-" + i);
                if (aCompletedLast) arrival.add("A");
                for (String key : arrival) {
                    Cms.Site s = site(key, key);
                    final int rows = (fullBudget || "A".equals(key) || "B".equals(key)) ? 60 : 50;
                    TvSearchPages first =
                            TvSearchPages.firstVideos(
                                    q,
                                    Collections.singletonList(q),
                                    nativeOrder,
                                    (term, page) -> {
                                        Cms.Listing l = new Cms.Listing();
                                        l.page = page;
                                        l.pageCount = 3;
                                        for (int idx = 0; idx < rows; idx++) {
                                            int idNum = 60 * (page - 1) + idx + 1;
                                            Cms.Video v = new Cms.Video();
                                            v.id = "p" + idNum;
                                            v.title = q + "前传" + idNum;
                                            l.videos.add(v);
                                        }
                                        return l;
                                    },
                                    perSource);
                    sources.put(
                            key,
                            new GlobalSearchScreen.SourceResult(
                                    s, first.videos, SearchCoordinator.Outcome.RESULT, first));
                }
                List<TvSearchMatcher.Hit> aBeforeRanked =
                        TvSearchMatcher.sourceHits(new ArrayList<>(sources.values()), "A");
                List<TvSearchMatcher.Hit> aBeforeVis =
                        GlobalSearchScreen.projectVisibleHits(
                                aBeforeRanked, 24, Collections.emptyList(), "", false);
                List<String> aBeforeKeys = new ArrayList<>();
                for (TvSearchMatcher.Hit h : aBeforeVis) aBeforeKeys.add(h.stableKey());
                String focused24 = aBeforeKeys.get(23);

                // User requested network next page on B, switched to A and focused A:p24, now B
                // returns 60 items.
                GlobalSearchScreen.SourceResult bPrev = sources.get("B");
                TvSearchPages bPage2 =
                        bPrev.pages.nextVideos(
                                nativeOrder,
                                (term, page) -> {
                                    Cms.Listing l = new Cms.Listing();
                                    l.page = page;
                                    l.pageCount = 3;
                                    for (int idx = 0; idx < 60; idx++) {
                                        int idNum = 60 * (page - 1) + idx + 1;
                                        Cms.Video v = new Cms.Video();
                                        v.id = "p" + idNum;
                                        v.title = q + "前传" + idNum;
                                        l.videos.add(v);
                                    }
                                    return l;
                                },
                                step,
                                cap);
                sources.put(
                        "B",
                        new GlobalSearchScreen.SourceResult(
                                bPrev.site,
                                bPage2.videos,
                                SearchCoordinator.Outcome.RESULT,
                                bPage2));
                boolean evicted =
                        TvSearchBudget.enforceGlobalResultsCap(sources, "A", "B", aBeforeKeys, cap);
                int totalAfter = 0;
                for (GlobalSearchScreen.SourceResult sr : sources.values()) {
                    totalAfter += sr.videos.size();
                }
                List<TvSearchMatcher.Hit> aAfterRanked =
                        TvSearchMatcher.sourceHits(new ArrayList<>(sources.values()), "A");
                List<TvSearchMatcher.Hit> aAfterVis =
                        GlobalSearchScreen.projectVisibleHits(
                                aAfterRanked, 24, aBeforeKeys, focused24, true);
                List<String> aAfterKeys = new ArrayList<>();
                for (TvSearchMatcher.Hit h : aAfterVis) aAfterKeys.add(h.stableKey());
                GlobalSearchScreen.SourceResult aAfter = sources.get("A");
                GlobalSearchScreen.SourceResult bAfter = sources.get("B");
                // Returning to B must still be able to fetch page 3!
                TvSearchPages bPage3 =
                        bAfter.pages.nextVideos(
                                nativeOrder,
                                (term, page) -> {
                                    Cms.Listing l = new Cms.Listing();
                                    l.page = page;
                                    l.pageCount = 3;
                                    for (int idx = 0; idx < 60; idx++) {
                                        int idNum = 60 * (page - 1) + idx + 1;
                                        Cms.Video v = new Cms.Video();
                                        v.id = "p" + idNum;
                                        v.title = q + "前传" + idNum;
                                        l.videos.add(v);
                                    }
                                    return l;
                                },
                                step,
                                cap);
                boolean evictedBackgroundStillResumable =
                        !fullBudget
                                || (sources.get("background-12").videos.isEmpty()
                                        && sources.get("background-12").pages.hasMore());
                check(
                        totalAfter <= cap
                                && (fullBudget ? evicted : !evicted)
                                && "A:p24".equals(focused24)
                                && aAfter.videos.size() == 60
                                && aAfterVis.size() == 24
                                && aAfterKeys.indexOf("A:p24") == 23
                                && !GlobalSearchScreen.shouldApplyPaginationViewUpdate(
                                        "B", "A", 1, 2)
                                && bAfter.videos.size() == 120
                                && bAfter.pages.hasMore()
                                && bPage3.videos.size() == 180
                                && evictedBackgroundStillResumable,
                        "R16 P2 ("
                                + scName
                                + "): total="
                                + totalAfter
                                + "<=900, A_cached="
                                + aAfter.videos.size()
                                + ", A:p24 idx="
                                + aAfterKeys.indexOf("A:p24")
                                + ", B resumable -> "
                                + bPage3.videos.size());
            }

            // R16 P2 extra 1: 2-source-only full budget (A=600 active last, B=300->360 late
            // incoming)
            // -> Pass 2 trims incoming B back to 300 while keeping B.pages.hasMore()==true and A
            // untouched!
            {
                Map<String, GlobalSearchScreen.SourceResult> twoSrc = new LinkedHashMap<>();
                TvSearchPages.Fetch bigFetch =
                        (term, page) -> {
                            Cms.Listing l = new Cms.Listing();
                            l.page = page;
                            l.pageCount = 12;
                            for (int idx = 0; idx < 60; idx++) {
                                int idNum = 60 * (page - 1) + idx + 1;
                                Cms.Video v = new Cms.Video();
                                v.id = "p" + idNum;
                                v.title = q + "前传" + idNum;
                                l.videos.add(v);
                            }
                            return l;
                        };
                TvSearchPages bPages =
                        TvSearchPages.firstVideos(
                                q, Collections.singletonList(q), nativeOrder, bigFetch, 60);
                for (int k = 0; k < 4; k++)
                    bPages = bPages.nextVideos(nativeOrder, bigFetch, 60, cap); // 300
                TvSearchPages aPages =
                        TvSearchPages.firstVideos(
                                q, Collections.singletonList(q), nativeOrder, bigFetch, 60);
                for (int k = 0; k < 9; k++)
                    aPages = aPages.nextVideos(nativeOrder, bigFetch, 60, cap); // 600
                twoSrc.put(
                        "B",
                        new GlobalSearchScreen.SourceResult(
                                site("B", "B"),
                                bPages.videos,
                                SearchCoordinator.Outcome.RESULT,
                                bPages));
                twoSrc.put(
                        "A",
                        new GlobalSearchScreen.SourceResult(
                                site("A", "A"),
                                aPages.videos,
                                SearchCoordinator.Outcome.RESULT,
                                aPages));
                List<String> aVisKeys = new ArrayList<>();
                for (int i = 1; i <= 24; i++) aVisKeys.add("A:p" + i);
                TvSearchPages bNext =
                        bPages.nextVideos(nativeOrder, bigFetch, 60, cap); // 360 -> total 960
                twoSrc.put(
                        "B",
                        new GlobalSearchScreen.SourceResult(
                                site("B", "B"),
                                bNext.videos,
                                SearchCoordinator.Outcome.RESULT,
                                bNext));
                boolean ev2 =
                        TvSearchBudget.enforceGlobalResultsCap(twoSrc, "A", "B", aVisKeys, cap);
                int tot2 = twoSrc.get("A").videos.size() + twoSrc.get("B").videos.size();
                TvSearchPages bResume =
                        twoSrc.get("B").pages.nextVideos(nativeOrder, bigFetch, 60, cap);
                check(
                        ev2
                                && tot2 == 900
                                && twoSrc.get("A").videos.size() == 600
                                && twoSrc.get("B").videos.size() == 300
                                && twoSrc.get("B").pages.hasMore()
                                && bResume.videos.size() == 360,
                        "R16 P2 (2-source-only full budget): trims incoming B to 300 with resumable cursor, keeps active A=600 intact");
            }

            // R16 P2 extra 2: "全部" activeFilter ("") with focused A:p24 in visible keys protects A
            // from eviction!
            {
                Map<String, GlobalSearchScreen.SourceResult> allTab = new LinkedHashMap<>();
                List<String> keysOrder = new ArrayList<>();
                keysOrder.add("B");
                for (int i = 0; i < 13; i++) keysOrder.add("background-" + i);
                keysOrder.add("A");
                for (String key : keysOrder) {
                    TvSearchPages first =
                            TvSearchPages.firstVideos(
                                    q,
                                    Collections.singletonList(q),
                                    nativeOrder,
                                    (term, page) -> {
                                        Cms.Listing l = new Cms.Listing();
                                        l.page = page;
                                        l.pageCount = 2;
                                        for (int idx = 0; idx < 60; idx++) {
                                            int idNum = 60 * (page - 1) + idx + 1;
                                            Cms.Video v = new Cms.Video();
                                            v.id = "p" + idNum;
                                            v.title = q + "前传" + idNum;
                                            l.videos.add(v);
                                        }
                                        return l;
                                    },
                                    60);
                    allTab.put(
                            key,
                            new GlobalSearchScreen.SourceResult(
                                    site(key, key),
                                    first.videos,
                                    SearchCoordinator.Outcome.RESULT,
                                    first));
                }
                List<String> visOnAll = new ArrayList<>();
                for (int i = 1; i <= 24; i++) visOnAll.add("A:p" + i);
                GlobalSearchScreen.SourceResult b0 = allTab.get("B");
                TvSearchPages b2 =
                        b0.pages.nextVideos(
                                nativeOrder,
                                (term, page) -> {
                                    Cms.Listing l = new Cms.Listing();
                                    l.page = page;
                                    l.pageCount = 2;
                                    for (int idx = 0; idx < 60; idx++) {
                                        int idNum = 60 * (page - 1) + idx + 1;
                                        Cms.Video v = new Cms.Video();
                                        v.id = "p" + idNum;
                                        v.title = q + "前传" + idNum;
                                        l.videos.add(v);
                                    }
                                    return l;
                                },
                                60,
                                cap);
                allTab.put(
                        "B",
                        new GlobalSearchScreen.SourceResult(
                                b0.site, b2.videos, SearchCoordinator.Outcome.RESULT, b2));
                boolean evAll =
                        TvSearchBudget.enforceGlobalResultsCap(allTab, "", "B", visOnAll, cap);
                int totAll = 0;
                for (GlobalSearchScreen.SourceResult sr : allTab.values())
                    totAll += sr.videos.size();
                boolean hasAp24 = false;
                for (Cms.Video v : allTab.get("A").videos) {
                    if ("p24".equals(v.id)) {
                        hasAp24 = true;
                        break;
                    }
                }
                check(
                        evAll && totAll == 900 && allTab.get("A").videos.size() >= 24 && hasAp24,
                        "R16 P2 (all-tab visible focus protection): total=900 and visible A:p24 retained");
            }

            // R17 P2a: 15 sources x 60 = 900 expanded to 900 on "全部" -> stop zero-progress
            // pagination loops cleanly (0 repeated fetches across 3 More clicks), guide switching
            // to a single source tab, and switching to B immediately fetches page 2 (60 -> 120)!
            {
                Map<String, GlobalSearchScreen.SourceResult> all900 = new LinkedHashMap<>();
                List<String> order = new ArrayList<>();
                order.add("B");
                order.add("film");
                for (int i = 0; i < 12; i++) order.add("background-" + i);
                order.add("A");
                for (String key : order) {
                    TvSearchPages first =
                            TvSearchPages.firstVideos(
                                    q,
                                    Collections.singletonList(q),
                                    nativeOrder,
                                    (term, page) -> {
                                        Cms.Listing l = new Cms.Listing();
                                        l.page = page;
                                        l.pageCount = 3;
                                        for (int idx = 0; idx < 60; idx++) {
                                            int idNum = 60 * (page - 1) + idx + 1;
                                            Cms.Video v = new Cms.Video();
                                            v.id = "p" + idNum;
                                            v.title = q + "前传" + idNum;
                                            l.videos.add(v);
                                        }
                                        return l;
                                    },
                                    60);
                    all900.put(
                            key,
                            new GlobalSearchScreen.SourceResult(
                                    site(key, key),
                                    first.videos,
                                    SearchCoordinator.Outcome.RESULT,
                                    first));
                }
                List<TvSearchMatcher.Hit> allRanked =
                        TvSearchMatcher.sourceHits(new ArrayList<>(all900.values()), "");
                int netCallsOnAll = 0;
                for (int click = 0; click < 3; click++) {
                    GlobalSearchScreen.SourceResult cand =
                            GlobalSearchScreen.selectNextPageSource(
                                    all900, "", 900, 900, allRanked.size(), 912 + click * 24, cap);
                    if (cand != null) netCallsOnAll++;
                }
                boolean exhaustedAll =
                        GlobalSearchScreen.isAllTabBudgetExhausted(
                                "", 900, 900, allRanked.size(), 912, cap);
                boolean exhaustedSingleB =
                        GlobalSearchScreen.isAllTabBudgetExhausted("B", 60, 900, 60, 72, cap);
                GlobalSearchScreen.SourceResult singleBNext =
                        GlobalSearchScreen.selectNextPageSource(all900, "B", 60, 900, 60, 72, cap);
                List<Integer> bControlPages = new ArrayList<>();
                TvSearchPages bPage2 =
                        singleBNext.pages.nextVideos(
                                nativeOrder,
                                (term, page) -> {
                                    bControlPages.add(page);
                                    Cms.Listing l = new Cms.Listing();
                                    l.page = page;
                                    l.pageCount = 3;
                                    for (int idx = 0; idx < 60; idx++) {
                                        int idNum = 60 * (page - 1) + idx + 1;
                                        Cms.Video v = new Cms.Video();
                                        v.id = "p" + idNum;
                                        v.title = q + "前传" + idNum;
                                        l.videos.add(v);
                                    }
                                    return l;
                                },
                                60,
                                cap);
                all900.put(
                        "B",
                        new GlobalSearchScreen.SourceResult(
                                singleBNext.site,
                                bPage2.videos,
                                SearchCoordinator.Outcome.RESULT,
                                bPage2));
                List<TvSearchBudget.ProtectedItem> bProt = new ArrayList<>();
                for (Cms.Video v : bPage2.videos) {
                    bProt.add(new TvSearchBudget.ProtectedItem("B", v.id));
                }
                TvSearchBudget.enforceGlobalResultsCapByItems(all900, "B", "B", bProt, cap);
                int totAfterB = 0;
                for (GlobalSearchScreen.SourceResult sr : all900.values())
                    totAfterB += sr.videos.size();
                check(
                        exhaustedAll
                                && netCallsOnAll == 0
                                && !exhaustedSingleB
                                && singleBNext != null
                                && "B".equals(singleBNext.site.key)
                                && bControlPages.equals(Collections.singletonList(2))
                                && all900.get("B").videos.size() == 120
                                && totAfterB <= cap,
                        "R17 P2a: 900-expanded All-tab halts redundant fetches (0 calls) while switching to single source B resumes 60->120");
            }

            // R17 P2b: Overlapping colon site keys ("film" + "film:hk") AND colon inside video IDs
            // ("ep:24:hd") stay fully protected under BOTH string-key and two-field ProtectedItem
            // APIs!
            for (String specialKey : new String[] {"film:hk", "film-hk"}) {
                for (boolean useStructuredItems : new boolean[] {false, true}) {
                    for (boolean colonInVodId : new boolean[] {false, true}) {
                        Map<String, GlobalSearchScreen.SourceResult> map = new LinkedHashMap<>();
                        List<String> keysOrder = new ArrayList<>();
                        keysOrder.add("B");
                        keysOrder.add("film");
                        for (int i = 0; i < 12; i++) keysOrder.add("background-" + i);
                        keysOrder.add(specialKey);
                        for (String key : keysOrder) {
                            final String siteKey = key;
                            TvSearchPages first =
                                    TvSearchPages.firstVideos(
                                            q,
                                            Collections.singletonList(q),
                                            nativeOrder,
                                            (term, page) -> {
                                                Cms.Listing l = new Cms.Listing();
                                                l.page = page;
                                                l.pageCount = 3;
                                                for (int idx = 0; idx < 60; idx++) {
                                                    int idNum = 60 * (page - 1) + idx + 1;
                                                    Cms.Video v = new Cms.Video();
                                                    v.id =
                                                            colonInVodId
                                                                    ? ("ep:" + idNum + ":hd")
                                                                    : ("p" + idNum);
                                                    v.title =
                                                            siteKey.equals(specialKey)
                                                                    ? (q + "外传" + idNum)
                                                                    : ("纪实" + q + idNum);
                                                    l.videos.add(v);
                                                }
                                                return l;
                                            },
                                            60);
                            map.put(
                                    siteKey,
                                    new GlobalSearchScreen.SourceResult(
                                            site(siteKey, siteKey),
                                            first.videos,
                                            SearchCoordinator.Outcome.RESULT,
                                            first));
                        }
                        List<TvSearchMatcher.Hit> rankedBefore =
                                TvSearchMatcher.sourceHits(new ArrayList<>(map.values()), "");
                        // Simulate scrolling the All wall to the first row of the last responding
                        // site.
                        int visibleOffset = rankedBefore.size() - map.get(specialKey).videos.size();
                        List<TvSearchMatcher.Hit> visBefore =
                                rankedBefore.subList(visibleOffset, visibleOffset + 24);
                        List<String> visKeysBefore = new ArrayList<>();
                        List<TvSearchBudget.ProtectedItem> visItemsBefore = new ArrayList<>();
                        for (TvSearchMatcher.Hit h : visBefore) {
                            visKeysBefore.add(h.stableKey());
                            visItemsBefore.add(
                                    new TvSearchBudget.ProtectedItem(h.site.key, h.video.id));
                        }
                        String focusKey = visKeysBefore.get(23);
                        GlobalSearchScreen.SourceResult bSrc = map.get("B");
                        TvSearchPages bNext =
                                bSrc.pages.nextVideos(
                                        nativeOrder,
                                        (term, page) -> {
                                            Cms.Listing l = new Cms.Listing();
                                            l.page = page;
                                            l.pageCount = 3;
                                            for (int idx = 0; idx < 60; idx++) {
                                                int idNum = 60 * (page - 1) + idx + 1;
                                                Cms.Video v = new Cms.Video();
                                                v.id =
                                                        colonInVodId
                                                                ? ("ep:" + idNum + ":hd")
                                                                : ("p" + idNum);
                                                v.title = "纪实" + q + idNum;
                                                l.videos.add(v);
                                            }
                                            return l;
                                        },
                                        60,
                                        cap);
                        map.put(
                                "B",
                                new GlobalSearchScreen.SourceResult(
                                        bSrc.site,
                                        bNext.videos,
                                        SearchCoordinator.Outcome.RESULT,
                                        bNext));
                        if (useStructuredItems) {
                            TvSearchBudget.enforceGlobalResultsCapByItems(
                                    map, "", "B", visItemsBefore, cap);
                        } else {
                            TvSearchBudget.enforceGlobalResultsCap(
                                    map, "", "B", visKeysBefore, cap);
                        }
                        int totalAfter = 0;
                        for (GlobalSearchScreen.SourceResult sr : map.values()) {
                            totalAfter += sr.videos.size();
                        }
                        List<TvSearchMatcher.Hit> rankedAfter =
                                TvSearchMatcher.sourceHits(new ArrayList<>(map.values()), "");
                        List<TvSearchMatcher.Hit> visAfter =
                                GlobalSearchScreen.projectVisibleHits(
                                        rankedAfter.subList(
                                                rankedAfter.size()
                                                        - map.get(specialKey).videos.size(),
                                                rankedAfter.size()),
                                        24,
                                        visKeysBefore,
                                        focusKey,
                                        true);
                        List<String> visKeysAfter = new ArrayList<>();
                        for (TvSearchMatcher.Hit h : visAfter) visKeysAfter.add(h.stableKey());
                        check(
                                totalAfter <= cap
                                        && map.get(specialKey).videos.size() == 60
                                        && visKeysAfter.size() == 24
                                        && visKeysAfter.indexOf(focusKey) == 23
                                        && visKeysAfter.get(0).equals(visKeysBefore.get(0)),
                                "R17 P2b (key="
                                        + specialKey
                                        + ", structured="
                                        + useStructuredItems
                                        + ", colonVod="
                                        + colonInVodId
                                        + "): retains 60 items, total<=900, focused index stays 23");
                    }
                }
            }
        }

        // R18 P2: Unambiguous two-field (siteKey, vodId) identity across dedup, bijective
        // stableKey, card tags, pagination/focus anchors, and budget protection.
        // Concrete collision pair: (site="film", vod="hk:p24", title="三体前传") vs
        // (site="film:hk", vod="p24", title="三体") for the query "三体".
        {
            TvSearchMatcher.HitId idA = new TvSearchMatcher.HitId("film", "hk:p24");
            TvSearchMatcher.HitId idB = new TvSearchMatcher.HitId("film:hk", "p24");
            check(!idA.equals(idB), "R18 P2: HitId distinguishes (film, hk:p24) vs (film:hk, p24)");
            check(
                    "film:hk%3Ap24".equals(idA.stableKey())
                            && "film%3Ahk:p24".equals(idB.stableKey())
                            && !idA.stableKey().equals(idB.stableKey()),
                    "R18 P2: bijective stableKey avoids colon boundary collision");
            check(
                    "star_a:p24".equals(TvSearchMatcher.stableKey("star_a", "p24")),
                    "R18 P2: plain keys without colons/percent stay backward-compatible");
            TvSearchMatcher.HitId literalPercent = new TvSearchMatcher.HitId("film%3Ahk", "p%25:1");
            check(
                    literalPercent.equals(
                                    TvSearchMatcher.HitId.parseKey(literalPercent.stableKey()))
                            && idA.equals(TvSearchMatcher.HitId.parseKey(idA.stableKey()))
                            && idB.equals(TvSearchMatcher.HitId.parseKey(idB.stableKey())),
                    "R18 P2: HitId.parseKey round-trips colon and literal percent escapes losslessly");

            Cms.Site siteFilm = new Cms.Site();
            siteFilm.key = "film";
            siteFilm.name = "Film";
            Cms.Video vPrequel = new Cms.Video();
            vPrequel.id = "hk:p24";
            vPrequel.title = "三体前传";

            Cms.Site siteFilmHk = new Cms.Site();
            siteFilmHk.key = "film:hk";
            siteFilmHk.name = "Film HK";
            Cms.Video vExact = new Cms.Video();
            vExact.id = "p24";
            vExact.title = "三体";

            GlobalSearchScreen.SourceResult srFilm =
                    new GlobalSearchScreen.SourceResult(
                            siteFilm,
                            Collections.singletonList(vPrequel),
                            SearchCoordinator.Outcome.RESULT);
            GlobalSearchScreen.SourceResult srFilmHk =
                    new GlobalSearchScreen.SourceResult(
                            siteFilmHk,
                            Collections.singletonList(vExact),
                            SearchCoordinator.Outcome.RESULT);

            // Both arrival orders must preserve both items on "全部" in original site order.
            for (int order = 0; order < 2; order++) {
                List<GlobalSearchScreen.SourceResult> pair =
                        order == 0
                                ? Arrays.asList(srFilm, srFilmHk)
                                : Arrays.asList(srFilmHk, srFilm);
                List<TvSearchMatcher.Hit> allHits = TvSearchMatcher.sourceHits(pair, "");
                check(
                        allHits.size() == 2
                                && allHits.get(0).site == pair.get(0).site
                                && allHits.get(1).site == pair.get(1).site,
                        "R18 P2 order="
                                + order
                                + ": both source/ID pairs survive in arrival order");

                // Single-source filters still yield 1 item each with the same bijective key.
                List<TvSearchMatcher.Hit> onlyFilm = TvSearchMatcher.sourceHits(pair, "film");
                List<TvSearchMatcher.Hit> onlyFilmHk = TvSearchMatcher.sourceHits(pair, "film:hk");
                check(
                        onlyFilm.size() == 1
                                && "film:hk%3Ap24".equals(onlyFilm.get(0).stableKey())
                                && onlyFilmHk.size() == 1
                                && "film%3Ahk:p24".equals(onlyFilmHk.get(0).stableKey()),
                        "R18 P2 order="
                                + order
                                + ": single-source tabs keep matching bijective keys");

                // Late-arrival focus projection & pagination anchor keep the exact focused card.
                List<String> prevKeys = Collections.singletonList("film:hk%3Ap24");
                List<TvSearchMatcher.Hit> projected =
                        GlobalSearchScreen.projectVisibleHits(
                                allHits, 2, prevKeys, "film:hk%3Ap24", true);
                check(
                        projected.size() == 2
                                && "film:hk%3Ap24".equals(projected.get(0).stableKey())
                                && "film%3Ahk:p24".equals(projected.get(1).stableKey()),
                        "R18 P2 order="
                                + order
                                + ": late arrival of (film:hk,p24) preserves focus on (film,hk:p24) without dropping either");
                int pageFocusIdx =
                        GlobalSearchScreen.resolvePaginationFocusIndex(
                                allHits,
                                Collections.singleton("film:hk%3Ap24"),
                                1,
                                "film:hk%3Ap24");
                check(
                        pageFocusIdx == (order == 0 ? 1 : 0)
                                && "film%3Ahk:p24".equals(allHits.get(pageFocusIdx).stableKey()),
                        "R18 P2 order="
                                + order
                                + ": pagination focus recognizes newly revealed distinct key");
            }

            // True duplicate control: same site + same vodId still deduplicates to 1.
            Cms.Video vPrequelDup = new Cms.Video();
            vPrequelDup.id = "hk:p24";
            vPrequelDup.title = "三体前传";
            Cms.Video vExactDup = new Cms.Video();
            vExactDup.id = "p24";
            vExactDup.title = "三体";
            GlobalSearchScreen.SourceResult srFilmDup =
                    new GlobalSearchScreen.SourceResult(
                            siteFilm,
                            Arrays.asList(vPrequel, vPrequelDup),
                            SearchCoordinator.Outcome.RESULT);
            GlobalSearchScreen.SourceResult srFilmHkDup =
                    new GlobalSearchScreen.SourceResult(
                            siteFilmHk,
                            Arrays.asList(vExact, vExactDup),
                            SearchCoordinator.Outcome.RESULT);
            List<TvSearchMatcher.Hit> r18DedupHits =
                    TvSearchMatcher.sourceHits(Arrays.asList(srFilmDup, srFilmHkDup), "");
            check(
                    r18DedupHits.size() == 2,
                    "R18 P2: true duplicates (same siteKey + same vodId) still deduplicate cleanly");

            // Budget protection using canonical bijective key protects ONLY the named source.
            LinkedHashMap<String, GlobalSearchScreen.SourceResult> budgetMap =
                    new LinkedHashMap<>();
            budgetMap.put("film", srFilm);
            budgetMap.put("film:hk", srFilmHk);
            TvSearchBudget.enforceGlobalResultsCap(
                    budgetMap, "", "other", Collections.singletonList("film%3Ahk:p24"), 1);
            check(
                    budgetMap.get("film:hk").videos.size() == 1
                            && budgetMap.get("film").videos.isEmpty(),
                    "R18 P2: budget protection with bijective key film%3Ahk:p24 protects film:hk only");
        }

        // 0.6.4 TV UX Fixes: Search header branding removal, unified search input focus capsule,
        // collapsible left search sidebar + reminder bubble + Menu/left-edge recall, and library
        // triple-UP category shortcut.
        {
            Path tvSrcDir = repoRoot.resolve("android-tv/src/main/java/com/pilipala/marcomovie");
            String searchSrc =
                    new String(
                            Files.readAllBytes(tvSrcDir.resolve("GlobalSearchScreen.java")),
                            StandardCharsets.UTF_8);
            String mainSrc =
                    new String(
                            Files.readAllBytes(tvSrcDir.resolve("MainActivity.java")),
                            StandardCharsets.UTF_8);
            String homeSrc =
                    new String(
                            Files.readAllBytes(tvSrcDir.resolve("HomeScreen.java")),
                            StandardCharsets.UTF_8);

            // Fix #5: No "Apple TV" branding on search page header; private space tag preserved
            check(
                    !searchSrc.contains("Apple TV 搜索体验") && searchSrc.contains("· 隐私空间"),
                    "TV UX #5: search header removes Apple TV branding while preserving private space tag");

            // Fix #1: Unified search input capsule (single focus border around glyph+input,
            // transparent EditText, non-clipped hint & dynamic ellipsize)
            check(
                    searchSrc.contains("search-input-capsule")
                            && searchSrc.contains("输入片名 · 双击输入法")
                            && searchSrc.contains("field.setBackground(tvStyle ? null")
                            && searchSrc.contains("syncSearchInputEllipsize()"),
                    "TV UX #1: search input uses unified focus capsule with transparent EditText and non-clipped hint");

            // Fix #2: Collapsible left search/keyboard sidebar, reminder bubble, left-edge & Menu
            // recall
            check(
                    GlobalSearchScreen.shouldAutoCollapseLeftPanelOnSubmit(true, true, false, true)
                            && GlobalSearchScreen.shouldAutoCollapseLeftPanelOnSubmit(
                                    true, false, true, true)
                            && !GlobalSearchScreen.shouldAutoCollapseLeftPanelOnSubmit(
                                    true, false, false, true)
                            && !GlobalSearchScreen.shouldAutoCollapseLeftPanelOnSubmit(
                                    true, true, true, false)
                            && !GlobalSearchScreen.shouldAutoCollapseLeftPanelOnSubmit(
                                    false, true, true, true),
                    "TV UX #2: left panel auto-collapses on explicit TV search start, not typing debounce or blank query");
            check(
                    GlobalSearchScreen.computeTvSearchColumns(908f, 1.0f)
                            > GlobalSearchScreen.computeTvSearchColumns(599f, 1.0f),
                    "TV UX #2: collapsing left search sidebar expands poster wall column count");
            check(
                    searchSrc.contains("search-collapse-bubble")
                            && searchSrc.contains("一直按左键或按菜单键拉起")
                            && searchSrc.contains("boolean handleMenuKey(KeyEvent event)")
                            && mainSrc.contains("searchScreen.handleMenuKey(event)"),
                    "TV UX #2: collapsible sidebar wires reminder bubble, left-edge restore, and Menu key recall");

            // Fix #4: Library triple-UP category shortcut (discrete 3 taps within 1s, no hold)
            check(
                    HomeScreen.isCategoryReturnEligible("home-video:10", true, true)
                            && HomeScreen.isCategoryReturnEligible("home-load-more", true, true)
                            && HomeScreen.isCategoryReturnEligible("home-earlier", true, true)
                            && !HomeScreen.isCategoryReturnEligible("home-video:0", true, false)
                            && !HomeScreen.isCategoryReturnEligible("home-tab:1", true, true)
                            && !HomeScreen.isCategoryReturnEligible(
                                    "home-filter:area:0", true, true)
                            && !HomeScreen.isCategoryReturnEligible("home-video:10", false, true),
                    "TV UX #4: category shortcut eligibility matches scrolled library grid items only");
            HomeKeyTracker tracker = new HomeKeyTracker();
            check(
                    !tracker.up(1000L, 0) && !tracker.up(1300L, 0) && tracker.up(1600L, 0),
                    "TV UX #4: 3 discrete UP taps within 1s return to the category row");
            check(
                    !tracker.up(2000L, 0) && !tracker.up(2200L, 1) && !tracker.up(2400L, 0),
                    "TV UX #4: holding UP (repeat>0) resets tracker and never triggers shortcut");
            check(
                    mainSrc.contains("canReturnToCategoriesOnUp()")
                            && mainSrc.contains("returnLibraryToCategories()")
                            && homeSrc.contains("boolean returnLibraryToCategories()")
                            && !homeSrc.substring(
                                            homeSrc.indexOf("void addTab("),
                                            homeSrc.indexOf("void addTabView("))
                                    .contains("filtersExpanded"),
                    "TV UX #4: MainActivity dispatches TV library triple-UP to HomeScreen.returnLibraryToCategories()");
        }

        JSONObject summary =
                new JSONObject()
                        .put("ok", true)
                        .put("total_checks", checks)
                        .put(
                                "cases_source",
                                Files.isRegularFile(casesPath) ? casesPath.toString() : "embedded")
                        .put("cases", reportCases);
        if (outJsonPath != null) {
            Files.createDirectories(outJsonPath.toAbsolutePath().getParent());
            Files.write(outJsonPath, summary.toString(2).getBytes(StandardCharsets.UTF_8));
        }
        System.out.println("ALL PASS (" + checks + " TV search acceptance checks)");
    }
}
