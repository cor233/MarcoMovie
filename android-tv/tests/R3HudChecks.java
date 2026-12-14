package com.pilipala.marcomovie;

import android.content.SharedPreferences;
import com.pilipala.marcomovie.hud.StartSpecBanner;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Pure-JVM regression checks for M2-R3: Dual-style frameless HUD & top-left overlap elimination. */
public final class R3HudChecks {
    private static int passed = 0;

    private static void check(boolean condition, String msg) {
        if (!condition) {
            throw new AssertionError("FAIL: " + msg);
        }
        passed++;
        System.out.println("PASS " + msg);
    }

    private static String readJava(String rel) throws Exception {
        Path path = Paths.get("android-tv/src/main/java/com/pilipala/marcomovie", rel);
        return new String(Files.readAllBytes(path), StandardCharsets.UTF_8).replace("\r\n", "\n");
    }

    public static void main(String[] args) throws Exception {
        check(
                "http_416".equals(TvSeekPerf.failure(new TvSeekStoryboard.HttpFailure(416))),
                "Seek diagnostics carry only the numeric rejected HTTP status");
        check(
                "unavailable"
                        .equals(
                                TvSeekPerf.failure(
                                        new java.io.IOException(
                                                "https://example.test/private?secret=fixture"))),
                "Seek diagnostics redact external error messages");
        check(
                "network_timeout".equals(TvSeekPerf.failure(new java.net.SocketTimeoutException()))
                        && "decoder_frame"
                                .equals(
                                        TvSeekPerf.failure(
                                                new java.io.IOException("Preview decoder frame"))),
                "Seek diagnostics distinguish network and Android decoder failures");
        testSeekPreviewPreference();
        String preview = readJava("TvSeekFramePreview.java");
        String anchor = readJava("TvSeekPreviewAnchor.java");
        String playback = readJava("PlaybackController.java");
        String activity = readJava("MainActivity.java");
        check(
                playback.indexOf(
                                        "a.player.seekTo(target);",
                                        playback.indexOf("boolean releasedRemoteKey"))
                                < playback.indexOf(
                                        "a.playbackControls.settleSeekPreview(target",
                                        playback.indexOf("boolean releasedRemoteKey"))
                        && playback.contains("finishSeek(a, !event.isCanceled(), true)"),
                "Only completed remote key release can hold the thumbnail, after the real seek");
        check(
                activity.contains("playbackControls.cancelCommittedSeekPreview()")
                        && preview.contains("commit.clear()")
                        && preview.contains("ui.removeCallbacks(expireCommit)"),
                "Fresh input and lifecycle teardown invalidate the committed preview");
        check(
                preview.contains("anchor.preparePicture(panel)")
                        && anchor.contains("pictureReady ? View.VISIBLE : View.INVISIBLE")
                        && anchor.contains("active ? View.INVISIBLE : View.GONE"),
                "Seek panel participates in layout during extraction but cannot draw until a matching frame is bound");
        testDualStyleFramelessContracts();
        testPersistentTitleLogoSettings();
        testClassicPillLabelsAndHeaderTitle();
        testHudBadgeFusionAndResolutionGate();
        testHdrRedrawSuppression();
        testRemovedDanmuToolbarAction();
        testStartSpecBannerMiniModeAndStagger();
        testHeadingBottomResolutionAndRelayoutOrder();
        testMiniDetailsScaleClearancesAndPinning();
        testProtectedBoundariesAndTvBackGuard();
        System.out.println("ALL PASS (" + passed + " M2-R3 HUD & overlap checks)");
    }

    private static void testPersistentTitleLogoSettings() {
        check(
                PlayerChrome.logoGravity(0)
                                == (android.view.Gravity.TOP | android.view.Gravity.LEFT)
                        && PlayerChrome.logoGravity(1)
                                == (android.view.Gravity.BOTTOM | android.view.Gravity.LEFT)
                        && PlayerChrome.logoGravity(2)
                                == (android.view.Gravity.BOTTOM | android.view.Gravity.RIGHT),
                "Remote position choices place art at the three advertised physical corners");
        for (int choice = 0; choice < 3; choice++) {
            check(
                    PlayerChrome.logoOption(choice, 0) == choice
                            && PlayerChrome.logoOption(choice, 1) == choice,
                    "Retains saved title logo size and position " + choice);
        }
        check(
                PlayerChrome.logoOption(99, 0) == 0 && PlayerChrome.logoOption(-1, 1) == 1,
                "Invalid saved options fall back to top-left and medium");
    }

    private static void testSeekPreviewPreference() {
        Boolean[] stored = {null};
        SharedPreferences.OnSharedPreferenceChangeListener[] listener = {null};
        SharedPreferences prefs =
                (SharedPreferences)
                        Proxy.newProxyInstance(
                                R3HudChecks.class.getClassLoader(),
                                new Class<?>[] {SharedPreferences.class},
                                (proxy, method, args) -> {
                                    switch (method.getName()) {
                                        case "getBoolean":
                                            return stored[0] == null ? args[1] : stored[0];
                                        case "registerOnSharedPreferenceChangeListener":
                                            listener[0] =
                                                    (SharedPreferences
                                                                    .OnSharedPreferenceChangeListener)
                                                            args[0];
                                            return null;
                                        case "unregisterOnSharedPreferenceChangeListener":
                                            if (listener[0] == args[0]) listener[0] = null;
                                            return null;
                                        default:
                                            throw new AssertionError(method.getName());
                                    }
                                });
        List<Boolean> changes = new ArrayList<>();
        TvSeekPreviewPreference first = new TvSeekPreviewPreference(prefs, changes::add);
        check(
                changes.equals(Arrays.asList(true)),
                "Preview starts enabled for an existing unconfigured TV");
        stored[0] = false;
        listener[0].onSharedPreferenceChanged(prefs, "unrelated");
        listener[0].onSharedPreferenceChanged(prefs, Prefs.TV_SEEK_PREVIEW);
        listener[0].onSharedPreferenceChanged(prefs, Prefs.TV_SEEK_PREVIEW);
        check(
                changes.equals(Arrays.asList(true, false)),
                "Disabling tears down one live preview and ignores unrelated notifications");
        first.close();
        changes.clear();
        TvSeekPreviewPreference next = new TvSeekPreviewPreference(prefs, changes::add);
        check(
                changes.isEmpty(),
                "Reopening a disabled player creates neither preview rail nor decoder");
        stored[0] = null;
        listener[0].onSharedPreferenceChanged(prefs, null);
        next.close();
        next.close();
        next.onSharedPreferenceChanged(prefs, Prefs.TV_SEEK_PREVIEW);
        check(
                listener[0] == null && changes.equals(Arrays.asList(true, false)),
                "Clearing the setting restores it and a retired session cannot restart");
    }

    private static void testDualStyleFramelessContracts() throws Exception {
        String chromeSrc = readJava("PlayerChrome.java");
        String controlsSrc = readJava("PlaybackControls.java");

        // Neither TV style wraps dock in TvGlassTier.createLiquidCapsule
        int style0Start = chromeSrc.indexOf("if (modernTv) {\n            fsBtn = null;");
        int style1Start =
                chromeSrc.indexOf("} else {\n            modernHeaderRow = null;", style0Start);
        int stateStart = chromeSrc.indexOf("state = new StateGlyph();", style1Start);
        check(
                style0Start > 0 && style1Start > style0Start && stateStart > style1Start,
                "PlayerChrome defines distinct Style 0 and Style 1 constructor blocks");
        String style0Block = chromeSrc.substring(style0Start, style1Start);
        String style1AndMobileBlock = chromeSrc.substring(style1Start, stateStart);
        check(
                !style0Block.contains("createLiquidCapsule")
                        && style0Block.contains("dock.setBackground(null)")
                        && style0Block.contains("dock.setClipToOutline(false)")
                        && style0Block.contains("UiCompat.setElevation(dock, 0)"),
                "Style 0 removes dock glass capsule, outline clip, and elevation shadow");
        check(
                !style1AndMobileBlock.contains("createLiquidCapsule")
                        && style1AndMobileBlock.contains("dock.setBackground(null)")
                        && style1AndMobileBlock.contains("dock.setClipToOutline(false)")
                        && style1AndMobileBlock.contains("UiCompat.setElevation(dock, 0)")
                        && style1AndMobileBlock.contains(
                                "chromeSurface(0xd81c1c22, 24, 0x2affffff)"),
                "Style 1 removes dock glass capsule while preserving mobile vertical dock");

        // Style 0 3-row floating structure + titleView hidden at top + progressOnlyMode keeps dock
        check(
                style0Block.contains("modernHeaderRow")
                        && style0Block.contains("modernProgressRow")
                        && style0Block.contains("dock.addView(modernHeaderRow")
                        && style0Block.contains("dock.addView(modernProgressRow")
                        && style0Block.contains("dock.addView(actionHost")
                        && style0Block.indexOf("dock.addView(modernHeaderRow")
                                < style0Block.indexOf("dock.addView(modernProgressRow")
                        && style0Block.indexOf("dock.addView(modernProgressRow")
                                < style0Block.indexOf("dock.addView(actionHost"),
                "Style 0 builds 3 floating bottom rows in order: header -> progress -> actionHost");
        check(
                chromeSrc.contains(
                                "if (modernTv) {\n                titleView.setVisibility(View.GONE);")
                        || chromeSrc.contains("titleView.setVisibility(View.GONE);"),
                "Style 0 hides top-left titleView so title is not duplicated");
        check(
                chromeSrc.contains("if (modernHeaderRow != null)")
                        && chromeSrc.contains(
                                "modernHeaderRow.setVisibility(resolved ? View.GONE : View.VISIBLE)")
                        && chromeSrc.contains("dock.setVisibility(View.VISIBLE);"),
                "Style 0 setProgressOnlyMode hides headerRow/actionHost while keeping progress row visible");

        // Style 0 & Style 1 icon/pill styling + tooltip gating + inverted vertical focus links
        check(
                controlsSrc.contains("Color.TRANSPARENT")
                        && controlsSrc.contains("1.12f")
                        && controlsSrc.contains("0x26ffffff")
                        && controlsSrc.contains("0xfff5f7fb")
                        && controlsSrc.contains("0xff14161b")
                        && controlsSrc.contains("1.07f")
                        && controlsSrc.contains("classicPillLabel("),
                "PlaybackControls styles Style 0 frameless icons (1.12f) and Style 1 translucent Chinese pills (0x26ffffff -> 0xfff5f7fb, 1.07f)");
        check(
                controlsSrc.contains(
                                "if (!modernTv\n                && a.playerChrome.dock != null")
                        && controlsSrc.contains(
                                "if (classicPillTextChanged && a.isTvDevice() && !modernTv && a.playerChrome != null) {\n            a.playerChrome.scheduleLayout();\n        }"),
                "PlaybackControls anchors Style 0 tooltip above focused button and re-layouts Style 1 dock when pill text changes");
        check(
                controlsSrc.contains(
                                "if (!modernTv) {\n            hideButtonTooltip(true);\n            return;\n        }")
                        && controlsSrc.contains(
                                "if (!modernTv\n                || !a.controlsVisible"),
                "PlaybackControls shows tooltips in Style 0 and suppresses redundant tooltips in Style 1");
        check(
                controlsSrc.contains(
                                "timeline.setNextFocusDownId(lastFocusedModernButton.getId());")
                        && controlsSrc.contains("cur.setNextFocusUpId(")
                        && controlsSrc.contains("cur.setNextFocusDownId(cur.getId());"),
                "PlaybackControls wires timeline above action row for both Style 0 and Style 1");
        check(
                PlaybackControls.isSeekTimelineFocusable(false, true, true)
                        && !PlaybackControls.isSeekTimelineFocusable(true, true, true)
                        && !PlaybackControls.isSeekTimelineFocusable(false, false, true)
                        && !PlaybackControls.isSeekTimelineFocusable(false, true, false),
                "PlaybackControls.isSeekTimelineFocusable excludes Live TV and hidden timeline/progress containers");
        int sleepLinkStart = controlsSrc.indexOf("private void syncSleepWarningTvFocusLinks(");
        int sleepLinkEnd = controlsSrc.indexOf("boolean canRunSkipCountdown(", sleepLinkStart);
        String sleepLinkBody =
                sleepLinkStart > 0 && sleepLinkEnd > sleepLinkStart
                        ? controlsSrc.substring(sleepLinkStart, sleepLinkEnd)
                        : "";
        check(
                sleepLinkBody.contains("boolean live = a.isLive();")
                        && sleepLinkBody.contains(
                                "a.playerChrome.progress.getVisibility() == View.VISIBLE")
                        && sleepLinkBody.contains("isSeekTimelineFocusable(")
                        && sleepLinkBody.contains(
                                "warningVisible, warningExtendId, timeline.getId()"),
                "PlaybackControls.syncSleepWarningTvFocusLinks excludes Live TV from hasTimeline and aligns timeline.getId() fallback");
    }

    private static void testClassicPillLabelsAndHeaderTitle() throws Exception {
        check(
                "播放".equals(TvPlayerToolbarOrder.classicPillLabel("play-pause", false, 1f, false))
                        && "暂停"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "play-pause", false, 1f, true))
                        && "选集"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "episodes", false, 1f, true))
                        && "频道"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "episodes", true, 1f, true))
                        && "下集"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "next-episode", false, 1f, true))
                        && "下台"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "next-episode", true, 1f, true))
                        && "线路"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "lines", false, 1f, true))
                        && "弹幕"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "danmaku", false, 1f, true))
                        && "音轨字幕"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "tracks", false, 1f, true))
                        && "倍速"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "speed", false, 1f, true))
                        && "1.5×"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "speed", false, 1.5f, true))
                        && "解码·MPV"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "decoder", false, 1f, true, 3))
                        && "节目单"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "epg", true, 1f, true))
                        && "更多"
                                .equals(
                                        TvPlayerToolbarOrder.classicPillLabel(
                                                "more", false, 1f, true)),
                "TvPlayerToolbarOrder.classicPillLabel resolves concise Chinese labels for Style 1");

        String hdr1 = PlayerChrome.formatStyle1HeaderTitle("庆余年", "第08集", "极速4K源", "4K专线");
        check(
                "庆余年 · 第08集".equals(hdr1) && !hdr1.contains("极速4K源") && !hdr1.contains("4K专线"),
                "formatStyle1HeaderTitle shows clean title · episode without site/line clutter");
        String hdrMovie = PlayerChrome.formatStyle1HeaderTitle("沙丘2", "正片", "蓝光仓", "蓝光仓");
        check(
                "沙丘2".equals(hdrMovie) && !hdrMovie.contains("蓝光仓"),
                "formatStyle1HeaderTitle collapses generic movie label and omits site/line name");

        // Skeuomorphic vector AV spec badge classification & display normalization
        check(
                TvSpecBadgeView.classifyKind("4K") == TvSpecBadgeView.KIND_4K_8K
                        && "4K UHD"
                                .equals(
                                        TvSpecBadgeView.formatDisplayText(
                                                "4K", TvSpecBadgeView.KIND_4K_8K))
                        && TvSpecBadgeView.classifyKind("DV · ATMOS")
                                == TvSpecBadgeView.KIND_DOLBY_VISION
                        && TvSpecBadgeView.shouldUseDoubleDEmblem(
                                "DV · ATMOS", TvSpecBadgeView.KIND_DOLBY_VISION)
                        && TvSpecBadgeView.classifyKind("HDR10+") == TvSpecBadgeView.KIND_HDR
                        && TvSpecBadgeView.classifyKind("AAC 2.0")
                                == TvSpecBadgeView.KIND_AUDIO_FORMAT
                        && "2.0".equals(TvSpecBadgeView.extractChannelLayout("AAC 2.0"))
                        && "7.1".equals(TvSpecBadgeView.extractChannelLayout("TRUEHD 7.1"))
                        && TvSpecBadgeView.classifyKind("1080P")
                                == TvSpecBadgeView.KIND_RESOLUTION_HD
                        && TvSpecBadgeView.classifyKind("HEVC") == TvSpecBadgeView.KIND_CODEC
                        && TvSpecBadgeView.isFramelessCinemaStyle()
                        && "3840×2160 · 4K".equals(PlayerChrome.formatResolutionSubline(3840, 2160))
                        && "1920×1080 · 1080P"
                                .equals(PlayerChrome.formatResolutionSubline(1920, 1080)),
                "TvSpecBadgeView renders frameless cinema logotypes with channel constellations & resolution subline");

        String chromeSrc = readJava("PlayerChrome.java");
        check(
                chromeSrc.contains("persistentTitleLogo = new TvArtisticTitleView(a)")
                        && chromeSrc.contains("modernTitleSlot.addView(cardTitleView")
                        && chromeSrc.contains("boolean eligible = !a.controlsVisible && a.prepared")
                        && chromeSrc.contains(
                                "actionHost.setGravity(Gravity.START | Gravity.CENTER_VERTICAL)")
                        && chromeSrc.contains("new TvSpecBadgeView(a, label, badgeUnit)"),
                "PlayerChrome separates the corner artwork from the HUD title, left-aligned actionHost, and skeuomorphic TvSpecBadgeView");
        check(
                chromeSrc.contains("modernHeaderRow = a.vertical();")
                        && chromeSrc.contains("modernHeaderRow.addView(modernTitleTopRow")
                        && chromeSrc.contains("modernHeaderRow.addView(modernEpisodeLabel")
                        && chromeSrc.indexOf("modernHeaderRow.addView(modernTitleTopRow")
                                < chromeSrc.indexOf("modernHeaderRow.addView(modernEpisodeLabel")
                        && chromeSrc.contains("modernEpisodeLabel.setSingleLine(false);")
                        && chromeSrc.contains("modernEpisodeLabel.setMaxLines(2);"),
                "Style 0 lifts artistic title above full-width multi-line route filename in modernHeaderRow");
    }

    private static void testHudBadgeFusionAndResolutionGate() {
        List<String> dvAtmos =
                PlayerChrome.buildHudBadgeLabels(
                        Arrays.asList("4K", "DOLBY VISION", "ATMOS", "HEVC", "MPV 播放"),
                        3840,
                        2160,
                        "4K REMUX 专线",
                        "S01E01.mkv",
                        false);
        check(
                dvAtmos.contains("4K")
                        && dvAtmos.contains("DV · ATMOS")
                        && dvAtmos.contains("REMUX")
                        && dvAtmos.contains("MPV 播放")
                        && dvAtmos.size() <= 6,
                "buildHudBadgeLabels produces colorful 4K + DV · ATMOS + REMUX + MPV 播放 cluster");

        // Actual stream 960x540 MUST override misleading "4K专线" line name
        List<String> fake4k =
                PlayerChrome.buildHudBadgeLabels(
                        Arrays.asList("H.264", "AAC 2.0", "原生播放"),
                        960,
                        540,
                        "超清4K专线",
                        "第01集",
                        false);
        check(
                fake4k.contains("SD") && !fake4k.contains("4K") && fake4k.contains("原生播放"),
                "buildHudBadgeLabels uses real video dimensions (SD) over misleading 4K line name");

        List<String> hdr10Plus =
                PlayerChrome.buildHudBadgeLabels(
                        Arrays.asList("1080P", "HDR10+", "TRUEHD 7.1", "AV1", "原生播放"),
                        1920,
                        1080,
                        "原盘直连",
                        "第03集",
                        false);
        check(
                hdr10Plus.contains("1080P")
                        && hdr10Plus.contains("HDR10+")
                        && hdr10Plus.contains("TRUEHD 7.1")
                        && hdr10Plus.contains("AV1")
                        && hdr10Plus.contains("原生播放"),
                "buildHudBadgeLabels preserves HDR10+, channel-enriched TRUEHD 7.1, AV1, and engine");

        List<String> hlgStream =
                PlayerChrome.buildHudBadgeLabels(
                        Arrays.asList("1080P", "HLG HDR", "AAC 2.0", "原生播放"),
                        1920,
                        1080,
                        "",
                        "",
                        true);
        check(
                hlgStream.contains("HLG")
                        && !hlgStream.contains("HDR")
                        && hlgStream.contains("1080P")
                        && hlgStream.contains("AAC 2.0")
                        && hlgStream.contains("原生播放"),
                "buildHudBadgeLabels resolves HLG HDR to HLG instead of generic HDR");

        List<String> vp9DdStream =
                PlayerChrome.buildHudBadgeLabels(
                        Arrays.asList("4K", "VP9", "DD 5.1", "MPV 播放"), 3840, 2160, "", "", false);
        check(
                vp9DdStream.contains("4K")
                        && vp9DdStream.contains("VP9")
                        && vp9DdStream.contains("DD 5.1")
                        && vp9DdStream.contains("MPV 播放"),
                "buildHudBadgeLabels preserves VP9 codec and space-separated DD 5.1 audio badge");

        List<String> liveFallback =
                PlayerChrome.buildHudBadgeLabels(Collections.emptyList(), 0, 0, "", "", true);
        check(
                liveFallback.equals(Collections.singletonList("直播频道")),
                "buildHudBadgeLabels falls back to 直播频道 when live metadata is empty");
    }

    private static void testHdrRedrawSuppression() throws Exception {
        check(
                PlayerChrome.shouldSuppressLiveHudRedraws(true, true, false)
                        && !PlayerChrome.shouldSuppressLiveHudRedraws(true, true, true)
                        && !PlayerChrome.shouldSuppressLiveHudRedraws(true, false, false)
                        && !PlayerChrome.shouldSuppressLiveHudRedraws(false, true, false),
                "shouldSuppressLiveHudRedraws suppresses TV HDR redraws only when controls are hidden");
        check(
                PlayerChrome.shouldShowTvTopRightHud(true, true, false, false)
                        && !PlayerChrome.shouldShowTvTopRightHud(true, true, true, false)
                        && !PlayerChrome.shouldShowTvTopRightHud(true, true, false, true),
                "shouldShowTvTopRightHud hides top-right HUD in miniMode and when controls are visible");
        check(
                PlayerChrome.shouldBringTopRightHudToFront(true, true, true, false)
                        && !PlayerChrome.shouldBringTopRightHudToFront(true, false, true, false)
                        && !PlayerChrome.shouldBringTopRightHudToFront(true, false, true, true)
                        && PlayerChrome.shouldBringTopRightHudToFront(true, false, false, false)
                        && !PlayerChrome.shouldBringTopRightHudToFront(true, false, false, true)
                        && !PlayerChrome.shouldBringTopRightHudToFront(false, true, false, false),
                "shouldBringTopRightHudToFront skips 1Hz bringToFront when HDR controls are hidden");
        check(
                PlayerChrome.shouldRefreshHudText("00:00/--:--", "00:01/01:20", true)
                        && PlayerChrome.shouldRefreshHudText("23:59", "00:00", true)
                        && PlayerChrome.shouldRefreshHudText("12:10", "12:10", false)
                        && !PlayerChrome.shouldRefreshHudText("12:10", "12:10", true)
                        && !PlayerChrome.shouldRefreshHudText("LIVE/", "LIVE/", true),
                "Top-right HUD advances elapsed time and wall minutes, and skips unchanged text");

        String chromeSrc = readJava("PlayerChrome.java");
        String controlsSrc = readJava("PlaybackControls.java");
        int syncClockStart = chromeSrc.indexOf("void syncClockViews()");
        int syncClockEnd = chromeSrc.indexOf("void syncSleepHudPill(", syncClockStart);
        String syncClockBody =
                syncClockStart > 0 && syncClockEnd > syncClockStart
                        ? chromeSrc.substring(syncClockStart, syncClockEnd)
                        : "";
        String clockCalls = syncClockBody.replaceAll("\\s+", "");
        int suppressIdx =
                clockCalls.indexOf(
                        "shouldSuppressLiveHudRedraws(true,hdrSurfaceActive,a.controlsVisible);");
        int bringIdx = clockCalls.indexOf("tvTopRightHud.bringToFront()");
        check(
                chromeSrc.contains("shouldRefreshHudText(lastHudProgressKey, key,")
                        && clockCalls.contains("shouldRefreshHudText(lastPersistentClockText,now,")
                        && clockCalls.contains("wasHudHidden||(hudProgressView")
                        && suppressIdx > 0
                        && bringIdx > suppressIdx
                        && syncClockBody.contains("shouldBringTopRightHudToFront(")
                        && chromeSrc.contains("if (showHud && !suppressLiveHud) {")
                        && controlsSrc.contains("shouldSuppressLiveHudRedraws("),
                "Both visible labels use value changes on HDR and SDR, while layer reordering remains suppressed on HDR");
    }

    private static void testRemovedDanmuToolbarAction() throws Exception {
        for (boolean modern : new boolean[] {false, true}) {
            java.util.List<String> order = TvPlayerToolbarOrder.resolveOrder("", modern, false);
            order.remove(TvPlayerToolbarOrder.KEY_DANMAKU);
            String saved = TvPlayerToolbarOrder.mergeEditedOrder("", order, modern);
            for (boolean multi : new boolean[] {false, true}) {
                java.util.List<String> mounted =
                        TvPlayerToolbarOrder.visibleOrderForSession(saved, modern, false, multi);
                check(
                        !mounted.contains(TvPlayerToolbarOrder.KEY_DANMAKU)
                                && mounted.contains(TvPlayerToolbarOrder.KEY_MORE),
                        "Removed danmu stays out of saved TV toolbar for modern="
                                + modern
                                + ", multi="
                                + multi);
            }
        }
        String controls = readJava("PlaybackControls.java").replaceAll("\\s+", "");
        check(
                !controls.contains("registerHiddenAction(TvPlayerToolbarOrder.KEY_DANMAKU")
                        && controls.contains(
                                "!renderedTvToolbarOrder.equals(TvPlayerToolbarOrder.saved(")
                        && controls.contains("buttons.get(key)!=anchor")
                        && controls.contains(
                                "actions.add(()->danmaku(()->more(danmuFallbackIdx)))"),
                "Reopening the toolbar reconciles its saved arrangement and only current buttons own tooltips");
    }

    private static void testStartSpecBannerMiniModeAndStagger() throws Exception {
        check(
                !StartSpecBanner.shouldRevealOnControlsHidden(false, true, true, true)
                        && StartSpecBanner.shouldRevealOnControlsHidden(false, true, true, false)
                        && !StartSpecBanner.shouldRevealOnControlsHidden(true, true, true, false)
                        && !StartSpecBanner.shouldRevealOnControlsHidden(false, false, true, false),
                "StartSpecBanner.shouldRevealOnControlsHidden blocks reveal during miniMode or visible controls");
        check(
                StartSpecBanner.shouldDeferReveal(true)
                        && !StartSpecBanner.shouldDeferReveal(false),
                "StartSpecBanner.shouldDeferReveal contract preserved");
        int[] hidden = StartSpecBanner.computeSafeMargins(40, 24, 120, false, 1.0f);
        int[] visible = StartSpecBanner.computeSafeMargins(40, 24, 120, true, 1.0f);
        check(
                hidden[0] == 52 && hidden[1] == 36 && visible[1] == 130,
                "StartSpecBanner.computeSafeMargins preserves anti-overlap margins");

        String bannerSrc = readJava("hud/StartSpecBanner.java");
        check(
                bannerSrc.contains("!controlsVisible && pendingReveal")
                        && bannerSrc.contains("setMiniModeSuppressed(")
                        && bannerSrc.contains(
                                "if (scheduledReveal) {\n                pendingReveal = true;\n            }")
                        && bannerSrc.contains(
                                "if (miniModeSuppressed) {\n            pendingReveal = true;\n            cancel();\n            return;\n        }"),
                "StartSpecBanner preserves !controlsVisible && pendingReveal, preserves scheduledReveal across miniMode suppression, and enforces miniModeSuppressed");
    }

    private static void testHeadingBottomResolutionAndRelayoutOrder() throws Exception {
        check(
                PlayerChrome.resolveHeadingBottomPx(0, 24, 22, 84, true) == 130
                        && PlayerChrome.resolveHeadingBottomPx(130, 24, 22, 84, true) == 130
                        && PlayerChrome.resolveHeadingBottomPx(130, 24, 22, 84, false) == 24,
                "PlayerChrome.resolveHeadingBottomPx uses pre-layout measured height and avoids double-counting safeTop");

        String chromeSrc = readJava("PlayerChrome.java");
        String ctrlSrc = readJava("PlaybackController.java");
        int relayoutStart = chromeSrc.indexOf("void relayout()");
        int relayoutEnd = chromeSrc.indexOf("applyLoadingCardBounds(width);", relayoutStart);
        String relayoutBody =
                relayoutStart > 0 && relayoutEnd > relayoutStart
                        ? chromeSrc.substring(relayoutStart, relayoutEnd)
                        : "";
        int lastHeadingRef = relayoutBody.lastIndexOf("heading,");
        int syncBannerCall = relayoutBody.indexOf("syncStartSpecBannerSafeLayout(safe);");
        check(
                relayoutStart > 0 && lastHeadingRef > 0 && syncBannerCall > lastHeadingRef,
                "PlayerChrome.relayout invokes syncStartSpecBannerSafeLayout(safe) AFTER all place(heading, ...) calls");
        check(
                chromeSrc.contains("heading.addOnLayoutChangeListener(")
                        && chromeSrc.contains("startSpecBanner.setMiniModeSuppressed(a.miniMode);")
                        && chromeSrc.contains(
                                "if (!a.miniMode) {\n                startSpecBanner.onControlsVisibilityChanged(a.controlsVisible);"),
                "PlayerChrome attaches OnLayoutChangeListener to heading and guards StartSpecBanner on !a.miniMode");
        int minStart = ctrlSrc.indexOf("static void minimizePlayback(");
        int expStart = ctrlSrc.indexOf("static void expandPlayback(");
        String minBody = ctrlSrc.substring(minStart, expStart);
        String expBody = ctrlSrc.substring(expStart, ctrlSrc.indexOf("static void playerPage("));
        check(
                minBody.contains("setMiniModeSuppressed(true)")
                        && minBody.indexOf("setMiniModeSuppressed(true)")
                                < minBody.indexOf("showControls(a, false)")
                        && expBody.contains("setMiniModeSuppressed(false)"),
                "PlaybackController.minimizePlayback suppresses StartSpecBanner before showControls(a, false) and expandPlayback restores it");
    }

    private static void testMiniDetailsScaleClearancesAndPinning() throws Exception {
        float[] scales = new float[] {2.0f, 2.2f, 2.4f};
        float[] screenHeightsDp = new float[] {540f, 490.9f, 450f};
        for (int i = 0; i < scales.length; i++) {
            float d = scales[i];
            int minClear = MiniDetails.computeTopBarClearancePx(0, d);
            int measuredTopBar = Math.round(74f * d);
            int dynClear = MiniDetails.computeTopBarClearancePx(measuredTopBar, d);
            int pad4 = Math.max(1, Math.round(4f * d));
            check(
                    minClear >= Math.round(MiniDetails.TOP_BAR_CLEARANCE_DP * d)
                            && dynClear >= measuredTopBar + pad4,
                    "MiniDetails topBar clearance exceeds topBar + 4dp at density=" + d);

            int showcaseDp = MiniDetails.computeShowcaseHeightDp(screenHeightsDp[i], 68);
            float heroAvailDp = screenHeightsDp[i] - 68f - showcaseDp;
            check(
                    showcaseDp >= 92 && heroAvailDp >= 260f,
                    "MiniDetails showcase ("
                            + showcaseDp
                            + "dp) leaves >=260dp for hero at viewport="
                            + screenHeightsDp[i]
                            + "dp");
        }

        String miniSrc = readJava("MiniDetails.java");
        check(
                miniSrc.contains("page.addView(topBar")
                        && !miniSrc.contains("content.addView(topBar")
                        && miniSrc.contains("listLp.topMargin = initialClearancePx")
                        && miniSrc.contains("topBar.addOnLayoutChangeListener(")
                        && miniSrc.contains("OnGlobalFocusChangeListener")
                        && miniSrc.contains("setMiniModeSuppressed(true)")
                        && miniSrc.contains("getContentRoot()")
                        && miniSrc.contains("getTopBar()")
                        && MiniDetails.INLINE_EPISODES_COLLAPSED
                        && "mini-episodes-trigger".equals(MiniDetails.TAG_EPISODES_TRIGGER)
                        && "mini-seasons-trigger".equals(MiniDetails.TAG_SEASONS_TRIGGER),
                "MiniDetails pins topBar outside TvScrollView with scrim, focus-scroll sync, and R4 constants intact");
    }

    private static void testProtectedBoundariesAndTvBackGuard() throws Exception {
        String chromeSrc = readJava("PlayerChrome.java");
        String controlsSrc = readJava("PlaybackControls.java");

        // "player-back" must exist ONLY inside if (!a.isTvDevice())
        int firstBack = chromeSrc.indexOf("\"player-back\"");
        int secondBack = chromeSrc.indexOf("\"player-back\"", firstBack + 1);
        int nonTvGuard = chromeSrc.lastIndexOf("if (!a.isTvDevice())", firstBack);
        int elseBranch = chromeSrc.indexOf("} else {", nonTvGuard);
        check(
                firstBack > 0
                        && secondBack < 0
                        && nonTvGuard > 0
                        && firstBack < elseBranch
                        && chromeSrc
                                .substring(elseBranch, elseBranch + 140)
                                .contains("backBtn = null;"),
                "PlayerChrome creates player-back strictly inside !a.isTvDevice() and nulls it on TV");

        // Protected methods for R4 & R6
        check(
                controlsSrc.contains("void chooseLine()")
                        && controlsSrc.contains("void chooseLine(Runnable onCancelBack)")
                        && controlsSrc.contains("a.chooseLiveChannel();")
                        && controlsSrc.contains("if (live)"),
                "PlaybackControls preserves R4 chooseLine and R6 chooseLiveChannel boundaries");
    }
}
