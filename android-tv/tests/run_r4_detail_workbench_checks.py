"""Pure JVM & source-contract regression checks for M3-R4 detail 3-tier inline workbench."""

from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from android_compile_support import SUFFIX, compile_real_android_sources, ensure_android_jar, resolve_jdk_bin

ROOT = Path(__file__).resolve().parents[2]
TV_SRC = ROOT / "android-tv/src/main/java/com/pilipala/marcomovie"
JDK = resolve_jdk_bin()

EXTRA_STUBS = {
    "android/text/TextUtils.java": """package android.text;

public class TextUtils {
    public enum TruncateAt { START, MIDDLE, END, MARQUEE }
    public static boolean isEmpty(CharSequence str) { return str == null || str.length() == 0; }
    public static boolean equals(CharSequence a, CharSequence b) {
        if (a == b) return true;
        return a != null && b != null && a.toString().equals(b.toString());
    }
}
""",
    "android/os/Looper.java": """package android.os;

public final class Looper {
    private static final Looper MAIN = new Looper();
    public static Looper getMainLooper() { return MAIN; }
}
""",
    "android/os/Handler.java": """package android.os;

public class Handler {
    public Handler() {}
    public Handler(Looper looper) {}
    public boolean post(Runnable r) { return true; }
    public boolean postDelayed(Runnable r, long delayMillis) { return true; }
    public void removeCallbacks(Runnable r) {}
}
""",
    "android/os/Process.java": """package android.os;

public class Process {
    public static int myUid() { return 10001; }
}
""",
    "android/os/SystemClock.java": """package android.os;

public final class SystemClock {
    private static long now = 10_000L;
    public static long elapsedRealtime() {
        now += 600L;
        return now;
    }
    public static long uptimeMillis() {
        now += 100L;
        return now;
    }
}
""",
    "android/net/TrafficStats.java": """package android.net;

public class TrafficStats {
    public static final int UNSUPPORTED = -1;
    public static long getUidRxBytes(int uid) { return UNSUPPORTED; }
}
""",
    "android/util/Log.java": """package android.util;

public final class Log {
    public static boolean isLoggable(String tag, int priority) { return true; }
    public static int d(String t, String m) { return 0; }
    public static int i(String t, String m) { return 0; }
    public static int w(String t, String m) { return 0; }
    public static int w(String t, String m, Throwable tr) { return 0; }
    public static int e(String t, String m) { return 0; }
    public static int e(String t, String m, Throwable tr) { return 0; }
    public static String getStackTraceString(Throwable tr) { return tr == null ? "" : tr.toString(); }
}
""",
    "android/util/LruCache.java": """package android.util;

import java.util.LinkedHashMap;
import java.util.Map;

public class LruCache<K, V> {
    private final int maxSize;
    private final LinkedHashMap<K, V> map = new LinkedHashMap<>(16, 0.75f, true);
    public LruCache(int maxSize) { this.maxSize = Math.max(1, maxSize); }
    public final synchronized V get(K key) { return map.get(key); }
    public final synchronized V put(K key, V value) {
        V prev = map.put(key, value);
        while (map.size() > maxSize) {
            Map.Entry<K, V> eldest = map.entrySet().iterator().next();
            map.remove(eldest.getKey());
        }
        return prev;
    }
    protected int sizeOf(K key, V value) { return 1; }
    public synchronized void trimToSize(int targetSize) {
        while (map.size() > targetSize && !map.isEmpty()) {
            Map.Entry<K, V> eldest = map.entrySet().iterator().next();
            map.remove(eldest.getKey());
        }
    }
    public final synchronized void evictAll() { map.clear(); }
}
""",
}


def verify_source_contracts() -> None:
    detail_screen = (TV_SRC / "DetailScreen.java").read_text(encoding="utf-8")
    render_idx = detail_screen.index("static void renderEpisodes(")
    col_idx = detail_screen.index("static int computeColumnsPerRow(", render_idx)
    render_body = detail_screen[render_idx:col_idx]
    assert "play.setOnClickListener" not in render_body, "DetailScreen.renderEpisodes must not overwrite detail-play OnClickListener"
    assert "a.resumeAt = 0;" not in render_body[: render_body.index("orderRow")], "DetailScreen.renderEpisodes line switch must not reset detail-play resumeAt"

    detail_host = (TV_SRC / "TvDetailHost.java").read_text(encoding="utf-8")
    # Home recommendations auto-match sources in a different V17 render path from normal sites.
    assert "mountDetail(a, ui, paintStart, false);" in detail_host[detail_host.index("private static void showCurated("):]
    assert "mountDetail(a, ui, paintStart, initiallyPlayable);" in detail_host
    assert detail_host.count("TvEpisodeFirstPaint.attach(") == 1
    home = (TV_SRC / "HomeScreen.java").read_text(encoding="utf-8")
    assert "openCuratedCard(heroList.get(idx));" in home[home.index("playBtn.setOnClickListener("):]
    assert "card.setOnClickListener(v -> openCuratedCard(item))" in home
    assert ".openSearch(" not in detail_host, "TvDetailHost must never call .openSearch("
    assert "CURATED_MAX_SOURCES = 4;" in detail_host
    assert "CURATED_MAX_CONCURRENCY = 1;" in detail_host
    assert "INLINE_PRE_SEARCH_CONCURRENCY = 5;" in detail_host
    assert "applyMultiSourceEffectiveBuild(" in detail_host
    assert "SourceController.saveConfig(" not in detail_host, "Detail warehouse switch must not call SourceController.saveConfig"

    # Iteration 2 & 3 regression source contracts for TvDetailHost
    assert "activeSourceRequestSerial" in detail_host, "TvDetailHost must track activeSourceRequestSerial to prevent async source races"
    assert "inFlightAutoBindSerial" in detail_host and "failedBindKeys" in detail_host and "retryAutoBindRef" in detail_host, (
        "TvDetailHost must track inFlightAutoBindSerial, failedBindKeys, and retryAutoBindRef to avoid sticky auto-bind lock-out"
    )
    assert "detailBindAttemptInFlight" not in detail_host, (
        "TvDetailHost must replace sticky boolean detailBindAttemptInFlight with serial-scoped inFlightAutoBindSerial"
    )
    assert "(?<![a-z0-9])s0*\\\\d{1,2}" in detail_host, (
        "TvDetailHost.SESSION_SEASON_MARKER_PATTERN must use lookbehind (?<![a-z0-9]) so no-space S<num> titles do not lose trailing title chars"
    )
    switch_wh_idx = detail_host.index("private static void switchWarehouseInPlace(")
    show_idx = detail_host.index("private static TvV17DetailScreen.SourceSelectListener buildManualSourceSelectListener(")
    switch_wh_body = detail_host[switch_wh_idx:show_idx]
    final_built_idx = switch_wh_body.index("if (finalBuilt.stale)")
    assert "ui.updateSourceCandidates(Collections.emptyList())" not in switch_wh_body[:final_built_idx], (
        "switchWarehouseInPlace must not wipe Tier 1 source candidates before finalBuilt succeeds"
    )
    assert "ui.play.setEnabled(false);" in switch_wh_body[final_built_idx:], (
        "switchWarehouseInPlace must disable ui.play when clearing state for the new warehouse"
    )
    catch_idx = switch_wh_body.index("} catch (Exception e) {")
    assert "sessionSerialRef[0] != nextSerial" in switch_wh_body[catch_idx:], (
        "switchWarehouseInPlace catch block must guard sessionSerialRef[0] == nextSerial"
    )
    show_real_idx = detail_host.index("static void show(MainActivity a, Cms.Site site")
    show_curated_idx = detail_host.index("private static void showCurated(")
    show_body = detail_host[show_real_idx:show_curated_idx]
    actions_idx = show_body.index("new TvV17DetailScreen.Actions()")
    actions_end = show_body.index("holder[0] = ui;", actions_idx)
    show_actions_body = show_body[actions_idx:actions_end]
    assert show_actions_body.count("TvCuratedHome.isCuratedSite(") >= 3, (
        "TvDetailHost.show() Actions (play, episodes, favorite) must guard against TvCuratedHome.isCuratedSite"
    )

    # Iteration 4 regression source contracts for manual source selection shielding & focus stability
    assert "inFlightManualSerial = -1;" in detail_host, (
        "PreSearchSession must track inFlightManualSerial to shield manual Tier 1 clicks from auto-bind preemption"
    )
    pre_search_idx = detail_host.index("private static void startConcurrentPreSearch(")
    pre_search_end = detail_host.index("private static void prefetchCandidateDetail(", pre_search_idx)
    pre_search_body = detail_host[pre_search_idx:pre_search_end]
    assert "manualBindInFlight" in pre_search_body and "!manualBindInFlight" in pre_search_body, (
        "startConcurrentPreSearch must guard tryAutoBindNextRef against in-flight manual bind"
    )
    assert "manualBindInFlightOnDone" in pre_search_body and "!manualBindInFlightOnDone" in pre_search_body, (
        "startConcurrentPreSearch completion handler must not preempt or mark unmatched while manual bind is in flight"
    )
    manual_listener_body = detail_host[show_idx:show_real_idx]
    assert "inFlightManualSerial = expectedManualSerial" in manual_listener_body, (
        "buildManualSourceSelectListener must record expectedManualSerial in activeSess.inFlightManualSerial"
    )
    assert manual_listener_body.count("activeSess.inFlightManualSerial == expectedManualSerial") >= 2, (
        "buildManualSourceSelectListener must clear inFlightManualSerial on both bound and failed callbacks"
    )
    assert "boolean wasBound =" in manual_listener_body and "if (!wasBound && activeSess.onAutoBindBoundCallback != null)" in manual_listener_body, (
        "buildManualSourceSelectListener must gate onAutoBindBoundCallback on !wasBound so DPAD focus stays in Tier 1"
    )

    v17_detail = (TV_SRC / "TvV17DetailScreen.java").read_text(encoding="utf-8")
    for required in (
        "detail-title-slot",
        "detail-warehouse-switch",
        "detail-tier1-rail",
        "detail-tier2-rail",
        "detail-tier3-episodes",
        "setTopBarSafeInset(",
        "getTitleSlot(",
        "setArtisticTitleView(",
        "setHeaderTitle(",
        "maxHeroWidthDp",
        "UiCompat.setShadowLayer(",
        "suppressBackScrollOnFocus",
    ):
        assert required in v17_detail, f"Missing required symbol/tag in TvV17DetailScreen.java: {required}"
    assert "URLDecoder" not in v17_detail, "TvV17DetailScreen must not use URLDecoder"
    assert ".setShadowLayer(" not in v17_detail.replace("UiCompat.setShadowLayer(", ""), "TvV17DetailScreen must not call raw .setShadowLayer"

    # Iteration 2 & 3 regression source contracts for TvV17DetailScreen
    refresh_t1_idx = v17_detail.index("private void refreshTier1Rail()")
    refresh_t1_end = v17_detail.index("static String formatSourcePillLabel(", refresh_t1_idx)
    refresh_t1_body = v17_detail[refresh_t1_idx:refresh_t1_end]
    assert '"detail-warehouse-switch".equals(prevFocusTag)' in refresh_t1_body and '"detail-source:"' in refresh_t1_body, (
        "refreshTier1Rail must preserve focus for both detail-warehouse-switch and detail-source:* pills"
    )
    wire_idx = v17_detail.index("private void wireWorkbenchFocusLinks()")
    wire_end = v17_detail.index("private int resolveTier3ControlsEntryId()", wire_idx)
    wire_body = v17_detail[wire_idx:wire_end]
    assert "play.getVisibility() == View.VISIBLE && play.isEnabled()" in wire_body, (
        "wireWorkbenchFocusLinks must gate primaryButtons.add(play) on play.isEnabled()"
    )
    assert "preferredLineBtn.getId()" in wire_body and "preferredLineBtn.setNextFocusLeftId(" in wire_body, (
        "wireWorkbenchFocusLinks must wire preferredLineBtn into DPAD navigation and trap LEFT/RIGHT"
    )
    render_t3_idx = v17_detail.index("private void renderTier3Episodes(")
    render_t3_end = v17_detail.index("tier3Section.setVisibility(View.VISIBLE);", render_t3_idx)
    render_t3_early = v17_detail[render_t3_idx:render_t3_end]
    assert render_t3_early.count("workbenchState.selectLine(activeInlineLineIdx, 0, 0, 5);") >= 2, (
        "renderTier3Episodes must update workbenchState on empty line early returns"
    )

    switcher = (TV_SRC / "TvInPlayerSourceSwitcher.java").read_text(encoding="utf-8")
    assert "chooseLineOrSource(" in switcher
    assert "resolveInPlaceSourceTarget(" in switcher
    assert "buildMiniSwitchButton(" in switcher
    assert "a.changeEpisode(" in switcher
    assert "a.leavePlayback();" in switcher  # only in explicit fallback cross-search row, not in switchToSourceInPlace
    assert "DIALOG_GENERATION" in switcher
    assert (
        "final android.app.Dialog menu = controls.activeDialog; "
        "warmSourcesInBackground(a, controls, found -> { "
        "if (a.playbackControls != controls || controls.activeDialog != menu "
        "|| menu == null || !menu.isShowing() || DIALOG_GENERATION.get() != openGen) return;"
        in " ".join(switcher.split())
    ), "source warmup must update only the current, showing dialog for this open generation"
    warmup = switcher.split("private static void warmSourcesInBackground(", 1)[1]
    warmup = warmup.split("\n    }", 1)[0]
    result_branch = re.search(
        r"(?ms)^([ \t]*)if \(outcome == SearchCoordinator\.Outcome\.RESULT\) \{\n(.*?)^\1\}",
        warmup,
    )
    assert result_branch is not None, "source warmup must handle successful results explicitly"
    assert (
        "if (!refreshScheduled[0]) { refreshScheduled[0] = true; a.ui.postDelayed(() -> { "
        "if (controls.sourceWarmCoordinator != owner[0]) return; refreshScheduled[0] = false; "
        "WarmListener listener = controls.sourceWarmListener; if (listener != null) listener.accept(true);"
        in " ".join(result_branch.group(2).split())
        and warmup.count("refreshScheduled[0] = true;") == 1
        and warmup.count("listener.accept(true);") == 1
    ), "only RESULT may schedule a refresh, and pending refreshes must be coalesced"
    assert (
        "if (--pending[0] == 0) { owner[0].close(); controls.sourceWarmCoordinator = null; "
        "WarmListener listener = controls.sourceWarmListener; controls.sourceWarmListener = null; "
        "if (listener != null) listener.accept(refreshScheduled[0]); }"
        in " ".join(warmup[result_branch.end():].split())
    ), "scan completion must clear the scan state and notify the listener with the pending refresh flag"
    assert (
        "if (sites.isEmpty()) { controls.sourceWarmListener = null; onResults.accept(false); return; }"
        in " ".join(warmup.split())
    ), "an empty scan must notify the listener that no refresh is needed"


verify_source_contracts()

with tempfile.TemporaryDirectory(prefix="tv-r4-workbench-") as tmp:
    work_dir = Path(tmp)
    classes_dir = work_dir / "classes"
    stub_src_dir = work_dir / "stub-src"
    stub_classes_dir = work_dir / "stub-classes"
    stub_classes_dir.mkdir(parents=True, exist_ok=True)
    stub_files = []
    for rel, content in EXTRA_STUBS.items():
        p = stub_src_dir / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        stub_files.append(str(p))

    android_jar = ensure_android_jar()
    subprocess.run(
        [
            str(JDK / ("javac" + SUFFIX)),
            "-encoding",
            "UTF-8",
            "-source",
            "8",
            "-target",
            "8",
            "-Xlint:-options",
            "-classpath",
            str(android_jar),
            "-d",
            str(stub_classes_dir),
            *stub_files,
        ],
        cwd=ROOT,
        check=True,
    )

    runtime_cp = compile_real_android_sources(
        classes_dir=classes_dir,
        work_dir=work_dir,
        test_sources=[ROOT / "android-tv/tests/R4DetailWorkbenchChecks.java"],
    )
    run_cp = os.pathsep.join([str(stub_classes_dir)] + [str(p) for p in runtime_cp])
    subprocess.run(
        [
            str(JDK / ("java" + SUFFIX)),
            "-Dfile.encoding=UTF-8",
            "-cp",
            run_cp,
            "com.pilipala.marcomovie.R4DetailWorkbenchChecks",
            str(work_dir / "store"),
        ],
        cwd=ROOT,
        check=True,
    )
