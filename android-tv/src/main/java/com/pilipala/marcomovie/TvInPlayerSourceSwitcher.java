package com.pilipala.marcomovie;

import android.util.TypedValue;
import android.widget.Button;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * In-player line, quality, and aggregated same-title source switcher for TV playback and {@link
 * MiniDetails}, preserving the active playback timestamp via {@link MainActivity#changeEpisode}
 * without exiting playback to global search.
 */
final class TvInPlayerSourceSwitcher {

    static final class TargetResolution {
        final Cms.Line line;
        final Cms.Episode episode;
        final int resumePosMs;

        TargetResolution(Cms.Line line, Cms.Episode episode, int resumePosMs) {
            this.line = line;
            this.episode = episode;
            this.resumePosMs = Math.max(0, resumePosMs);
        }
    }

    private static final AtomicInteger DIALOG_GENERATION = new AtomicInteger(0);

    private TvInPlayerSourceSwitcher() {}

    static TargetResolution resolveInPlaceSourceTarget(
            String seriesTitle,
            Cms.Video targetVideo,
            String preferredLine,
            Cms.Line fromLine,
            Cms.Episode fromEpisode,
            SeriesScrapeStore.OverrideRecord targetOv,
            SeriesScrapeStore.OverrideRecord fromOv,
            int currentPosMs) {
        if (targetVideo == null || targetVideo.lines == null || targetVideo.lines.isEmpty()) {
            return null;
        }
        int lineIdx = SourcePreferences.matchPreferredLineIndex(targetVideo.lines, preferredLine);
        if (lineIdx < 0) {
            for (int i = 0; i < targetVideo.lines.size(); i++) {
                Cms.Line cand = targetVideo.lines.get(i);
                if (cand != null && cand.episodes != null && !cand.episodes.isEmpty()) {
                    lineIdx = i;
                    break;
                }
            }
        }
        if (lineIdx < 0) lineIdx = 0;
        Cms.Line targetLine = targetVideo.lines.get(lineIdx);
        if (targetLine == null || targetLine.episodes == null || targetLine.episodes.isEmpty()) {
            return null;
        }
        Cms.Episode targetEp =
                TvSeriesScraper.findMatchingEpisodeAcrossSources(
                        seriesTitle, targetLine, targetOv, fromLine, fromEpisode, fromOv);
        if (targetEp == null) {
            targetEp = targetLine.episodes.get(0);
        }
        return new TargetResolution(targetLine, targetEp, Math.max(0, currentPosMs));
    }

    static Button buildMiniSwitchButton(MainActivity a, PlaybackControls controls) {
        Button btn =
                DetailScreen.glassNavButton(
                        a,
                        "⇄ 换源/线路",
                        "mini-switch-source",
                        false,
                        () -> chooseLineOrSource(a, controls, null));
        btn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        btn.setPadding(a.dp(18), a.dp(10), a.dp(18), a.dp(10));
        return btn;
    }

    static void chooseLineOrSource(
            final MainActivity a, final PlaybackControls controls, final Runnable onCancelBack) {
        chooseLineOrSourceInternal(a, controls, onCancelBack, false);
    }

    private static void chooseLineOrSourceInternal(
            final MainActivity a,
            final PlaybackControls controls,
            final Runnable onCancelBack,
            final boolean explicitScanning) {
        if (a == null || controls == null) return;
        final int openGen = DIALOG_GENERATION.incrementAndGet();
        final Cms.Site site = controls.site;
        final Cms.Video video = controls.video;
        final Cms.Episode resolved = controls.resolved;

        org.json.JSONArray qualities =
                resolved != null && resolved.media != null
                        ? resolved.media.optJSONArray("qualities")
                        : null;
        int qCount = qualities != null && qualities.length() > 1 ? qualities.length() : 0;
        List<String> videoTracks =
                (a.player != null && a.prepared)
                        ? a.player.trackLabels(2)
                        : Collections.emptyList();
        int vTrackMenuCount = videoTracks.size() > 1 ? videoTracks.size() + 1 : 0;
        boolean isLiveMode = site != null && "live".equals(site.key);
        boolean canCrossSource =
                video != null
                        && video.title != null
                        && !video.title.trim().isEmpty()
                        && !isLiveMode;
        boolean canEpg = isLiveMode && a.liveSession != null && a.liveSession.index >= 0;
        int lineCount = video != null && video.lines != null ? video.lines.size() : 0;

        List<TvDetailHost.SourceCandidate> altSources = new ArrayList<>();
        if (canCrossSource) {
            String curSiteKey = site != null && site.key != null ? site.key : "";
            for (TvDetailHost.SourceCandidate c :
                    TvDetailHost.getCachedAggregatedSources(a, video.title)) {
                if (c != null && c.site != null && !Objects.equals(curSiteKey, c.site.key)) {
                    altSources.add(c);
                }
            }
        }

        if (lineCount == 0
                && qCount == 0
                && vTrackMenuCount == 0
                && !canCrossSource
                && !canEpg) {
            controls.message("此内容只有当前地址。", onCancelBack);
            return;
        }

        int groupCount =
                (lineCount > 0 ? 1 : 0)
                        + ((qCount > 0 || vTrackMenuCount > 0) ? 1 : 0)
                        + (canEpg ? 1 : 0)
                        + (canCrossSource ? 1 : 0);
        boolean useHeaders = groupCount > 1;
        List<PlayerBubble.Row> rows = new ArrayList<>();
        int nextActionIdx = 0;

        // 1. 本片线路
        final int curLineIdx = controls.lineIndex();
        final int lineStart = nextActionIdx;
        if (lineCount > 0) {
            if (useHeaders) rows.add(PlayerBubble.Row.header("本片线路"));
            for (int i = 0; i < lineCount; i++) {
                boolean active = (i == curLineIdx);
                Cms.Line l = video.lines.get(i);
                String name =
                        l != null
                                ? TvSeriesScraper.cleanLineDisplayName(l.name)
                                : ("线路 " + (i + 1));
                if (name.isEmpty()) name = "线路 " + (i + 1);
                String quality =
                        TvSeriesScraper.extractLineAndSourceQualityTag("", "", l);
                int epCnt = l != null && l.episodes != null ? l.episodes.size() : 0;
                StringBuilder label = new StringBuilder(name);
                if (!quality.isEmpty()) label.append(" · ").append(quality);
                if (epCnt > 1) label.append(" · ").append(epCnt).append("集");
                if (active) label.append("（当前）");
                rows.add(PlayerBubble.Row.item(nextActionIdx++, label.toString(), active));
            }
        }

        // 2. 清晰度 / 视频轨
        final int qStart = nextActionIdx;
        int currentQualityIdx =
                resolved != null && resolved.media != null
                        ? resolved.media.optInt("_qualityIdx", 0)
                        : 0;
        if (qCount > 0 || vTrackMenuCount > 0) {
            if (useHeaders) rows.add(PlayerBubble.Row.header("清晰度 / 视频轨"));
        }
        String qPrefix = isLiveMode ? "直播源 · " : "画质 · ";
        for (int q = 0; q < qCount; q++) {
            org.json.JSONObject qObj = qualities.optJSONObject(q);
            String qName =
                    qObj != null ? qObj.optString("name", "线路 " + (q + 1)) : "线路 " + (q + 1);
            boolean activeQ = (q == currentQualityIdx);
            rows.add(
                    PlayerBubble.Row.item(
                            nextActionIdx++, qPrefix + qName + (activeQ ? "（当前）" : ""), activeQ));
        }
        final int vTrackStart = nextActionIdx;
        if (vTrackMenuCount > 0) {
            boolean anyChecked = false;
            for (String vt : videoTracks) {
                if (vt != null && vt.startsWith("✓")) {
                    anyChecked = true;
                    break;
                }
            }
            rows.add(PlayerBubble.Row.item(nextActionIdx++, "视频轨 · 自动优选画质", !anyChecked));
            for (String vt : videoTracks) {
                boolean checked = vt != null && vt.startsWith("✓");
                String clean = vt == null ? "" : vt.replaceFirst("^✓\\s*", "");
                rows.add(PlayerBubble.Row.item(nextActionIdx++, "视频轨 · " + clean, checked));
            }
        }

        final int epgIndex = canEpg ? nextActionIdx : -1;
        if (canEpg) {
            if (useHeaders) rows.add(PlayerBubble.Row.header("直播节目单"));
            rows.add(PlayerBubble.Row.item(nextActionIdx++, "节目单与回看 (EPG)", false));
        }

        // 3. 同名其他片源 (原地无缝切换并续接当前进度)
        final int altStart = nextActionIdx;
        final int altCount = altSources.size();
        int scanMoreIdx = -1;
        int crossSearchIdx = -1;
        if (canCrossSource) {
            if (useHeaders) rows.add(PlayerBubble.Row.header("同名其他片源（保持进度原地切换）"));
            for (int i = 0; i < altCount; i++) {
                TvDetailHost.SourceCandidate cand = altSources.get(i);
                rows.add(PlayerBubble.Row.item(nextActionIdx++, formatAltSourceRow(cand), false));
            }
            scanMoreIdx = nextActionIdx++;
            rows.add(
                    PlayerBubble.Row.item(
                            scanMoreIdx,
                            altCount == 0
                                    ? "↻ 后台并发搜索同名片源"
                                    : "↻ 刷新 / 扫描更多同名片源",
                            false));
            crossSearchIdx = nextActionIdx++;
            rows.add(
                    PlayerBubble.Row.item(
                            crossSearchIdx, "🔍 离开播放去全局搜索 · " + video.title, false));
        }

        int initialFocus;
        if (lineCount > 0) {
            initialFocus = lineStart + Math.max(0, Math.min(lineCount - 1, curLineIdx));
        } else if (qCount > 0) {
            initialFocus = qStart + Math.max(0, Math.min(qCount - 1, currentQualityIdx));
        } else if (vTrackMenuCount > 0) {
            initialFocus = vTrackStart;
        } else if (altCount > 0) {
            initialFocus = altStart;
        } else {
            initialFocus = 0;
        }

        String statusBanner =
                explicitScanning
                        ? "正在并发扫描更多同名片源，匹配到新片源后将自动刷新"
                        : (canCrossSource && altCount == 0
                                ? "正在后台匹配同名片源，匹配后可直接原地切源续播"
                                : "");

        final int finalVTrackMenuCount = vTrackMenuCount;
        final int finalQCount = qCount;
        final org.json.JSONArray finalQualities = qualities;
        final int finalScanMoreIdx = scanMoreIdx;
        final int finalCrossSearchIdx = crossSearchIdx;

        String panelTitle =
                altCount > 0
                        ? "换源 / 线路 / 画质"
                        : ((lineCount > 0 && (qCount > 0 || vTrackMenuCount > 0))
                                ? "线路 / 画质"
                                : (lineCount > 0 ? "线路与换源" : "清晰度 / 片源"));
        controls.showStructuredBubble(
                panelTitle,
                statusBanner,
                rows,
                initialFocus,
                i -> {
                    if (epgIndex >= 0 && i == epgIndex) {
                        LiveController.showEpgAndCatchupDialog(a);
                        return;
                    }
                    if (finalScanMoreIdx >= 0 && i == finalScanMoreIdx) {
                        a.toast("正在并发匹配《" + video.title + "》同名片源…");
                        chooseLineOrSourceInternal(a, controls, onCancelBack, true);
                        return;
                    }
                    if (finalCrossSearchIdx >= 0 && i == finalCrossSearchIdx) {
                        PlaybackControls.clearSleepTimerOnLeave();
                        a.leavePlayback();
                        a.crossSearch(Cms.searchTitle(video));
                        return;
                    }
                    if (altCount > 0 && i >= altStart && i < altStart + altCount) {
                        TvDetailHost.SourceCandidate picked = altSources.get(i - altStart);
                        switchToSourceInPlace(a, controls, picked);
                        return;
                    }
                    if (finalVTrackMenuCount > 0
                            && i >= vTrackStart
                            && i < vTrackStart + finalVTrackMenuCount) {
                        int vtChoice = i - vTrackStart;
                        if (a.player != null && a.prepared) {
                            a.player.selectTrack(2, vtChoice == 0 ? -1 : vtChoice - 1);
                            a.toast(
                                    vtChoice == 0
                                            ? "已切换为自动优选画质"
                                            : "已锁定所选视频画质轨道");
                        }
                        return;
                    }
                    int qChoice = i - qStart;
                    if (qChoice >= 0 && qChoice < finalQCount && finalQualities != null) {
                        org.json.JSONObject qObj = finalQualities.optJSONObject(qChoice);
                        if (qObj != null) {
                            String nextUrl = qObj.optString("url", "");
                            if (!nextUrl.isEmpty()) {
                                try {
                                    resolved.media.put("_qualityIdx", qChoice);
                                } catch (Exception ignored) {
                                }
                                PlaybackController.applyCandidateHeaders(site, resolved, qObj);
                                a.resumeAt =
                                        !isLiveMode && a.prepared && a.player != null
                                                ? a.player.getCurrentPosition()
                                                : 0;
                                PlaybackControls.markSleepTimerInPlaceSwitch();
                                if (LiveQualityPolicy.isEmbyLiveUrl(nextUrl)) {
                                    LiveController.playEmbyLiveAsync(
                                            a, site, video, resolved, nextUrl);
                                } else {
                                    resolved.url = LocalProxy.rewrite(nextUrl);
                                    a.playerPage(site, video, resolved);
                                }
                            }
                        }
                        return;
                    }
                    int lineIdx = i - lineStart;
                    if (lineIdx >= 0 && lineIdx < lineCount) {
                        Cms.Line line = video.lines.get(lineIdx);
                        if (line != null && line.episodes != null && !line.episodes.isEmpty()) {
                            Cms.Episode prevEp =
                                    a.activeEpisode != null ? a.activeEpisode : resolved;
                            SeriesScrapeStore.OverrideRecord ov =
                                    SeriesScrapeStore.load(
                                            a,
                                            site != null ? site.key : "",
                                            video.id,
                                            video.title);
                            Cms.Episode matched =
                                    TvSeriesScraper.findMatchingEpisodeAcrossLines(
                                            video.title, line, a.activeLine, prevEp, ov);
                            if (matched == null) {
                                int n =
                                        Math.min(
                                                Math.max(0, controls.episodeIndex()),
                                                line.episodes.size() - 1);
                                matched = line.episodes.get(n);
                            }
                            String prevName =
                                    prevEp != null && prevEp.name != null ? prevEp.name.trim() : "";
                            String nextName =
                                    matched != null && matched.name != null
                                            ? matched.name.trim()
                                            : "";
                            if (!nextName.isEmpty() && !nextName.equalsIgnoreCase(prevName)) {
                                a.toast("已切至 " + line.name + " · " + nextName);
                            }
                            int resumePos = currentResumePos(a, isLiveMode, 0);
                            PlaybackControls.markSleepTimerInPlaceSwitch();
                            a.changeEpisode(site, video, line, matched, resumePos);
                        }
                    }
                },
                "",
                true,
                onCancelBack);
        if (canCrossSource && (altCount == 0 || explicitScanning)) {
            warmSourcesInBackground(
                    a,
                    site,
                    video,
                    () -> {
                        if (controls.dialogOpen
                                && controls.activeDialog != null
                                && DIALOG_GENERATION.get() == openGen) {
                            chooseLineOrSource(a, controls, onCancelBack);
                        }
                    });
        }
    }

    private static String formatAltSourceRow(TvDetailHost.SourceCandidate cand) {
        if (cand == null || cand.site == null) return "";
        StringBuilder sb = new StringBuilder();
        sb.append(cand.site.name);
        if (cand.qualityTag != null && !cand.qualityTag.isEmpty()) {
            sb.append(" · ").append(cand.qualityTag);
        }
        if (cand.deliveryTag != null && !cand.deliveryTag.isEmpty()) {
            sb.append(" · ").append(cand.deliveryTag);
        }
        int eps = cand.episodeCount();
        if (eps > 0) {
            sb.append(" · ").append(eps).append("集");
        } else if (cand.effectiveVideo() != null
                && cand.effectiveVideo().remarks != null
                && !cand.effectiveVideo().remarks.trim().isEmpty()) {
            sb.append(" · ").append(cand.effectiveVideo().remarks.trim());
        }
        if (cand.latencyMs > 0) {
            sb.append(" · ").append(cand.latencyMs).append("ms");
        }
        return sb.toString();
    }

    private static int currentResumePos(MainActivity a, boolean isLiveMode, int fallbackMs) {
        if (isLiveMode || a == null) return 0;
        if (a.prepared && a.player != null) {
            int pos = a.player.getCurrentPosition();
            if (pos > 0) return pos;
        }
        return Math.max(0, fallbackMs);
    }

    private static void switchToSourceInPlace(
            final MainActivity a,
            final PlaybackControls controls,
            final TvDetailHost.SourceCandidate cand) {
        if (a == null || controls == null || cand == null || cand.site == null) return;
        final int ticket = a.generation;
        final int sessionId = a.playbackSessionId;
        final int initialPos = currentResumePos(a, false, a.resumeAt);
        final Cms.Site fromSite = controls.site;
        final Cms.Video fromVideo = controls.video;
        final Cms.Line fromLine = a.activeLine;
        final Cms.Episode fromEp =
                a.activeEpisode != null ? a.activeEpisode : controls.resolved;
        final String seriesTitle =
                fromVideo != null && fromVideo.title != null ? fromVideo.title : "";
        final SeriesScrapeStore.OverrideRecord fromOv =
                fromSite != null && fromVideo != null
                        ? SeriesScrapeStore.load(
                                a, fromSite.key, fromVideo.id, fromVideo.title)
                        : null;

        final Runnable applyVideo =
                () -> {
                    if (ticket != a.generation
                            || sessionId != a.playbackSessionId
                            || a.isFinishing()
                            || a.current == null
                            || !a.current.player) {
                        return;
                    }
                    Cms.Video targetVideo = cand.effectiveVideo();
                    if (!TvDetailHost.hasPlayableLines(targetVideo)) {
                        a.toast("「" + cand.site.name + "」暂无可播放线路，已保持当前播放");
                        return;
                    }
                    TvDetailHost.mergeListingFallback(targetVideo, cand.listing);
                    SeriesScrapeStore.OverrideRecord targetOv =
                            SeriesScrapeStore.load(
                                    a, cand.site.key, targetVideo.id, targetVideo.title);
                    if (targetOv != null) {
                        TvSeriesScrapeDialog.applyOverrideToVideo(targetVideo, targetOv);
                    }
                    TvDetailHost.markDetailResolved(a, seriesTitle, cand.site, targetVideo);

                    String prefLine =
                            a.prefs != null ? a.prefs.getString(Prefs.PREFERRED_LINE, "") : "";
                    int liveResumePos = currentResumePos(a, false, initialPos);
                    TargetResolution resolution =
                            resolveInPlaceSourceTarget(
                                    seriesTitle,
                                    targetVideo,
                                    prefLine,
                                    fromLine,
                                    fromEp,
                                    targetOv,
                                    fromOv,
                                    liveResumePos);
                    if (resolution == null) {
                        a.toast("「" + cand.site.name + "」暂无可播放剧集，已保持当前播放");
                        return;
                    }
                    PlaybackControls.markSleepTimerInPlaceSwitch();
                    a.toast(
                            "正在切至「"
                                    + cand.site.name
                                    + "」· "
                                    + (resolution.episode != null ? resolution.episode.name : ""));
                    a.changeEpisode(
                            cand.site,
                            targetVideo,
                            resolution.line,
                            resolution.episode,
                            resolution.resumePosMs);
                };

        if (TvDetailHost.hasPlayableLines(cand.effectiveVideo())) {
            applyVideo.run();
            return;
        }
        if (cand.listing == null || cand.listing.id == null || cand.listing.id.isEmpty()) {
            a.toast("「" + cand.site.name + "」缺少详情标识，已保持当前播放");
            return;
        }
        a.toast("正在从「" + cand.site.name + "」加载线路并续播…");
        final TvSearchContext ctx = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        a.details.execute(
                () -> {
                    Cms.Video loaded = null;
                    try {
                        SourceEngine eng = SourceController.engine(a, cand.site, ctx);
                        Cms.Listing det = Cms.listing(eng.detail(cand.listing.id));
                        if (det != null && det.videos != null && !det.videos.isEmpty()) {
                            loaded = det.videos.get(0);
                        }
                    } catch (Throwable ignored) {
                    }
                    if (loaded != null) {
                        TvDetailHost.mergeListingFallback(loaded, cand.listing);
                        cand.resolvedDetail = loaded;
                    }
                    a.ui.post(applyVideo);
                });
    }

    private static void warmSourcesInBackground(
            final MainActivity a,
            final Cms.Site currentSite,
            final Cms.Video targetVideo,
            final Runnable onAnyFound) {
        if (a == null || targetVideo == null || targetVideo.title == null) return;
        final String query = targetVideo.title.trim();
        if (query.isEmpty()) return;
        final TvSearchContext ctx = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        List<Cms.Site> all = TvDetailHost.collectUserSearchableSites(a);
        String excludeKey = currentSite != null ? currentSite.key : "";
        List<Cms.Site> sites =
                TvDetailHost.selectPreSearchSources(
                        all,
                        a.prefs != null ? a.prefs.getString(Prefs.SELECTED_SITE, "") : "",
                        excludeKey,
                        TvDetailHost.INLINE_PRE_SEARCH_MAX_SOURCES);
        if (sites.isEmpty()) return;

        final Set<String> initialSiteKeys = new HashSet<>();
        for (TvDetailHost.SourceCandidate existing :
                TvDetailHost.getCachedAggregatedSources(a, query)) {
            if (existing != null && existing.site != null && existing.site.key != null) {
                initialSiteKeys.add(existing.site.key);
            }
        }
        final boolean[] notified = {false};
        final SearchCoordinator[] ref = new SearchCoordinator[1];
        SearchCoordinator.configureThreads(TvDetailHost.INLINE_PRE_SEARCH_CONCURRENCY);
        SearchCoordinator coord =
                new SearchCoordinator(
                        (s, q) -> {
                            long t0 = System.nanoTime();
                            SourceEngine eng = SourceController.engine(a, s, ctx);
                            List<Cms.Video> res = Cms.listing(eng.search(q, 1)).videos;
                            long ms =
                                    Math.max(
                                            1L,
                                            TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - t0));
                            if (res != null && !res.isEmpty()) {
                                Cms.Video best = null;
                                int bestScore = 39;
                                for (Cms.Video v : res) {
                                    int sc = TvCuratedHome.scoreSourceMatch(targetVideo, v);
                                    if (sc > bestScore) {
                                        bestScore = sc;
                                        best = v;
                                    }
                                }
                                if (best != null) {
                                    TvDetailHost.publishAggregatedSource(
                                            a,
                                            query,
                                            new TvDetailHost.SourceCandidate(
                                                    s,
                                                    best,
                                                    TvDetailHost.hasPlayableLines(best)
                                                            ? best
                                                            : null,
                                                    bestScore,
                                                    ms));
                                }
                            }
                            return res;
                        },
                        (s, videos, outcome) ->
                                a.ui.post(
                                        () -> {
                                            if (a.isFinishing()
                                                    || !ctx.matches(
                                                            a.config,
                                                            a.privateMode,
                                                            a.engineEpoch)) {
                                                if (ref[0] != null) ref[0].close();
                                                return;
                                            }
                                            if (!notified[0]) {
                                                boolean gainedNew = false;
                                                for (TvDetailHost.SourceCandidate cur :
                                                        TvDetailHost.getCachedAggregatedSources(
                                                                a, query)) {
                                                    if (cur != null
                                                            && cur.site != null
                                                            && cur.site.key != null
                                                            && !cur.site.key.equals(excludeKey)
                                                            && !initialSiteKeys.contains(
                                                                    cur.site.key)) {
                                                        gainedNew = true;
                                                        break;
                                                    }
                                                }
                                                if (gainedNew) {
                                                    notified[0] = true;
                                                    if (onAnyFound != null) onAnyFound.run();
                                                }
                                            }
                                        }),
                        TvDetailHost.INLINE_PRE_SEARCH_SITE_TIMEOUT_MS,
                        TvDetailHost.INLINE_PRE_SEARCH_SESSION_TIMEOUT_MS,
                        8,
                        TvDetailHost.INLINE_PRE_SEARCH_CONCURRENCY);
        ref[0] = coord;
        coord.start(sites, query);
    }
}
