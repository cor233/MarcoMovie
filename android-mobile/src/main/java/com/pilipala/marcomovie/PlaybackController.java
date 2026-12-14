package com.pilipala.marcomovie;

import android.graphics.Color;
import android.net.Uri;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.Surface;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.TextView;
import com.pilipala.marcomovie.hud.EpisodeHoldSwitchOverlay;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Playback resolution (direct, plugin/JS player, web resolver, magnet stream), player page
 * lifecycle, mini-player transitions, remote seek gesture, control overlay auto-hide, and watch
 * history bookmark persistence extracted from {@link MainActivity}.
 */
final class PlaybackController {
    private static final ExecutorService PLAYER_RESOLVE =
            Executors.newCachedThreadPool(
                    r -> {
                        Thread t = new Thread(r, "player-resolve");
                        t.setDaemon(true);
                        return t;
                    });
    private static final ExecutorService PLAYER_INIT =
            Executors.newSingleThreadExecutor(
                    r -> {
                        Thread t = new Thread(r, "player-init");
                        t.setDaemon(true);
                        return t;
                    });
    static final ExecutorService STORAGE_EXECUTOR = WatchHistory.STORAGE_EXECUTOR;
    private static final long DISK_SAVE_INTERVAL_MS = 15000L;
    private static final Map<MainActivity, Boolean> SHORT_DRAMA_SESSIONS =
            Collections.synchronizedMap(new WeakHashMap<MainActivity, Boolean>());

    private PlaybackController() {}

    static void setShortDramaMode(MainActivity a, boolean enabled) {
        if (a == null) return;
        if (enabled) {
            SHORT_DRAMA_SESSIONS.put(a, Boolean.TRUE);
        } else {
            SHORT_DRAMA_SESSIONS.remove(a);
        }
    }

    static boolean isShortDramaMode(MainActivity a) {
        return a != null && Boolean.TRUE.equals(SHORT_DRAMA_SESSIONS.get(a));
    }

    static WatchHistory.Entry cloneBookmark(WatchHistory.Entry src) {
        return WatchHistory.cloneEntry(src);
    }

    static void updateInMemoryBookmark(MainActivity a) {
        if (a.player == null || !a.prepared || a.playingBookmark == null) return;
        try {
            int rawPos = a.player.getCurrentPosition();
            boolean isPlayingNow = a.player.isPlaying();
            SeekCommitGuard guard = SeekCommitGuard.forHost(a);
            guard.onPlaybackTick(rawPos, isPlayingNow, guard.buffering);
            int position;
            if (guard.isPendingSeek()) {
                // Keep last confirmed reached position while a seek is still unconfirmed/stalled.
                position = guard.historyPositionMs();
            } else {
                position =
                        a.playbackControls != null
                                ? a.playbackControls.displayPosition(rawPos)
                                : rawPos;
                if (a.playbackControls != null
                        && a.playbackControls.pendingResumeMs > 0
                        && position < 2000) {
                    position = a.playbackControls.pendingResumeMs;
                }
                if (position < 1000 && a.playingBookmark.position >= 1000) {
                    position = a.playingBookmark.position;
                }
                if (guard.historyPositionMs() > 0 && guard.buffering) {
                    position = guard.historyPositionMs();
                }
            }
            a.playingBookmark.position = Math.max(0, position);
            int dur = a.player.getDuration();
            if (dur > 0) {
                a.playingBookmark.duration = dur;
            }
            a.playingBookmark.updated = System.currentTimeMillis();
        } catch (Exception ignored) {
        }
    }

    static String formatTime(int ms) {
        int sec = Math.max(0, ms / 1000);
        return sec >= 3600
                ? String.format(Locale.ROOT, "%d:%02d:%02d", sec / 3600, (sec / 60) % 60, sec % 60)
                : String.format(Locale.ROOT, "%02d:%02d", sec / 60, sec % 60);
    }

    static void stopMagnet(MainActivity a) {
        if (a.magnetStream != null) {
            a.magnetStream.close();
            a.magnetStream = null;
        }
    }

    static void stopWeb(MainActivity a) {
        if (a.webResolver != null) {
            a.webResolver.stop();
            a.webResolver = null;
        }
    }

    private static Cms.Config playbackConfig(MainActivity a, Cms.Site site) {
        return site != null && site.ownerConfig != null ? site.ownerConfig : a.config;
    }

    static void resolveWebPage(
            MainActivity a, Cms.Site s, Cms.Video v, Cms.Episode ep, String prefix) {
        String address = ExternalParserResolver.buildWebParserUrl(prefix, ep.url);
        if (!Cms.isHttp(address)) {
            a.changingMiniEpisode = false;
            clearPlaybackLoading(a);
            failInPlaceSwitch(a, "解析页面地址不受支持。");
            return;
        }
        final int ticket = a.generation;
        final int serial = a.playbackResolveSerial;
        try {
            Cms.Config cfg = playbackConfig(a, s);
            List<Cms.SniffRule> sniffRules =
                    cfg != null ? cfg.rules : java.util.Collections.emptyList();
            List<String> adHosts = cfg != null ? cfg.ads : java.util.Collections.emptyList();
            String clickJs = ep.media != null ? ep.media.optString("click", "") : "";
            a.webResolver =
                    new WebResolver(
                            a,
                            address,
                            ep.headers,
                            sniffRules,
                            adHosts,
                            clickJs,
                            new WebResolver.Listener() {
                                public void media(String url, Map<String, String> headers) {
                                    if (ticket != a.generation || serial != a.playbackResolveSerial)
                                        return;
                                    a.webResolver = null;
                                    clearPlaybackLoading(a);
                                    Cms.Episode resolved = new Cms.Episode();
                                    resolved.name = ep.name;
                                    resolved.url = url;
                                    resolved.headers.putAll(headers);
                                    resolved.media = ep.media;
                                    openPlayer(a, s, v, resolved);
                                }

                                public void failed(String reason) {
                                    if (ticket == a.generation
                                            && serial == a.playbackResolveSerial) {
                                        a.changingMiniEpisode = false;
                                        clearPlaybackLoading(a);
                                        stopWeb(a);
                                        failInPlaceSwitch(a, reason);
                                    }
                                }
                            });
            if (a.webResolver.view() != null) {
                ViewGroup host = a.playbackLoading != null ? a.playbackLoading : a.root;
                if (host != null) {
                    host.addView(a.webResolver.view(), new FrameLayout.LayoutParams(1, 1));
                }
            }
        } catch (Exception error) {
            AppLog.w("PlaybackController", "WebResolver init failed", error);
            a.changingMiniEpisode = false;
            clearPlaybackLoading(a);
            failInPlaceSwitch(a, "这台设备无法打开网页播放组件。");
        }
    }

    static void failInPlaceSwitch(MainActivity a, String message) {
        if (a.playerChrome != null) a.playerChrome.setLoading(false);
        if (a.current != null && a.current.player) {
            if (a.playStatus != null) a.playStatus.setText(message);
            showControls(a, true);
        } else if (a.inlinePlayer != null) {
            a.inlinePlayer.showResolveFailure(message);
        }
        a.toast(message);
    }

    private static boolean tryHistoryCrossSourceFailover(
            MainActivity a, Cms.Site failedSite, int currentPositionMs, String reason) {
        if (a == null
                || failedSite == null
                || "live".equals(failedSite.key)
                || a.historyFallbackInFlight) {
            return false;
        }
        WatchHistory.Entry bm = a.historyFallbackBookmark;
        if (bm == null || bm.title == null || bm.title.trim().isEmpty()) {
            return false;
        }
        if (!CatalogScreen.hasAlternativeHistorySources(a, failedSite.key)) {
            return false;
        }
        WatchHistory.Entry updated = WatchHistory.cloneEntry(bm);
        if (currentPositionMs > updated.position) {
            updated.position = currentPositionMs;
        }
        a.historyFallbackBookmark = null;
        CatalogScreen.resumeHistoryFromAlternativeSources(
                a, updated, failedSite.key, reason, false);
        return true;
    }

    static WatchHistory.Entry lookupSavedBookmark(
            MainActivity a, Cms.Site s, Cms.Video v, Cms.Line line, Cms.Episode ep) {
        if (a == null
                || s == null
                || s.key == null
                || "live".equals(s.key)
                || v == null
                || v.id == null
                || ep == null) {
            return null;
        }
        int epIdx = line != null ? line.episodes.indexOf(ep) : -1;
        for (WatchHistory.Entry entry : a.watchHistory()) {
            if (s.key.equals(entry.site) && v.id.equals(entry.id)) {
                if (HistoryResumeMatcher.matchesBookmarkSelection(line, ep, epIdx, entry)) {
                    return entry;
                }
                break;
            }
        }
        return null;
    }

    private static Cms.Site findPushSite(MainActivity a) {
        if (a == null || a.config == null) return null;
        for (Cms.Site site : a.config.sites) {
            if (site.api != null
                    && site.api.toLowerCase(Locale.ROOT).contains("push")
                    && a.available(site)) {
                return site;
            }
        }
        return null;
    }

    private static boolean looksLikeNetdiskLine(Cms.Site s, Cms.Line line, String url) {
        return !detectNetdiskDriveFromLine(s, line, url).isEmpty()
                || NetdiskStore.isExtendedNetdiskLine(line);
    }

    static Cms.Episode findMatchingEpisode(Cms.Line targetLine, Cms.Line fromLine, Cms.Episode ep) {
        if (targetLine == null || targetLine.episodes.isEmpty()) return null;
        if (ep != null && ep.name != null) {
            for (Cms.Episode candidate : targetLine.episodes) {
                if (ep.name.equalsIgnoreCase(candidate.name)) {
                    return candidate;
                }
            }
        }
        int idx = fromLine != null && ep != null ? fromLine.episodes.indexOf(ep) : 0;
        if (idx >= 0 && idx < targetLine.episodes.size()) {
            return targetLine.episodes.get(idx);
        }
        return targetLine.episodes.get(0);
    }

    static Cms.Episode matchUcShareFile(Cms.Line targetLine, JSONObject selected) {
        if (targetLine == null
                || selected == null
                || !"uc".equals(NetdiskStore.detectDriveKeyFromLineName(targetLine.rawName())))
            return null;
        String fid = selected.optString("fid"), share = selected.optString("sId");
        if (selected.isNull("fid")
                || selected.isNull("sId")
                || fid.trim().isEmpty()
                || share.trim().isEmpty()) return null;
        for (Cms.Episode candidate : targetLine.episodes) {
            if (candidate == null || candidate.url == null || !candidate.url.startsWith("{"))
                continue;
            try {
                JSONObject file = new JSONObject(candidate.url);
                if (fid.equals(file.optString("fid")) && share.equals(file.optString("sId")))
                    return candidate;
            } catch (org.json.JSONException ignored) {
            }
        }
        return null;
    }

    static String ucSharePage(Cms.Site site, Cms.Line line, Cms.Episode episode) {
        if (site == null
                || !"csp_WoGGGuard".equalsIgnoreCase(site.api)
                || line == null
                || !"uc".equals(NetdiskStore.detectDriveKeyFromLineName(line.rawName()))
                || episode == null
                || episode.url == null) return "";
        try {
            String shareId = new JSONObject(episode.url).optString("sId");
            return shareId.matches("[A-Za-z0-9_-]{6,80}") ? "https://drive.uc.cn/s/" + shareId : "";
        } catch (org.json.JSONException ignored) {
            return "";
        }
    }

    static void openUcSharePage(MainActivity a, String page) {
        try {
            a.startActivity(
                    new android.content.Intent(
                            android.content.Intent.ACTION_VIEW, Uri.parse(page)));
        } catch (android.content.ActivityNotFoundException unavailable) {
            a.toast("请安装可打开 UC 官方分享的浏览器");
        }
    }

    static void resolvePlayer(
            MainActivity a, Cms.Site s, Cms.Video v, Cms.Line line, Cms.Episode ep) {
        if (s != null
                && MobileDownloads.DOWNLOAD_SITE_KEY.equals(s.key)
                && ep != null
                && ep.url != null
                && ep.url.startsWith("file:")) {
            a.activeLine = line;
            a.activeEpisode = ep;
            if (a.current != null && a.current.player) {
                playerPage(a, s, v, ep);
            } else {
                MainActivity.Screen screen = new MainActivity.Screen(() -> a.playerPage(s, v, ep));
                screen.player = true;
                a.open(screen, true);
            }
            return;
        }
        if (!s.supported() && a.playbackLoading != null) return;
        final int choice = ++a.biliAuthRequest;
        if (BiliPlayback.matches(s, line, ep)
                && !(a.biliGuestGeneration == a.generation && a.biliGuestLine.get() == line)) {
            a.activeLine = line;
            a.activeEpisode = ep;
            final int page = a.generation;
            final MobileInlinePlayer inline = a.inlinePlayer;
            a.worker.execute(
                    () -> {
                        boolean configured = AccountPanel.isDriveLoggedIn(a, "bili");
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || a.generation != page
                                            || choice != a.biliAuthRequest
                                            || a.activeLine != line
                                            || a.activeEpisode != ep
                                            || a.inlinePlayer != inline) return;
                                    if (configured) resolveSelectedEpisode(a, s, v, line, ep);
                                    else offerBiliPlayback(a, s, v, line, ep, false);
                                });
                    });
            return;
        }
        resolveSelectedEpisode(a, s, v, line, ep);
    }

    private static void offerBiliPlayback(
            MainActivity a,
            Cms.Site site,
            Cms.Video video,
            Cms.Line line,
            Cms.Episode ep,
            boolean denied) {
        final int page = a.generation;
        final MobileInlinePlayer inline = a.inlinePlayer;
        final int choice = a.biliAuthRequest;
        if (inline != null) inline.showAccountWaiting();
        Runnable resume =
                () -> {
                    if (a.isFinishing()
                            || a.generation != page
                            || choice != a.biliAuthRequest
                            || a.activeLine != line
                            || a.activeEpisode != ep
                            || a.inlinePlayer != inline) return;
                    resolveSelectedEpisode(a, site, video, line, ep);
                };
        Runnable guest =
                () -> {
                    a.biliGuestGeneration = page;
                    a.biliGuestLine = new java.lang.ref.WeakReference<>(line);
                    resume.run();
                };
        BiliPlayback.offer(
                a,
                site,
                ep,
                denied,
                resume,
                guest,
                () -> {
                    if (a.generation == page
                            && a.activeLine == line
                            && a.activeEpisode == ep
                            && inline != null
                            && a.inlinePlayer == inline) inline.showResolveFailure("可以重试本集或选择其他线路");
                });
    }

    private static void resolveSelectedEpisode(
            MainActivity a, Cms.Site s, Cms.Video v, Cms.Line line, Cms.Episode ep) {
        if (a.miniMode) {
            a.changingMiniEpisode = true;
            showEpisodeDetails(a, s, v);
        }
        a.activeLine = line;
        a.activeEpisode = ep;
        if (a.resumeAt == 0) {
            WatchHistory.Entry saved = lookupSavedBookmark(a, s, v, line, ep);
            if (saved != null) {
                a.resumeAt = saved.resume();
            }
        }
        if (s.supported()) {
            String rewrittenEpUrl = LocalProxy.rewrite(ep.url);
            String cleanPath =
                    rewrittenEpUrl == null
                            ? ""
                            : rewrittenEpUrl.split("[?#]", 2)[0].toLowerCase(Locale.ROOT);
            boolean declaredParser =
                    ExternalParserResolver.declaredParserLine(
                            playbackConfig(a, s), line != null ? line.rawName() : "");
            boolean looksLikeWebPage =
                    cleanPath.endsWith(".html")
                            || cleanPath.endsWith(".htm")
                            || cleanPath.endsWith(".shtml")
                            || cleanPath.contains("/share/")
                            || ExternalParserResolver.isKnownVipPageUrl(rewrittenEpUrl)
                            || declaredParser;
            if (Cms.isDirectStreamUrl(rewrittenEpUrl)
                    || (!s.requiresParser && Cms.isMedia(rewrittenEpUrl) && !looksLikeWebPage)) {
                openPlayer(a, s, v, ep);
                return;
            }
            if (!declaredParser
                    && !BiliPlayback.matches(s, line, ep)
                    && v != null
                    && v.lines != null) {
                for (Cms.Line sibling : v.lines) {
                    if (sibling == line) continue;
                    Cms.Episode match = findMatchingEpisode(sibling, line, ep);
                    if (match != null && Cms.isDirectStreamUrl(LocalProxy.rewrite(match.url))) {
                        a.activeLine = sibling;
                        a.activeEpisode = match;
                        rememberEpisodeOnBackStack(a, sibling, match);
                        openPlayer(a, s, v, match);
                        return;
                    }
                }
            }
            resolveCmsWithParser(a, s, v, ep, s.playUrl);
            return;
        }
        if (a.playbackLoading != null) return;
        showPlaybackLoading(a);
        PluginDialogStyler.watch(a);
        final int serial = a.playbackResolveSerial, ticket = a.generation;
        Future<?> request =
                RequestScope.submit(
                        PLAYER_RESOLVE,
                        () -> {
                            try {
                                Cms.Site targetSite = s;
                                Cms.Line chosenLine = line;
                                Cms.Episode chosenEp = ep;
                                String targetFlag = line != null ? line.rawName() : "";
                                String targetId = ep.url != null ? ep.url : "";
                                if (targetId.regionMatches(true, 0, "push://", 0, 7)) {
                                    Cms.Site pushSite = findPushSite(a);
                                    if (pushSite != null) {
                                        targetSite = pushSite;
                                        String pushTarget = targetId.substring(7);
                                        Cms.Listing pushList =
                                                Cms.listing(
                                                        SourceController.engineForPlayback(
                                                                        a, pushSite)
                                                                .detail(pushTarget));
                                        if (!pushList.videos.isEmpty()
                                                && !pushList.videos.get(0).lines.isEmpty()
                                                && !pushList.videos
                                                        .get(0)
                                                        .lines
                                                        .get(0)
                                                        .episodes
                                                        .isEmpty()) {
                                            Cms.Line pLine = pushList.videos.get(0).lines.get(0);
                                            targetFlag = pLine.name;
                                            targetId = pLine.episodes.get(0).url;
                                        }
                                    }
                                }
                                JSONObject result = null;
                                Cms.Episode resolvedCandidate = null;
                                Exception primaryError = null;
                                try {
                                    result =
                                            new JSONObject(
                                                    SourceController.engineForPlayback(
                                                                    a, targetSite)
                                                            .player(targetFlag, targetId));
                                    resolvedCandidate =
                                            MediaOptions.episode(targetSite, chosenEp, result);
                                    if (resolvedCandidate.url.regionMatches(
                                            true, 0, "push://", 0, 7)) {
                                        Cms.Site pushSite = findPushSite(a);
                                        if (pushSite != null) {
                                            String pushTarget = resolvedCandidate.url.substring(7);
                                            Cms.Listing pushList =
                                                    Cms.listing(
                                                            SourceController.engineForPlayback(
                                                                            a, pushSite)
                                                                    .detail(pushTarget));
                                            if (!pushList.videos.isEmpty()
                                                    && !pushList.videos.get(0).lines.isEmpty()
                                                    && !pushList.videos
                                                            .get(0)
                                                            .lines
                                                            .get(0)
                                                            .episodes
                                                            .isEmpty()) {
                                                Cms.Line pLine =
                                                        pushList.videos.get(0).lines.get(0);
                                                JSONObject pushRes =
                                                        new JSONObject(
                                                                SourceController.engineForPlayback(
                                                                                a, pushSite)
                                                                        .player(
                                                                                pLine.name,
                                                                                pLine.episodes.get(
                                                                                                0)
                                                                                        .url));
                                                resolvedCandidate =
                                                        MediaOptions.episode(
                                                                pushSite, chosenEp, pushRes);
                                                result = pushRes;
                                            }
                                        }
                                    }
                                } catch (Exception e) {
                                    primaryError = e;
                                }

                                boolean primaryPlayable =
                                        resolvedCandidate != null
                                                && resolvedCandidate.url != null
                                                && !resolvedCandidate.url.trim().isEmpty()
                                                && (Cms.isMedia(resolvedCandidate.url.trim())
                                                        || resolvedCandidate
                                                                .url
                                                                .trim()
                                                                .startsWith("magnet:?")
                                                        || (result != null
                                                                && (result.optInt("parse", 0) != 0
                                                                        || result.optInt("jx", 0)
                                                                                != 0)));
                                JSONObject ucFile = null;
                                if (result != null
                                        && result.optBoolean("ucSharePlaceholder")
                                        && s == targetSite
                                        && line != null
                                        && "csp_WoGGGuard".equalsIgnoreCase(s.api)
                                        && "uc"
                                                .equals(
                                                        NetdiskStore.detectDriveKeyFromLineName(
                                                                line.rawName()))) {
                                    try {
                                        ucFile = new JSONObject(targetId);
                                    } catch (org.json.JSONException ignored) {
                                    }
                                }
                                if (!primaryPlayable
                                        && v != null
                                        && v.lines != null
                                        && v.lines.size() > 1
                                        && !BiliPlayback.authError(
                                                s, line, ep, pluginMessage(result))
                                        && !(result != null
                                                && result.optInt("code", 0) == -101
                                                && BiliPlayback.matches(s, line, ep))
                                        && !(primaryError != null
                                                && BiliPlayback.authError(
                                                        s, line, ep, primaryError.getMessage()))
                                        && (ucFile != null
                                                || !looksLikeNetdiskLine(s, line, targetId))) {
                                    for (Cms.Line altLine : v.lines) {
                                        if (altLine == null
                                                || altLine == line
                                                || altLine.episodes.isEmpty()) {
                                            continue;
                                        }
                                        Cms.Episode altEp =
                                                ucFile == null
                                                        ? findMatchingEpisode(altLine, line, ep)
                                                        : matchUcShareFile(altLine, ucFile);
                                        if (altEp == null || altEp.url == null) continue;
                                        if (ucFile == null
                                                && looksLikeNetdiskLine(s, altLine, altEp.url))
                                            continue;
                                        try {
                                            JSONObject altRes =
                                                    new JSONObject(
                                                            SourceController.engineForPlayback(a, s)
                                                                    .player(
                                                                            altLine.rawName(),
                                                                            altEp.url));
                                            Cms.Episode altResolved =
                                                    MediaOptions.episode(s, altEp, altRes);
                                            String altUrl =
                                                    altResolved.url == null
                                                            ? ""
                                                            : altResolved.url.trim();
                                            if (!altUrl.isEmpty()
                                                    && (Cms.isMedia(altUrl)
                                                            || altUrl.startsWith("magnet:?")
                                                            || altRes.optInt("parse", 0) != 0
                                                            || altRes.optInt("jx", 0) != 0)) {
                                                result = altRes;
                                                resolvedCandidate = altResolved;
                                                chosenLine = altLine;
                                                chosenEp = altEp;
                                                primaryError = null;
                                                break;
                                            }
                                        } catch (Exception ignored) {
                                        }
                                    }
                                }
                                if (primaryError != null && resolvedCandidate == null) {
                                    throw primaryError;
                                }
                                final JSONObject finalResult =
                                        result != null ? result : new JSONObject();
                                final Cms.Episode resolved =
                                        resolvedCandidate != null
                                                ? resolvedCandidate
                                                : MediaOptions.episode(
                                                        targetSite, chosenEp, finalResult);
                                final Cms.Line finalLine = chosenLine;
                                final Cms.Episode finalEp = chosenEp;
                                final boolean switchedLine =
                                        chosenLine != line && chosenLine != null;
                                a.ui.post(
                                        () -> {
                                            if (serial != a.playbackResolveSerial
                                                    || ticket != a.generation
                                                    || a.isFinishing()) {
                                                JSONObject unused =
                                                        resolved.media.optJSONObject("embySession");
                                                if (unused != null
                                                        && s != null
                                                        && s.api != null
                                                        && s.api.startsWith(
                                                                MobileEmbyLibrary.PREFIX))
                                                    try {
                                                        MobileEmbyAccounts.open(a, s.api)
                                                                .track(unused)
                                                                .stop(0);
                                                    } catch (Exception ignored) {
                                                    }
                                                return;
                                            }
                                            try {
                                                if (switchedLine) {
                                                    a.activeLine = finalLine;
                                                    a.activeEpisode = finalEp;
                                                    a.toast("当前线路响应异常，已自动切换至 " + finalLine.name);
                                                }
                                                String url =
                                                        resolved.url == null
                                                                ? ""
                                                                : resolved.url.trim();
                                                String authMessage = pluginMessage(finalResult);
                                                if (BiliPlayback.authError(
                                                                s, finalLine, finalEp, authMessage)
                                                        || (finalResult.optInt("code", 0) == -101
                                                                && BiliPlayback.matches(
                                                                        s, finalLine, finalEp))) {
                                                    clearPlaybackLoading(a);
                                                    a.changingMiniEpisode = false;
                                                    offerBiliPlayback(
                                                            a, s, v, finalLine, finalEp, true);
                                                    return;
                                                }
                                                if (url.isEmpty() && finalEp.url != null) {
                                                    String fallbackEpUrl =
                                                            LocalProxy.rewrite(finalEp.url.trim());
                                                    if (Cms.isMedia(fallbackEpUrl)
                                                            || fallbackEpUrl.startsWith(
                                                                    "magnet:?")) {
                                                        url = fallbackEpUrl;
                                                        resolved.url = fallbackEpUrl;
                                                    }
                                                }
                                                int parseFlag = finalResult.optInt("parse", 0);
                                                int jxFlag = finalResult.optInt("jx", 0);
                                                Cms.Config sourceConfig = playbackConfig(a, s);
                                                if (ExternalParserResolver.inferMissingParserFlag(
                                                        finalResult,
                                                        url,
                                                        sourceConfig,
                                                        finalLine != null
                                                                ? finalLine.rawName()
                                                                : "")) {
                                                    parseFlag = 1;
                                                }
                                                if (parseFlag != 0 || jxFlag != 0) {
                                                    String playPrefix =
                                                            Cms.optSafeString(
                                                                            finalResult,
                                                                            "playUrl",
                                                                            s.playUrl == null
                                                                                    ? ""
                                                                                    : s.playUrl)
                                                                    .trim();
                                                    List<Cms.Parse> cfgParses =
                                                            sourceConfig != null
                                                                    ? sourceConfig.parses
                                                                    : java.util.Collections
                                                                            .<Cms.Parse>emptyList();
                                                    boolean needsJsonParser =
                                                            ExternalParserResolver
                                                                    .shouldRouteThroughExternalParsers(
                                                                            parseFlag,
                                                                            jxFlag,
                                                                            playPrefix,
                                                                            resolved.url,
                                                                            cfgParses);
                                                    if (needsJsonParser) {
                                                        clearPlaybackLoading(a);
                                                        resolveCmsWithParser(
                                                                a, s, v, resolved, playPrefix);
                                                        return;
                                                    }
                                                    resolveWebPage(a, s, v, resolved, playPrefix);
                                                    return;
                                                }
                                                clearPlaybackLoading(a);
                                                if (url.isEmpty()) {
                                                    a.changingMiniEpisode = false;
                                                    if (finalResult.optBoolean(
                                                            "ucSharePlaceholder")) {
                                                        String message =
                                                                finalResult.optString("msg");
                                                        String page =
                                                                ucSharePage(s, finalLine, finalEp);
                                                        failInPlaceSwitch(a, message);
                                                        if (!page.isEmpty() && !a.privateMode) {
                                                            if (a.inlinePlayer != null
                                                                    && (a.current == null
                                                                            || !a.current.player)) {
                                                                a.inlinePlayer.offerUcSharePage(
                                                                        page);
                                                            } else {
                                                                MobileBottomSheet.showConfirm(
                                                                        a,
                                                                        "UC 分享暂时无法直接播放",
                                                                        message,
                                                                        "查看 UC 官方分享",
                                                                        false,
                                                                        () ->
                                                                                openUcSharePage(
                                                                                        a, page));
                                                            }
                                                        }
                                                        return;
                                                    }
                                                    if (tryHistoryCrossSourceFailover(
                                                            a, s, a.resumeAt, "原片源未返回有效播放地址")) {
                                                        return;
                                                    }
                                                    String spiderMsg =
                                                            Cms.optSafeString(
                                                                            finalResult,
                                                                            "msg",
                                                                            Cms.optSafeString(
                                                                                    finalResult,
                                                                                    "message",
                                                                                    Cms
                                                                                            .optSafeString(
                                                                                                    finalResult,
                                                                                                    "tip",
                                                                                                    "")))
                                                                    .trim();
                                                    if (looksLikeNetdiskLine(
                                                            s, finalLine, finalEp.url)) {
                                                        logNetdiskResolve(s, finalResult, "empty");
                                                        offerPlayerNetdiskQrRetry(
                                                                a,
                                                                s,
                                                                v,
                                                                finalLine,
                                                                finalEp,
                                                                finalResult,
                                                                spiderMsg.isEmpty()
                                                                        ? "该网盘线路需要扫码授权，扫码完成后将自动同步配置中心并继续当前线路播放。"
                                                                        : spiderMsg);
                                                    } else if (!spiderMsg.isEmpty()) {
                                                        failInPlaceSwitch(a, spiderMsg);
                                                    } else {
                                                        failInPlaceSwitch(
                                                                a, "当前线路未返回有效播放地址，请点击右上角 ⇄ 切换其他线路");
                                                    }
                                                    return;
                                                }
                                                if (!Cms.isMedia(url)
                                                        && !url.startsWith("magnet:?")) {
                                                    a.changingMiniEpisode = false;
                                                    if (looksLikeNetdiskLine(s, finalLine, url)) {
                                                        logNetdiskResolve(
                                                                s, finalResult, "unsupported");
                                                        offerPlayerNetdiskQrRetry(
                                                                a,
                                                                s,
                                                                v,
                                                                finalLine,
                                                                finalEp,
                                                                finalResult,
                                                                "该网盘线路需要扫码授权，扫码完成后将自动同步配置中心并继续播放。");
                                                    } else {
                                                        failInPlaceSwitch(
                                                                a, "来源返回的播放协议暂不支持，请切换其他线路");
                                                    }
                                                    return;
                                                }
                                                openPlayer(a, s, v, resolved);
                                            } catch (Exception error) {
                                                AppLog.w(
                                                        "PlaybackController",
                                                        "parse player response failed",
                                                        error);
                                                a.changingMiniEpisode = false;
                                                clearPlaybackLoading(a);
                                                failInPlaceSwitch(a, "解析失败：播放信息无法读取，请重试");
                                            }
                                        });
                            } catch (Throwable error) {
                                AppLog.w("PlaybackController", "engine.player failed", error);
                                a.ui.post(
                                        () -> {
                                            if (serial != a.playbackResolveSerial
                                                    || ticket != a.generation) return;
                                            a.changingMiniEpisode = false;
                                            clearPlaybackLoading(a);
                                            if (BiliPlayback.authError(
                                                    s, line, ep, error.getMessage())) {
                                                offerBiliPlayback(a, s, v, line, ep, true);
                                                return;
                                            }
                                            if (tryHistoryCrossSourceFailover(
                                                    a, s, a.resumeAt, "原片源解析失败")) {
                                                return;
                                            }
                                            failInPlaceSwitch(
                                                    a,
                                                    SourceController.stageMessage("解析失败", error));
                                        });
                            }
                        });
        a.pageRequests.add(request);
    }

    private static String pluginMessage(JSONObject result) {
        if (result == null) return "";
        return result.optString("msg")
                + " "
                + result.optString("message")
                + " "
                + result.optString("tip");
    }

    private static void logNetdiskResolve(Cms.Site site, JSONObject result, String stage) {
        String api =
                site != null && site.api != null && site.api.matches("csp_[A-Za-z0-9_]{1,72}")
                        ? site.api
                        : "other";
        String message = pluginMessage(result).toLowerCase(java.util.Locale.ROOT);
        AppLog.i(
                "CloudPlayback",
                "adapter="
                        + api
                        + " result="
                        + stage
                        + " code="
                        + result.optInt("code", 0)
                        + " status="
                        + result.optInt("status", 0)
                        + " urlField="
                        + result.has("url")
                        + " message="
                        + !message.trim().isEmpty()
                        + " auth="
                        + (message.contains("扫码")
                                || message.contains("登录")
                                || message.contains("cookie")
                                || message.contains("unauthorized"))
                        + " missing="
                        + (message.contains("失效")
                                || message.contains("不存在")
                                || message.contains("删除")));
    }

    private static String extractEmbeddedStreamUrl(String baseUrl, String body) {
        if (body == null || body.isEmpty()) return "";
        java.util.regex.Matcher m =
                java.util.regex.Pattern.compile(
                                "(?:const|var|let)?\\s*(?:url|main|playurl|src|vid)\\s*[:=]\\s*[\"']([^\"']+\\.(?:m3u8|mp4)(?:\\?[^\"']*)?)[\"']",
                                java.util.regex.Pattern.CASE_INSENSITIVE)
                        .matcher(body);
        if (!m.find()) {
            m =
                    java.util.regex.Pattern.compile(
                                    "[\"']((?:https?:)?//[^\"']+\\.(?:m3u8|mp4)(?:\\?[^\"']*)?|/[^\"'\\s<>]+\\.(?:m3u8|mp4)(?:\\?[^\"'\\s<>]*)?)[\"']",
                                    java.util.regex.Pattern.CASE_INSENSITIVE)
                            .matcher(body);
            if (!m.find()) return "";
        }
        String found = m.group(1).trim().replace("\\/", "/");
        if (found.isEmpty()) return "";
        try {
            if (found.startsWith("//")) return "https:" + found;
            if (Cms.isHttp(found)) return found;
            if (baseUrl != null && Cms.isHttp(baseUrl)) {
                return new java.net.URI(baseUrl).resolve(found).toString();
            }
        } catch (Exception ignored) {
        }
        return "";
    }

    private static String detectNetdiskDriveFromLine(Cms.Site s, Cms.Line line, String url) {
        String provider = NetdiskStore.detectDriveKeyFromEpisodeUrl(url);
        if (provider.isEmpty() && url != null && url.startsWith("push://"))
            provider = NetdiskStore.detectDriveKeyFromEpisodeUrl(url.substring(7));
        if (!provider.isEmpty()) return provider;
        if (NetdiskStore.isExtendedNetdiskLine(line)
                || NetdiskStore.hasExplicitDirectMediaUrl(line)) return "";
        provider = NetdiskStore.detectLineDriveKey(line);
        return !provider.isEmpty() || s == null
                ? provider
                : NetdiskStore.detectDriveKeyFromLineName(s.name);
    }

    static boolean netdiskLoginRequired(JSONObject result) {
        if (result == null) return false;
        String message = pluginMessage(result).toLowerCase(java.util.Locale.ROOT);
        return result.optInt("code") == 401
                || result.optInt("status") == 401
                || message.contains("未登录")
                || message.contains("请登录")
                || message.contains("重新登录")
                || message.contains("登录已过期")
                || message.contains("扫码授权")
                || message.contains("unauthorized")
                || message.contains("login required");
    }

    static String netdiskSourceFailure(JSONObject result, String drive) {
        String message = "";
        for (String field : new String[] {"msg", "message", "tip"}) {
            if (result != null && !result.isNull(field) && result.opt(field) instanceof String) {
                message = result.optString(field).trim();
                if (!message.isEmpty()) break;
            }
        }
        String prefix = NetdiskStore.displayName(drive) + "线路";
        if (message.isEmpty()) return prefix + "未返回可播放地址，请重试或切换线路";
        message =
                AppLog.sanitize(message)
                        .replaceAll("(?i)https?://\\S+", "…")
                        .replaceAll("[A-Za-z0-9_+/%=-]{20,}", "…")
                        .replaceAll("\\p{Cntrl}", " ")
                        .trim();
        return prefix + "提示：" + message.substring(0, Math.min(message.length(), 120));
    }

    private static void offerPlayerNetdiskQrRetry(
            final MainActivity a,
            final Cms.Site s,
            final Cms.Video v,
            final Cms.Line line,
            final Cms.Episode ep,
            final JSONObject result,
            final String reason) {
        if (a == null || a.isFinishing()) return;
        if (a.isTvDevice()) {
            failInPlaceSwitch(a, reason);
            return;
        }
        final String drive = detectNetdiskDriveFromLine(s, line, ep != null ? ep.url : "");
        if (drive.isEmpty()) {
            failInPlaceSwitch(a, "未能识别该线路所属网盘，请在云盘中心检查来源账号。");
            return;
        }
        if (NetdiskStore.isLoggedIn(a, drive)) {
            String scope = NetdiskCookieSync.siteScope(playbackConfig(a, s), s);
            if (!netdiskLoginRequired(result)
                    && NetdiskCookieSync.authorizedSiteAccounts(a, scope).containsKey(drive)) {
                failInPlaceSwitch(a, netdiskSourceFailure(result, drive));
                return;
            }
            int generation = a.generation;
            MobileBottomSheet.showConfirm(
                    a,
                    NetdiskStore.displayName(drive) + "线路未能播放",
                    "本机已有此网盘账号，可将已保存的网盘凭据同步到已添加的订阅源后重试。如授权已过期，可在云盘中心重新登录。",
                    "同步并重试",
                    false,
                    () ->
                            NetdiskCookieSync.syncAllSourcesAsync(
                                    a,
                                    false,
                                    report -> {
                                        if (a.generation != generation) return;
                                        if (report != null && report.driveCount > 0)
                                            resolvePlayer(a, s, v, line, ep);
                                        else a.toast("同步失败，请检查云盘账号");
                                    }));
            return;
        }
        MobileBottomSheet.showConfirm(
                a,
                "需要登录" + NetdiskStore.displayName(drive),
                reason,
                "扫码登录并续播",
                false,
                () ->
                        PersonalNetdiskBrowser.showQrLoginSheet(
                                a,
                                drive,
                                true,
                                () -> {
                                    a.toast("登录完成，正在继续原线路播放…");
                                    resolvePlayer(a, s, v, line, ep);
                                }));
    }

    static void resolveCmsWithParser(
            MainActivity a, Cms.Site s, Cms.Video v, Cms.Episode ep, String preferredPrefix) {
        if (a.playbackLoading != null) return;
        showPlaybackLoading(a);
        PluginDialogStyler.watch(a);
        final int serial = a.playbackResolveSerial, ticket = a.generation;
        final String lineFlag = a.activeLine != null ? a.activeLine.rawName() : "";
        Future<?> request =
                RequestScope.submit(
                        PLAYER_RESOLVE,
                        () -> {
                            Cms.Config cfg = playbackConfig(a, s);
                            List<Cms.Parse> allParses =
                                    cfg != null && cfg.parses != null
                                            ? cfg.parses
                                            : java.util.Collections.<Cms.Parse>emptyList();
                            final ExternalParserResolver.ResolutionOutcome outcome =
                                    ExternalParserResolver.executeParserChain(
                                            ep.url,
                                            lineFlag,
                                            preferredPrefix,
                                            allParses,
                                            s.headers,
                                            s.name,
                                            Cms::fetch,
                                            PlaybackController::extractEmbeddedStreamUrl);
                            if (Thread.currentThread().isInterrupted()) return;
                            a.ui.post(
                                    () -> {
                                        if (serial != a.playbackResolveSerial
                                                || ticket != a.generation
                                                || a.isFinishing()) return;
                                        if (ExternalParserResolver.ResolutionOutcome
                                                .KIND_DIRECT_EMBEDDED
                                                .equals(outcome.kind)) {
                                            Cms.Episode directEp = new Cms.Episode();
                                            directEp.name = ep.name;
                                            directEp.url = outcome.url;
                                            directEp.headers.putAll(
                                                    Cms.inheritedHeaders(
                                                            s.api, outcome.url, s.headers));
                                            clearPlaybackLoading(a);
                                            openPlayer(a, s, v, directEp);
                                        } else if (ExternalParserResolver.ResolutionOutcome
                                                        .KIND_JSON_PARSER
                                                        .equals(outcome.kind)
                                                && outcome.rawJson != null) {
                                            try {
                                                Cms.Episode resolved =
                                                        MediaOptions.episode(
                                                                s, ep, outcome.rawJson);
                                                if (resolved.headers.isEmpty()
                                                        && !outcome.headers.isEmpty()) {
                                                    resolved.headers.putAll(outcome.headers);
                                                }
                                                clearPlaybackLoading(a);
                                                openPlayer(a, s, v, resolved);
                                            } catch (Exception parseErr) {
                                                a.changingMiniEpisode = false;
                                                clearPlaybackLoading(a);
                                                failInPlaceSwitch(a, a.message(parseErr));
                                            }
                                        } else if (ExternalParserResolver.ResolutionOutcome
                                                .KIND_WEB_SNIFF
                                                .equals(outcome.kind)) {
                                            Cms.Episode sniffEp = new Cms.Episode();
                                            sniffEp.name = ep.name;
                                            sniffEp.url = outcome.url;
                                            sniffEp.headers.putAll(ep.headers);
                                            Cms.mergeHeaders(sniffEp.headers, outcome.headers);
                                            sniffEp.media = ep.media;
                                            resolveWebPage(a, s, v, sniffEp, "");
                                        } else if (ExternalParserResolver.ResolutionOutcome
                                                .KIND_WEB_PARSER
                                                .equals(outcome.kind)) {
                                            if (!outcome.headers.isEmpty()) {
                                                Cms.mergeHeaders(ep.headers, outcome.headers);
                                            }
                                            resolveWebPage(a, s, v, ep, outcome.webPrefix);
                                        } else if (ExternalParserResolver.ResolutionOutcome
                                                .KIND_DIRECT_URL
                                                .equals(outcome.kind)) {
                                            clearPlaybackLoading(a);
                                            openPlayer(a, s, v, ep);
                                        } else {
                                            a.changingMiniEpisode = false;
                                            clearPlaybackLoading(a);
                                            failInPlaceSwitch(
                                                    a,
                                                    outcome.error.isEmpty()
                                                            ? "此剧集需要外部解析，未找到可用解析接口"
                                                            : outcome.error);
                                        }
                                    });
                        });
        a.pageRequests.add(request);
    }

    static void showPlaybackLoading(MainActivity a) {
        boolean showOverlay = a.isTvDevice();
        a.playbackLoadingFocus = showOverlay ? a.getCurrentFocus() : null;
        if (a.markerHost != null) a.markerHost.abort();
        a.playbackLoading = new PlaybackLoading(a);
        if (showOverlay) {
            a.root.addView(a.playbackLoading, new FrameLayout.LayoutParams(-1, -1));
        }
        if (a.playerChrome != null) a.playerChrome.update();
        if (showOverlay) {
            a.playbackLoading.requestFocus();
        }
    }

    static void clearPlaybackLoading(MainActivity a) {
        a.playbackResolveSerial++;
        if (a.playbackLoading != null) {
            if (a.playbackLoading.getParent() instanceof ViewGroup)
                ((ViewGroup) a.playbackLoading.getParent()).removeView(a.playbackLoading);
            a.playbackLoading = null;
            if (a.playerChrome != null) a.playerChrome.update();
            if (a.playbackLoadingFocus != null && UiCompat.isAttached(a.playbackLoadingFocus))
                a.playbackLoadingFocus.requestFocus();
            a.playbackLoadingFocus = null;
        }
    }

    static void openPlayer(MainActivity a, Cms.Site s, Cms.Video v, Cms.Episode e) {
        if (e.url != null) {
            e.url = e.url.trim();
            if (e.url.startsWith("//")) {
                e.url = "https:" + e.url;
            }
            e.url = MediaOptions.stripInlineHeaders(e.url, e.headers);
            if (e.url.regionMatches(true, 0, "webview://", 0, 10)) {
                e.url = e.url.substring(10).trim();
                resolveWebPage(a, s, v, e, "");
                return;
            }
            if (a.config != null
                    && (e.url.regionMatches(true, 0, "proxy://", 0, 8)
                            || e.url.contains("/proxy"))) {
                try {
                    a.ensureProxy(a.config);
                } catch (Exception ignored) {
                }
            }
            e.url = LocalProxy.rewrite(e.url);
        }
        if (e.url != null && e.url.startsWith("magnet:?")) {
            magnetPlayer(a, s, v, e);
            return;
        }
        if (!Cms.isMedia(e.url)) {
            if (a.playerChrome != null) a.playerChrome.setLoading(false);
            a.notice("这条剧集需要解析或使用了特殊协议，基础版尚未支持。");
            return;
        }
        if (EditionImpl.interceptResolvedPlayback(a, s, v, e)) {
            return;
        }
        if (a.inlinePlayer != null) {
            a.inlinePlayer.detach();
            a.inlinePlayer = null;
        }
        MainActivity.Screen screen = new MainActivity.Screen(() -> playerPage(a, s, v, e));
        screen.player = true;
        a.open(screen, a.current == null || !a.current.player);
    }

    static void magnetPlayer(MainActivity a, Cms.Site site, Cms.Video video, Cms.Episode episode) {
        a.open(
                new MainActivity.Screen(
                        () -> {
                            a.renderPage(video.title, "MAGNET PLAYBACK");
                            TextView state = a.text("正在获取磁力文件列表…", 17, MainActivity.MUTED);
                            a.body.addView(state);
                            final int ticket = a.generation;
                            try {
                                a.magnetStream =
                                        MagnetStream.start(
                                                a,
                                                episode.url,
                                                new MagnetStream.Listener() {
                                                    public void progress(String message) {
                                                        if (ticket == a.generation)
                                                            state.setText(message);
                                                    }

                                                    public void files(
                                                            List<MagnetStream.MediaFile> files,
                                                            int suggested,
                                                            MagnetStream.Selection selection) {
                                                        if (ticket != a.generation) return;
                                                        String[] names = new String[files.size()];
                                                        for (int i = 0; i < names.length; i++)
                                                            names[i] = files.get(i).name;
                                                        new AppDialog.Builder(a)
                                                                .setTitle("选择要播放的视频")
                                                                .setSingleChoiceItems(
                                                                        names,
                                                                        suggested,
                                                                        (dialog, index) -> {
                                                                            dialog.dismiss();
                                                                            selection.select(index);
                                                                        })
                                                                .setNegativeButton(
                                                                        "取消",
                                                                        (dialog, index) ->
                                                                                a.onBackPressed())
                                                                .setOnCancelListener(
                                                                        dialog -> a.onBackPressed())
                                                                .show();
                                                    }

                                                    public void ready(
                                                            String url, String mime, String name) {
                                                        if (ticket != a.generation) return;
                                                        Cms.Episode resolved = new Cms.Episode();
                                                        resolved.name = name;
                                                        resolved.url = url;
                                                        resolved.headers.putAll(episode.headers);
                                                        try {
                                                            resolved.media =
                                                                    new JSONObject(
                                                                                    episode.media
                                                                                            .toString())
                                                                            .put("mimeType", mime);
                                                        } catch (Exception ignored) {
                                                        }
                                                        if (!a.back.isEmpty())
                                                            a.current = a.back.pop();
                                                        openPlayer(a, site, video, resolved);
                                                    }

                                                    public void error(String message) {
                                                        if (ticket == a.generation) {
                                                            state.setText(message);
                                                            a.addButton(
                                                                    a.body,
                                                                    a.button(
                                                                            "重试",
                                                                            "primary",
                                                                            a::refresh));
                                                        }
                                                    }
                                                });
                            } catch (Exception error) {
                                AppLog.w("PlaybackController", "MagnetStream start failed", error);
                                state.setText("磁力播放初始化失败：" + error.getClass().getSimpleName());
                            }
                        }),
                true);
    }

    static void changeEpisode(
            MainActivity a,
            Cms.Site site,
            Cms.Video video,
            Cms.Line line,
            Cms.Episode episode,
            int position) {
        if (episode != null && episode.media != null) {
            if (episode != a.activeEpisode) {
                episode.media.remove("_eofReconnectCount");
                episode.media.remove("_ioReconnectCount");
                episode.media.remove("_hwRetry");
            } else {
                clearTransientFallbackFlags(episode.media);
            }
        }
        a.changingMiniEpisode = a.miniMode;
        a.resumeAt = position;
        if (a.miniMode) {
            showEpisodeDetails(a, site, video);
        } else {
            rememberEpisodeOnBackStack(a, line, episode);
            if (a.current != null && a.current.player) {
                prepareInPlaceSwitch(a, line, episode);
            }
        }
        resolvePlayer(a, site, video, line, episode);
    }

    static void rememberEpisodeOnBackStack(MainActivity a, Cms.Line line, Cms.Episode episode) {
        if (a.back.isEmpty() || line == null || episode == null) return;
        MainActivity.Screen prev = a.back.peek();
        if (prev == null) return;
        int epIdx = line.episodes.indexOf(episode);
        if (epIdx >= 0) {
            boolean desc = a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false);
            int page = EpisodeSelection.pageFor(epIdx, line.episodes.size(), desc);
            prev.selection.select(line.name, page, line.episodes.size());
            prev.focus = "episode:" + line.name + ":" + epIdx;
            prev.episodeFocus = epIdx;
            prev.episodeFocusLine = line.name;
        }
    }

    static void prepareInPlaceSwitch(MainActivity a, Cms.Line line, Cms.Episode episode) {
        a.fullscreenPlaybackSession++;
        String incomingLeaseId =
                episode != null && episode.media != null
                        ? episode.media.optString("_cloudLeaseId", "")
                        : "";
        PersonalNetdiskBrowser.releaseActiveLeaseExcept(incomingLeaseId);
        PersonalNetdiskBrowser.adoptLeaseIfMatching(incomingLeaseId);
        SeekCommitGuard guard = SeekCommitGuard.forHost(a);
        guard.onSeekFailedOrCancelled();
        guard.buffering = false;
        finishSeek(a, false);
        savePlaybackHistory(a, true);
        stopWeb(a);
        stopMagnet(a);
        if (a.player != null) {
            try {
                a.player.release();
            } catch (Exception error) {
                AppLog.w("PlaybackController", "player.release failed", error);
            }
            a.player = null;
        }
        String incomingBlurayLeaseId =
                episode != null && episode.media != null
                        ? episode.media.optString("_blurayLeaseId", "")
                        : "";
        BlurayIsoProxy.releaseInactiveLeases(a, incomingBlurayLeaseId);
        a.prepared = false;
        a.playing = false;
        if (a.playerChrome != null) {
            a.playerChrome.switchEpisode(episode, line);
        }
    }

    private static final java.util.WeakHashMap<MainActivity, Boolean> PRE_FULLSCREEN_PORTRAIT =
            new java.util.WeakHashMap<>();

    private static boolean readPreFullscreenPortrait(MainActivity a) {
        if (a == null) return true;
        Boolean cached = PRE_FULLSCREEN_PORTRAIT.get(a);
        if (cached != null) return cached;
        try {
            return a.preFullscreenPortrait;
        } catch (NoSuchFieldError ignored) {
            return true;
        }
    }

    private static void writePreFullscreenPortrait(MainActivity a, boolean portrait) {
        if (a == null) return;
        PRE_FULLSCREEN_PORTRAIT.put(a, portrait);
        try {
            a.preFullscreenPortrait = portrait;
        } catch (NoSuchFieldError ignored) {
        }
    }

    private static void refreshWindowTrackerSafe(MainActivity a) {
        if (a == null) return;
        try {
            if (a.windowTracker != null) {
                a.ui.post(
                        () -> {
                            try {
                                if (a.windowTracker != null) a.windowTracker.refreshNow();
                            } catch (Throwable ignored) {
                            }
                        });
            }
        } catch (NoSuchFieldError ignored) {
        }
    }

    static void showEpisodeDetails(MainActivity a, Cms.Site site, Cms.Video video) {
        setShortDramaMode(a, false);
        releasePlayer(a);
        if (!a.isTvDevice()) {
            a.applyMobileSystemBars(false);
            a.setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_USER);
            if (shouldSwapToPortraitOnLeave(
                    readPreFullscreenPortrait(a),
                    a.usableWidth,
                    a.usableHeight,
                    resolveSmallestWidthDp(a))) {
                int tmp = a.usableWidth;
                a.usableWidth = a.usableHeight;
                a.usableHeight = tmp;
            }
        }
        if (a.current != null && a.current.player)
            a.current =
                    a.back.isEmpty()
                            ? new MainActivity.Screen(() -> a.detail(site, video))
                            : a.back.pop();
        if (a.current != null) {
            a.detail(site, video, video);
            a.restore(a.current);
        }
    }

    static boolean shouldSwapToPortraitOnLeave(
            boolean preFullscreenPortrait,
            int usableWidth,
            int usableHeight,
            float smallestWidthDp) {
        if (usableWidth <= usableHeight || usableHeight <= 0) return false;
        if (!preFullscreenPortrait) return false;
        return smallestWidthDp < 600f;
    }

    private static float resolveSmallestWidthDp(MainActivity a) {
        if (a == null) return 360f;
        try {
            if (a.windowTracker != null) {
                MobileWindowState.WindowSnapshot snap = a.windowTracker.currentSnapshot();
                if (snap != null && snap.widthPx > 0 && snap.heightPx > 0) {
                    return Math.min(snap.widthDp(), snap.heightDp());
                }
            }
            android.util.DisplayMetrics dm =
                    a.getResources() != null ? a.getResources().getDisplayMetrics() : null;
            float d = (dm != null && dm.density > 0f) ? dm.density : 1f;
            int w = a.windowWidth();
            int h = a.windowHeight();
            if (w > 0 && h > 0) {
                return Math.min(w, h) / d;
            }
        } catch (Throwable ignored) {
        }
        return 360f;
    }

    static void leavePlayback(MainActivity a) {
        a.playerLocked = false;
        setShortDramaMode(a, false);
        if (a.hideLockButton != null) {
            a.ui.removeCallbacks(a.hideLockButton);
            a.hideLockButton = null;
        }
        if (!a.isTvDevice()) {
            a.applyMobileSystemBars(false);
            a.setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_USER);
            if (shouldSwapToPortraitOnLeave(
                    readPreFullscreenPortrait(a),
                    a.usableWidth,
                    a.usableHeight,
                    resolveSmallestWidthDp(a))) {
                int tmp = a.usableWidth;
                a.usableWidth = a.usableHeight;
                a.usableHeight = tmp;
            }
            refreshWindowTrackerSafe(a);
        }
        if (!a.back.isEmpty()) {
            a.generation++;
            releasePlayer(a);
            a.current = a.back.pop();
            a.renderReturn(a.current);
            a.restore(a.current);
        } else a.onBackPressed();
    }

    static final class InlineReturn {
        final Cms.Site site;
        final Cms.Video video;
        final Cms.Episode resolved;

        InlineReturn(Cms.Site site, Cms.Video video, Cms.Episode resolved) {
            this.site = site;
            this.video = video;
            this.resolved = resolved;
        }
    }

    /**
     * One-shot live {@link MoviePlayer} transfer between {@link MobileInlinePlayer} and fullscreen
     * {@link #playerPage} so switching portrait inline ↔ landscape fullscreen rebinds the output
     * surface in place without releasing the decoder, re-resolving URLs, re-buffering, or stalling.
     */
    static final class LivePlayerHandoff {
        final MoviePlayer player;
        final Cms.Site site;
        final Cms.Video video;
        final Cms.Line line;
        final Cms.Episode rawEpisode;
        final Cms.Episode resolvedEpisode;
        final EnginePlan enginePlan;
        final boolean playing;
        final int videoWidth;
        final int videoHeight;
        final boolean hdrVideo;
        final boolean compatibleOutput;
        final String cloudLeaseId;
        final VideoOutput.RetainedSurface retainedSurface;

        LivePlayerHandoff(
                MoviePlayer player,
                Cms.Site site,
                Cms.Video video,
                Cms.Line line,
                Cms.Episode rawEpisode,
                Cms.Episode resolvedEpisode,
                EnginePlan enginePlan,
                boolean playing,
                int videoWidth,
                int videoHeight,
                boolean hdrVideo,
                boolean compatibleOutput,
                String cloudLeaseId) {
            this(
                    player,
                    site,
                    video,
                    line,
                    rawEpisode,
                    resolvedEpisode,
                    enginePlan,
                    playing,
                    videoWidth,
                    videoHeight,
                    hdrVideo,
                    compatibleOutput,
                    cloudLeaseId,
                    null);
        }

        LivePlayerHandoff(
                MoviePlayer player,
                Cms.Site site,
                Cms.Video video,
                Cms.Line line,
                Cms.Episode rawEpisode,
                Cms.Episode resolvedEpisode,
                EnginePlan enginePlan,
                boolean playing,
                int videoWidth,
                int videoHeight,
                boolean hdrVideo,
                boolean compatibleOutput,
                String cloudLeaseId,
                VideoOutput.RetainedSurface retainedSurface) {
            this.player = player;
            this.site = site;
            this.video = video;
            this.line = line;
            this.rawEpisode = rawEpisode;
            this.resolvedEpisode = resolvedEpisode;
            this.enginePlan = enginePlan;
            this.playing = playing;
            this.videoWidth = videoWidth;
            this.videoHeight = videoHeight;
            this.hdrVideo = hdrVideo;
            this.compatibleOutput = compatibleOutput;
            this.cloudLeaseId = cloudLeaseId == null ? "" : cloudLeaseId;
            this.retainedSurface = retainedSurface;
        }
    }

    /**
     * Pure-JVM output mode policy: {@link MpvPlayer} always renders sRGB via libplacebo on Android
     * ({@code outputsHdrSurface() == false}) and destroys/re-initializes its HEVC decoder (wiping
     * Dolby Vision RPU state) whenever {@code vo="null"} is triggered by a {@link
     * android.view.SurfaceView} swap. Hosting {@link MpvPlayer} on {@link android.view.TextureView}
     * allows zero-reinit {@link android.graphics.SurfaceTexture} handoff across inline/fullscreen
     * transitions while keeping {@link android.view.SurfaceView} HDR passthrough intact for Media3.
     */
    static boolean shouldUseCompatibleVideoOutput(
            int videoOutputPref, boolean softwareVideoActive, boolean mpvSelectedOrFallback) {
        return videoOutputPref == 1 || softwareVideoActive || mpvSelectedOrFallback;
    }

    static boolean canHandoffLivePlayer(MoviePlayer mp, boolean prepared) {
        if (mp == null || !prepared) return false;
        if (mp instanceof SystemPlayer && android.os.Build.VERSION.SDK_INT < 26) {
            return false;
        }
        return true;
    }

    static void detachAllPlayerListeners(MoviePlayer mp) {
        if (mp == null) return;
        try {
            mp.setOnPreparedListener(null);
            mp.setOnCompletionListener(null);
            mp.setOnVideoSizeChangedListener(null);
            mp.setOnErrorListener(null);
            mp.setOnHdrChangedListener(null);
            mp.setOnBufferingListener(null);
            mp.setOnTextTracksChangedListener(null);
            mp.setOnAudioTracksChangedListener(null);
            mp.setSubtitleListener(null);
            mp.setCuesListener(null);
            mp.setOnSeekPositionListener(null);
        } catch (Throwable ignored) {
        }
    }

    private static LivePlayerHandoff consumeMatchingLiveHandoff(
            MainActivity a, Cms.Site s, Cms.Video v, Cms.Episode ep) {
        if (a == null || a.pendingLiveHandoff == null) return null;
        LivePlayerHandoff candidate = a.pendingLiveHandoff;
        a.pendingLiveHandoff = null;
        boolean sameWork =
                candidate.player != null
                        && s != null
                        && v != null
                        && ep != null
                        && candidate.site != null
                        && candidate.video != null
                        && candidate.resolvedEpisode != null
                        && java.util.Objects.equals(candidate.site.key, s.key)
                        && java.util.Objects.equals(candidate.video.id, v.id)
                        && java.util.Objects.equals(candidate.resolvedEpisode.url, ep.url);
        if (sameWork) {
            return candidate;
        }
        try {
            if (candidate.player != null) candidate.player.release();
        } catch (Throwable ignored) {
        }
        if (candidate.retainedSurface != null) {
            candidate.retainedSurface.releaseIfUnconsumed();
        }
        return null;
    }

    static boolean returnToPortraitInline(MainActivity a) {
        InlineReturn session = a.fullscreenInlineReturn;
        Cms.Line line = a.activeLine;
        Cms.Episode episode = a.activeEpisode;
        if (a.isTvDevice()
                || a.isPortrait()
                || a.playerLocked
                || a.miniMode
                || a.current == null
                || !a.current.player
                || a.isLive()
                || a.isCast()
                || session == null
                || line == null
                || episode == null) return false;

        int position = a.player == null ? 0 : a.player.getCurrentPosition();
        int resume =
                resolveFallbackResumePosition(
                        position,
                        a.resumeAt,
                        a.playingBookmark == null ? 0 : a.playingBookmark.position);
        boolean paused = a.prepared && !a.playing;
        boolean resolvingNewEpisode = a.playbackLoading != null;
        JSONObject media = session.resolved.media;
        int epNumber = Math.max(1, line.episodes.indexOf(episode) + 1);
        a.inlineReturnLeaseId = resolvingNewEpisode ? "" : media.optString("_cloudLeaseId", "");
        MoviePlayer livePlayer = null;
        EnginePlan livePlan = null;
        VideoOutput.RetainedSurface retainedSurface = null;
        if (!resolvingNewEpisode && canHandoffLivePlayer(a.player, a.prepared)) {
            livePlayer = a.player;
            paused = !livePlayer.isPlaying() && (!a.playing);
            int eng =
                    livePlayer instanceof MpvPlayer
                            ? ENGINE_MPV
                            : (livePlayer instanceof SystemPlayer ? ENGINE_SYSTEM : ENGINE_MEDIA3);
            livePlan =
                    new EnginePlan(eng, false, 0, false, livePlayer.activeEngineShortLabel(), "");
            savePlaybackHistory(a, true);
            detachAllPlayerListeners(livePlayer);
            if (livePlayer instanceof MpvPlayer
                    && a.playbackControls != null
                    && a.playbackControls.surface != null) {
                retainedSurface = a.playbackControls.surface.detachTextureForHandoff();
            }
            if (retainedSurface == null) {
                try {
                    livePlayer.setSurface(null);
                } catch (Throwable ignored) {
                }
            }
            // Clear MainActivity ownership BEFORE releasePlayer so livePlayer stays running.
            a.player = null;
            a.prepared = false;
            a.playing = false;
        }
        boolean handedOff = false;
        try {
            a.cancelPageRequests();
            a.clearPlaybackLoading();
            a.changingMiniEpisode = false;
            setShortDramaMode(a, false);
            String returningBlurayLeaseId =
                    resolvingNewEpisode || media == null
                            ? ""
                            : media.optString("_blurayLeaseId", "");
            if (livePlayer != null) {
                releasePlayer(a, a.inlineReturnLeaseId, returningBlurayLeaseId);
            }
            a.applyMobileSystemBars(false);
            boolean restorePortraitPhone = resolveSmallestWidthDp(a) < 600f;
            a.setRequestedOrientation(
                    restorePortraitPhone
                            ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                            : android.content.pm.ActivityInfo.SCREEN_ORIENTATION_USER);
            if (restorePortraitPhone && a.usableWidth > a.usableHeight && a.usableHeight > 0) {
                int width = a.usableWidth;
                a.usableWidth = a.usableHeight;
                a.usableHeight = width;
            }
            MainActivity.Screen previous = a.back.peek();
            if (previous != null && previous.mobileDetail) {
                a.current = a.back.pop();
            } else {
                a.current =
                        new MainActivity.Screen(
                                () -> a.detail(session.site, session.video, session.video));
            }
            a.detail(session.site, session.video, session.video);
            a.restore(a.current);
            MobileInlinePlayer inline = MobileDetailScreen.obtainInlinePlayer(a);
            if (inline == null) return true;
            if (livePlayer != null) {
                inline.adoptLivePlayer(
                        livePlayer,
                        session.site,
                        session.video,
                        line,
                        episode,
                        session.resolved,
                        media.optInt("_tmdbId"),
                        media.optBoolean("_isTv", true),
                        media.optInt("_seasonNum", 1),
                        epNumber,
                        paused,
                        livePlan,
                        retainedSurface);
            } else {
                a.resumeAt = resume;
                inline.startEpisode(
                        session.site,
                        session.video,
                        line,
                        episode,
                        media.optInt("_tmdbId"),
                        media.optBoolean("_isTv", true),
                        media.optInt("_seasonNum", 1),
                        epNumber,
                        resolvingNewEpisode ? null : session.resolved,
                        paused);
            }
            refreshWindowTrackerSafe(a);
            handedOff = true;
            return true;
        } finally {
            if (!handedOff && livePlayer != null) {
                try {
                    livePlayer.release();
                } catch (Throwable ignored) {
                }
            }
            if (!handedOff && retainedSurface != null) {
                retainedSurface.releaseIfUnconsumed();
            }
            if (!handedOff && !a.inlineReturnLeaseId.isEmpty()) {
                PersonalNetdiskBrowser.releaseActiveLeaseExcept("");
            }
            a.inlineReturnLeaseId = "";
        }
    }

    static void minimizePlayback(MainActivity a) {
        if (a.playbackControls == null || a.miniMode) return;
        if (a.playerLocked) {
            setPlayerLocked(a, false);
        }
        a.miniMode = true;
        showControls(a, false);
        if (a.playerChrome != null) a.playerChrome.syncClockViews();
        a.playbackControls.subtitle.setVisibility(View.GONE);
        a.playbackControls.danmaku.setVisibility(View.GONE);
        a.miniDetails = new MiniDetails(a);
    }

    static void expandPlayback(MainActivity a) {
        if (!a.miniMode) return;
        a.miniMode = false;
        if (a.miniDetails != null) {
            a.miniDetails.remove();
            a.miniDetails = null;
        }
        UiCompat.setClipToOutline(a.playbackLayer, false);
        a.playbackLayer.setLayoutParams(new FrameLayout.LayoutParams(-1, -1));
        a.playbackControls.subtitle.setVisibility(View.VISIBLE);
        a.playbackControls.danmaku.setVisibility(View.VISIBLE);
        if (a.playerChrome != null) a.playerChrome.syncClockViews();
        a.playbackLayer.post(
                () -> {
                    if (a.playbackControls != null) {
                        a.playbackControls.resize(
                                a.playbackControls.videoWidth, a.playbackControls.videoHeight);
                        showControls(a, true);
                        a.playbackControls.timeline.requestFocus();
                    }
                });
    }

    static void playerPage(MainActivity a, Cms.Site s, Cms.Video v, Cms.Episode ep) {
        ep.url = LocalProxy.rewrite(ep.url);
        try {
            String dm = ep.media.optString("danmaku");
            if (dm != null && !dm.isEmpty()) {
                ep.media.put("danmaku", LocalProxy.rewrite(dm));
            } else {
                String recentDm = CspEngine.consumeRecentPluginDanmaku(25000L);
                if (!recentDm.isEmpty()) {
                    ep.media.put("danmaku", LocalProxy.rewrite(recentDm));
                }
            }
            JSONArray subtitles = ep.media.optJSONArray("subtitles");
            if (subtitles != null)
                for (int i = 0; i < subtitles.length(); i++) {
                    JSONObject sub = subtitles.optJSONObject(i);
                    if (sub != null) sub.put("url", LocalProxy.rewrite(sub.optString("url")));
                }
        } catch (Exception ignored) {
        }
        final boolean keepLocked =
                !a.isTvDevice()
                        && a.current != null
                        && a.current.player
                        && !a.miniMode
                        && a.playerLocked;
        JSONObject embySession = ep.media.optJSONObject("embySession");
        MobileEmbyLibrary.Reporter retained = a.embyReporter;
        if (retained != null && retained.matches(embySession)) a.embyReporter = null;
        else retained = null;
        String incomingLeaseId = ep.media != null ? ep.media.optString("_cloudLeaseId", "") : "";
        final LivePlayerHandoff liveHandoff = consumeMatchingLiveHandoff(a, s, v, ep);
        if (incomingLeaseId.isEmpty() && liveHandoff != null) {
            incomingLeaseId = liveHandoff.cloudLeaseId;
        }
        String incomingBlurayLeaseId =
                ep.media != null ? ep.media.optString("_blurayLeaseId", "") : "";
        if (incomingBlurayLeaseId.isEmpty()
                && liveHandoff != null
                && liveHandoff.resolvedEpisode != null
                && liveHandoff.resolvedEpisode.media != null) {
            incomingBlurayLeaseId =
                    liveHandoff.resolvedEpisode.media.optString("_blurayLeaseId", "");
        }
        releasePlayer(a, incomingLeaseId, incomingBlurayLeaseId);
        PersonalNetdiskBrowser.adoptLeaseIfMatching(incomingLeaseId);
        a.fullscreenInlineReturn = new InlineReturn(s, v, ep);
        try {
            android.app.ActivityManager am =
                    (android.app.ActivityManager)
                            a.getSystemService(android.content.Context.ACTIVITY_SERVICE);
            if (am != null
                    && ((android.os.Build.VERSION.SDK_INT >= 19 && am.isLowRamDevice())
                            || am.getMemoryClass() <= 128)) {
                a.images.evictAll();
                ImmersivePoster.trimMemory(
                        android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW);
            }
        } catch (Throwable ignored) {
        }
        a.embyReporter = retained;
        a.playingBookmark = null;
        if (s != null
                && s.api != null
                && s.api.startsWith(MobileEmbyLibrary.PREFIX)
                && embySession != null) {
            try {
                if (a.embyReporter == null)
                    a.embyReporter = MobileEmbyAccounts.open(a, s.api).track(embySession);
            } catch (Exception ignored) {
                // Check-in setup must not prevent an already resolved video from playing.
            }
        }
        String bookmarkId =
                v != null && v.id != null && !v.id.trim().isEmpty()
                        ? v.id.trim()
                        : (a.activeEpisode != null
                                        && a.activeEpisode.url != null
                                        && !a.activeEpisode.url.trim().isEmpty()
                                ? a.activeEpisode.url.trim()
                                : (v != null && v.title != null ? v.title.trim() : ""));
        if (v != null && !bookmarkId.isEmpty() && (v.id == null || v.id.trim().isEmpty())) {
            v.id = bookmarkId;
        }
        if (!a.privateMode
                && s.key != null
                && !s.key.equals("live")
                && !bookmarkId.isEmpty()
                && a.activeLine != null
                && a.activeEpisode != null) {
            WatchHistory.Entry saved = lookupSavedBookmark(a, s, v, a.activeLine, a.activeEpisode);
            int initialResume =
                    a.resumeAt > 0
                            ? a.resumeAt
                            : (a.resumeAt < 0 ? 0 : (saved != null ? saved.resume() : 0));
            long nowMs = System.currentTimeMillis();
            a.playingBookmark =
                    WatchHistory.buildPlaybackEntry(
                            s.key,
                            bookmarkId,
                            v.title,
                            v.poster,
                            a.activeLine.rawName(),
                            a.activeLine.lineId(),
                            NetdiskStore.detectLineDriveKey(a.activeLine),
                            a.activeEpisode.name,
                            a.activeEpisode.url,
                            a.activeLine.episodes.indexOf(a.activeEpisode),
                            initialResume,
                            saved != null ? saved.duration : 0,
                            nowMs,
                            saved);
            a.lastBookmarkSave = nowMs;
            final WatchHistory.Entry snapshot = cloneBookmark(a.playingBookmark);
            if (a.prefs != null && snapshot != null) {
                WatchHistory.enqueueUpsert(a.historyPersistence(), snapshot);
            }
            CloudSyncDialog.scheduleAutoPush(a, false);
        }
        a.generation++;
        AiSubtitleTranslator.cancelActiveTranslation();
        final int ticket = a.generation;
        final int sessionId = ++a.fullscreenPlaybackSession;
        a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        if (!a.isTvDevice()) {
            if (a.current == null || !a.current.player) {
                writePreFullscreenPortrait(a, a.isPortrait());
            }
            a.applyMobileSystemBars(true);
            if (!keepLocked) {
                a.setRequestedOrientation(
                        isShortDramaMode(a)
                                ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                                : android.content.pm.ActivityInfo
                                        .SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
            } else if (android.os.Build.VERSION.SDK_INT >= 18) {
                a.setRequestedOrientation(
                        android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LOCKED);
            }
        }
        a.root = new FrameLayout(a);
        // Disable Android API 26+ defaultFocusHighlight and attach an explicit state_focused
        // pure-black background so a.root.requestFocus() when hiding TV controls never paints a
        // full-screen translucent gray highlight over letterbox bars or the video SurfaceView.
        UiCompat.setBackground(a.root, UiCompat.createFocusSafeColorBackground(Color.BLACK));
        UiCompat.setDefaultFocusHighlightEnabled(a.root, false);
        a.root.setFocusable(true);
        a.root.setFocusableInTouchMode(true);
        a.root.setTag("player-surface");
        a.scroll = null;
        boolean softwareVideoActive =
                a.prefs.getInt(Prefs.DECODER_MODE, 0) == 2
                        || (ep.media.optBoolean("_softwareFallback")
                                && ep.media.optInt("_fallbackMode", 2) == 2);
        int initialEngPref = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
        boolean proactiveDoviMpv =
                (initialEngPref == ENGINE_MEDIA3 || initialEngPref == ENGINE_MPV)
                        && !deviceSupportsNativeDolbyVision(a)
                        && isLikelyDolbyVisionMedia(
                                ep.url,
                                ep.name,
                                a.activeLine != null ? a.activeLine.name : "",
                                v != null ? v.title : "",
                                v != null ? v.remarks : "");
        boolean mpvPlanned =
                MpvPlayer.isAvailable()
                        && (initialEngPref == ENGINE_MPV
                                || ep.media.optBoolean(MEDIA_KEY_TRY_MPV_FALLBACK)
                                || ep.media.optBoolean(MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI)
                                || ep.media.optBoolean(MEDIA_KEY_PROACTIVE_DOVI_MPV)
                                || proactiveDoviMpv);
        VideoOutput.RetainedSurface adoptedSurface =
                liveHandoff != null ? liveHandoff.retainedSurface : null;
        boolean useCompatibleOutput =
                liveHandoff != null
                        ? (liveHandoff.compatibleOutput
                                || (adoptedSurface != null && adoptedSurface.isReadyForAdoption()))
                        : shouldUseCompatibleVideoOutput(
                                a.prefs.getInt(Prefs.VIDEO_OUTPUT, 0),
                                softwareVideoActive,
                                mpvPlanned);
        VideoOutput surface = new VideoOutput(a, useCompatibleOutput, adoptedSurface);
        VideoOutput.setWindowHdrMode(a, false);
        a.playbackLayer = new FrameLayout(a);
        UiCompat.setDefaultFocusHighlightEnabled(a.playbackLayer, false);
        a.playbackLayer.setTag("playback-layer");
        a.root.addView(a.playbackLayer, new FrameLayout.LayoutParams(-1, -1));
        a.playbackLayer.addView(surface, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        a.playerChrome = new PlayerChrome(a, v, ep, "live".equals(s.key));
        final int[] lastCutoutTopPx = new int[1];
        if (!a.isTvDevice()) {
            final PlayerChrome chrome = a.playerChrome;
            a.root.setOnApplyWindowInsetsListener(
                    (view, insets) -> {
                        int left = insets.getSystemWindowInsetLeft();
                        int top = insets.getSystemWindowInsetTop();
                        int right = insets.getSystemWindowInsetRight();
                        int bottom = insets.getSystemWindowInsetBottom();
                        int cutoutTop = 0;
                        if (android.os.Build.VERSION.SDK_INT >= 30) {
                            android.graphics.Insets safe =
                                    insets.getInsets(
                                            android.view.WindowInsets.Type.systemBars()
                                                    | android.view.WindowInsets.Type.displayCutout()
                                                    | android.view.WindowInsets.Type
                                                            .systemGestures());
                            left = safe.left;
                            top = safe.top;
                            right = safe.right;
                            cutoutTop =
                                    insets.getInsets(android.view.WindowInsets.Type.displayCutout())
                                            .top;
                            android.graphics.Insets navigation =
                                    insets.getInsetsIgnoringVisibility(
                                            android.view.WindowInsets.Type.navigationBars());
                            left = Math.max(left, navigation.left);
                            right = Math.max(right, navigation.right);
                            bottom = Math.max(safe.bottom, navigation.bottom);
                        } else if (android.os.Build.VERSION.SDK_INT >= 28
                                && insets.getDisplayCutout() != null) {
                            android.view.DisplayCutout cutout = insets.getDisplayCutout();
                            left = Math.max(left, cutout.getSafeInsetLeft());
                            top = Math.max(top, cutout.getSafeInsetTop());
                            cutoutTop = cutout.getSafeInsetTop();
                            right = Math.max(right, cutout.getSafeInsetRight());
                            bottom = Math.max(bottom, cutout.getSafeInsetBottom());
                        }
                        lastCutoutTopPx[0] = cutoutTop;
                        chrome.safeInsets(left, top, right, bottom);
                        if (a.playbackControls != null && a.playbackControls.danmaku != null) {
                            a.playbackControls.danmaku.setPadding(
                                    0,
                                    computeDanmakuTopInsetPx(
                                            view.getWidth(), view.getHeight(), cutoutTop),
                                    0,
                                    0);
                        }
                        return insets;
                    });
            a.root.requestApplyInsets();
        }
        a.playbackControls =
                new PlaybackControls(
                        a, a.playerChrome.dock, a.playerChrome.progress, surface, s, v, ep);
        TouchPlayerGesture.attach(a, surface);
        if (!a.isTvDevice()) {
            if (a.mobilePlayerOverlay != null) {
                a.mobilePlayerOverlay.detach();
            }
            a.mobilePlayerOverlay = new MobilePlayerOverlay(a, s, v, ep);
            if (a.foldableTabletop != null) {
                a.foldableTabletop.detach();
            }
            a.foldableTabletop = new FoldableTabletopController(a, s, v, ep, a.playbackControls);
        }
        final PlaybackControls controls = a.playbackControls;
        a.root.addOnLayoutChangeListener(
                (view, l, t, r, b, ol, ot, or, ob) -> {
                    int w = r - l, h = b - t;
                    if (w > 0 && h > 0) {
                        if (!a.isTvDevice()
                                && a.playbackControls != null
                                && a.playbackControls.danmaku != null) {
                            a.playbackControls.danmaku.setPadding(
                                    0, computeDanmakuTopInsetPx(w, h, lastCutoutTopPx[0]), 0, 0);
                        }
                        if (w != a.usableWidth || h != a.usableHeight) {
                            a.usableWidth = w;
                            a.usableHeight = h;
                            view.requestApplyInsets();
                            view.post(
                                    () -> {
                                        if (ticket != a.generation || a.isFinishing()) return;
                                        if (a.playerChrome != null) a.playerChrome.relayout();
                                        if (a.playbackControls != null) {
                                            a.playbackControls.resize(
                                                    a.playbackControls.videoWidth,
                                                    a.playbackControls.videoHeight);
                                        }
                                    });
                        }
                    }
                });
        a.setContentView(a.root);
        if (!a.isTvDevice()) a.root.requestApplyInsets();
        if (liveHandoff != null && liveHandoff.player != null) {
            adoptLiveHandoffInFullscreen(
                    a, s, v, ep, surface, controls, liveHandoff, ticket, sessionId);
        } else {
            attachFullscreenSurfaceAndInit(a, s, v, ep, surface, controls, ticket, sessionId);
        }
        if (keepLocked) {
            a.playerLocked = true;
            a.controlsVisible = false;
            if (a.playbackControls != null) a.playbackControls.visible(false);
            if (a.playerOverlay != null) {
                a.playerOverlay.animate().cancel();
                a.playerOverlay.setAlpha(0f);
                a.playerOverlay.setVisibility(View.GONE);
            }
            if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
            setUnlockButtonVisible(a, false, false);
            a.root.requestFocus();
        } else {
            a.playbackControls.timeline.requestFocus();
            if ("live".equals(s.key)) showControls(a, false);
        }
    }

    /**
     * Swaps ONLY the fullscreen {@link MoviePlayer} engine and its index-0 {@link VideoOutput}
     * surface in place while keeping {@code a.root}, {@link PlayerChrome} (including the drama
     * title), {@link PlaybackControls}, danmaku, and overlays steadily mounted so switching player
     * kernels never flashes or rebuilds the HUD title.
     */
    static boolean swapFullscreenPlayerInPlace(
            final MainActivity a,
            final Cms.Site s,
            final Cms.Video v,
            final Cms.Episode ep,
            int resumePosMs,
            boolean clearManualSwitchFlags) {
        if (a == null
                || a.isFinishing()
                || a.current == null
                || !a.current.player
                || a.miniMode
                || a.isCast()
                || a.playbackLayer == null
                || a.playerChrome == null
                || a.playbackControls == null
                || s == null
                || v == null
                || ep == null
                || ep.url == null
                || ep.url.trim().isEmpty()) {
            return false;
        }
        if (ep.media == null) {
            ep.media = new JSONObject();
        }
        if (clearManualSwitchFlags) {
            clearAllManualSwitchFlags(ep.media);
            if (a.activeEpisode != null && a.activeEpisode.media != null) {
                clearAllManualSwitchFlags(a.activeEpisode.media);
            }
        }
        boolean wasPlaying = a.prepared ? a.playing : true;
        SeekCommitGuard guard = SeekCommitGuard.forHost(a);
        guard.onSeekFailedOrCancelled();
        guard.buffering = false;
        guard.pendingStartPaused = !wasPlaying;
        finishSeek(a, false);
        savePlaybackHistory(a, true);

        final int ticket = a.generation;
        final int sessionId = ++a.fullscreenPlaybackSession;

        if (a.player != null) {
            MoviePlayer outgoing = a.player;
            a.player = null;
            detachAllPlayerListeners(outgoing);
            try {
                outgoing.setSurface(null);
            } catch (Throwable ignored) {
            }
            try {
                outgoing.release();
            } catch (Exception error) {
                AppLog.w("PlaybackController", "in-place player.release failed", error);
            }
        }
        a.prepared = false;
        a.playing = false;
        a.resumeAt = Math.max(0, resumePosMs);
        VideoOutput.setWindowHdrMode(a, false);
        a.playerChrome.setHdrSurfaceActive(false);

        boolean softwareVideoActive =
                a.prefs.getInt(Prefs.DECODER_MODE, 0) == 2
                        || (ep.media.optBoolean("_softwareFallback")
                                && ep.media.optInt("_fallbackMode", 2) == 2);
        boolean mpvPlanned =
                MpvPlayer.isAvailable()
                        && (a.prefs.getInt(Prefs.PLAYER_ENGINE, 0) == ENGINE_MPV
                                || ep.media.optBoolean(MEDIA_KEY_TRY_MPV_FALLBACK)
                                || ep.media.optBoolean(MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI)
                                || ep.media.optBoolean(MEDIA_KEY_PROACTIVE_DOVI_MPV));
        boolean useCompatibleOutput =
                shouldUseCompatibleVideoOutput(
                        a.prefs.getInt(Prefs.VIDEO_OUTPUT, 0), softwareVideoActive, mpvPlanned);

        final PlaybackControls controls = a.playbackControls;
        VideoOutput oldSurface = controls.surface;
        if (oldSurface != null && oldSurface.getParent() == a.playbackLayer) {
            a.playbackLayer.removeView(oldSurface);
        }
        VideoOutput freshSurface = new VideoOutput(a, useCompatibleOutput);
        a.playbackLayer.addView(
                freshSurface, 0, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        controls.replaceSurface(freshSurface);
        TouchPlayerGesture.attach(a, freshSurface);
        controls.updateLabels();
        if (a.playStatus != null) {
            a.playStatus.setText("正在切换播放器内核…");
        }
        attachFullscreenSurfaceAndInit(a, s, v, ep, freshSurface, controls, ticket, sessionId);
        return true;
    }

    private static void adoptLiveHandoffInFullscreen(
            final MainActivity a,
            final Cms.Site s,
            final Cms.Video v,
            final Cms.Episode ep,
            final VideoOutput surface,
            final PlaybackControls controls,
            final LivePlayerHandoff handoff,
            final int ticket,
            final int sessionId) {
        final MoviePlayer ready = handoff.player;
        a.player = ready;
        a.prepared = true;
        a.playing = handoff.playing;
        controls.updateLabels();
        String playUrl = ep != null && ep.url != null ? ep.url : "";
        bindFullscreenRuntimeListeners(
                a, s, v, ep, surface, controls, ready, playUrl, ticket, sessionId);

        surface.listen(
                new VideoOutput.Listener() {
                    public void available(Surface value) {
                        if (!isFullscreenSessionActive(a, ticket, sessionId) || a.player != ready)
                            return;
                        ready.setSurface(value);
                        if (surface.getWidth() > 0 && surface.getHeight() > 0) {
                            ready.setSurfaceSize(surface.getWidth(), surface.getHeight());
                        }
                    }

                    public void resized(int width, int height) {
                        if (isFullscreenSessionActive(a, ticket, sessionId) && a.player == ready) {
                            ready.setSurfaceSize(width, height);
                        }
                    }

                    public void destroyed() {
                        if (isFullscreenSessionActive(a, ticket, sessionId) && a.player == ready) {
                            ready.setSurface(null);
                        }
                    }
                });

        boolean hdr = handoff.hdrVideo || ready.isHdrVideo();
        boolean hdrSurface = hdr && surface.usesSurfaceView() && ready.outputsHdrSurface();
        surface.setHdrContent(hdr);
        VideoOutput.setWindowHdrMode(a, hdrSurface);
        if (a.playerChrome != null) {
            a.playerChrome.setHdrSurfaceActive(hdrSurface);
            a.playerChrome.setLoading(false);
        }
        SeekCommitGuard guard = SeekCommitGuard.forHost(a);
        guard.pendingStartPaused = false;
        guard.buffering = false;
        guard.reset(Math.max(0, ready.getCurrentPosition()));

        boolean shouldPlay = a.foreground && handoff.playing;
        a.playing = shouldPlay;
        if (shouldPlay && !ready.isPlaying()) {
            try {
                ready.start();
            } catch (Exception ignored) {
            }
        } else if (!shouldPlay && ready.isPlaying()) {
            try {
                ready.pause();
            } catch (Exception ignored) {
            }
        }
        controls.prepared(true);
        int vw = handoff.videoWidth > 0 ? handoff.videoWidth : ready.getVideoWidth();
        int vh = handoff.videoHeight > 0 ? handoff.videoHeight : ready.getVideoHeight();
        if (vw > 0 && vh > 0) {
            controls.resize(vw, vh);
        }
        savePlaybackHistoryOnPrepared(a);
        if (a.playStatus != null) {
            a.playStatus.setText(
                    shouldPlay
                            ? (a.isTvDevice()
                                    ? "正在播放 · 确认暂停 · 上下键显示工具条"
                                    : "正在播放 · 双击暂停 · 左右滑快进 · 上下滑调亮度音量")
                            : (a.isTvDevice() ? "已暂停 · 按确认继续" : "已暂停 · 双击继续"));
        }
        clock(a, ticket, sessionId);
        if (a.foreground) {
            if (a.playerLocked) {
                showControls(a, false);
            } else {
                scheduleHide(a);
            }
        }
    }

    private static void attachFullscreenSurfaceAndInit(
            final MainActivity a,
            final Cms.Site s,
            final Cms.Video v,
            final Cms.Episode ep,
            final VideoOutput surface,
            final PlaybackControls controls,
            final int ticket,
            final int sessionId) {
        final boolean useSystemBackend =
                ep.media.optBoolean("_systemFallback")
                        || a.prefs.getInt(Prefs.PLAYER_ENGINE, 0) == 1;
        final Surface[] activeSurface = new Surface[1];
        final boolean[] initDispatched = new boolean[1];
        final Runnable launchPlayerInit =
                () -> {
                    if (initDispatched[0] || !isFullscreenSessionActive(a, ticket, sessionId))
                        return;
                    initDispatched[0] = true;
                    PLAYER_INIT.execute(
                            () -> {
                                try {
                                    final Map<String, String> mediaHeaders =
                                            Cms.inheritedHeaders(s.api, ep.url, s.headers);
                                    Cms.mergeHeaders(mediaHeaders, ep.headers);
                                    int engPref = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
                                    final String playUrl = preparePlayUrl(a, s, ep, mediaHeaders);
                                    annotateLocalHlsMpvCompatibility(playUrl, ep.media);
                                    annotateDolbyVisionPreflight(
                                            playUrl,
                                            ep.name,
                                            a.activeLine != null ? a.activeLine.name : "",
                                            v != null ? v.title : "",
                                            v != null ? v.remarks : "",
                                            ep.media,
                                            deviceSupportsNativeDolbyVision(a));
                                    final EnginePlan plan =
                                            planEngine(engPref, ep.media, MpvPlayer.isAvailable());
                                    try {
                                        if (ep.name != null
                                                && !ep.name.isEmpty()
                                                && ep.media
                                                        .optString("_episodeName", "")
                                                        .isEmpty()) {
                                            ep.media.put("_episodeName", ep.name);
                                        }
                                        if (a.activeLine != null
                                                && a.activeLine.name != null
                                                && !a.activeLine.name.isEmpty()
                                                && ep.media.optString("_lineName", "").isEmpty()) {
                                            ep.media.put("_lineName", a.activeLine.name);
                                        }
                                    } catch (Exception ignored) {
                                    }
                                    commitPreparedLaunchOnMain(
                                            a.ui::post,
                                            () -> isFullscreenSessionActive(a, ticket, sessionId),
                                            () -> {
                                                if (useSystemBackend
                                                        && (activeSurface[0] == null
                                                                || !activeSurface[0].isValid())) {
                                                    initDispatched[0] = false;
                                                    return null;
                                                }
                                                MoviePlayer[] created = new MoviePlayer[1];
                                                EnginePlan actualPlan =
                                                        createPlayerWithPlan(a, ep, plan, created);
                                                final MoviePlayer ready = created[0];
                                                try {
                                                    if (engPref == ENGINE_MPV
                                                            && actualPlan.engine == ENGINE_MEDIA3) {
                                                        ep.media.put(
                                                                MEDIA_KEY_SINGLE_PLAY_FALLBACK_FROM_MPV,
                                                                true);
                                                    } else {
                                                        ep.media.remove(
                                                                MEDIA_KEY_SINGLE_PLAY_FALLBACK_FROM_MPV);
                                                    }
                                                } catch (Exception ignored) {
                                                }
                                                try {
                                                    if (!actualPlan.fallbackReason.isEmpty()) {
                                                        AppLog.i(
                                                                "PlaybackController",
                                                                "Engine fallback ("
                                                                        + actualPlan.engineLabel
                                                                        + "): "
                                                                        + actualPlan
                                                                                .fallbackReason);
                                                        if (a.isTvDevice())
                                                            a.toast(actualPlan.fallbackReason);
                                                    }
                                                    ready.configureDefaultAudio();
                                                    ready.setDataSource(
                                                            a, Uri.parse(playUrl), mediaHeaders);
                                                    ready.setOptions(ep.media);
                                                } catch (Throwable setupErr) {
                                                    try {
                                                        ready.release();
                                                    } catch (Exception ignored) {
                                                    }
                                                    throw setupErr;
                                                }
                                                a.player = ready;
                                                controls.updateLabels();
                                                if (activeSurface[0] != null
                                                        && activeSurface[0].isValid()) {
                                                    ready.setSurface(activeSurface[0]);
                                                    if (surface.getWidth() > 0
                                                            && surface.getHeight() > 0) {
                                                        ready.setSurfaceSize(
                                                                surface.getWidth(),
                                                                surface.getHeight());
                                                    }
                                                }
                                                bindFullscreenRuntimeListeners(
                                                        a, s, v, ep, surface, controls, ready,
                                                        playUrl, ticket, sessionId);
                                                a.playStatus.setText("正在加载播放…");
                                                ready.prepareAsync();
                                                if ("live".equals(s.key)) {
                                                    JSONArray liveQs =
                                                            ep.media.optJSONArray("qualities");
                                                    int curQIdx = ep.media.optInt("_qualityIdx", 0);
                                                    if (liveQs != null
                                                            && curQIdx + 1 < liveQs.length()) {
                                                        a.ui.postDelayed(
                                                                () -> {
                                                                    if (isFullscreenSessionActive(
                                                                                    a, ticket,
                                                                                    sessionId)
                                                                            && !a.prepared) {
                                                                        tryAdvanceQualityOrLiveStream(
                                                                                a, ticket,
                                                                                sessionId, s, v,
                                                                                ep);
                                                                    }
                                                                },
                                                                7500L);
                                                    }
                                                } else {
                                                    String fsDrive =
                                                            a.activeLine != null
                                                                    ? NetdiskStore
                                                                            .detectDriveKeyFromLineName(
                                                                                    a.activeLine
                                                                                            .rawName())
                                                                    : "";
                                                    boolean fsIso =
                                                            BlurayIsoProxy.isIsoTarget(ep.url, ep)
                                                                    || playUrl.contains("/bluray/");
                                                    long prepareTimeoutMs =
                                                            resolveVodPrepareTimeoutMs(
                                                                    fsDrive,
                                                                    "baidu".equals(fsDrive),
                                                                    fsIso);
                                                    if (prepareTimeoutMs > 0L) {
                                                        a.ui.postDelayed(
                                                                () -> {
                                                                    if (!isFullscreenSessionActive(
                                                                                    a, ticket,
                                                                                    sessionId)
                                                                            || a.prepared
                                                                            || a.player != ready) {
                                                                        return;
                                                                    }
                                                                    if (tryAdvanceQualityOrLiveStream(
                                                                            a, ticket, sessionId, s,
                                                                            v, ep)) {
                                                                        return;
                                                                    }
                                                                    try {
                                                                        ready.release();
                                                                    } catch (Exception ignored) {
                                                                    }
                                                                    if (a.player == ready) {
                                                                        a.player = null;
                                                                    }
                                                                    BlurayIsoProxy
                                                                            .releaseInactiveLeases(
                                                                                    a);
                                                                    if (a.playerChrome != null) {
                                                                        a.playerChrome.setLoading(
                                                                                false);
                                                                    }
                                                                    a.playStatus.setText(
                                                                            "线路加载超时，请点击重试或切换线路");
                                                                    showControls(a, true);
                                                                },
                                                                prepareTimeoutMs);
                                                    }
                                                }
                                                return ready;
                                            },
                                            ex -> {
                                                AppLog.w(
                                                        "PlaybackController",
                                                        "player init failed",
                                                        ex);
                                                if (a.playerChrome != null) {
                                                    a.playerChrome.setLoading(false);
                                                }
                                                a.playStatus.setText(a.message(ex));
                                                showControls(a, true);
                                            });
                                } catch (Exception ex) {
                                    AppLog.w("PlaybackController", "player prepare failed", ex);
                                    a.ui.post(
                                            () -> {
                                                if (isFullscreenSessionActive(
                                                        a, ticket, sessionId)) {
                                                    if (a.playerChrome != null)
                                                        a.playerChrome.setLoading(false);
                                                    a.playStatus.setText(a.message(ex));
                                                    showControls(a, true);
                                                }
                                            });
                                }
                            });
                };
        surface.listen(
                new VideoOutput.Listener() {
                    public void available(Surface value) {
                        activeSurface[0] = value;
                        if (!isFullscreenSessionActive(a, ticket, sessionId)) return;
                        if (a.player != null) {
                            a.player.setSurface(value);
                            if (surface.getWidth() > 0 && surface.getHeight() > 0) {
                                a.player.setSurfaceSize(surface.getWidth(), surface.getHeight());
                            }
                            return;
                        }
                        launchPlayerInit.run();
                    }

                    public void resized(int width, int height) {
                        if (isFullscreenSessionActive(a, ticket, sessionId) && a.player != null) {
                            a.player.setSurfaceSize(width, height);
                        }
                    }

                    public void destroyed() {
                        activeSurface[0] = null;
                        if (isFullscreenSessionActive(a, ticket, sessionId) && a.player != null) {
                            a.player.setSurface(null);
                        }
                    }
                });
        if (!useSystemBackend) {
            launchPlayerInit.run();
        }
    }

    private static void bindFullscreenRuntimeListeners(
            final MainActivity a,
            final Cms.Site s,
            final Cms.Video v,
            final Cms.Episode ep,
            final VideoOutput surface,
            final PlaybackControls controls,
            final MoviePlayer ready,
            final String playUrl,
            final int ticket,
            final int sessionId) {
        ready.bindSubtitles(
                controls.subtitle,
                text -> {
                    if (ticket == a.generation) {
                        controls.lastSubtitle = String.valueOf(text);
                    }
                });
        ready.setOnTextTracksChangedListener(
                () -> {
                    if (ticket == a.generation
                            && a.player == ready
                            && a.playbackControls == controls) {
                        controls.onPlayerTextTracksChanged();
                    }
                });
        ready.setOnAudioTracksChangedListener(
                () -> {
                    if (ticket == a.generation
                            && a.player == ready
                            && a.playbackControls == controls) {
                        controls.onPlayerAudioTracksChanged();
                    }
                });
        ready.setOnHdrChangedListener(
                hdr -> {
                    if (ticket != a.generation || a.player != ready || a.isFinishing()) return;
                    boolean hdrSurface =
                            hdr && surface.usesSurfaceView() && ready.outputsHdrSurface();
                    surface.setHdrContent(hdr);
                    VideoOutput.setWindowHdrMode(a, hdrSurface);
                    if (a.playerChrome != null) {
                        a.playerChrome.setHdrSurfaceActive(hdrSurface);
                    }
                });
        ready.setOnBufferingListener(
                buf -> {
                    if (isFullscreenSessionActive(a, ticket, sessionId) && a.player == ready) {
                        SeekCommitGuard.forHost(a).buffering = buf;
                    }
                });
        ready.setOnPreparedListener(
                mp -> {
                    if (!isFullscreenSessionActive(a, ticket, sessionId) || a.player != ready)
                        return;
                    a.prepared = true;
                    a.historyFallbackInFlight = false;
                    a.historyFallbackBookmark = null;
                    if (a.migratingHistoryOldKey != null) {
                        String oldKey = a.migratingHistoryOldKey;
                        a.migratingHistoryOldKey = null;
                        if (a.playingBookmark == null || !oldKey.equals(a.playingBookmark.key())) {
                            CloudSyncDialog.removeHistoryWithTombstone(a, oldKey, null);
                        }
                    }
                    boolean hdr = mp.isHdrVideo();
                    boolean hdrSurface = hdr && surface.usesSurfaceView() && mp.outputsHdrSurface();
                    surface.setHdrContent(hdr);
                    VideoOutput.setWindowHdrMode(a, hdrSurface);
                    if (a.playerChrome != null) {
                        a.playerChrome.setHdrSurfaceActive(hdrSurface);
                        a.playerChrome.setLoading(false);
                    }
                    SeekCommitGuard guard = SeekCommitGuard.forHost(a);
                    boolean startPaused = guard.pendingStartPaused;
                    guard.pendingStartPaused = false;
                    boolean shouldPlay = a.foreground && !startPaused;
                    a.playing = shouldPlay;
                    guard.buffering = false;
                    guard.reset(Math.max(0, mp.getCurrentPosition()));
                    if (shouldPlay) mp.start();
                    else mp.pause();
                    controls.prepared();
                    if (!"live".equals(s.key)
                            && a.foreground
                            && !ep.media.optBoolean("_dvColorWarned")) {
                        String dvEpName =
                                ep.media.optString("_episodeName", ep.name != null ? ep.name : "");
                        String dvLineName =
                                ep.media.optString(
                                        "_lineName",
                                        a.activeLine != null && a.activeLine.name != null
                                                ? a.activeLine.name
                                                : "");
                        if (MoviePlayer.looksLikeTranscodedDolbyVisionColorRisk(
                                dvEpName, dvLineName, mp.activeVideoMimeType())) {
                            try {
                                ep.media.put("_dvColorWarned", true);
                            } catch (Exception ignored) {
                            }
                            a.toast("纯杜比视界片源经转码易偏色，建议选 HDR10 / SDR / DV+HDR 片源");
                        }
                    }
                    savePlaybackHistoryOnPrepared(a);
                    a.playStatus.setText(
                            a.foreground
                                    ? ("live".equals(s.key)
                                            ? (a.isTvDevice()
                                                    ? "正在直播 · 上下换台 · 菜单键工具条"
                                                    : "正在直播 · 单击显示选台工具栏")
                                            : (a.isTvDevice()
                                                    ? "正在播放 · 确认暂停 · 上下键显示工具条"
                                                    : "正在播放 · 双击暂停 · 左右滑快进 · 上下滑调亮度音量"))
                                    : (a.isTvDevice() ? "已暂停 · 按确认继续" : "已暂停 · 双击继续"));
                    clock(a, ticket, sessionId);
                    if (a.changingMiniEpisode) {
                        a.changingMiniEpisode = false;
                        minimizePlayback(a);
                    } else if (a.foreground) {
                        if (a.playerLocked) {
                            showControls(a, false);
                        } else if ("live".equals(s.key)) {
                            showControls(a, false);
                            a.toast(
                                    "频道 "
                                            + (a.liveSession == null
                                                    ? ""
                                                    : (a.liveSession.index + 1) + " · ")
                                            + v.title);
                        } else scheduleHide(a);
                    }
                });
        ready.setOnVideoSizeChangedListener(
                (mp, w, h) -> {
                    if (ticket == a.generation && a.player == ready) {
                        if (w > 0 && h > 0 && mp.isHdrVideo()) {
                            boolean hdrSurface =
                                    surface.usesSurfaceView() && mp.outputsHdrSurface();
                            surface.setHdrContent(true);
                            VideoOutput.setWindowHdrMode(a, hdrSurface);
                            if (a.playerChrome != null) {
                                a.playerChrome.setHdrSurfaceActive(hdrSurface);
                            }
                        }
                        controls.resize(w, h);
                        if ("live".equals(s.key) && w > 0 && h > 0 && a.prefs != null) {
                            String updated =
                                    LiveQualityPolicy.recordStreamSuccess(
                                            a.prefs.getString(Prefs.LIVE_STREAM_METRICS, ""),
                                            ep.url,
                                            w,
                                            h,
                                            (int) mp.getFirstFrameMs(),
                                            System.currentTimeMillis());
                            a.prefs.edit().putString(Prefs.LIVE_STREAM_METRICS, updated).apply();
                        }
                    }
                });
        ready.setOnCompletionListener(
                mp -> {
                    if (ticket != a.generation
                            || sessionId != a.fullscreenPlaybackSession
                            || a.player != ready) return;
                    if (a.markerHost != null) a.markerHost.abort();
                    int curPos = ready.getCurrentPosition();
                    int curDur = ready.getDuration();
                    if (curDur <= 0
                            && a.playingBookmark != null
                            && a.playingBookmark.duration > 0) {
                        curDur = a.playingBookmark.duration;
                    }
                    int eofRetries =
                            Math.max(
                                    ep.media.optInt("_eofReconnectCount", 0),
                                    a.activeEpisode != null && a.activeEpisode.media != null
                                            ? a.activeEpisode.media.optInt("_eofReconnectCount", 0)
                                            : 0);
                    if (MoviePlayer.isPrematureProgressiveEnd("live".equals(s.key), curPos, curDur)
                            && !MobileDownloads.DOWNLOAD_SITE_KEY.equals(s.key)
                            && eofRetries < 3
                            && a.activeLine != null
                            && a.activeEpisode != null) {
                        try {
                            ep.media.put("_eofReconnectCount", eofRetries + 1);
                            if (a.activeEpisode.media != null) {
                                a.activeEpisode.media.put("_eofReconnectCount", eofRetries + 1);
                            }
                        } catch (Exception ignored) {
                        }
                        a.resumeAt = curPos;
                        if (a.isTvDevice()) a.toast("网络波动，正在断点续连…");
                        a.playStatus.setText("网络中断，正在断点续连…");
                        final Cms.Line retryLine = a.activeLine;
                        final Cms.Episode retryEp = a.activeEpisode;
                        a.ui.postDelayed(
                                () -> {
                                    if (isFullscreenRetrySessionActive(
                                            a, ticket, sessionId, retryLine, retryEp)) {
                                        resolvePlayer(a, s, v, retryLine, retryEp);
                                    }
                                },
                                450L);
                        return;
                    }
                    if (a.playingBookmark != null) {
                        if (curDur > 0) {
                            a.playingBookmark.duration = curDur;
                            a.playingBookmark.position =
                                    Math.max(a.playingBookmark.position, curDur);
                        } else if (a.playingBookmark.position <= 0) {
                            a.playingBookmark.position = 1000;
                        }
                    }
                    savePlaybackHistory(a, true);
                    a.playing = false;
                    stopEmbySession(a);
                    a.playStatus.setText("播放结束");
                    controls.completed();
                });
        ready.setOnErrorListener(
                (mp, what, extra) -> {
                    if (ticket != a.generation
                            || sessionId != a.fullscreenPlaybackSession
                            || a.player != ready) return true;
                    if (a.markerHost != null) a.markerHost.abort();
                    int currentPos = mp.getCurrentPosition();
                    AppLog.w(
                            "PlaybackController",
                            "playerPage error what="
                                    + what
                                    + " extra="
                                    + extra
                                    + " engine="
                                    + mp.getClass().getSimpleName(),
                            null);
                    if (!"live".equals(s.key)
                            && !MobileDownloads.DOWNLOAD_SITE_KEY.equals(s.key)
                            && what >= 2000
                            && what < 3000
                            && (currentPos > 0
                                    || (a.activeLine != null
                                            && !NetdiskStore.detectDriveKeyFromLineName(
                                                            a.activeLine.rawName())
                                                    .isEmpty()))
                            && a.activeLine != null
                            && a.activeEpisode != null) {
                        int ioRetries =
                                Math.max(
                                        ep.media.optInt("_ioReconnectCount", 0),
                                        a.activeEpisode.media != null
                                                ? a.activeEpisode.media.optInt(
                                                        "_ioReconnectCount", 0)
                                                : 0);
                        if (ioRetries < 2) {
                            try {
                                ep.media.put("_ioReconnectCount", ioRetries + 1);
                                if (a.activeEpisode.media != null) {
                                    a.activeEpisode.media.put("_ioReconnectCount", ioRetries + 1);
                                }
                            } catch (Exception ignored) {
                            }
                            a.resumeAt = currentPos;
                            if (a.isTvDevice()) a.toast("连接波动，正在刷新播放链接并续播…");
                            a.playStatus.setText("连接波动，正在刷新播放链接…");
                            final Cms.Line retryLine = a.activeLine;
                            final Cms.Episode retryEp = a.activeEpisode;
                            a.ui.postDelayed(
                                    () -> {
                                        if (isFullscreenRetrySessionActive(
                                                a, ticket, sessionId, retryLine, retryEp)) {
                                            resolvePlayer(a, s, v, retryLine, retryEp);
                                        }
                                    },
                                    500L);
                            return true;
                        }
                    }
                    boolean autoSwitchKernel = shouldAutoSwitchKernel(a);
                    if (autoSwitchKernel
                            && !"live".equals(s.key)
                            && wasLoopbackCacheOrHlsUrl(playUrl)
                            && ep.media != null
                            && !ep.media.optBoolean(MEDIA_KEY_DIRECT_URL_FALLBACK)
                            && a.activeLine != null
                            && a.activeEpisode != null) {
                        try {
                            ep.media.put(MEDIA_KEY_DIRECT_URL_FALLBACK, true);
                            clearTransientFallbackFlags(ep.media);
                        } catch (Exception ignored) {
                        }
                        a.resumeAt =
                                resolveFallbackResumePosition(
                                        currentPos,
                                        a.playingBookmark != null ? a.playingBookmark.position : 0,
                                        a.resumeAt);
                        if (a.isTvDevice()) a.toast("本地代理异常，已切换直连播放");
                        a.playStatus.setText("本地代理异常，正在切换直连播放…");
                        final Cms.Line retryLine = a.activeLine;
                        final Cms.Episode retryEp = a.activeEpisode;
                        final int retryPos = a.resumeAt;
                        a.ui.post(
                                () -> {
                                    if (isFullscreenRetrySessionActive(
                                            a, ticket, sessionId, retryLine, retryEp)) {
                                        if (!swapFullscreenPlayerInPlace(
                                                a, s, v, ep, retryPos, false)) {
                                            playerPage(a, s, v, ep);
                                        }
                                    }
                                });
                        return true;
                    }
                    int bookmarkPos = a.playingBookmark != null ? a.playingBookmark.position : 0;
                    FullscreenFallbackAction kernelAction =
                            decideFullscreenKernelFallback(
                                    mp instanceof MpvPlayer,
                                    what,
                                    a.prefs.getInt(Prefs.DECODER_MODE, 0),
                                    a.prefs.getInt(Prefs.PLAYER_ENGINE, 0),
                                    ep.media,
                                    mp.isUnsupportedDolbyVisionProfile5(),
                                    mp.softFallbackMode(),
                                    currentPos,
                                    bookmarkPos,
                                    a.resumeAt,
                                    autoSwitchKernel,
                                    MpvPlayer.isAvailable());
                    if (kernelAction.action != FullscreenFallbackAction.ACTION_NONE) {
                        a.resumeAt = kernelAction.resumeAtMs;
                        a.playStatus.setText(kernelAction.statusText);
                        final Cms.Line retryLine = a.activeLine;
                        final Cms.Episode retryEp = a.activeEpisode;
                        final int retryPos = kernelAction.resumeAtMs;
                        Runnable runFallback =
                                () -> {
                                    if (isFullscreenRetrySessionActive(
                                            a, ticket, sessionId, retryLine, retryEp)) {
                                        if (!swapFullscreenPlayerInPlace(
                                                a, s, v, ep, retryPos, false)) {
                                            playerPage(a, s, v, ep);
                                        }
                                    }
                                };
                        if (kernelAction.delayMs > 0L) {
                            a.ui.postDelayed(runFallback, kernelAction.delayMs);
                        } else {
                            a.ui.post(runFallback);
                        }
                        return true;
                    }
                    if (tryAdvanceQualityOrLiveStream(a, ticket, sessionId, s, v, ep)) {
                        return true;
                    }
                    if (v != null
                            && v.lines != null
                            && v.lines.size() > 1
                            && a.activeLine != null) {
                        int curLineIdx = v.lines.indexOf(a.activeLine);
                        int hopCount = ep.media.optInt("_lineHopCount", 0);
                        if (curLineIdx >= 0 && hopCount < Math.min(3, v.lines.size() - 1)) {
                            Cms.Line nextLine = v.lines.get((curLineIdx + 1) % v.lines.size());
                            Cms.Episode nextEp =
                                    findMatchingEpisode(
                                            nextLine,
                                            a.activeLine,
                                            a.activeEpisode != null ? a.activeEpisode : ep);
                            if (nextEp != null && nextLine != a.activeLine) {
                                try {
                                    nextEp.media.put("_lineHopCount", hopCount + 1);
                                } catch (Exception ignored) {
                                }
                                a.resumeAt = mp.getCurrentPosition();
                                a.playStatus.setText("当前线路异常，正在切换至 " + nextLine.name + "…");
                                final Cms.Line origLine = a.activeLine;
                                final Cms.Episode origEp = a.activeEpisode;
                                a.ui.post(
                                        () -> {
                                            if (isFullscreenRetrySessionActive(
                                                    a, ticket, sessionId, origLine, origEp)) {
                                                rememberEpisodeOnBackStack(a, nextLine, nextEp);
                                                resolvePlayer(a, s, v, nextLine, nextEp);
                                            }
                                        });
                                return true;
                            }
                        }
                    }
                    if (tryHistoryCrossSourceFailover(
                            a, s, Math.max(0, mp.getCurrentPosition()), "原片源播放失败")) {
                        return true;
                    }
                    stopEmbySession(a);
                    a.prepared = false;
                    a.playing = false;
                    if (a.playerChrome != null) a.playerChrome.setLoading(false);
                    a.playStatus.setText(
                            mp.getFailureMessage(what)
                                    + (autoSwitchKernel ? "" : "（自动切核已关闭）")
                                    + "（"
                                    + what
                                    + "）");
                    showControls(a, true);
                    return true;
                });
    }

    static boolean isPlayerLocked(MainActivity a) {
        return a != null && !a.isTvDevice() && a.playerLocked;
    }

    static void setPlayerLocked(MainActivity a, boolean locked) {
        if (a == null || a.isTvDevice() || a.playerLocked == locked) return;
        if (locked) {
            finishSeek(a, false);
            if (a.touchPlayerGesture != null) {
                a.touchPlayerGesture.cancelActiveGesture();
            }
            if (a.playbackControls != null) {
                a.playbackControls.sliderSeeking = false;
                a.playbackControls.touchSeeking = false;
                if (a.playbackControls.activeDialog != null) {
                    a.playbackControls.activeDialog.dismiss();
                    a.playbackControls.activeDialog = null;
                    a.playbackControls.dialogOpen = false;
                }
            }
            showControls(a, false);
            a.playerLocked = true;
            if (android.os.Build.VERSION.SDK_INT >= 18) {
                a.setRequestedOrientation(
                        android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LOCKED);
            }
            setUnlockButtonVisible(a, true, true);
            if (a.touchPlayerGesture != null) {
                a.touchPlayerGesture.showBriefNotice("已锁定播放界面 · 防误触开启");
            }
        } else {
            a.playerLocked = false;
            a.setRequestedOrientation(
                    a.isPortrait()
                            ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                            : android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
            setUnlockButtonVisible(a, false, false);
            showControls(a, true);
            if (a.touchPlayerGesture != null) {
                a.touchPlayerGesture.showBriefNotice("已解锁播放界面");
            }
        }
    }

    static void setUnlockButtonVisible(MainActivity a, boolean visible, boolean autoHide) {
        if (a == null) return;
        if (a.hideLockButton != null) {
            a.ui.removeCallbacks(a.hideLockButton);
        }
        if (a.playerChrome != null && a.playerChrome.unlockPill != null) {
            View pill = a.playerChrome.unlockPill;
            boolean show = visible && a.playerLocked;
            a.playerChrome.unlockPillShown = show;
            if (!a.isTvDevice() && UiCompat.isAttached(pill)) {
                MobileMotion.crossfadeVisibility(
                        pill,
                        show,
                        0f,
                        0.94f,
                        show ? MotionTokens.DURATION_STANDARD_MS : MotionTokens.DURATION_FAST_MS,
                        true);
            } else {
                pill.animate().cancel();
                pill.setAlpha(1f);
                pill.setScaleX(1f);
                pill.setScaleY(1f);
                pill.setVisibility(show ? View.VISIBLE : View.GONE);
            }
        }
        if (visible && autoHide && a.playerLocked) {
            a.hideLockButton =
                    () -> {
                        if (a.playerLocked) {
                            setUnlockButtonVisible(a, false, false);
                        }
                    };
            a.ui.postDelayed(a.hideLockButton, 3500L);
        }
    }

    static void toggleUnlockButton(MainActivity a) {
        if (a == null || !a.playerLocked) return;
        boolean currentlyVisible =
                a.playerChrome != null
                        && a.playerChrome.unlockPill != null
                        && (!a.isTvDevice()
                                ? a.playerChrome.unlockPillShown
                                : a.playerChrome.unlockPill.getVisibility() == View.VISIBLE);
        setUnlockButtonVisible(a, !currentlyVisible, !currentlyVisible);
    }

    static void revealLockedHint(MainActivity a) {
        if (a == null || !a.playerLocked) return;
        setUnlockButtonVisible(a, true, true);
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.showBriefNotice("屏幕已锁定 · 点击解锁恢复操作");
        }
    }

    static void showControls(MainActivity a, boolean visible) {
        showControls(a, visible, false);
    }

    static void showControls(MainActivity a, boolean visible, boolean progressOnly) {
        if (!visible) finishSeek(a, false);
        if (visible && a.playerChrome != null) a.playerChrome.cancelEpisodeHoldSwitch();
        if (a.miniMode && visible) return;
        if (a.playerLocked && visible) {
            setUnlockButtonVisible(a, true, true);
            return;
        }
        if (a.foldableTabletop != null && a.foldableTabletop.isTabletopActive()) {
            a.controlsVisible = false;
            if (a.playerOverlay != null) {
                a.playerOverlay.animate().cancel();
                a.playerOverlay.setAlpha(0f);
                a.playerOverlay.setVisibility(View.GONE);
            }
            if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
            return;
        }
        boolean changed = a.controlsVisible != visible;
        a.controlsVisible = visible;
        if (visible && a.playClock != null && a.player != null && a.prepared) {
            try {
                int rawPos = a.player.getCurrentPosition();
                int displayPos =
                        a.playbackControls != null
                                ? a.playbackControls.displayPosition(rawPos)
                                : rawPos;
                int dur = a.player.getDuration();
                if (dur <= 0 && a.playingBookmark != null && a.playingBookmark.duration > 0) {
                    dur = a.playingBookmark.duration;
                }
                String clockText =
                        formatTime(displayPos)
                                + " / "
                                + (dur > 0 ? formatTime(dur) : (a.isLive() ? "直播" : "--:--"));
                if (!clockText.contentEquals(a.playClock.getText())) {
                    a.playClock.setText(clockText);
                }
            } catch (Exception ignored) {
            }
        }
        boolean wasProgressOnly = a.playerChrome != null && a.playerChrome.progressOnlyMode;
        if (a.playerChrome != null) {
            if (visible || a.isTvDevice()) {
                a.playerChrome.setProgressOnlyMode(visible && progressOnly);
            }
        }
        if (a.playbackControls != null) a.playbackControls.visible(visible);
        if (a.playerChrome != null) a.playerChrome.update();
        if (a.playerOverlay != null) {
            if (!a.isTvDevice() && a.playerChrome != null) {
                a.playerChrome.animateMobileControlsVisibility(
                        visible, visible && progressOnly, changed, wasProgressOnly);
                if (!visible && a.root != null) {
                    a.root.requestFocus();
                }
            } else {
                a.playerOverlay.animate().cancel();
                if (visible) {
                    a.playerOverlay.setAlpha(1f);
                    a.playerOverlay.setTranslationY(0f);
                    a.playerOverlay.setVisibility(View.VISIBLE);
                } else {
                    a.playerOverlay.setAlpha(0f);
                    a.playerOverlay.setVisibility(View.GONE);
                    if (a.root != null) {
                        a.root.requestFocus();
                    }
                }
            }
        }
        if (visible) {
            if (changed && a.playbackControls != null && a.isTvDevice()) {
                a.playbackControls.timeline.requestFocus();
            }
            scheduleHide(a);
        } else if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
    }

    static void scheduleHide(MainActivity a) {
        if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
        a.hideControls =
                () -> {
                    if (a.prepared
                            && a.playing
                            && (a.playbackControls == null || !a.playbackControls.dialogOpen))
                        showControls(a, false);
                };
        a.ui.postDelayed(a.hideControls, 5000);
    }

    static void clock(MainActivity a, int ticket) {
        clock(a, ticket, a != null ? a.fullscreenPlaybackSession : 0);
    }

    static void clock(MainActivity a, int ticket, int sessionId) {
        if (ticket != a.generation
                || sessionId != a.fullscreenPlaybackSession
                || a.player == null
                || !a.prepared) return;
        updateInMemoryBookmark(a);
        savePlaybackHistory(a, false);
        try {
            if (a.embyReporter != null)
                a.embyReporter.update(a.player.getCurrentPosition(), !a.player.isPlaying());
            if (a.seekGesture.active) previewSeek(a);
            else if (a.playbackControls == null || !a.playbackControls.isUserSeeking()) {
                int rawPos = a.player.getCurrentPosition();
                int displayPos =
                        a.playbackControls != null
                                ? a.playbackControls.displayPosition(rawPos)
                                : rawPos;
                int dur = a.player.getDuration();
                if (dur <= 0 && a.playingBookmark != null && a.playingBookmark.duration > 0) {
                    dur = a.playingBookmark.duration;
                }
                if (a.playerChrome != null) {
                    a.playerChrome.updatePlaybackHud(displayPos, dur, a.isLive());
                }
                if (a.controlsVisible && a.playClock != null) {
                    String clockText =
                            formatTime(displayPos)
                                    + " / "
                                    + (dur > 0 ? formatTime(dur) : (a.isLive() ? "直播" : "--:--"));
                    if (!clockText.contentEquals(a.playClock.getText())) {
                        a.playClock.setText(clockText);
                    }
                }
                if (a.playbackControls != null) a.playbackControls.tick();
            }
            if (a.playerChrome != null) a.playerChrome.update();
            if (a.foldableTabletop != null) a.foldableTabletop.onPlaybackTick();
        } catch (Exception ignored) {
        }
        a.ui.postDelayed(() -> clock(a, ticket, sessionId), 1000);
    }

    static void togglePlayback(MainActivity a) {
        if (a.player == null || !a.prepared) return;
        if (a.embyReporter == null
                && a.playbackControls != null
                && a.playbackControls.site != null
                && a.playbackControls.site.api != null
                && a.playbackControls.site.api.startsWith(MobileEmbyLibrary.PREFIX)) {
            a.resumeAt = -1;
            resolvePlayer(
                    a,
                    a.playbackControls.site,
                    a.playbackControls.video,
                    a.activeLine,
                    a.activeEpisode);
            return;
        }
        try {
            if (a.player.isPlaying()) {
                a.player.pause();
                a.playing = false;
                savePlaybackHistory(a, true);
                a.playStatus.setText(a.isTvDevice() ? "已暂停 · 按确认继续" : "已暂停 · 双击继续");
            } else {
                if (a.player.getDuration() > 0
                        && a.player.getCurrentPosition() >= a.player.getDuration() - 300)
                    a.player.seekTo(0);
                a.player.start();
                a.playing = true;
                a.playStatus.setText(
                        a.isTvDevice()
                                ? "正在播放 · 确认暂停 · 上下键显示工具条"
                                : "正在播放 · 双击暂停 · 左右滑快进 · 上下滑调亮度音量");
            }
            if (a.playerChrome != null) a.playerChrome.update();
            if (a.foldableTabletop != null) a.foldableTabletop.syncDynamicStates();
            if (a.embyReporter != null)
                a.embyReporter.update(a.player.getCurrentPosition(), !a.playing);
        } catch (Exception error) {
            AppLog.w("PlaybackController", "togglePlayback failed", error);
        }
    }

    static void beginSeek(MainActivity a, int direction) {
        if (a.player == null || !a.prepared || a.player.getDuration() <= 0) return;
        int position = a.seekGesture.active ? a.seekGesture.target : a.player.getCurrentPosition();
        if (!a.seekGesture.active) a.seekStatus = a.playStatus.getText().toString();
        a.seekGesture.begin(
                direction, position, a.player.getDuration(), SystemClock.uptimeMillis());
        showControls(a, true, a.isTvDevice());
        if (a.playbackControls != null && a.isTvDevice()) {
            a.playbackControls.timeline.requestFocus();
        }
        previewSeek(a);
        a.ui.removeCallbacks(a.seekPulse);
        a.ui.postDelayed(a.seekPulse, 100);
    }

    static void previewSeek(MainActivity a) {
        if (!a.seekGesture.active || a.playbackControls == null) return;
        a.playbackControls.timeline.setProgress(a.seekGesture.target);
        a.playClock.setText(
                formatTime(a.seekGesture.target) + " / " + formatTime(a.seekGesture.duration));
        long now = SystemClock.uptimeMillis();
        int seekSpeed = a.seekGesture.speed(now);
        boolean accel = a.seekGesture.accelerated(now);
        String msg =
                (a.seekGesture.direction > 0 ? "快进" : "快退")
                        + (seekSpeed > 0
                                ? (accel ? " · 加速 " : " · ") + seekSpeed + " 秒/秒"
                                : " · 15 秒")
                        + " · 松开跳转";
        if (a.playStatus != null) a.playStatus.setText(msg);
        if (a.playerChrome != null && a.playerChrome.seekHint != null) {
            a.playerChrome.seekHint.setText(msg);
        }
    }

    static void finishSeek(MainActivity a, boolean commit) {
        if (!a.seekGesture.active) return;
        a.seekGesture.advance(SystemClock.uptimeMillis());
        int target = a.seekGesture.target;
        a.seekGesture.cancel();
        a.ui.removeCallbacks(a.seekPulse);
        if (commit && a.player != null && a.prepared) {
            SeekCommitGuard.forHost(a).beginSeek(target);
            a.player.seekTo(target);
            if (a.playbackControls != null) {
                a.playbackControls.recordUserSeek(target);
            }
            // Do NOT persist unconfirmed target to WatchHistory before playback reaches & advances
            // at the destination; SeekCommitGuard commits it once confirmed.
        }
        if (a.playStatus != null) a.playStatus.setText(a.seekStatus);
        if (a.playerChrome != null && a.playerChrome.seekHint != null) {
            a.playerChrome.seekHint.setText("");
        }
        if (a.player != null && a.prepared && a.playbackControls != null) {
            int position = commit ? target : a.player.getCurrentPosition();
            int dur = a.player.getDuration();
            a.playbackControls.timeline.setProgress(position);
            a.playClock.setText(formatTime(position) + " / " + formatTime(dur));
            if (a.playerChrome != null) {
                a.playerChrome.updatePlaybackHud(
                        a.playbackControls.displayPosition(position), dur, a.isLive());
            }
        }
        if (commit) scheduleHide(a);
    }

    static boolean tryAdvanceQualityOrLiveStream(
            MainActivity a, int ticket, Cms.Site s, Cms.Video v, Cms.Episode ep) {
        return tryAdvanceQualityOrLiveStream(
                a, ticket, a != null ? a.fullscreenPlaybackSession : 0, s, v, ep);
    }

    static boolean tryAdvanceQualityOrLiveStream(
            MainActivity a, int ticket, int sessionId, Cms.Site s, Cms.Video v, Cms.Episode ep) {
        if ("live".equals(s.key) && a.prefs != null && ep.url != null && !ep.url.isEmpty()) {
            String failedMetrics =
                    LiveQualityPolicy.recordStreamFailure(
                            a.prefs.getString(Prefs.LIVE_STREAM_METRICS, ""),
                            ep.url,
                            System.currentTimeMillis());
            a.prefs.edit().putString(Prefs.LIVE_STREAM_METRICS, failedMetrics).apply();
        }
        JSONArray qualities = ep.media.optJSONArray("qualities");
        int qIdx = ep.media.optInt("_qualityIdx", 0);
        if (qualities == null || qIdx + 1 >= qualities.length()) return false;
        JSONObject nextQ = qualities.optJSONObject(qIdx + 1);
        String nextUrl = nextQ != null ? nextQ.optString("url", "") : "";
        if (nextUrl.isEmpty()) return false;
        try {
            ep.media.put("_qualityIdx", qIdx + 1);
            ep.media.remove("_softwareFallback");
            ep.media.remove("_systemFallback");
            ep.media.remove("_mpvFallback");
        } catch (Exception ignored) {
        }
        applyCandidateHeaders(s, ep, nextQ);
        final Cms.Line retryLine = a.activeLine;
        final Cms.Episode retryEp = a.activeEpisode;
        if (LiveQualityPolicy.isEmbyLiveUrl(nextUrl)) {
            a.ui.post(
                    () -> {
                        if (isFullscreenRetrySessionActive(
                                a, ticket, sessionId, retryLine, retryEp)) {
                            LiveController.playEmbyLiveAsync(a, s, v, ep, nextUrl);
                        }
                    });
            return true;
        }
        ep.url = LocalProxy.rewrite(nextUrl);
        String qName = nextQ.optString("name", "备用线路");
        if (a.playStatus != null) {
            a.playStatus.setText("正在切换至 " + qName + "…");
        }
        if (a.playerChrome != null) {
            a.playerChrome.setLoadingStatus("正在切换至 " + qName + "…", null);
        }
        a.ui.post(
                () -> {
                    if (isFullscreenRetrySessionActive(a, ticket, sessionId, retryLine, retryEp)) {
                        playerPage(a, s, v, ep);
                    }
                });
        return true;
    }

    static void applyCandidateHeaders(Cms.Site s, Cms.Episode ep, JSONObject qObj) {
        if (ep == null || qObj == null) return;
        ep.headers.clear();
        if (s != null && !"live".equals(s.key)) {
            ep.headers.putAll(s.headers);
        }
        JSONObject hs = qObj.optJSONObject("headers");
        if (hs != null) {
            java.util.Iterator<String> keys = hs.keys();
            while (keys.hasNext()) {
                String k = keys.next();
                String val = hs.optString(k, "");
                if (!val.isEmpty()) ep.headers.put(k, val);
            }
        }
        if (s != null && "live".equals(s.key)) {
            s.headers.clear();
            s.headers.putAll(ep.headers);
            if (!LiveQualityPolicy.isEmbyLiveUrl(qObj.optString("url", ""))) {
                ep.media.remove("embySession");
                s.api = qObj.optString("url", "");
            }
        }
        String mime = qObj.optString("mimeType", "").trim();
        JSONObject drm = qObj.optJSONObject("drm");
        try {
            if (!mime.isEmpty()) ep.media.put("mimeType", mime);
            else ep.media.remove("mimeType");
            if (drm != null) ep.media.put("drm", new JSONObject(drm.toString()));
            else ep.media.remove("drm");
        } catch (Exception ignored) {
        }
    }

    static void savePlaybackHistoryOnPrepared(MainActivity a) {
        if (a.privateMode) return;
        if (a.player == null || !a.prepared || a.playingBookmark == null) return;
        updateInMemoryBookmark(a);
        a.lastBookmarkSave = a.playingBookmark.updated;
        final WatchHistory.Entry snapshot = cloneBookmark(a.playingBookmark);
        if (a.prefs != null && snapshot != null) {
            WatchHistory.enqueueUpsert(a.historyPersistence(), snapshot);
        }
        CloudSyncDialog.scheduleAutoPush(a, false);
    }

    static void savePlaybackHistory(MainActivity a, boolean force) {
        if (a.privateMode) return;
        if (a.player == null || !a.prepared || a.playingBookmark == null) return;
        updateInMemoryBookmark(a);
        if (a.playingBookmark.position < 1000 && a.playingBookmark.position == 0) return;
        long now = System.currentTimeMillis();
        if (!force && now - a.lastBookmarkSave < DISK_SAVE_INTERVAL_MS) return;
        a.lastBookmarkSave = now;
        final WatchHistory.Entry snapshot = cloneBookmark(a.playingBookmark);
        if (a.prefs != null && snapshot != null) {
            WatchHistory.enqueueUpsert(a.historyPersistence(), snapshot);
        }
        CloudSyncDialog.scheduleAutoPush(a, force);
    }

    static void stopEmbySession(MainActivity a) {
        if (a.embyReporter == null) return;
        int position = 0;
        try {
            if (a.player != null && a.prepared) position = a.player.getCurrentPosition();
        } catch (Exception ignored) {
        }
        a.embyReporter.stop(position);
        a.embyReporter = null;
    }

    static final int ENGINE_MEDIA3 = 0;
    static final int ENGINE_SYSTEM = 1;
    static final int ENGINE_IJK = 2;
    static final int ENGINE_MPV = 3;
    static final String MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS = "_mpvIncompatibleLocalHls";
    static final String MEDIA_KEY_SINGLE_PLAY_FALLBACK_FROM_MPV = "_singlePlayFallbackFromMpv";
    static final String MEDIA_KEY_DIRECT_URL_FALLBACK = "_directUrlFallback";
    static final String MEDIA_KEY_TRY_MPV_FALLBACK = "_tryMpvFallback";
    static final String MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI = "_mpvSoftwareDovi";
    static final String MEDIA_KEY_PROACTIVE_DOVI_MPV = "_proactiveDoviMpv";
    private static final java.util.regex.Pattern DOLBY_VISION_TOKEN_PATTERN =
            java.util.regex.Pattern.compile(
                    "(?:杜比视界|Dolby[\\s._\\-]*Vision|\\bDoVi\\b|\\bdvhe\\b|\\bdvh1\\b|"
                            + "(?:^|[\\s._\\-\\[\\(【（])DV(?=$|[\\s._\\-\\]\\)】）]))",
                    java.util.regex.Pattern.CASE_INSENSITIVE);
    private static final int LOCAL_HLS_INSPECT_MAX_CHILDREN = 32;

    /**
     * Proactive pre-open Dolby Vision metadata matcher (Android Mobile parity with iOS {@code
     * IosMpvProfile.isLikelyDolbyVisionMedia}). Routes Dolby Vision sources directly to {@link
     * MpvPlayer} ({@code hwdec=no + vo=gpu-next}) before opening on devices lacking native DV
     * hardware decoding, eliminating Media3 false starts and mid-stream decoder restarts.
     */
    static boolean isLikelyDolbyVisionMedia(
            String url,
            String episodeName,
            String lineName,
            String videoTitle,
            String videoRemarks) {
        StringBuilder combined = new StringBuilder();
        if (episodeName != null && !episodeName.isEmpty()) combined.append(episodeName).append(' ');
        if (lineName != null && !lineName.isEmpty()) combined.append(lineName).append(' ');
        if (videoTitle != null && !videoTitle.isEmpty()) combined.append(videoTitle).append(' ');
        if (videoRemarks != null && !videoRemarks.isEmpty()) {
            combined.append(videoRemarks).append(' ');
        }
        if (url != null && !url.isEmpty()) combined.append(url);
        return combined.length() > 0 && DOLBY_VISION_TOKEN_PATTERN.matcher(combined).find();
    }

    static boolean deviceSupportsNativeDolbyVision(android.content.Context context) {
        if (context == null) return false;
        return DecoderRenderersFactory.hasDisplayDolbyVisionSupport(context)
                && DecoderRenderersFactory.hasNativeDolbyVisionDecoder();
    }

    static boolean annotateDolbyVisionPreflight(
            String playUrl,
            String episodeName,
            String lineName,
            String videoTitle,
            String videoRemarks,
            JSONObject media,
            boolean nativeDolbyVisionSupported) {
        boolean proactive =
                !nativeDolbyVisionSupported
                        && isLikelyDolbyVisionMedia(
                                playUrl, episodeName, lineName, videoTitle, videoRemarks);
        if (media != null) {
            try {
                if (proactive) {
                    media.put(MEDIA_KEY_PROACTIVE_DOVI_MPV, true);
                    media.put(MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI, true);
                } else {
                    media.remove(MEDIA_KEY_PROACTIVE_DOVI_MPV);
                }
            } catch (Exception ignored) {
            }
        }
        return proactive;
    }

    /** Deterministic engine selection plan shared by both fullscreen and mobile inline players. */
    static final class EnginePlan {
        final int engine;
        final boolean softwareFallback;
        final int fallbackMode;
        final boolean preferIjk;
        final String engineLabel;
        final String fallbackReason;

        EnginePlan(
                int engine,
                boolean softwareFallback,
                int fallbackMode,
                boolean preferIjk,
                String engineLabel,
                String fallbackReason) {
            this.engine = engine;
            this.softwareFallback = softwareFallback;
            this.fallbackMode = fallbackMode;
            this.preferIjk = preferIjk;
            this.engineLabel = engineLabel;
            this.fallbackReason = fallbackReason == null ? "" : fallbackReason;
        }
    }

    private static final class LocalHlsScanResult {
        boolean isM3u;
        boolean incompatibleFmp4;
        final java.util.List<String> childPlaylists = new java.util.ArrayList<>();
    }

    /**
     * Inspects a local offline HLS playlist (strictly local files, zero network I/O) by streaming
     * line by line without prefix byte truncation, short-circuiting immediately once an
     * MPV-incompatible fMP4 multi-{@code #EXT-X-MAP} or fMP4 {@code #EXT-X-DISCONTINUITY} layout is
     * encountered. Shipped {@code libmpv} ({@code libavformat/mov.c}) skips subsequent {@code moov}
     * atoms with {@code "Found duplicated MOOV Atom. Skipped it"} and fails on zero-reset fMP4
     * discontinuity timestamps, causing video freeze and audio drop after the boundary. Ordinary
     * MP4, MPEG-TS HLS, and single-MAP fMP4 HLS without discontinuities return {@code false} and
     * stay on MPV.
     */
    static boolean annotateLocalHlsMpvCompatibility(String playUrl, JSONObject media) {
        boolean incompatible = requiresMedia3ForMpvIncompatibleLocalHls(playUrl);
        if (media != null) {
            try {
                if (incompatible) {
                    media.put(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS, true);
                } else {
                    media.remove(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS);
                }
            } catch (Exception ignored) {
            }
        }
        return incompatible;
    }

    static boolean requiresMedia3ForMpvIncompatibleLocalHls(String playUrl) {
        java.io.File rootFile = resolveLocalM3u8File(playUrl);
        if (rootFile == null || !rootFile.isFile()) return false;
        LocalHlsScanResult rootScan = scanLocalHlsFile(rootFile, true);
        if (rootScan == null || !rootScan.isM3u) return false;
        if (rootScan.incompatibleFmp4) return true;
        if (rootScan.childPlaylists.isEmpty()) return false;

        java.io.File parentDir = rootFile.getParentFile();
        if (parentDir == null) return false;
        String canonicalParent;
        try {
            canonicalParent = parentDir.getCanonicalPath();
        } catch (Exception ignored) {
            return false;
        }
        java.util.Set<String> visited = new java.util.LinkedHashSet<>();
        int checked = 0;
        for (String rel : rootScan.childPlaylists) {
            if (checked >= LOCAL_HLS_INSPECT_MAX_CHILDREN) break;
            if (rel == null || rel.isEmpty()) continue;
            String lower = rel.toLowerCase(Locale.ROOT);
            if (lower.startsWith("http://")
                    || lower.startsWith("https://")
                    || lower.startsWith("file:")
                    || rel.startsWith("/")
                    || rel.startsWith("\\")) {
                continue;
            }
            String cleanRel = rel.split("[?#]", 2)[0];
            if (!isM3uPath(cleanRel)) continue;
            java.io.File child = new java.io.File(parentDir, cleanRel);
            String canonicalChild;
            try {
                canonicalChild = child.getCanonicalPath();
            } catch (Exception ignored) {
                continue;
            }
            if (!canonicalChild.startsWith(canonicalParent + java.io.File.separator)) {
                continue;
            }
            if (!visited.add(canonicalChild) || !child.isFile()) continue;
            checked++;
            LocalHlsScanResult childScan = scanLocalHlsFile(child, false);
            if (childScan != null && childScan.isM3u && childScan.incompatibleFmp4) {
                return true;
            }
        }
        return false;
    }

    static boolean mediaPlaylistHasMpvIncompatibleFmp4Layout(String playlistText) {
        if (playlistText == null || playlistText.isEmpty()) return false;
        try (java.io.BufferedReader reader =
                new java.io.BufferedReader(new java.io.StringReader(playlistText))) {
            return scanHlsReader(reader, false, false).incompatibleFmp4;
        } catch (Exception ignored) {
            return false;
        }
    }

    private static LocalHlsScanResult scanLocalHlsFile(java.io.File file, boolean collectChildren) {
        try (java.io.BufferedReader reader =
                new java.io.BufferedReader(
                        new java.io.InputStreamReader(
                                new java.io.FileInputStream(file),
                                java.nio.charset.StandardCharsets.UTF_8),
                        8192)) {
            return scanHlsReader(reader, true, collectChildren);
        } catch (Exception ignored) {
            return null;
        }
    }

    private static LocalHlsScanResult scanHlsReader(
            java.io.BufferedReader reader, boolean requireExtM3uHeader, boolean collectChildren)
            throws java.io.IOException {
        LocalHlsScanResult res = new LocalHlsScanResult();
        boolean seenHeader = !requireExtM3uHeader;
        boolean hasDiscontinuity = false;
        String firstMapKey = null;
        boolean nextIsStreamPlaylist = false;
        String raw;
        while ((raw = reader.readLine()) != null) {
            String line = raw.trim();
            if (line.isEmpty()) continue;
            if (!seenHeader) {
                if (!line.isEmpty() && line.charAt(0) == '\uFEFF') {
                    line = line.substring(1).trim();
                }
                if (!line.startsWith("#EXTM3U")) {
                    res.isM3u = false;
                    return res;
                }
                seenHeader = true;
                res.isM3u = true;
                continue;
            }
            if ("#EXT-X-DISCONTINUITY".equals(line)) {
                hasDiscontinuity = true;
                if (firstMapKey != null) {
                    res.incompatibleFmp4 = true;
                    return res;
                }
            } else if (line.startsWith("#EXT-X-MAP:")) {
                String uri = DownloadManager.attribute(line, "URI");
                if (uri != null && !uri.trim().isEmpty()) {
                    String byteRange = DownloadManager.attribute(line, "BYTERANGE");
                    String mapKey =
                            uri.trim()
                                    + (byteRange != null && !byteRange.trim().isEmpty()
                                            ? ("@" + byteRange.trim())
                                            : "");
                    if (firstMapKey == null) {
                        firstMapKey = mapKey;
                        if (hasDiscontinuity) {
                            res.incompatibleFmp4 = true;
                            return res;
                        }
                    } else if (!firstMapKey.equals(mapKey)) {
                        res.incompatibleFmp4 = true;
                        return res;
                    }
                }
            } else if (collectChildren) {
                if (line.startsWith("#EXT-X-MEDIA:")) {
                    String uri = DownloadManager.attribute(line, "URI");
                    if (uri != null && !uri.trim().isEmpty()) {
                        res.childPlaylists.add(uri.trim());
                    }
                } else if (line.startsWith("#EXT-X-STREAM-INF:")) {
                    nextIsStreamPlaylist = true;
                } else if (!line.startsWith("#")) {
                    if (nextIsStreamPlaylist) {
                        res.childPlaylists.add(line);
                        nextIsStreamPlaylist = false;
                    }
                }
            }
        }
        res.isM3u = seenHeader;
        return res;
    }

    private static java.io.File resolveLocalM3u8File(String playUrl) {
        if (playUrl == null) return null;
        String trimmed = playUrl.trim();
        if (trimmed.isEmpty()) return null;
        String lower = trimmed.toLowerCase(Locale.ROOT);
        if (lower.startsWith("http://")
                || lower.startsWith("https://")
                || lower.startsWith("rtsp://")
                || lower.startsWith("rtmp://")
                || lower.startsWith("content://")) {
            return null;
        }
        java.io.File file = null;
        if (lower.startsWith("file:")) {
            try {
                java.net.URI parsed = new java.net.URI(trimmed);
                if ("file".equalsIgnoreCase(parsed.getScheme()) && parsed.getPath() != null) {
                    file = new java.io.File(parsed);
                }
            } catch (Exception ignored) {
                int prefixLen = lower.startsWith("file://") ? "file://".length() : "file:".length();
                String rawPath = trimmed.substring(prefixLen).split("[?#]", 2)[0];
                file = new java.io.File(decodePercentUtf8(rawPath));
            }
        } else {
            String rawPath = trimmed.split("[?#]", 2)[0];
            file = new java.io.File(rawPath);
        }
        if (file == null || !isM3uPath(file.getName())) return null;
        return file;
    }

    private static boolean isM3uPath(String name) {
        if (name == null || name.isEmpty()) return false;
        String lower = name.toLowerCase(Locale.ROOT);
        return lower.endsWith(".m3u8") || lower.endsWith(".m3u");
    }

    private static String decodePercentUtf8(String input) {
        if (input == null || input.indexOf('%') < 0) return input == null ? "" : input;
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream(input.length());
        for (int i = 0; i < input.length(); i++) {
            char c = input.charAt(i);
            if (c == '%' && i + 2 < input.length()) {
                int hi = Character.digit(input.charAt(i + 1), 16);
                int lo = Character.digit(input.charAt(i + 2), 16);
                if (hi >= 0 && lo >= 0) {
                    out.write((hi << 4) | lo);
                    i += 2;
                    continue;
                }
            }
            byte[] utf8 = String.valueOf(c).getBytes(java.nio.charset.StandardCharsets.UTF_8);
            out.write(utf8, 0, utf8.length);
        }
        return new String(out.toByteArray(), java.nio.charset.StandardCharsets.UTF_8);
    }

    static EnginePlan planEngine(int engPref, JSONObject media, boolean mpvAvailable) {
        JSONObject m = media == null ? new JSONObject() : media;
        JSONObject drmObj = m.optJSONObject("drm");
        String drmScheme =
                drmObj == null
                        ? m.optString("drmScheme", "")
                        : drmObj.optString("scheme", drmObj.optString("type", ""));
        boolean sysFallback = m.optBoolean("_systemFallback");
        boolean swFallback = m.optBoolean("_softwareFallback");
        boolean mpvFallback = m.optBoolean("_mpvFallback");

        if (m.optBoolean(MEDIA_KEY_TRY_MPV_FALLBACK)
                && !mpvFallback
                && mpvAvailable
                && drmScheme.isEmpty()
                && !m.optBoolean(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS)) {
            return new EnginePlan(
                    ENGINE_MPV, false, 0, false, "MPV", "Media3 / 系统播放器异常，已切换 MPV 兼容内核");
        }
        if (sysFallback) {
            return new EnginePlan(
                    ENGINE_SYSTEM, false, 0, false, "Android 系统播放器", "已回退至 Android 系统播放器");
        }
        if (engPref == ENGINE_SYSTEM) {
            return new EnginePlan(ENGINE_SYSTEM, false, 0, false, "Android 系统播放器", "");
        }
        if (engPref == ENGINE_MPV) {
            if (!drmScheme.isEmpty()) {
                return new EnginePlan(
                        ENGINE_MEDIA3,
                        swFallback,
                        swFallback ? m.optInt("_fallbackMode", 2) : 0,
                        false,
                        swFallback ? "Media3 (软解)" : "Media3",
                        "DRM 内容不支持 MPV，已回退 Media3");
            }
            if (!mpvAvailable) {
                return new EnginePlan(
                        ENGINE_MEDIA3,
                        swFallback,
                        swFallback ? m.optInt("_fallbackMode", 2) : 0,
                        false,
                        swFallback ? "Media3 (软解)" : "Media3",
                        "当前设备不支持 MPV，已回退 Media3");
            }
            if (m.optBoolean(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS)) {
                return new EnginePlan(
                        ENGINE_MEDIA3,
                        swFallback,
                        swFallback ? m.optInt("_fallbackMode", 2) : 0,
                        false,
                        swFallback ? "Media3 (软解)" : "Media3",
                        "离线多段 fMP4 HLS 不兼容 MPV，本次已回退 Media3（全局仍为 MPV）");
            }
            if (!mpvFallback && !swFallback) {
                return new EnginePlan(ENGINE_MPV, false, 0, false, "MPV", "");
            }
            return new EnginePlan(
                    ENGINE_MEDIA3,
                    swFallback,
                    swFallback ? m.optInt("_fallbackMode", 2) : 0,
                    false,
                    swFallback ? "Media3 (软解)" : "Media3",
                    swFallback ? "MPV 与硬解失败，已回退 Media3 软解" : "MPV 播放失败，已回退 Media3");
        }
        boolean preferIjk =
                engPref == ENGINE_IJK
                        || (engPref == ENGINE_MEDIA3
                                && (m.optBoolean("live") || m.optInt("playerType", 0) == 2));
        if (swFallback) {
            return new EnginePlan(
                    preferIjk ? ENGINE_IJK : ENGINE_MEDIA3,
                    true,
                    m.optInt("_fallbackMode", 2),
                    preferIjk,
                    preferIjk ? "IJK (软解)" : "Media3 (软解)",
                    "硬件解码异常，已回退软件解码");
        }
        if (preferIjk) {
            return new EnginePlan(ENGINE_IJK, false, 0, true, "IJK 兼容模式", "");
        }
        if (engPref == ENGINE_MEDIA3
                && !mpvFallback
                && mpvAvailable
                && drmScheme.isEmpty()
                && !m.optBoolean(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS)
                && m.optBoolean(MEDIA_KEY_PROACTIVE_DOVI_MPV)) {
            return new EnginePlan(ENGINE_MPV, false, 0, false, "MPV", "");
        }
        return new EnginePlan(ENGINE_MEDIA3, false, 0, false, "Media3", "");
    }

    interface SessionOwnership {
        boolean isCurrentOwner();
    }

    interface MainThreadDispatcher {
        void post(Runnable action);
    }

    interface PlayerFactory<P> {
        P createAndAttach() throws Throwable;
    }

    interface LaunchErrorHandler {
        void onError(Throwable error);
    }

    /**
     * Authoritative fullscreen playback ownership check verified on the main thread before creating
     * or starting a fullscreen player. Prevents a delayed offline/network prepare task from creating
     * or starting playback after the user leaves fullscreen (including returning to cached
     * {@link MobileRootShell}) or launches a newer playback session.
     */
    static boolean isFullscreenSessionActive(MainActivity a, int ticket, int sessionId) {
        return a != null
                && !a.isFinishing()
                && !a.isDestroyed()
                && a.generation == ticket
                && a.fullscreenPlaybackSession == sessionId
                && a.current != null
                && a.current.player;
    }

    /**
     * Authoritative guard for delayed/posted fullscreen retry callbacks (network reconnect, EOF
     * reconnect, kernel fallback, line hop, and live quality failover). Requires both the playback
     * session ID and the target line/episode to remain unchanged so an expired retry from episode A
     * can never overwrite {@code a.activeEpisode} or hijack playback after switching to episode B.
     */
    static boolean isFullscreenRetrySessionActive(
            MainActivity a,
            int ticket,
            int sessionId,
            Cms.Line expectedLine,
            Cms.Episode expectedEpisode) {
        if (a == null
                || a.isFinishing()
                || a.isDestroyed()
                || a.generation != ticket
                || a.fullscreenPlaybackSession != sessionId) {
            return false;
        }
        if (a.current != null && !a.current.player) {
            return false;
        }
        if (expectedLine != null && a.activeLine != expectedLine) {
            return false;
        }
        if (expectedEpisode != null && a.activeEpisode != expectedEpisode) {
            return false;
        }
        return true;
    }

    /**
     * Runs player instantiation and attachment on the main thread ONLY when {@code ownership}
     * still holds at commit time. This guarantees a stale background prepare task can never
     * construct a process-singleton player (such as {@link MpvPlayer}) and release a newer active
     * session.
     */
    static <P> void commitPreparedLaunchOnMain(
            MainThreadDispatcher mainThread,
            final SessionOwnership ownership,
            final PlayerFactory<P> createAndAttach,
            final LaunchErrorHandler onError) {
        mainThread.post(
                () -> {
                    if (!ownership.isCurrentOwner()) {
                        return;
                    }
                    try {
                        createAndAttach.createAndAttach();
                    } catch (Throwable err) {
                        if (onError != null && ownership.isCurrentOwner()) {
                            onError.onError(err);
                        }
                    }
                });
    }

    static EnginePlan createPlayerWithPlan(
            MainActivity a, Cms.Episode ep, EnginePlan plan, MoviePlayer[] outPlayer) {
        MoviePlayer candidate;
        EnginePlan actual = plan;
        if (plan.engine == ENGINE_SYSTEM) {
            candidate = new SystemPlayer(a);
        } else if (plan.engine == ENGINE_MPV) {
            try {
                candidate = new MpvPlayer(a);
            } catch (Throwable mpvInitErr) {
                if (!shouldAutoSwitchKernel(a)) {
                    AppLog.w(
                            "PlaybackController",
                            "MPV init failed with auto-switch kernel disabled",
                            mpvInitErr);
                    outPlayer[0] = null;
                    throw new IllegalStateException(
                            "MPV 初始化失败（已关闭自动切核），请手动切换内核或开启自动切核", mpvInitErr);
                }
                AppLog.w(
                        "PlaybackController",
                        "MPV init failed, falling back to Media3",
                        mpvInitErr);
                candidate = new MoviePlayer(a);
                actual =
                        new EnginePlan(
                                ENGINE_MEDIA3, false, 0, false, "Media3", "MPV 初始化失败，已回退 Media3");
            }
        } else if (plan.softwareFallback) {
            candidate = new MoviePlayer(a, plan.fallbackMode, plan.preferIjk);
        } else if (plan.preferIjk) {
            candidate = MoviePlayer.createIjk(a);
        } else {
            candidate = new MoviePlayer(a);
        }
        outPlayer[0] = candidate;
        return actual;
    }

    static boolean shouldAutoSwitchKernel(MainActivity a) {
        return a == null
                || a.isTvDevice()
                || a.mobilePrefs().getBoolean(Prefs.AUTO_SWITCH_KERNEL, true);
    }

    static int resolveFallbackResumePosition(
            int currentPosMs, int fallbackSavedPosMs, int existingResumeAtMs) {
        if (currentPosMs > 0) return currentPosMs;
        if (fallbackSavedPosMs > 0) return fallbackSavedPosMs;
        return Math.max(0, existingResumeAtMs);
    }

    static final class FullscreenFallbackAction {
        static final int ACTION_NONE = 0;
        static final int ACTION_MPV_TO_MEDIA3 = 1;
        static final int ACTION_HW_RETRY = 2;
        static final int ACTION_SOFTWARE_FALLBACK = 3;
        static final int ACTION_SYSTEM_FALLBACK = 4;
        static final int ACTION_MEDIA3_TO_MPV = 5;

        final int action;
        final int resumeAtMs;
        final long delayMs;
        final String statusText;

        FullscreenFallbackAction(int action, int resumeAtMs, long delayMs, String statusText) {
            this.action = action;
            this.resumeAtMs = Math.max(0, resumeAtMs);
            this.delayMs = Math.max(0L, delayMs);
            this.statusText = statusText == null ? "" : statusText;
        }

        static final FullscreenFallbackAction NONE =
                new FullscreenFallbackAction(ACTION_NONE, 0, 0L, "");
    }

    static FullscreenFallbackAction decideFullscreenKernelFallback(
            boolean isMpv,
            int errorWhat,
            int decoderMode,
            int enginePref,
            JSONObject media,
            boolean unsupportedDv5,
            int softFallbackMode,
            int currentPosMs,
            int bookmarkPosMs,
            int existingResumeAtMs,
            boolean autoSwitchKernel) {
        return decideFullscreenKernelFallback(
                isMpv,
                errorWhat,
                decoderMode,
                enginePref,
                media,
                unsupportedDv5,
                softFallbackMode,
                currentPosMs,
                bookmarkPosMs,
                existingResumeAtMs,
                autoSwitchKernel,
                false);
    }

    /**
     * Unified fullscreen kernel-fallback decision enforcing {@link Prefs#AUTO_SWITCH_KERNEL} and
     * preserving the playback position across kernel switches.
     */
    static FullscreenFallbackAction decideFullscreenKernelFallback(
            boolean isMpv,
            int errorWhat,
            int decoderMode,
            int enginePref,
            JSONObject media,
            boolean unsupportedDv5,
            int softFallbackMode,
            int currentPosMs,
            int bookmarkPosMs,
            int existingResumeAtMs,
            boolean autoSwitchKernel,
            boolean mpvAvailable) {
        if (media == null) return FullscreenFallbackAction.NONE;
        int resumePos =
                resolveFallbackResumePosition(currentPosMs, bookmarkPosMs, existingResumeAtMs);
        if (isMpv && !media.optBoolean("_mpvFallback")) {
            if (!autoSwitchKernel) {
                return FullscreenFallbackAction.NONE;
            }
            try {
                media.put("_mpvFallback", true);
            } catch (Exception ignored) {
            }
            return new FullscreenFallbackAction(
                    FullscreenFallbackAction.ACTION_MPV_TO_MEDIA3,
                    resumePos,
                    0L,
                    "MPV 播放异常，正在切换 Media3 内核…");
        }
        if (PlaybackFailure.decoderFallback(errorWhat) && decoderMode == 0) {
            if (!autoSwitchKernel) {
                return FullscreenFallbackAction.NONE;
            }
            if (currentPosMs >= 5000
                    && !media.optBoolean("_hwRetry")
                    && !media.optBoolean("_softwareFallback")
                    && !media.optBoolean("_systemFallback")
                    && !unsupportedDv5) {
                try {
                    media.put("_hwRetry", true);
                } catch (Exception ignored) {
                }
                return new FullscreenFallbackAction(
                        FullscreenFallbackAction.ACTION_HW_RETRY,
                        resumePos,
                        250L,
                        "解码器波动，正在重新初始化硬件解码…");
            }
            if (!media.optBoolean("_softwareFallback") && !unsupportedDv5) {
                try {
                    media.put("_softwareFallback", true);
                    media.put("_fallbackMode", softFallbackMode);
                } catch (Exception ignored) {
                }
                return new FullscreenFallbackAction(
                        FullscreenFallbackAction.ACTION_SOFTWARE_FALLBACK,
                        resumePos,
                        0L,
                        "正在尝试内置软解码…");
            }
            if (!media.optBoolean("_systemFallback")
                    && enginePref != ENGINE_SYSTEM
                    && !unsupportedDv5) {
                try {
                    media.put("_systemFallback", true);
                } catch (Exception ignored) {
                }
                return new FullscreenFallbackAction(
                        FullscreenFallbackAction.ACTION_SYSTEM_FALLBACK,
                        resumePos,
                        0L,
                        "正在切换至系统硬件播放器…");
            }
        }
        JSONObject drmObj = media.optJSONObject("drm");
        String drmScheme =
                drmObj == null
                        ? media.optString("drmScheme", "")
                        : drmObj.optString("scheme", drmObj.optString("type", ""));
        if (autoSwitchKernel
                && mpvAvailable
                && !isMpv
                && enginePref != ENGINE_MPV
                && drmScheme.isEmpty()
                && !media.optBoolean("_mpvFallback")
                && !media.optBoolean(MEDIA_KEY_TRY_MPV_FALLBACK)
                && !media.optBoolean(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS)) {
            try {
                media.put(MEDIA_KEY_TRY_MPV_FALLBACK, true);
                if (unsupportedDv5) {
                    media.put(MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI, true);
                }
            } catch (Exception ignored) {
            }
            return new FullscreenFallbackAction(
                    FullscreenFallbackAction.ACTION_MEDIA3_TO_MPV,
                    resumePos,
                    0L,
                    unsupportedDv5 ? "检测到杜比视界 Profile 5，正在切换 MPV 色彩映射内核…" : "正在尝试 MPV 兼容内核…");
        }
        return FullscreenFallbackAction.NONE;
    }

    static String advanceFallbackPlan(
            JSONObject media, int activeEngine, boolean softwareActive, boolean autoSwitchKernel) {
        return advanceFallbackPlan(
                media, activeEngine, softwareActive, autoSwitchKernel, false, false, false);
    }

    static String advanceFallbackPlan(
            JSONObject media,
            int activeEngine,
            boolean softwareActive,
            boolean autoSwitchKernel,
            boolean mpvAvailable,
            boolean wasProxiedLoopback) {
        return advanceFallbackPlan(
                media,
                activeEngine,
                softwareActive,
                autoSwitchKernel,
                mpvAvailable,
                wasProxiedLoopback,
                false);
    }

    /**
     * Advances the shared engine fallback ladder ({@code Proxy->Direct -> MPV -> Media3 -> Media3 SW
     * -> System -> MPV}) when {@code autoSwitchKernel} is enabled. For Dolby Vision Profile 5 on
     * devices lacking native DV hardware codecs, skips Media3 SW and Android {@code MediaPlayer}
     * (which produces purple/green IPT-PQ-C2 corruption) and escalates directly to MPV.
     */
    static String advanceFallbackPlan(
            JSONObject media,
            int activeEngine,
            boolean softwareActive,
            boolean autoSwitchKernel,
            boolean mpvAvailable,
            boolean wasProxiedLoopback,
            boolean unsupportedDv5) {
        if (!autoSwitchKernel || media == null) return null;
        try {
            if (wasProxiedLoopback && !media.optBoolean(MEDIA_KEY_DIRECT_URL_FALLBACK)) {
                media.put(MEDIA_KEY_DIRECT_URL_FALLBACK, true);
                clearTransientFallbackFlags(media);
                return "本地代理异常，已自动切换直连播放";
            }
            if (activeEngine == ENGINE_MPV && !media.optBoolean("_mpvFallback")) {
                media.put("_mpvFallback", true);
                return "MPV 播放异常，已自动回退 Media3";
            }
            if (!unsupportedDv5
                    && (activeEngine == ENGINE_MEDIA3 || activeEngine == ENGINE_IJK)
                    && !softwareActive
                    && !media.optBoolean("_softwareFallback")) {
                media.put("_softwareFallback", true);
                media.put("_fallbackMode", 2);
                return "硬解异常，已自动切换软件解码";
            }
            if (!unsupportedDv5
                    && activeEngine != ENGINE_SYSTEM
                    && activeEngine != ENGINE_MPV
                    && !media.optBoolean("_systemFallback")) {
                media.put("_systemFallback", true);
                return "已自动切换 Android 系统播放器";
            }
            JSONObject drmObj = media.optJSONObject("drm");
            String drmScheme =
                    drmObj == null
                            ? media.optString("drmScheme", "")
                            : drmObj.optString("scheme", drmObj.optString("type", ""));
            if (mpvAvailable
                    && activeEngine != ENGINE_MPV
                    && drmScheme.isEmpty()
                    && !media.optBoolean("_mpvFallback")
                    && !media.optBoolean(MEDIA_KEY_TRY_MPV_FALLBACK)
                    && !media.optBoolean(MEDIA_KEY_MPV_INCOMPATIBLE_LOCAL_HLS)) {
                media.put(MEDIA_KEY_TRY_MPV_FALLBACK, true);
                if (unsupportedDv5) {
                    media.put(MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI, true);
                }
                return unsupportedDv5 ? "检测到杜比视界 Profile 5，已自动切换 MPV 色彩映射内核" : "已自动切换 MPV 兼容内核";
            }
        } catch (Exception ignored) {
        }
        return null;
    }

    static int computeDanmakuTopInsetPx(int rootWidth, int rootHeight, int displayCutoutTopPx) {
        if (rootWidth <= 0 || rootHeight <= 0 || rootWidth >= rootHeight) {
            return 0;
        }
        return Math.max(0, displayCutoutTopPx);
    }

    static boolean wasLoopbackCacheOrHlsUrl(String url) {
        if (url == null || url.isEmpty()) return false;
        try {
            java.net.URI uri = java.net.URI.create(url.trim());
            if (!ProxyAddress.isLoopbackHost(uri.getHost())) return false;
            String path = uri.getPath();
            return path != null && (path.startsWith("/kcache/") || path.startsWith("/hls"));
        } catch (Exception ignored) {
            return false;
        }
    }

    static void clearTransientFallbackFlags(JSONObject media) {
        if (media == null) return;
        media.remove("_hwRetry");
        media.remove("_softwareFallback");
        media.remove("_fallbackMode");
        media.remove("_systemFallback");
        media.remove("_tryMpvFallback");
        media.remove("_mpvFallback");
    }

    static void clearAllManualSwitchFlags(JSONObject media) {
        if (media == null) return;
        clearTransientFallbackFlags(media);
        media.remove(MEDIA_KEY_SINGLE_PLAY_FALLBACK_FROM_MPV);
        media.remove(MEDIA_KEY_DIRECT_URL_FALLBACK);
        media.remove("_eofReconnectCount");
        media.remove("_ioReconnectCount");
    }

    static void launchExternalPlayer(MainActivity a, Cms.Video v, Cms.Episode ep) {
        if (a == null) return;
        if (ep == null || ep.url == null || ep.url.trim().isEmpty()) {
            a.toast("当前播放地址尚未就绪");
            return;
        }
        String raw = ep.url.trim();
        if (raw.startsWith("//")) raw = "https:" + raw;
        Map<String, String> headers = new LinkedHashMap<>(ep.headers);
        raw = MediaOptions.stripInlineHeaders(raw, headers);
        try {
            String launchUrl =
                    Cms.isHttp(raw)
                            ? ProxyAddress.normalizeMediaHttpUrl(Cms.normalizeHttp(raw))
                            : raw;
            android.content.Intent intent =
                    new android.content.Intent(android.content.Intent.ACTION_VIEW);
            intent.setDataAndType(Uri.parse(launchUrl), "video/*");
            String title =
                    (v != null && v.title != null && !v.title.isEmpty() ? v.title + " - " : "")
                            + (ep.name != null ? ep.name : "");
            if (!title.isEmpty()) {
                intent.putExtra("title", title);
            }
            if (!headers.isEmpty()) {
                java.util.ArrayList<String> pairs = new java.util.ArrayList<>();
                for (Map.Entry<String, String> entry : headers.entrySet()) {
                    if (entry.getKey() != null && entry.getValue() != null) {
                        pairs.add(entry.getKey());
                        pairs.add(entry.getValue());
                    }
                }
                if (!pairs.isEmpty()) {
                    intent.putExtra("headers", pairs.toArray(new String[0]));
                }
            }
            a.startActivity(android.content.Intent.createChooser(intent, "选择外部播放器打开"));
        } catch (Exception e) {
            a.toast("未找到可用的外部播放器");
        }
    }

    static long resolveVodPrepareTimeoutMs(String streamDrive, boolean baiduDrive, boolean isIso) {
        if (baiduDrive) return 30_000L;
        if (isIso) return 25_000L;
        if (streamDrive != null && !streamDrive.trim().isEmpty()) return 25_000L;
        return 0L;
    }

    static String preparePlayUrl(
            MainActivity a, Cms.Site s, Cms.Episode ep, Map<String, String> mediaHeaders)
            throws Exception {
        String rawPlayUrl =
                Cms.isHttp(ep.url)
                        ? ProxyAddress.normalizeMediaHttpUrl(Cms.normalizeHttp(ep.url))
                        : ep.url;
        if (!Cms.isHttp(rawPlayUrl)) {
            return rawPlayUrl;
        }
        if (ep.media != null && ep.media.optBoolean(MEDIA_KEY_DIRECT_URL_FALLBACK)) {
            return rawPlayUrl;
        }
        String playUrl = rawPlayUrl;
        boolean isLiveStream = ep.media != null && ep.media.optBoolean("live");
        String declaredMime = MediaOptions.mime(ep.media);
        if (!isLiveStream && BlurayIsoProxy.isIsoTarget(rawPlayUrl, ep)) {
            try {
                BlurayIsoProxy isoProxy = BlurayIsoProxy.shared();
                BlurayIsoProxy.Lease isoLease = isoProxy.open(rawPlayUrl, mediaHeaders);
                if (isoLease != null) {
                    if (ep.media != null) {
                        try {
                            ep.media.put("_blurayLeaseId", isoLease.id);
                        } catch (Exception ignored) {
                        }
                    }
                    return isoProxy.leaseUrl(isoLease);
                }
            } catch (BlurayIsoProxy.BlurayIsoException isoErr) {
                throw isoErr;
            } catch (Exception isoErr) {
                AppLog.w("PlaybackController", "Blu-ray ISO proxy fallback to direct URL", isoErr);
            }
        }
        if (!isLiveStream
                && a.prefs.getBoolean(Prefs.HLS_PROXY_ENABLED, true)
                && HlsStreamProxy.looksLikeHls(rawPlayUrl, declaredMime)) {
            try {
                SourceController.ensureProxy(a, a.config != null ? a.config : new Cms.Config());
                playUrl =
                        HlsStreamProxy.register(
                                rawPlayUrl,
                                mediaHeaders,
                                a.prefs.getBoolean(Prefs.HLS_AD_STRIP, false));
            } catch (Exception proxyErr) {
                AppLog.w("PlaybackController", "HLS proxy fallback to direct URL", proxyErr);
            }
        } else if (!isLiveStream) {
            int cacheMb = a.prefs.getInt(Prefs.MEDIA_CACHE_MB, 256);
            if (cacheMb > 0 && MediaDiskCache.isCacheableDirectUrl(rawPlayUrl, declaredMime)) {
                try {
                    SourceController.ensureProxy(a, a.config != null ? a.config : new Cms.Config());
                    playUrl =
                            MediaDiskCache.getInstance(a.getCacheDir(), cacheMb)
                                    .register(rawPlayUrl, mediaHeaders);
                } catch (Exception cacheErr) {
                    AppLog.w(
                            "PlaybackController",
                            "Disk cache proxy fallback to direct URL",
                            cacheErr);
                }
            }
        }
        return playUrl;
    }

    static void releasePlayer(MainActivity a) {
        releasePlayer(a, "");
    }

    static void releasePlayer(MainActivity a, String keepCloudLeaseId) {
        releasePlayer(a, keepCloudLeaseId, "");
    }

    static void releasePlayer(MainActivity a, String keepCloudLeaseId, String keepBlurayLeaseId) {
        if (a == null) return;
        // Immediately revoke any in-flight fullscreen PLAYER_INIT session before releasing active
        // resources so delayed background init can never create or start a player after exit.
        a.fullscreenPlaybackSession++;
        a.fullscreenInlineReturn = null;
        if (a.pendingLiveHandoff != null) {
            LivePlayerHandoff orphan = a.pendingLiveHandoff;
            a.pendingLiveHandoff = null;
            if (orphan.player != null) {
                try {
                    orphan.player.release();
                } catch (Throwable ignored) {
                }
            }
            if (orphan.retainedSurface != null) {
                orphan.retainedSurface.releaseIfUnconsumed();
            }
        }
        AiSubtitleTranslator.cancelActiveTranslation();
        PersonalNetdiskBrowser.releaseActiveLeaseExcept(
                a.inlineReturnLeaseId.isEmpty() ? keepCloudLeaseId : a.inlineReturnLeaseId);
        SeekCommitGuard guard = SeekCommitGuard.forHost(a);
        guard.onSeekFailedOrCancelled();
        guard.buffering = false;
        if (a.inlinePlayer != null) {
            a.inlinePlayer.detach();
            a.inlinePlayer = null;
        }
        if (a.markerHost != null) a.markerHost.abort();
        if (a.playerChrome != null) a.playerChrome.cancelEpisodeHoldSwitch();
        finishSeek(a, false);
        if (a.hideLockButton != null) {
            a.ui.removeCallbacks(a.hideLockButton);
            a.hideLockButton = null;
        }
        a.playerLocked = false;
        a.touchPlayerGesture = null;
        if (a.foldableTabletop != null) {
            a.foldableTabletop.detach();
            a.foldableTabletop = null;
        }
        if (a.mobilePlayerOverlay != null) {
            a.mobilePlayerOverlay.detach();
            a.mobilePlayerOverlay = null;
        }
        a.clearLiveNumber();
        savePlaybackHistory(a, true);
        stopEmbySession(a);
        a.miniMode = false;
        a.miniDetails = null;
        if (a.playbackControls != null) a.playbackControls.close();
        a.playbackControls = null;
        a.prepared = false;
        a.playing = false;
        if (a.player != null) {
            try {
                a.player.release();
            } catch (Exception error) {
                AppLog.w("PlaybackController", "player.release failed", error);
            }
            a.player = null;
        }
        BlurayIsoProxy.releaseInactiveLeases(a, keepBlurayLeaseId);
        VideoOutput.setWindowHdrMode(a, false);
        android.view.Window win = a.getWindow();
        if (win != null) {
            win.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
    }

    static boolean dispatchPlaybackKey(MainActivity a, KeyEvent event) {
        if (a.current == null
                || !a.current.player
                || a.miniMode
                || (a.playbackControls != null && a.playbackControls.dialogOpen)) return false;
        int key = event.getKeyCode();
        EpisodeHoldSwitchOverlay holdOverlay =
                a.playerChrome != null ? a.playerChrome.episodeHoldOverlay : null;
        if (holdOverlay != null) {
            if (holdOverlay.isTracking() && !holdOverlay.isTrackingKey(key)) {
                holdOverlay.cancel();
            }
            if (EpisodeHoldSwitchOverlay.isEpisodeHoldKey(key)) {
                int action = event.getAction();
                boolean eligibleHold =
                        a.isTvDevice()
                                && !a.isLive()
                                && !a.isCast()
                                && a.prepared
                                && a.markerHost == null
                                && !a.seekGesture.active
                                && (!a.controlsVisible
                                        || (a.playerChrome != null
                                                && a.playerChrome.progressOnlyMode))
                                && (a.playbackControls == null
                                        || !a.playbackControls.isSkipCountdownActive());
                if (action == KeyEvent.ACTION_DOWN) {
                    if (event.getRepeatCount() == 0 && eligibleHold) {
                        int dir = EpisodeHoldSwitchOverlay.Controller.directionForKeyCode(key);
                        boolean hasTarget =
                                a.playbackControls != null
                                        && a.playbackControls.hasAdjacentEpisode(dir);
                        String targetName =
                                a.playbackControls != null
                                        ? a.playbackControls.peekAdjacentEpisodeName(dir)
                                        : "";
                        if (holdOverlay.beginHold(
                                key, event.getDownTime(), hasTarget, targetName)) {
                            return true;
                        }
                    } else if (holdOverlay.isTrackingKey(key)) {
                        holdOverlay.onKeyRepeat(key);
                        return true;
                    }
                } else if (action == KeyEvent.ACTION_UP && holdOverlay.isTrackingKey(key)) {
                    int upResult = holdOverlay.handleKeyUp(key, event.isCanceled());
                    if (upResult == EpisodeHoldSwitchOverlay.Controller.UP_SHORT_PRESS) {
                        if (key == KeyEvent.KEYCODE_DPAD_UP && a.playbackControls != null) {
                            KeyEvent syntheticDown =
                                    new KeyEvent(
                                            event.getDownTime(),
                                            event.getEventTime(),
                                            KeyEvent.ACTION_DOWN,
                                            KeyEvent.KEYCODE_DPAD_UP,
                                            0);
                            if (a.playbackControls.markers().open(syntheticDown)) {
                                return true;
                            }
                        }
                        showControls(a, true, false);
                        if (a.playbackControls != null) a.playbackControls.focusPrimaryAction();
                    }
                    return true;
                }
            }
        }
        if (a.isTvDevice()
                && key == KeyEvent.KEYCODE_DPAD_UP
                && a.playbackControls != null
                && a.playbackControls.markers().open(event)) return true;
        boolean down = event.getAction() == KeyEvent.ACTION_DOWN;
        View focus = a.getCurrentFocus();
        boolean horizontal =
                key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT;
        if (a.seekGesture.active && !horizontal && down)
            finishSeek(a, key != KeyEvent.KEYCODE_BACK);
        boolean confirm = key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER;
        if (confirm
                && (!a.controlsVisible
                        || focus == a.root
                        || a.playbackControls != null && focus == a.playbackControls.timeline)) {
            if (down && event.getRepeatCount() == 0) {
                togglePlayback(a);
                showControls(a, true);
            }
            return true;
        }
        if ((!a.controlsVisible || (a.playerChrome != null && a.playerChrome.progressOnlyMode))
                && (key == KeyEvent.KEYCODE_DPAD_UP
                        || key == KeyEvent.KEYCODE_DPAD_DOWN
                        || key == KeyEvent.KEYCODE_MENU)) {
            if (down) {
                showControls(a, true, false);
                if (a.playbackControls != null) a.playbackControls.focusPrimaryAction();
            }
            return true;
        }
        if (a.controlsVisible && key == KeyEvent.KEYCODE_MENU) {
            if (down && event.getRepeatCount() == 0) {
                if (a.playbackControls != null && focus == a.playbackControls.timeline) {
                    a.playbackControls.focusPrimaryAction();
                } else {
                    showControls(a, false);
                }
            }
            return true;
        }
        if (horizontal
                && !a.isLive()
                && (a.seekGesture.active
                        || !a.controlsVisible
                        || focus == a.root
                        || a.playbackControls != null && focus == a.playbackControls.timeline)) {
            int direction = key == KeyEvent.KEYCODE_DPAD_LEFT ? -1 : 1;
            if (down) {
                if (!a.seekGesture.active && event.getRepeatCount() == 0
                        || a.seekGesture.active
                                && a.seekGesture.direction != direction
                                && event.getRepeatCount() == 0) beginSeek(a, direction);
            } else if (event.getAction() == KeyEvent.ACTION_UP
                    && a.seekGesture.active
                    && a.seekGesture.direction == direction) finishSeek(a, !event.isCanceled());
            return true;
        }
        if (key == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
                || key == KeyEvent.KEYCODE_MEDIA_PLAY
                || key == KeyEvent.KEYCODE_MEDIA_PAUSE) {
            if (down && event.getRepeatCount() == 0) {
                if (key == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
                        || (key == KeyEvent.KEYCODE_MEDIA_PLAY && !a.playing)
                        || (key == KeyEvent.KEYCODE_MEDIA_PAUSE && a.playing)) togglePlayback(a);
                showControls(a, true);
            }
            return true;
        }
        if (a.controlsVisible && down) scheduleHide(a);
        return false;
    }
}
