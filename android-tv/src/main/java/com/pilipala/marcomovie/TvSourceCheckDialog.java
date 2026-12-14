package com.pilipala.marcomovie;

import android.content.SharedPreferences;
import android.os.SystemClock;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;

/** User-initiated search probes for the enabled sources in this TV profile. */
final class TvSourceCheckDialog {
    private static final int PAGE = 16, CONCURRENCY = 3;
    private final MainActivity a;
    private final Cms.Config config;
    private TvSearchContext context;
    private final List<Cms.Site> sites = new ArrayList<>();
    private final Map<Cms.Site, String> ids = new IdentityHashMap<>();
    private final Map<Cms.Site, TvSourceCheck.Result> results = new IdentityHashMap<>();
    private final Set<String> skipped;
    private Set<String> beforeQuickCheck;
    private final String scope;
    private String quickSummary = "";

    static void show(MainActivity a) {
        if (a.config == null) {
            a.toast("请先添加订阅");
            return;
        }
        new TvSourceCheckDialog(a).menu();
    }

    private TvSourceCheckDialog(MainActivity a) {
        this.a = a;
        config = a.config;
        context = new TvSearchContext(config, a.privateMode, a.engineEpoch);
        skipped = new HashSet<>(TvSourceCheck.skipped(a.prefs));
        for (Cms.Site site : config.sites) {
            if (!TvSourceCheck.eligible(a, site)) continue;
            sites.add(site);
            String id = a.tvSourceCheck.id(config, site);
            ids.put(site, id);
            results.put(
                    site,
                    TvSourceCheck.Result.read(a.prefs.getString(TvSourceCheck.RESULT + id, null)));
        }
        scope = TvSourceCheck.scope(ids.values());
        // Older builds synthesized empty native listings when a plugin returned no payload.
        String pass = activePass();
        for (Cms.Site site : sites) {
            TvSourceCheck.Result r = results.get(site);
            if (r.checkedIn(pass)
                    && r.state == TvSourceCheck.State.EMPTY
                    && r.evidence.isEmpty()
                    && TvNativeCheckService.handles(site))
                results.put(site, new TvSourceCheck.Result(TvSourceCheck.State.UNTESTED, 0));
        }
    }

    private String activePass() {
        String marker = a.prefs.getString(TvSourceCheck.PASS, "");
        return marker.startsWith(scope + "/") ? marker.substring(scope.length() + 1) : "";
    }

    private String lastFullReport() {
        String last = a.prefs.getString(TvSourceCheck.PASS + "_result_" + scope, "");
        return last.isEmpty() ? "" : last + "\n";
    }

    private boolean current() {
        return !a.isFinishing()
                && !a.isDestroyed()
                && context.matches(a.config, a.privateMode, a.engineEpoch);
    }

    private void menu() {
        if (!current()) return;
        if (sites.isEmpty()) {
            a.notice("当前订阅没有已启用且支持搜索的片源。");
            return;
        }
        List<Cms.Site> retry = new ArrayList<>();
        String pass = activePass();
        int already = 0, measured = 0, normal = 0;
        int[] counts = new int[TvSourceCheck.State.values().length];
        int excluded = 0;
        for (Cms.Site s : sites) {
            TvSourceCheck.State state = results.get(s).state;
            counts[state.ordinal()]++;
            if (state != TvSourceCheck.State.UNTESTED && state != TvSourceCheck.State.BUSY)
                measured++;
            if (state.responsive()) normal++;
            if (results.get(s).checkedIn(pass)) already++;
            if (state.failedOrTimedOut()
                    || state == TvSourceCheck.State.AUTH
                    || state == TvSourceCheck.State.BUSY) retry.add(s);
            if (skipped.contains(ids.get(s))) excluded++;
        }
        List<String> labels = new ArrayList<>();
        List<Runnable> actions = new ArrayList<>();
        String action =
                pass.isEmpty() ? "全量核验并去重" : "继续全量核验并去重 · 已测 " + already + "/" + sites.size();
        option(labels, actions, action, this::startFullPass);
        String completed = commonCompletedPass();
        if (pass.isEmpty() && !completed.isEmpty()) {
            List<Cms.Site> nativeRetry = new ArrayList<>();
            for (Cms.Site site : retry)
                if (TvNativeCheckService.handles(site)) nativeRetry.add(site);
            if (!nativeRetry.isEmpty())
                option(
                        labels,
                        actions,
                        "复核异常扩展并重新筛选 · " + nativeRetry.size() + " 个",
                        () -> recheckCompleted(completed, nativeRetry));
        }
        if (beforeQuickCheck != null) option(labels, actions, "撤销本次一键筛选", this::undoQuickCheck);
        if (!retry.isEmpty())
            option(labels, actions, "复测异常源 · " + retry.size(), () -> start(retry));
        option(labels, actions, "查看结果 · 逐个跳过或恢复", this::categories);
        option(labels, actions, "按检测结果筛选搜索源", this::filters);
        if (excluded > 0)
            option(labels, actions, "恢复本订阅全部 " + excluded + " 个已跳过源", () -> apply(sites, false));
        new AppDialog.Builder(a)
                .setTitle("搜索源核验")
                .setMessage(
                        quickSummary
                                + lastFullReport()
                                + "可核验 "
                                + sites.size()
                                + "　·　当前参与搜索 "
                                + (sites.size() - excluded)
                                + "\n已核验 "
                                + measured
                                + "　·　正常响应 "
                                + normal
                                + "　·　尚未核验 "
                                + (sites.size() - measured)
                                + "\n"
                                + summary(counts))
                .setItems(labels.toArray(new String[0]), (d, i) -> actions.get(i).run())
                .setNegativeButton("完成", null)
                .show();
    }

    private static void option(
            List<String> labels, List<Runnable> actions, String label, Runnable action) {
        labels.add(label);
        actions.add(action);
    }

    private static String summary(int[] counts) {
        List<String> parts = new ArrayList<>();
        for (TvSourceCheck.State state : TvSourceCheck.State.values()) {
            int n = counts[state.ordinal()];
            if (n > 0) parts.add(state.label + " " + n);
        }
        return android.text.TextUtils.join("　", parts);
    }

    private void filters() {
        if (!current()) return;
        List<Cms.Site> failed = new ArrayList<>(), unverified = new ArrayList<>();
        int responsive = 0;
        for (Cms.Site s : sites) {
            TvSourceCheck.State state = results.get(s).state;
            if (state.responsive()) {
                if (!skipped.contains(ids.get(s))) responsive++;
            } else if (!skipped.contains(ids.get(s))) {
                unverified.add(s);
                if (state.failedOrTimedOut()) failed.add(s);
            }
        }
        List<String> labels = new ArrayList<>();
        List<Runnable> actions = new ArrayList<>();
        if (!failed.isEmpty())
            option(labels, actions, "跳过失败和超时 · " + failed.size() + " 个", () -> apply(failed, true));
        if (responsive > 0 && !unverified.isEmpty())
            option(
                    labels,
                    actions,
                    "仅保留响应正常的 " + responsive + " 个 · 跳过 " + unverified.size() + " 个",
                    () -> apply(unverified, true));
        if (labels.isEmpty()) {
            a.toast("当前没有可按结果批量跳过的源");
            menu();
            return;
        }
        new AppDialog.Builder(a)
                .setTitle("筛选全局搜索源")
                .setMessage("空列表也算响应正常。仅保留正常源时，未测、需登录及异常来源都会跳过。仍可在片库打开或在核验页恢复。")
                .setItems(labels.toArray(new String[0]), (d, i) -> actions.get(i).run())
                .setNegativeButton("返回", (d, i) -> menu())
                .show();
    }

    private void apply(List<Cms.Site> affected, boolean skip) {
        if (!current()) return;
        for (Cms.Site s : affected) {
            if (skip) skipped.add(ids.get(s));
            else skipped.remove(ids.get(s));
        }
        clearQuickSummary();
        saveSelection();
        a.toast((skip ? "搜索已跳过 " : "已恢复搜索 ") + affected.size() + " 个源");
        menu();
    }

    private void clearQuickSummary() {
        beforeQuickCheck = null;
        quickSummary = "";
    }

    private void undoQuickCheck() {
        if (!current() || beforeQuickCheck == null) return;
        for (String id : ids.values()) {
            if (beforeQuickCheck.contains(id)) skipped.add(id);
            else skipped.remove(id);
        }
        clearQuickSummary();
        saveSelection();
        menu();
    }

    private void saveSelection() {
        saveSelection(a.prefs.edit());
    }

    private void saveSelection(SharedPreferences.Editor edit) {
        edit.putStringSet(TvSourceCheck.SKIPPED, new HashSet<>(skipped)).apply();
        // Search pages cached before the change must rebuild their source list on return.
        GlobalSearchScreen.invalidateContext(a);
        context = new TvSearchContext(config, a.privateMode, a.engineEpoch);
    }

    private void categories() {
        if (!current()) return;
        List<String> labels = new ArrayList<>();
        List<Runnable> actions = new ArrayList<>();
        for (TvSourceCheck.State state : TvSourceCheck.State.values()) {
            List<Cms.Site> matching = new ArrayList<>();
            for (Cms.Site site : sites) if (results.get(site).state == state) matching.add(site);
            if (matching.isEmpty()) continue;
            Collections.sort(
                    matching, (x, y) -> Long.compare(results.get(y).ms, results.get(x).ms));
            option(
                    labels,
                    actions,
                    state.label + " · " + matching.size(),
                    () -> details(matching, 0, -1));
        }
        new AppDialog.Builder(a)
                .setTitle("按检测结果查看")
                .setItems(labels.toArray(new String[0]), (d, i) -> actions.get(i).run())
                .setNegativeButton("返回", (d, i) -> menu())
                .show();
    }

    private void details(List<Cms.Site> matching, int from, int selected) {
        if (!current()) return;
        List<String> labels = new ArrayList<>();
        List<Runnable> actions = new ArrayList<>();
        if (from > 0) option(labels, actions, "上一页", () -> details(matching, from - PAGE, -1));
        int end = Math.min(matching.size(), from + PAGE);
        for (int i = from; i < end; i++) {
            Cms.Site site = matching.get(i);
            final int row = labels.size();
            TvSourceCheck.Result result = results.get(site);
            String id = ids.get(site);
            String line =
                    (skipped.contains(id) ? "已跳过" : "参与搜索")
                            + "　"
                            + site.name
                            + " · "
                            + result.state.label;
            if (result.ms > 0) line += " · " + result.ms + " ms";
            option(
                    labels,
                    actions,
                    line,
                    () -> {
                        if (!current()) return;
                        if (!skipped.remove(id)) skipped.add(id);
                        clearQuickSummary();
                        saveSelection();
                        details(matching, from, row);
                    });
        }
        if (end < matching.size()) option(labels, actions, "下一页", () -> details(matching, end, -1));
        new AppDialog.Builder(a)
                .setTitle("检测结果　" + (from + 1) + "–" + end + " / " + matching.size())
                .setMessage("按响应耗时从长到短排列。选择一项可切换它是否参与搜索。")
                .setSingleChoiceItems(
                        labels.toArray(new String[0]), selected, (d, i) -> actions.get(i).run())
                .setNegativeButton("返回", (d, i) -> categories())
                .show();
    }

    private void start(List<Cms.Site> targets) {
        if (current() && !targets.isEmpty()) new Run("").start(targets);
    }

    private String commonCompletedPass() {
        if (sites.isEmpty() || !activePass().isEmpty() || lastFullReport().isEmpty()) return "";
        String pass = results.get(sites.get(0)).pass;
        for (Cms.Site site : sites) if (!results.get(site).checkedIn(pass)) return "";
        return pass;
    }

    private void recheckCompleted(String completed, List<Cms.Site> targets) {
        if (!current() || completed.isEmpty() || !completed.equals(commonCompletedPass())) return;
        SharedPreferences.Editor edit =
                a.prefs.edit().putString(TvSourceCheck.PASS, scope + "/" + completed);
        for (Cms.Site site : targets) {
            TvSourceCheck.Result old = results.get(site);
            TvSourceCheck.Result pending = new TvSourceCheck.Result(old.state, old.ms);
            results.put(site, pending);
            edit.putString(TvSourceCheck.RESULT + ids.get(site), pending.encode());
        }
        edit.apply();
        new Run(completed).start(targets);
    }

    private void startFullPass() {
        if (!current() || sites.isEmpty()) return;
        String pass = activePass();
        if (pass.isEmpty()) {
            pass = java.util.UUID.randomUUID().toString();
            a.prefs.edit().putString(TvSourceCheck.PASS, scope + "/" + pass).apply();
        }
        List<Cms.Site> remaining = new ArrayList<>();
        for (Cms.Site site : sites) if (!results.get(site).checkedIn(pass)) remaining.add(site);
        if (remaining.isEmpty()) finishFullPass(pass);
        else new Run(pass).start(remaining);
    }

    private void finishFullPass(String pass) {
        if (!current() || !pass.equals(activePass())) return;
        Set<String> previous = new HashSet<>(skipped);
        int duplicates = TvSourceCheck.finishFullPass(config, sites, ids, results, pass, skipped);
        if (duplicates < 0) {
            quickSummary = "部分源尚未发起请求，可继续核验。\n";
            menu();
            return;
        }
        int kept = 0;
        for (String id : ids.values()) if (!skipped.contains(id)) kept++;
        clearQuickSummary();
        SharedPreferences.Editor edit = a.prefs.edit().remove(TvSourceCheck.PASS);
        String report =
                "上次全量核验 "
                        + sites.size()
                        + " · 排除非正常 "
                        + (sites.size() - kept - duplicates)
                        + " · 去重 "
                        + duplicates
                        + " · 保留 "
                        + kept;
        edit.putString(TvSourceCheck.PASS + "_result_" + scope, report);
        if (!previous.equals(skipped)) {
            beforeQuickCheck = previous;
            saveSelection(edit);
        } else edit.apply();
        menu();
    }

    private final class Run {
        final String pass;
        final ConcurrentHashMap<Cms.Site, String> evidence = new ConcurrentHashMap<>();

        Run(String pass) {
            this.pass = pass;
        }

        final ConcurrentHashMap<Cms.Site, Long> starts = new ConcurrentHashMap<>();
        final ConcurrentHashMap<Cms.Site, TvSourceCheck.State> errors = new ConcurrentHashMap<>();
        final ConcurrentLinkedQueue<Map.Entry<Cms.Site, TvSourceCheck.Result>> arrivals =
                new ConcurrentLinkedQueue<>();
        final int[] counts = new int[TvSourceCheck.State.values().length];
        final Runnable tick = this::update;
        volatile boolean stopped;
        int total, finished, displayed, pendingDispatches, roundArrivals;
        long lastDraw;
        TextView progress;
        AppDialog dialog;
        SearchCoordinator coordinator;
        Thread nativeWorker;

        void start(List<Cms.Site> targets) {
            quickSummary = "";
            total = pass.isEmpty() ? targets.size() : sites.size();
            finished = total - targets.size();
            if (!pass.isEmpty())
                for (TvSourceCheck.Result r : results.values())
                    if (r.checkedIn(pass)) counts[r.state.ordinal()]++;
            progress = a.text("", 15, MainActivity.WHITE);
            progress.setText("已核验 " + finished + " / " + total + "　·　最多同时检测 " + CONCURRENCY + " 个");
            AppDialog.Builder box = new AppDialog.Builder(a).setView(progress);
            if (!pass.isEmpty()) {
                box.setTitle("全量核验并去重").setMessage("逐个测试「西游记」，全部完成后保留正常源、跳过重复项。中途停止可续测。");
            } else {
                box.setTitle("正在核验搜索源");
            }
            dialog =
                    box.setNegativeButton(
                                    "停止并查看结果",
                                    (d, i) -> {
                                        stop();
                                        menu();
                                    })
                            .show();
            dialog.setOnDismissListener(d -> stop());
            if (dialog.getWindow() != null)
                dialog.getWindow()
                        .addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            dispatch(targets);
            a.ui.postDelayed(tick, 250);
        }

        void dispatch(List<Cms.Site> targets) {
            pendingDispatches = targets.size();
            roundArrivals = 0;
            List<Cms.Site> nativeSites = new ArrayList<>();
            List<Cms.Site> localSites = new ArrayList<>();
            for (Cms.Site site : targets) {
                if (TvNativeCheckService.handles(site)) nativeSites.add(site);
                else localSites.add(site);
            }
            if (!nativeSites.isEmpty()) {
                nativeWorker = new Thread(() -> checkNative(nativeSites), "tv-native-source-check");
                nativeWorker.start();
            }
            if (localSites.isEmpty()) return;
            int slots = nativeSites.isEmpty() ? CONCURRENCY : CONCURRENCY - 1;
            long timeout = 8000L;
            coordinator =
                    new SearchCoordinator(
                            this::probe,
                            this::received,
                            timeout,
                            (localSites.size() + slots - 1L) / slots * (timeout + 2000L) + 30000L,
                            1,
                            slots);
            coordinator.start(localSites, TvSourceCheck.TERM);
        }

        void checkNative(List<Cms.Site> nativeSites) {
            try (TvNativeCheckClient client = new TvNativeCheckClient(a)) {
                for (Cms.Site site : nativeSites) {
                    requireCurrent();
                    TvSourceCheck.Result result = client.search(config, site, pass);
                    requireCurrent();
                    arrivals.add(new java.util.AbstractMap.SimpleImmutableEntry<>(site, result));
                }
            } catch (InterruptedException cancelled) {
                Thread.currentThread().interrupt();
            }
        }

        List<Cms.Video> probe(Cms.Site site, String query) throws Exception {
            starts.put(site, SystemClock.elapsedRealtime());
            try {
                requireCurrent();
                SourceEngine engine = SourceController.engine(a, site, context);
                requireCurrent();
                List<Cms.Video> videos = TvSourceCheck.parse(engine.search(query, 1));
                if (!pass.isEmpty() && site.type == 3)
                    evidence.put(site, TvSourceCheck.evidence(videos));
                return videos;
            } catch (Exception error) {
                errors.put(site, TvSourceCheck.error(error));
                throw error;
            }
        }

        void requireCurrent() throws InterruptedException {
            if (stopped
                    || Thread.currentThread().isInterrupted()
                    || !context.matches(a.config, a.privateMode, a.engineEpoch))
                throw new InterruptedException();
        }

        void received(Cms.Site site, List<Cms.Video> ignored, SearchCoordinator.Outcome outcome) {
            if (stopped) return;
            TvSourceCheck.State state;
            switch (outcome) {
                case RESULT:
                    state = TvSourceCheck.State.HIT;
                    break;
                case EMPTY:
                    state = TvSourceCheck.State.EMPTY;
                    break;
                case BUSY:
                    state = TvSourceCheck.State.BUSY;
                    break;
                case TIMEOUT:
                    state = TvSourceCheck.State.TIMEOUT;
                    break;
                case VERIFICATION_REQUIRED:
                    state = TvSourceCheck.State.AUTH;
                    break;
                default:
                    state = errors.get(site);
                    if (state == null) state = TvSourceCheck.State.FAILED;
            }
            Long start = starts.remove(site);
            long ms = start == null ? 0 : Math.max(1, SystemClock.elapsedRealtime() - start);
            arrivals.add(
                    new java.util.AbstractMap.SimpleImmutableEntry<>(
                            site,
                            new TvSourceCheck.Result(
                                    start == null ? TvSourceCheck.State.BUSY : state,
                                    ms,
                                    pass,
                                    evidence.remove(site))));
        }

        void drain() {
            SharedPreferences.Editor edit = null;
            for (Map.Entry<Cms.Site, TvSourceCheck.Result> e; (e = arrivals.poll()) != null; ) {
                roundArrivals++;
                if (!pass.isEmpty() && !e.getValue().checkedIn(pass)) continue;
                if (edit == null) edit = a.prefs.edit();
                results.put(e.getKey(), e.getValue());
                edit.putString(TvSourceCheck.RESULT + ids.get(e.getKey()), e.getValue().encode());
                counts[e.getValue().state.ordinal()]++;
                finished++;
            }
            if (edit != null) edit.apply();
        }

        void update() {
            if (stopped) return;
            if (!current() || !dialog.isShowing()) {
                stop();
                if (dialog.isShowing()) dialog.dismiss();
                return;
            }
            drain();
            if (finished == total) {
                stop();
                dialog.dismiss();
                if (pass.isEmpty()) menu();
                else finishFullPass(pass);
                return;
            }
            if (!pass.isEmpty() && roundArrivals == pendingDispatches) {
                if (coordinator != null) coordinator.close();
                List<Cms.Site> remaining = new ArrayList<>();
                for (Cms.Site site : sites)
                    if (!results.get(site).checkedIn(pass)) remaining.add(site);
                progress.setText(
                        "已核验 "
                                + finished
                                + "/"
                                + total
                                + "；等待引擎空闲后继续剩余 "
                                + remaining.size()
                                + " 个");
                pendingDispatches = -1;
                a.ui.postDelayed(
                        () -> {
                            if (stopped || !current() || !dialog.isShowing()) return;
                            dispatch(remaining);
                        },
                        3000);
            }
            long now = SystemClock.elapsedRealtime();
            if (finished != displayed && now - lastDraw >= 1250) {
                progress.setText(
                        "已检测 "
                                + finished
                                + " / "
                                + total
                                + "　·　最多同时检测 "
                                + CONCURRENCY
                                + " 个\n"
                                + summary(counts));
                displayed = finished;
                lastDraw = now;
            }
            a.ui.postDelayed(tick, 350);
        }

        void stop() {
            if (stopped) return;
            stopped = true;
            a.ui.removeCallbacks(tick);
            if (coordinator != null) coordinator.close();
            if (nativeWorker != null) nativeWorker.interrupt();
            if (current()) drain();
        }
    }
}
