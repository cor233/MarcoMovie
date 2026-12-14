package com.pilipala.marcomovie;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import org.json.JSONObject;

/**
 * Pure-JVM regression suite covering the 4 real-device mobile playback & episode UI bugfixes:
 * 1. Dolby Vision color accuracy (MPV libplacebo mediacodec-copy + target-colorspace-hint=no +
 *    colormatrix=dolbyvision + DV5 direct-to-MPV routing skipping SystemPlayer + HDR base-layer
 *    normalization).
 * 2. Episode number tile tap bounce vertical clipping prevention.
 * 3. Zero-stall live MoviePlayer handoff across portrait inline <-> landscape fullscreen.
 * 4. Zero drama title flashing during player engine switches (in-place engine swap + manual
 *    fallback-flag clearing + PlayerChrome relayout/status stability + ClearLogo preservation).
 */
public final class MobilePlaybackBugfixChecks {
    private static int passed = 0;

    private static void check(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("FAILED: " + label);
        }
        passed++;
    }

    private static String readUtf8(File file) throws Exception {
        return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
    }

    public static void main(String[] args) throws Exception {
        File repoRoot = args.length > 0 ? new File(args[0]) : new File(".");
        File srcRoot = new File(repoRoot, "android-mobile/src/main/java/com/pilipala/marcomovie");

        testBug1DolbyVisionColorAndRouting(srcRoot);
        testBug2EpisodeNumberBounceClipping(srcRoot);
        testBug3SeamlessFullscreenInlineHandoff(srcRoot);
        testBug4NoTitleFlashOnEngineSwitch(srcRoot);
        testBug5QuarkDeadProxyAndInlineFallback(srcRoot);
        testBug6DolbyVisionFrame0ShaderAndProactiveRouting(repoRoot, srcRoot);
        testBug7BlurayIsoProxyAndNetdiskRecovery(srcRoot);
        testBug8WatermarkHudAndRecentIssues(srcRoot);

        System.out.println("MobilePlaybackBugfixChecks OK (" + passed + " checks passed)");
    }

    private static void testBug1DolbyVisionColorAndRouting(File srcRoot) throws Exception {
        // MPV Android OpenGL ES swapchain policy: no EGL PQ passthrough -> always mediacodec-copy
        // & target-colorspace-hint=no & hdr-compute-peak=no so libplacebo reshapes DV accurately.
        check(
                !MpvPlayer.supportsAndroidEglHdrPassthrough(),
                "Bug1: Android gpu-context=android + opengl-es=yes reports no EGL HDR passthrough");
        check(
                "no".equals(MpvPlayer.resolveTargetColorspaceHint(false)),
                "Bug1: target-colorspace-hint is 'no' when EGL HDR passthrough is absent");
        check(
                "yes".equals(MpvPlayer.resolveTargetColorspaceHint(true)),
                "Bug1: target-colorspace-hint is 'yes' only when EGL HDR passthrough is true");
        check(
                "no".equals(MpvPlayer.resolveHdrComputePeak(true))
                        && "no".equals(MpvPlayer.resolveHdrComputePeak(false)),
                "Bug1: hdr-compute-peak disabled on Android 32-bit and 64-bit GLES");
        check(
                "mediacodec-copy"
                        .equals(
                                MpvPlayer.resolveAndroidHwdecMode(
                                        0, false, true, false, "", "hevc")),
                "Bug1: MPV Android HDR/DV tone-mapping selects mediacodec-copy (never zero-copy)");
        check(
                "no".equals(MpvPlayer.resolveAndroidHwdecMode(2, false, true, false, "", "hevc")),
                "Bug1: MPV software mode still resolves to hwdec=no");

        // MPV colormatrix=dolbyvision detection (FFmpeg reports video-codec=hevc for DV!)
        check(
                MpvPlayer.isDolbyVisionColorMatrix("dolbyvision")
                        && MpvPlayer.isDolbyVisionColorMatrix("DOVI")
                        && !MpvPlayer.isDolbyVisionColorMatrix("bt.2020-ncl"),
                "Bug1: isDolbyVisionColorMatrix detects dolbyvision/dovi accurately");
        check(
                MpvPlayer.isHdrGammaOrCodec("sdr", "hevc", "dolbyvision"),
                "Bug1: isHdrGammaOrCodec detects DV from colormatrix even with video-codec=hevc");
        check(
                "video/dolby-vision".equals(MpvPlayer.normalizeVideoMime("hevc", "dolbyvision")),
                "Bug1: normalizeVideoMime reports video/dolby-vision for dolbyvision colormatrix");
        List<String> dvBadges =
                MpvPlayer.buildMediaBadges(
                        3840, 2160, "hevc", "eac3", "pq", "dolbyvision", "mediacodec-copy", false);
        check(
                dvBadges.contains("DOLBY VISION") && dvBadges.contains("4K"),
                "Bug1: MPV badges show DOLBY VISION when colormatrix=dolbyvision");

        // DV Profile 5 fullscreen fallback must skip HW retry, SW fallback, AND SystemPlayer,
        // jumping straight to MPV libplacebo!
        JSONObject dv5FsMedia = new JSONObject();
        PlaybackController.FullscreenFallbackAction dv5FsAction =
                PlaybackController.decideFullscreenKernelFallback(
                        false,
                        4001,
                        0,
                        PlaybackController.ENGINE_MEDIA3,
                        dv5FsMedia,
                        true,
                        2,
                        12000,
                        12000,
                        0,
                        true,
                        true);
        check(
                dv5FsAction.action
                                == PlaybackController.FullscreenFallbackAction.ACTION_MEDIA3_TO_MPV
                        && dv5FsMedia.optBoolean(PlaybackController.MEDIA_KEY_TRY_MPV_FALLBACK)
                        && dv5FsMedia.optBoolean(
                                PlaybackController.MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI)
                        && !dv5FsMedia.optBoolean("_systemFallback")
                        && !dv5FsMedia.optBoolean("_softwareFallback"),
                "Bug1: fullscreen DV5 skips SystemPlayer & SW, jumps directly to MPV with software DOVI flag");

        // DV Profile 5 inline fallback must also skip SW and SystemPlayer, jumping straight to MPV!
        JSONObject dv5InlineMedia = new JSONObject();
        String dv5InlineReason =
                PlaybackController.advanceFallbackPlan(
                        dv5InlineMedia,
                        PlaybackController.ENGINE_MEDIA3,
                        false,
                        true,
                        true,
                        false,
                        true);
        PlaybackController.EnginePlan dv5InlinePlan =
                PlaybackController.planEngine(
                        PlaybackController.ENGINE_MEDIA3, dv5InlineMedia, true);
        check(
                dv5InlineReason != null
                        && dv5InlinePlan.engine == PlaybackController.ENGINE_MPV
                        && dv5InlineMedia.optBoolean(
                                PlaybackController.MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI)
                        && !dv5InlineMedia.optBoolean("_systemFallback")
                        && !dv5InlineMedia.optBoolean("_softwareFallback"),
                "Bug1: inline 7-arg advanceFallbackPlan routes DV5 straight to MPV with software DOVI flag");

        // Android hevc_mediacodec strips DV RPUs & turns Profile 5 purple/blue -> auto hwdec=no!
        check(
                MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                5,
                                "bt.2020-ncl",
                                "bt.2020",
                                "bt.1886",
                                "full",
                                "nv12",
                                "mediacodec-copy",
                                false)
                        && MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                8,
                                "bt.2020-ncl",
                                "bt.2020",
                                "pq",
                                "limited",
                                "nv12",
                                "mediacodec-copy",
                                false)
                        && MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                -1,
                                "bt.2020-ncl",
                                "bt.2020",
                                "bt.1886",
                                "full",
                                "nv12",
                                "mediacodec-copy",
                                false)
                        && MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                -1,
                                "dolbyvision",
                                "bt.2020",
                                "pq",
                                "full",
                                "nv12",
                                "mediacodec-copy",
                                false)
                        && MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                -1, "", "", "", "", "", "mediacodec-copy", true),
                "Bug1: requiresSoftwareDecodeForDolbyVision triggers hwdec=no for DV5, DV7/8 on mediacodec, and stripped DV5 nv12+bt.2020+bt.1886+full signature");
        check(
                !MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                -1,
                                "bt.709",
                                "bt.709",
                                "bt.1886",
                                "limited",
                                "nv12",
                                "mediacodec-copy",
                                false)
                        && !MpvPlayer.requiresSoftwareDecodeForDolbyVision(
                                -1,
                                "bt.2020-ncl",
                                "bt.2020",
                                "pq",
                                "limited",
                                "nv12",
                                "mediacodec-copy",
                                false),
                "Bug1: requiresSoftwareDecodeForDolbyVision keeps HW decode for standard SDR and non-DV HDR10");

        // Static wiring checks for MPV / MoviePlayer / PlaybackController / DecoderRenderersFactory
        String mpvSrc = readUtf8(new File(srcRoot, "MpvPlayer.java"));
        check(
                mpvSrc.contains("observeProperty(\"video-params/colormatrix\"")
                        && mpvSrc.contains("current-tracks/video/dolby-vision-profile")
                        && mpvSrc.contains("MPVLib.setPropertyString(\"hwdec\", \"no\")")
                        && mpvSrc.contains("public boolean outputsHdrSurface()")
                        && mpvSrc.contains("resolveTargetColorspaceHint(eglHdrPassthrough)")
                        && mpvSrc.contains("ensureDolbyVisionPipeline()"),
                "Bug1 wiring: MpvPlayer observes DV profile + colormatrix, switches to hwdec=no for DV, disables EGL HDR hint");

        String pcSrc = readUtf8(new File(srcRoot, "PlaybackController.java"));
        check(
                pcSrc.contains("outputsHdrSurface()"),
                "Bug1 wiring: PlaybackController checks mp.outputsHdrSurface() before window COLOR_MODE_HDR");

        String decSrc = readUtf8(new File(srcRoot, "DecoderRenderersFactory.java"));
        check(
                decSrc.contains("forceHdr10Base") && decSrc.contains("Prefs.VIDEO_OUTPUT"),
                "Bug1 wiring: DecoderRenderersFactory enforces HDR10/HLG base layer and TextureView SDR tone-map");
    }

    private static void testBug2EpisodeNumberBounceClipping(File srcRoot) throws Exception {
        // 48dp at 3x = 144px; popBounce max 1.24x overflows +12% (~17.3px) per side -> pad >= 20px
        int pad3x = MobileDetailScreen.computeEpisodePillBouncePadPx(144, 3.0f);
        int pad2x = MobileDetailScreen.computeEpisodePillBouncePadPx(96, 2.0f);
        check(
                pad3x >= 20 && pad2x >= 14,
                "Bug2: computeEpisodePillBouncePadPx reserves >=14% vertical bounce headroom (got "
                        + pad3x
                        + "px@3x, "
                        + pad2x
                        + "px@2x)");

        String detailSrc = readUtf8(new File(srcRoot, "MobileDetailScreen.java"));
        check(
                detailSrc.contains("vg.setClipChildren(false)")
                        && detailSrc.contains("vg.setClipToPadding(false)")
                        && detailSrc.contains("disableClippingCompat(numScroll)")
                        && detailSrc.contains("disableClippingCompat(numRow)")
                        && detailSrc.contains("numScroll.setPadding(a.dp(4), numBouncePadV")
                        && detailSrc.contains("disableClippingCompat(bodyHost)")
                        && detailSrc.contains("disableClippingCompat(grid)"),
                "Bug2 wiring: MobileDetailScreen disables clipping & adds vertical bounce padding on episode rows");

        String sheetSrc = readUtf8(new File(srcRoot, "InlineDetailSheet.java"));
        check(
                sheetSrc.contains("contentScroll.setClipChildren(false)")
                        && sheetSrc.contains("contentScroll.setClipToPadding(false)"),
                "Bug2 wiring: InlineDetailSheet contentScroll disables child/padding clipping");
    }

    private static void testBug3SeamlessFullscreenInlineHandoff(File srcRoot) throws Exception {
        check(
                !PlaybackController.canHandoffLivePlayer(null, true),
                "Bug3: canHandoffLivePlayer rejects null player");

        String inlineSrc = readUtf8(new File(srcRoot, "MobileInlinePlayer.java"));
        check(
                inlineSrc.contains("void adoptLivePlayer(")
                        && inlineSrc.contains("detachForFullscreenHandoff(")
                        && inlineSrc.contains("a.pendingLiveHandoff = handoff;"),
                "Bug3 wiring: MobileInlinePlayer supports bidirectional live MoviePlayer handoff");

        int adoptIdx = inlineSrc.indexOf("void adoptLivePlayer(");
        int adoptEnd = inlineSrc.indexOf("boolean acceptsResolved(", adoptIdx);
        check(
                adoptIdx > 0
                        && adoptEnd > adoptIdx
                        && !inlineSrc
                                .substring(adoptIdx, adoptEnd)
                                .contains("ENGINE_CREATION_COUNT.incrementAndGet()"),
                "Bug3 invariant: adoptLivePlayer never creates a new player engine");

        String pcSrc = readUtf8(new File(srcRoot, "PlaybackController.java"));
        check(
                pcSrc.contains("adoptLiveHandoffInFullscreen(")
                        && pcSrc.contains("consumeMatchingLiveHandoff(")
                        && pcSrc.contains("inline.adoptLivePlayer(")
                        && pcSrc.contains("controls.prepared(true);"),
                "Bug3 wiring: PlaybackController adopts live player in fullscreen and hands off back to inline without release/seek");

        String mainSrc = readUtf8(new File(srcRoot, "MainActivity.java"));
        check(
                mainSrc.contains("pendingLiveHandoff == null"),
                "Bug3 wiring: MainActivity.open bypasses blocking detailToPlayer transition during live handoff");

        String detailSrc = readUtf8(new File(srcRoot, "MobileDetailScreen.java"));
        check(
                detailSrc.contains("inlineSheetRef[0].getParent() == stageFrame")
                        && detailSrc.contains(
                                "rebindLiveInlinePlayer(a, inlineSlot, targetInlineW"),
                "Bug3 wiring: MobileDetailScreen preserves inline SurfaceView in place on orientation settle");

        // Bug3 + DV5 continuity: MpvPlayer uses TextureView + RetainedSurface handoff so toggling
        // portrait inline <-> landscape fullscreen never triggers vo="null" / HEVC decoder flush /
        // Dolby Vision RPU wipe, while Media3 retains SurfaceView for hardware HDR10 passthrough.
        check(
                !PlaybackController.shouldUseCompatibleVideoOutput(0, false, false),
                "Bug3+DV5: Media3 default HW playback stays on SurfaceView for HDR10 passthrough");
        check(
                PlaybackController.shouldUseCompatibleVideoOutput(1, false, false)
                        && PlaybackController.shouldUseCompatibleVideoOutput(0, true, false)
                        && PlaybackController.shouldUseCompatibleVideoOutput(0, false, true),
                "Bug3+DV5: MPV / software / explicit compatible mode uses transferable TextureView");

        String voSrc = readUtf8(new File(srcRoot, "VideoOutput.java"));
        check(
                voSrc.contains("static final class RetainedSurface")
                        && voSrc.contains("RetainedSurface detachTextureForHandoff()")
                        && voSrc.contains("texture.setSurfaceTexture(adopted.surfaceTexture)")
                        && voSrc.contains("return false;"),
                "Bug3+DV5 wiring: VideoOutput detaches and adopts live SurfaceTexture without destroying Surface");
        check(
                inlineSrc.contains("surfaceView.detachTextureForHandoff()")
                        && inlineSrc.contains("new VideoOutput(a, true, retainedSurface)")
                        && inlineSrc.contains("preserveTextureForReparent()")
                        && inlineSrc.contains("restoreTextureAfterReparent(")
                        && detailSrc.contains("a.inlinePlayer.preserveTextureForReparent()")
                        && detailSrc.contains("a.inlinePlayer.restoreTextureAfterReparent(")
                        && pcSrc.contains("a.playbackControls.surface.detachTextureForHandoff()")
                        && pcSrc.contains("new VideoOutput(a, useCompatibleOutput, adoptedSurface)")
                        && pcSrc.contains("retainedSurface.releaseIfUnconsumed()"),
                "Bug3+DV5 wiring: Bidirectional MpvPlayer handoff & rotation reparenting transfer live SurfaceTexture without vo=null");
    }

    private static void testBug4NoTitleFlashOnEngineSwitch(File srcRoot) throws Exception {
        JSONObject dirty = new JSONObject();
        dirty.put("_hwRetry", true);
        dirty.put("_softwareFallback", true);
        dirty.put("_fallbackMode", 2);
        dirty.put("_systemFallback", true);
        dirty.put(PlaybackController.MEDIA_KEY_TRY_MPV_FALLBACK, true);
        dirty.put("_mpvFallback", true);
        dirty.put(PlaybackController.MEDIA_KEY_SINGLE_PLAY_FALLBACK_FROM_MPV, true);
        dirty.put(PlaybackController.MEDIA_KEY_DIRECT_URL_FALLBACK, true);
        dirty.put("_eofReconnectCount", 2);
        dirty.put("_ioReconnectCount", 1);
        PlaybackController.clearAllManualSwitchFlags(dirty);
        check(
                !dirty.has("_hwRetry")
                        && !dirty.has("_softwareFallback")
                        && !dirty.has("_fallbackMode")
                        && !dirty.has("_systemFallback")
                        && !dirty.has(PlaybackController.MEDIA_KEY_TRY_MPV_FALLBACK)
                        && !dirty.has("_mpvFallback")
                        && !dirty.has(PlaybackController.MEDIA_KEY_SINGLE_PLAY_FALLBACK_FROM_MPV)
                        && !dirty.has(PlaybackController.MEDIA_KEY_DIRECT_URL_FALLBACK)
                        && !dirty.has("_eofReconnectCount")
                        && !dirty.has("_ioReconnectCount"),
                "Bug4: clearAllManualSwitchFlags removes all stale fallback and retry flags");

        // After clearing stale flags, manual switch to MPV or Media3 is honored cleanly
        PlaybackController.EnginePlan afterClearMpv =
                PlaybackController.planEngine(PlaybackController.ENGINE_MPV, dirty, true);
        PlaybackController.EnginePlan afterClearExo =
                PlaybackController.planEngine(PlaybackController.ENGINE_MEDIA3, dirty, true);
        check(
                afterClearMpv.engine == PlaybackController.ENGINE_MPV
                        && afterClearExo.engine == PlaybackController.ENGINE_MEDIA3,
                "Bug4: manual engine choice is respected with zero stale-flag override");

        String controlsSrc = readUtf8(new File(srcRoot, "PlaybackControls.java"));
        check(
                controlsSrc.contains("PlaybackController.clearAllManualSwitchFlags(")
                        && controlsSrc.contains("PlaybackController.swapFullscreenPlayerInPlace(")
                        && controlsSrc.contains("void replaceSurface(VideoOutput nextSurface)"),
                "Bug4 wiring: PlaybackControls.reload swaps engine in place without tearing down PlayerChrome");

        String chromeSrc = readUtf8(new File(srcRoot, "PlayerChrome.java"));
        check(
                chromeSrc.contains("setTextSizeSpIfChanged(")
                        && chromeSrc.contains("overlay.getPaddingLeft() != safe.left")
                        && chromeSrc.contains("boolean headingSteady =")
                        && chromeSrc.contains(
                                "if (!nextHeaderTitle.contentEquals(titleView.getText()))"),
                "Bug4 wiring: PlayerChrome guards titleView textSize/text, overlay padding, and heading animation");

        String titleViewSrc = readUtf8(new File(srcRoot, "MobileArtisticTitleView.java"));
        check(
                titleViewSrc.contains("workKey.equals(this.boundWorkKey)")
                        && titleViewSrc.contains("showingClearLogo"),
                "Bug4 wiring: MobileArtisticTitleView preserves ClearLogo across same-work relayouts");
    }

    private static void testBug5QuarkDeadProxyAndInlineFallback(File srcRoot) throws Exception {
        Cms.Site site = new Cms.Site();
        site.api = "csp_WoGGGuard";

        // 1. Proxied loopback URL (/kcache/) bypasses local cache before renewing or failing
        Cms.Episode epCache = new Cms.Episode();
        epCache.url = "https://media.fixture.invalid/original.mkv";
        epCache.media = new JSONObject();
        int r1 =
                MobileInlinePlayer.decideNetdiskStreamRecovery(
                        site,
                        epCache,
                        PlaybackController.ENGINE_IJK,
                        true,
                        true,
                        true,
                        false,
                        false);
        check(
                r1 == MobileInlinePlayer.NETDISK_RECOVERY_RETRY_STREAM
                        && epCache.media.optBoolean(
                                PlaybackController.MEDIA_KEY_DIRECT_URL_FALLBACK),
                "Bug5: inline netdisk error on loopback cache switches to direct URL first");

        // 2. Secondary quality array advances before re-resolving
        Cms.Episode epMulti = new Cms.Episode();
        epMulti.url = "http://127.0.0.1:6677/dead";
        epMulti.media =
                new JSONObject()
                        .put(
                                "qualities",
                                new org.json.JSONArray()
                                        .put(
                                                new JSONObject()
                                                        .put("name", "代理原画")
                                                        .put("url", "http://127.0.0.1:6677/dead"))
                                        .put(
                                                new JSONObject()
                                                        .put("name", "直连原画")
                                                        .put(
                                                                "url",
                                                                "https://cdn.example.invalid/direct.mkv")));
        int r2 =
                MobileInlinePlayer.decideNetdiskStreamRecovery(
                        site,
                        epMulti,
                        PlaybackController.ENGINE_IJK,
                        true,
                        true,
                        false,
                        false,
                        false);
        check(
                r2 == MobileInlinePlayer.NETDISK_RECOVERY_RETRY_STREAM
                        && epMulti.media.optInt("_qualityIdx", 0) == 1
                        && "https://cdn.example.invalid/direct.mkv".equals(epMulti.url),
                "Bug5: inline netdisk error advances secondary quality candidate");

        // 3. Single quality, not yet renewed -> renews once
        Cms.Episode epSingle = new Cms.Episode();
        epSingle.url = "http://127.0.0.1:6677/dead";
        epSingle.media = new JSONObject();
        int r3 =
                MobileInlinePlayer.decideNetdiskStreamRecovery(
                        site,
                        epSingle,
                        PlaybackController.ENGINE_IJK,
                        true,
                        true,
                        false,
                        false,
                        false);
        check(
                r3 == MobileInlinePlayer.NETDISK_RECOVERY_RENEW,
                "Bug5: inline netdisk error renews stream once when no alternate quality exists");

        // 4. After renew, ENGINE_IJK with MPV available prefers MPV before SystemPlayer
        int r4 =
                MobileInlinePlayer.decideNetdiskStreamRecovery(
                        site,
                        epSingle,
                        PlaybackController.ENGINE_IJK,
                        true,
                        true,
                        false,
                        false,
                        true);
        check(
                r4 == MobileInlinePlayer.NETDISK_RECOVERY_RETRY_STREAM
                        && epSingle.media.optBoolean(PlaybackController.MEDIA_KEY_TRY_MPV_FALLBACK)
                        && !epSingle.media.optBoolean("_systemFallback"),
                "Bug5: inline ENGINE_IJK netdisk error escalates to MPV instead of stalling");

        // 5. After MPV itself fails, terminates cleanly without infinite loop
        int r5 =
                MobileInlinePlayer.decideNetdiskStreamRecovery(
                        site,
                        epSingle,
                        PlaybackController.ENGINE_MPV,
                        true,
                        true,
                        false,
                        false,
                        true);
        check(
                r5 == MobileInlinePlayer.NETDISK_RECOVERY_FAIL,
                "Bug5: inline netdisk error terminates cleanly after MPV fallback");

        // 6. DV5 without MPV must never fall back to SystemPlayer
        Cms.Episode epDv5 = new Cms.Episode();
        epDv5.media = new JSONObject();
        int r6 =
                MobileInlinePlayer.decideNetdiskStreamRecovery(
                        site,
                        epDv5,
                        PlaybackController.ENGINE_MEDIA3,
                        true,
                        false,
                        false,
                        true,
                        true);
        check(
                r6 == MobileInlinePlayer.NETDISK_RECOVERY_FAIL
                        && !epDv5.media.optBoolean("_systemFallback"),
                "Bug5: inline netdisk DV5 skips SystemPlayer when MPV is unavailable");

        // 7. LocalProxy.TrackingOutputStream guards 502 error emission
        java.io.ByteArrayOutputStream sink = new java.io.ByteArrayOutputStream();
        LocalProxy.TrackingOutputStream tracked = new LocalProxy.TrackingOutputStream(sink);
        check(!tracked.hasWritten(), "Bug5: TrackingOutputStream starts unwritten");
        tracked.write(65);
        check(
                tracked.hasWritten() && sink.size() == 1,
                "Bug5: TrackingOutputStream records first write accurately");

        // 8. Static wiring checks
        String cspSrc = readUtf8(new File(srcRoot, "CspEngine.java"));
        check(
                cspSrc.contains("private CloudMediaProxy.Lease quarkShareLease;")
                        && cspSrc.contains("recoverQuarkShare(")
                        && cspSrc.contains("isFtyLocalProxyUrl(")
                        && cspSrc.contains("deliversLocalProxyBytes("),
                "Bug5 wiring: CspEngine detects dead FTY Quark local proxy and recovers via CloudMediaProxy");

        String proxySrc = readUtf8(new File(srcRoot, "LocalProxy.java"));
        check(
                proxySrc.contains("TrackingOutputStream")
                        && proxySrc.contains("Upstream probe read failed"),
                "Bug5 wiring: LocalProxy returns 502 instead of silent 0-byte EOF on route/probe errors");

        String cacheSrc = readUtf8(new File(srcRoot, "MediaDiskCache.java"));
        check(
                cacheSrc.contains("Upstream media probe failed")
                        && cacheSrc.contains("Upstream media unavailable"),
                "Bug5 wiring: MediaDiskCache catches upstream IOException and returns HTTP 502");

        String netdiskSrc = readUtf8(new File(srcRoot, "PersonalNetdiskLibrary.java"));
        check(
                netdiskSrc.contains("QUARK_TEMP_FOLDER_NAME = \"marco_temp\"")
                        && netdiskSrc.contains("if (lastStatus == 2)")
                        && netdiskSrc.contains("fetchQuarkTranscodedFmp4Url(")
                        && !netdiskSrc.contains("saveAs.optJSONArray(\"save_as_select_top_fids\")"),
                "Bug5 wiring: PersonalNetdiskLibrary isolates marco_temp, handles .iso fMP4 fallback, and never uses save_as_select_top_fids");

        String inlineSrc = readUtf8(new File(srcRoot, "MobileInlinePlayer.java"));
        check(
                inlineSrc.contains("pendingExpandFullscreen")
                        && inlineSrc.contains("showInlineLoading(\"正在解析播放地址…\")")
                        && inlineSrc.contains("showInlineLoading(\"正在解析并进入全屏…\")")
                        && inlineSrc.contains("a.clearPlaybackLoading()"),
                "Bug5 wiring: MobileInlinePlayer shows resolving status and keeps player visible when expanding mid-resolve");
    }

    private static void testBug6DolbyVisionFrame0ShaderAndProactiveRouting(
            File repoRoot, File srcRoot) throws Exception {
        // 1. Proactive DV metadata detection (iOS IosMpvProfile parity)
        check(
                PlaybackController.isLikelyDolbyVisionMedia(
                        "https://cdn.example/E10.mkv", "第10集", "嘟嘟无限3", "两京十五日（臻彩）", "4K HDR 杜比视界"),
                "Bug6: matches Chinese 杜比视界 in remarks");
        check(
                PlaybackController.isLikelyDolbyVisionMedia(
                        "https://cdn.example/movie.2160p.DV.HDR.mkv", "", "", "", ""),
                "Bug6: matches bounded DV token in URL");
        check(
                PlaybackController.isLikelyDolbyVisionMedia(
                        "", "E01 [Dolby Vision] 4K", "", "", ""),
                "Bug6: matches Dolby Vision in episode name");
        check(
                PlaybackController.isLikelyDolbyVisionMedia("", "", "DoVi 线路", "", ""),
                "Bug6: matches DoVi in line name");
        check(
                PlaybackController.isLikelyDolbyVisionMedia(
                        "https://cdn.example/dvhe.05.mp4", "", "", "", ""),
                "Bug6: matches dvhe codec tag in URL");
        check(
                !PlaybackController.isLikelyDolbyVisionMedia(
                        "https://cdn.example/DVDrip.2160p.HDR10.mkv",
                        "第1集",
                        "夸克4K",
                        "ADVENTURE",
                        "4K HDR10"),
                "Bug6: never false-matches DVD / ADVENTURE / ordinary HDR10");

        // 2. Preflight annotation + planEngine proactive MPV routing on non-DV devices
        JSONObject dvMedia = new JSONObject();
        boolean annotated =
                PlaybackController.annotateDolbyVisionPreflight(
                        "https://cdn.example/E10.mkv",
                        "第10集",
                        "嘟嘟无限3",
                        "两京十五日（臻彩）",
                        "4K HDR 杜比视界",
                        dvMedia,
                        false);
        check(
                annotated
                        && dvMedia.optBoolean(PlaybackController.MEDIA_KEY_PROACTIVE_DOVI_MPV)
                        && dvMedia.optBoolean(PlaybackController.MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI),
                "Bug6: preflight annotates proactive MPV + software DV flags on non-DV device");
        PlaybackController.EnginePlan autoPlan =
                PlaybackController.planEngine(PlaybackController.ENGINE_MEDIA3, dvMedia, true);
        check(
                autoPlan.engine == PlaybackController.ENGINE_MPV
                        && autoPlan.fallbackReason.isEmpty(),
                "Bug6: Auto (ENGINE_MEDIA3) proactively plans MPV on attempt #1 without fallback toast");

        // Explicit ENGINE_SYSTEM / ENGINE_IJK remain respected
        PlaybackController.EnginePlan sysPlan =
                PlaybackController.planEngine(PlaybackController.ENGINE_SYSTEM, dvMedia, true);
        check(
                sysPlan.engine == PlaybackController.ENGINE_SYSTEM,
                "Bug6: proactive DV routing respects explicit ENGINE_SYSTEM choice");

        // DRM guard prevents proactive MPV override
        JSONObject drmDvMedia = new JSONObject(dvMedia.toString());
        drmDvMedia.put("drmScheme", "widevine");
        PlaybackController.EnginePlan drmPlan =
                PlaybackController.planEngine(PlaybackController.ENGINE_MEDIA3, drmDvMedia, true);
        check(
                drmPlan.engine == PlaybackController.ENGINE_MEDIA3,
                "Bug6: DRM stream stays on Media3 even when metadata mentions Dolby Vision");

        // After _mpvFallback, does not loop back to MPV
        JSONObject failedMpvDv = new JSONObject(dvMedia.toString());
        failedMpvDv.put("_mpvFallback", true);
        PlaybackController.EnginePlan afterMpvFail =
                PlaybackController.planEngine(PlaybackController.ENGINE_MEDIA3, failedMpvDv, true);
        check(
                afterMpvFail.engine == PlaybackController.ENGINE_MEDIA3,
                "Bug6: falls back to Media3 if proactive MPV fails");

        // Devices with native DV hardware + display support keep Media3
        JSONObject nativeDvMedia = new JSONObject();
        boolean annotatedNative =
                PlaybackController.annotateDolbyVisionPreflight(
                        "https://cdn.example/E10.mkv",
                        "第10集",
                        "嘟嘟无限3",
                        "两京十五日（臻彩）",
                        "4K HDR 杜比视界",
                        nativeDvMedia,
                        true);
        check(
                !annotatedNative
                        && !nativeDvMedia.optBoolean(
                                PlaybackController.MEDIA_KEY_PROACTIVE_DOVI_MPV)
                        && PlaybackController.planEngine(
                                                PlaybackController.ENGINE_MEDIA3,
                                                nativeDvMedia,
                                                true)
                                        .engine
                                == PlaybackController.ENGINE_MEDIA3,
                "Bug6: native DV device stays on Media3");

        // 3. DV Profile 5 GPU fallback shader activation policy (STRICTLY Profile 5 + missing RPU)
        check(
                MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(5, "bt.709", "no", "gpu-next"),
                "Bug6: enables DV5 IPT fallback shader when profile=5, cm=bt.709, hwdec=no, vo=gpu-next");
        check(
                MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(5, "", "no", "gpu-next"),
                "Bug6: enables DV5 IPT fallback shader pre-first-frame when profile=5 and cm is empty");
        check(
                MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(
                        5, "dolbyvision", "no", "gpu-next"),
                "Bug6: keeps DV5 GPU shader armed across RPU transitions (shader's GPU-synchronous PQ guard passes RPU frames through with zero race)");
        check(
                !MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(
                        5, "bt.2020-ncl", "mediacodec-copy", "gpu-next"),
                "Bug6: does not apply BT.709-inverse DV5 shader on mediacodec-copy");
        check(
                !MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(5, "bt.709", "no", "gpu"),
                "Bug6: requires vo=gpu-next for DV5 fallback shader");
        check(
                !MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(8, "bt.709", "no", "gpu-next")
                        && !MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(
                                7, "bt.709", "no", "gpu-next")
                        && !MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(
                                0, "bt.709", "no", "gpu-next")
                        && !MpvPlayer.shouldEnableDolbyVisionP5FallbackShader(
                                -1, "bt.709", "no", "gpu-next"),
                "Bug6: never enables DV5 IPT fallback shader for Profile 8/7/HDR10/SDR");

        // 4. Shader list composition with Anime4K (DV5 color decode runs first)
        check(
                "".equals(MpvPlayer.buildGlslShaderList("", "")),
                "Bug6: empty shader list when neither DV5 nor Anime4K is active");
        check(
                "/cache/dv5.glsl".equals(MpvPlayer.buildGlslShaderList("/cache/dv5.glsl", "")),
                "Bug6: single DV5 shader path");
        check(
                "/cache/a4k.glsl".equals(MpvPlayer.buildGlslShaderList("", "/cache/a4k.glsl")),
                "Bug6: single Anime4K shader path");
        check(
                ("/cache/dv5.glsl" + File.pathSeparator + "/cache/a4k.glsl")
                        .equals(
                                MpvPlayer.buildGlslShaderList(
                                        "/cache/dv5.glsl", "/cache/a4k.glsl")),
                "Bug6: DV5 shader precedes Anime4K shader when both are active");

        // 5. Shader asset & wiring checks
        File shaderFile =
                new File(
                        repoRoot,
                        "android-mobile/src/main/assets/" + MpvPlayer.DOVI_P5_SHADER_ASSET);
        check(
                shaderFile.isFile() && shaderFile.length() > 512L,
                "Bug6: DV5 GLSL shader asset exists");
        String shaderSrc = readUtf8(shaderFile);
        check(
                shaderSrc.contains("//!HOOK MAIN")
                        && shaderSrc.contains("//!BIND HOOKED")
                        && shaderSrc.contains("vec4 hook()")
                        && shaderSrc.contains("textureLod(HOOKED_raw, HOOKED_pos, 0.0)")
                        && shaderSrc.contains("linearize(vec4(1.0)).r > 2.0")
                        && shaderSrc.contains("0.0975689")
                        && shaderSrc.contains("0.658555"),
                "Bug6: DV5 GLSL shader contains HOOK MAIN, Adreno-safe textureLod, GPU-synchronous PQ pass-through guard, IPT-PQ-C2 matrix, and BT.2390 EETF");

        String mpvSrc = readUtf8(new File(srcRoot, "MpvPlayer.java"));
        check(
                mpvSrc.contains("DOVI_P5_SHADER_ASSET")
                        && mpvSrc.contains("syncDolbyVisionFallbackShader()")
                        && mpvSrc.contains("postAtFrontOfQueue")
                        && mpvSrc.contains("setOptionString(\"ytdl\", \"no\")"),
                "Bug6 wiring: MpvPlayer manages DV5 GPU fallback shader with front-of-queue updates and ytdl=no");

        // 6. Disguised Quark .iso container magic-byte detection
        byte[] mkvHdr = new byte[] {0x1A, 0x45, (byte) 0xDF, (byte) 0xA3, 0x01, 0x00, 0x00, 0x00};
        byte[] mp4Hdr = new byte[] {0x00, 0x00, 0x00, 0x1C, 'f', 't', 'y', 'p', 'i', 's', 'o', 'm'};
        byte[] tsHdr = new byte[192];
        tsHdr[0] = 0x47;
        tsHdr[188] = 0x47;
        byte[] realIsoZeroHdr = new byte[192];
        check(
                PersonalNetdiskLibrary.isPlayableContainerMagic(mkvHdr, mkvHdr.length),
                "Bug6: detects disguised MKV renamed to .iso via EBML magic bytes");
        check(
                PersonalNetdiskLibrary.isPlayableContainerMagic(mp4Hdr, mp4Hdr.length),
                "Bug6: detects disguised MP4 renamed to .iso via ftyp box");
        check(
                PersonalNetdiskLibrary.isPlayableContainerMagic(tsHdr, tsHdr.length),
                "Bug6: detects disguised MPEG-TS renamed to .iso");
        check(
                !PersonalNetdiskLibrary.isPlayableContainerMagic(
                        realIsoZeroHdr, realIsoZeroHdr.length),
                "Bug6: rejects real zero-padded ISO9660/UDF disc image header");
    }

    private static final class MemoryIsoReader implements BlurayIsoProxy.IsoRangeReader {
        private final byte[] image;
        volatile boolean closed;

        MemoryIsoReader(byte[] image) {
            this.image = image;
        }

        @Override
        public long totalLength() {
            return image.length;
        }

        @Override
        public byte[] readAt(long offset, int length) {
            if (closed || offset < 0L || offset >= image.length || length <= 0) {
                return new byte[0];
            }
            int start = (int) offset;
            int end = (int) Math.min(image.length, offset + length);
            return Arrays.copyOfRange(image, start, end);
        }

        @Override
        public void streamRange(
                long isoOffset,
                long length,
                OutputStream out,
                AtomicBoolean cancelled,
                Set<HttpURLConnection> activeConns)
                throws java.io.IOException {
            if (closed || cancelled.get() || isoOffset < 0L || isoOffset >= image.length) return;
            int start = (int) isoOffset;
            int len = (int) Math.min(length, image.length - isoOffset);
            if (len > 0) out.write(image, start, len);
        }

        @Override
        public void close() {
            closed = true;
        }
    }

    private static void putU16LE(byte[] b, int off, int val) {
        b[off] = (byte) (val & 0xFF);
        b[off + 1] = (byte) ((val >>> 8) & 0xFF);
    }

    private static void putU32LE(byte[] b, int off, long val) {
        b[off] = (byte) (val & 0xFF);
        b[off + 1] = (byte) ((val >>> 8) & 0xFF);
        b[off + 2] = (byte) ((val >>> 16) & 0xFF);
        b[off + 3] = (byte) ((val >>> 24) & 0xFF);
    }

    private static void putU64LE(byte[] b, int off, long val) {
        putU32LE(b, off, val & 0xFFFFFFFFL);
        putU32LE(b, off + 4, (val >>> 32) & 0xFFFFFFFFL);
    }

    private static void putU16BE(byte[] b, int off, int val) {
        b[off] = (byte) ((val >>> 8) & 0xFF);
        b[off + 1] = (byte) (val & 0xFF);
    }

    private static void putU32BE(byte[] b, int off, long val) {
        b[off] = (byte) ((val >>> 24) & 0xFF);
        b[off + 1] = (byte) ((val >>> 16) & 0xFF);
        b[off + 2] = (byte) ((val >>> 8) & 0xFF);
        b[off + 3] = (byte) (val & 0xFF);
    }

    private static int appendIsoDirRec(
            byte[] buf, int pos, String name, boolean isDir, int sector, int size) {
        byte[] nameBytes = name.getBytes(StandardCharsets.ISO_8859_1);
        int recLen = 33 + nameBytes.length;
        if ((recLen & 1) != 0) recLen++;
        buf[pos] = (byte) recLen;
        putU32LE(buf, pos + 2, sector);
        putU32LE(buf, pos + 10, size);
        buf[pos + 25] = (byte) (isDir ? 0x02 : 0x00);
        buf[pos + 32] = (byte) nameBytes.length;
        System.arraycopy(nameBytes, 0, buf, pos + 33, nameBytes.length);
        return pos + recLen;
    }

    private static byte[] buildMplsBytes(String[] clips, long[] durationsSec) {
        ByteArrayOutputStream itemsBuf = new ByteArrayOutputStream();
        for (int i = 0; i < clips.length; i++) {
            byte[] item = new byte[24];
            putU16BE(item, 0, 22);
            byte[] c = clips[i].getBytes(StandardCharsets.ISO_8859_1);
            System.arraycopy(c, 0, item, 2, Math.min(5, c.length));
            putU32BE(item, 16, 45000L);
            putU32BE(item, 20, 45000L + durationsSec[i] * 45000L);
            itemsBuf.write(item, 0, item.length);
        }
        byte[] items = itemsBuf.toByteArray();
        byte[] mpls = new byte[64 + 10 + items.length];
        mpls[0] = 'M';
        mpls[1] = 'P';
        mpls[2] = 'L';
        mpls[3] = 'S';
        putU32BE(mpls, 8, 64);
        putU16BE(mpls, 64 + 6, clips.length);
        System.arraycopy(items, 0, mpls, 64 + 10, items.length);
        return mpls;
    }

    private static byte[] buildSyntheticIso9660Bluray(byte[] clip1, byte[] clip2) {
        final int sec = 2048;
        byte[] img = new byte[40 * sec];
        // Sector 16: ISO-9660 PVD
        int pvd = 16 * sec;
        img[pvd] = 1;
        img[pvd + 1] = 'C';
        img[pvd + 2] = 'D';
        img[pvd + 3] = '0';
        img[pvd + 4] = '0';
        img[pvd + 5] = '1';
        putU16LE(img, pvd + 128, sec);
        putU32LE(img, pvd + 156 + 2, 18); // root sector
        putU32LE(img, pvd + 156 + 10, sec); // root size
        // Sector 17: Terminator
        img[17 * sec] = (byte) 255;
        img[17 * sec + 1] = 'C';
        img[17 * sec + 2] = 'D';
        img[17 * sec + 3] = '0';
        img[17 * sec + 4] = '0';
        img[17 * sec + 5] = '1';
        // Sector 18: Root dir -> BDMV (sector 19)
        appendIsoDirRec(img, 18 * sec, "BDMV", true, 19, sec);
        // Sector 19: BDMV -> PLAYLIST (20), STREAM (21)
        int p19 = appendIsoDirRec(img, 19 * sec, "PLAYLIST", true, 20, sec);
        appendIsoDirRec(img, p19, "STREAM", true, 21, sec);
        // Playlist files at sectors 22 & 23
        byte[] cleanMpls = buildMplsBytes(new String[] {"00001", "00002"}, new long[] {600, 900});
        byte[] fakeLoopMpls =
                buildMplsBytes(
                        new String[] {"00001", "00001", "00001", "00001"},
                        new long[] {1000, 1000, 1000, 1000});
        System.arraycopy(cleanMpls, 0, img, 22 * sec, cleanMpls.length);
        System.arraycopy(fakeLoopMpls, 0, img, 23 * sec, fakeLoopMpls.length);
        // Sector 20: PLAYLIST dir
        int p20 = appendIsoDirRec(img, 20 * sec, "00001.MPLS;1", false, 22, cleanMpls.length);
        appendIsoDirRec(img, p20, "00002.MPLS;1", false, 23, fakeLoopMpls.length);
        // Stream clips at sectors 24 & 28
        System.arraycopy(clip1, 0, img, 24 * sec, clip1.length);
        System.arraycopy(clip2, 0, img, 28 * sec, clip2.length);
        // Sector 21: STREAM dir
        int p21 = appendIsoDirRec(img, 21 * sec, "00001.M2TS;1", false, 24, clip1.length);
        appendIsoDirRec(img, p21, "00002.M2TS;1", false, 28, clip2.length);
        return img;
    }

    private static int appendUdfFid(
            byte[] buf, int pos, String name, boolean isDir, int icbBlock, int icbPartRef) {
        byte[] ascii = name.getBytes(StandardCharsets.ISO_8859_1);
        int lFi = 1 + ascii.length;
        int recLen = ((38 + lFi + 3) / 4) * 4;
        putU16LE(buf, pos, 257);
        buf[pos + 18] = (byte) (isDir ? 0x02 : 0x00);
        buf[pos + 19] = (byte) lFi;
        putU32LE(buf, pos + 24, icbBlock);
        putU16LE(buf, pos + 28, icbPartRef);
        putU16LE(buf, pos + 36, 0);
        buf[pos + 38] = 8; // CS0 8-bit
        System.arraycopy(ascii, 0, buf, pos + 39, ascii.length);
        return pos + recLen;
    }

    private static void writeUdfFileEntry(
            byte[] img,
            int sector,
            boolean isDir,
            long size,
            int dataBlock,
            int dataLen,
            boolean useLongAd,
            int partRef) {
        int off = sector * 2048;
        putU16LE(img, off, 261);
        img[off + 27] = (byte) (isDir ? 4 : 5);
        putU16LE(img, off + 34, useLongAd ? 1 : 0);
        putU64LE(img, off + 56, size);
        putU32LE(img, off + 168, 0);
        putU32LE(img, off + 172, useLongAd ? 16 : 8);
        putU32LE(img, off + 176, dataLen);
        putU32LE(img, off + 180, dataBlock);
        if (useLongAd) {
            putU16LE(img, off + 184, partRef);
        }
    }

    private static byte[] buildSyntheticUdf250Bluray(byte[] m2tsData) {
        final int sec = 2048;
        byte[] img = new byte[340 * sec];
        // Sector 256: AVDP pointing to MVDS at sector 32 (4 sectors)
        int avdp = 256 * sec;
        putU16LE(img, avdp, 2);
        putU32LE(img, avdp + 16, 4L * sec);
        putU32LE(img, avdp + 20, 32L);
        // Sector 32: Partition Descriptor (partNum=0, startSector=260, len=80)
        int pd = 32 * sec;
        putU16LE(img, pd, 5);
        putU16LE(img, pd + 22, 0);
        putU32LE(img, pd + 188, 260L);
        putU32LE(img, pd + 192, 80L);
        // Sector 33: LVD with map 0 (physical part 0) + map 1 (UDF 2.50 metadata at blk 0)
        int lvd = 33 * sec;
        putU16LE(img, lvd, 6);
        putU32LE(img, lvd + 212, sec);
        putU32LE(img, lvd + 248, sec); // FSD len
        putU32LE(img, lvd + 252, 0L); // FSD blk in metadata partition (partRef=1)
        putU16LE(img, lvd + 256, 1); // FSD partRef = 1 (metadata)
        putU32LE(img, lvd + 264, 70L); // mapTableLen = 6 + 64
        putU32LE(img, lvd + 268, 2L); // 2 maps
        // Map 0: Type 1 physical (6 bytes at 440)
        img[lvd + 440] = 1;
        img[lvd + 441] = 6;
        putU16LE(img, lvd + 444, 0);
        // Map 1: Type 2 metadata (64 bytes at 446), metaFileLoc = 0 (phys sector 260)
        img[lvd + 446] = 2;
        img[lvd + 447] = 64;
        putU16LE(img, lvd + 446 + 38, 0); // partNum=0
        putU32LE(img, lvd + 446 + 40, 0L); // metadataFileLoc=0
        putU32LE(img, lvd + 446 + 44, 0L);
        // Sector 34: Terminating Descriptor
        putU16LE(img, 34 * sec, 8);
        // Phys sector 260 (blk 0): Metadata File Entry -> metadata extent at phys blk 1 (16
        // sectors)
        writeUdfFileEntry(img, 260, false, 16L * sec, 1, 16 * sec, false, 0);
        // Metadata blk 0 (phys 261): FSD -> root ICB at meta blk 1, partRef 1
        int fsd = 261 * sec;
        putU16LE(img, fsd, 256);
        putU32LE(img, fsd + 404, 1L);
        putU16LE(img, fsd + 408, 1);
        // Metadata blk 1 (phys 262): Root dir FE -> data at meta blk 2
        writeUdfFileEntry(img, 262, true, sec, 2, sec, false, 1);
        appendUdfFid(img, 263 * sec, "BDMV", true, 3, 1);
        // Metadata blk 3 (phys 264): BDMV dir FE -> data at meta blk 4
        writeUdfFileEntry(img, 264, true, sec, 4, sec, false, 1);
        appendUdfFid(img, 265 * sec, "STREAM", true, 5, 1);
        // Metadata blk 5 (phys 266): STREAM dir FE -> data at meta blk 6
        writeUdfFileEntry(img, 266, true, sec, 6, sec, false, 1);
        appendUdfFid(img, 267 * sec, "00000.m2ts", false, 7, 1);
        // Metadata blk 7 (phys 268): 00000.m2ts FE (long_ad -> phys partRef=0, blk=30 -> sector
        // 290)
        writeUdfFileEntry(img, 268, false, m2tsData.length, 30, m2tsData.length, true, 0);
        System.arraycopy(m2tsData, 0, img, 290 * sec, m2tsData.length);
        return img;
    }

    private static byte[] buildDataOnlyIso9660() {
        final int sec = 2048;
        byte[] img = new byte[22 * sec];
        int pvd = 16 * sec;
        img[pvd] = 1;
        img[pvd + 1] = 'C';
        img[pvd + 2] = 'D';
        img[pvd + 3] = '0';
        img[pvd + 4] = '0';
        img[pvd + 5] = '1';
        putU16LE(img, pvd + 128, sec);
        putU32LE(img, pvd + 156 + 2, 18);
        putU32LE(img, pvd + 156 + 10, sec);
        img[17 * sec] = (byte) 255;
        img[17 * sec + 1] = 'C';
        img[17 * sec + 2] = 'D';
        img[17 * sec + 3] = '0';
        img[17 * sec + 4] = '0';
        img[17 * sec + 5] = '1';
        appendIsoDirRec(img, 18 * sec, "README.TXT;1", false, 19, 16);
        return img;
    }

    private static byte[] readAllStream(InputStream in) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int n;
        while ((n = in.read(buf)) >= 0) out.write(buf, 0, n);
        return out.toByteArray();
    }

    private static void testBug7BlurayIsoProxyAndNetdiskRecovery(File srcRoot) throws Exception {
        // 1. Target detection
        check(
                BlurayIsoProxy.isIsoTarget(
                        "http://127.0.0.1:6677/proxy/play/%E5%A4%B8%E7%88%B6/E01.iso"),
                "Bug7: detects .iso loopback URL");
        Cms.Episode cloudIsoEp = new Cms.Episode();
        cloudIsoEp.name = "[3.18GB] LIANGJIN15-RI E01.iso";
        check(
                BlurayIsoProxy.isIsoTarget(
                        "http://127.0.0.1:45678/cloud/abc123?_cm_token=tok", cloudIsoEp),
                "Bug7: detects CloudMediaProxy /cloud/ lease when episode name ends with .iso");
        Cms.Episode hintedEp = new Cms.Episode();
        hintedEp.name = "第1集";
        hintedEp.media.put("_isoHint", true);
        check(
                BlurayIsoProxy.isIsoTarget("http://127.0.0.1:45678/cloud/xyz", hintedEp),
                "Bug7: detects _isoHint flag on episode media");
        check(
                !BlurayIsoProxy.isIsoTarget("https://cdn.example/E10.mkv"),
                "Bug7: does not misclassify .mkv as .iso");

        // 2. MpvPlayer raw .iso lavf demuxer defense-in-depth
        check(
                "skip_estimate_duration_from_pts=1"
                        .equals(
                                MpvPlayer.resolveLavfDemuxerOptions(
                                        "http://127.0.0.1:6677/proxy/play/E01.iso")),
                "Bug7: MpvPlayer sets skip_estimate_duration_from_pts=1 for raw .iso fallback");
        check(
                ""
                        .equals(
                                MpvPlayer.resolveLavfDemuxerOptions(
                                        "http://127.0.0.1:50000/bluray/id/tok/stream.m2ts")),
                "Bug7: MpvPlayer clears demuxer-lavf-o for BlurayIsoProxy virtual .m2ts stream");
        check(
                "".equals(MpvPlayer.resolveLavfDemuxerOptions("https://cdn.example/E10.mkv")),
                "Bug7: MpvPlayer keeps demuxer-lavf-o empty for normal MKV streams");

        // 3. Bounded prepare timeouts and MPV netdisk recovery
        check(
                PlaybackController.resolveVodPrepareTimeoutMs("quark", false, true) == 25_000L
                        && PlaybackController.resolveVodPrepareTimeoutMs("quark", false, false)
                                == 25_000L
                        && PlaybackController.resolveVodPrepareTimeoutMs("baidu", true, false)
                                == 30_000L
                        && PlaybackController.resolveVodPrepareTimeoutMs("", false, false) == 0L,
                "Bug7: bounded VOD prepare timeout for netdisk and ISO streams");
        check(
                MobileInlinePlayer.isNetdiskRecoverableError(PlaybackController.ENGINE_MPV, -1)
                        && MobileInlinePlayer.isNetdiskRecoverableError(
                                PlaybackController.ENGINE_MEDIA3, 2001)
                        && !MobileInlinePlayer.isNetdiskRecoverableError(
                                PlaybackController.ENGINE_MEDIA3, 4001),
                "Bug7: netdisk error recovery covers both Media3 IO (2xxx) and MPV load/interrupt (-1)");

        // 4. End-to-end BlurayIsoProxy: ISO-9660 + MPLS fake-loop filter + HTTP 206 streaming
        byte[] clip1 = new byte[3000];
        byte[] clip2 = new byte[2500];
        for (int i = 0; i < clip1.length; i++) clip1[i] = (byte) ((i * 7 + 1) & 0xFF);
        for (int i = 0; i < clip2.length; i++) clip2[i] = (byte) ((i * 13 + 3) & 0xFF);
        byte[] iso9660 = buildSyntheticIso9660Bluray(clip1, clip2);
        byte[] expectedConcat = new byte[clip1.length + clip2.length];
        System.arraycopy(clip1, 0, expectedConcat, 0, clip1.length);
        System.arraycopy(clip2, 0, expectedConcat, clip1.length, clip2.length);

        try (BlurayIsoProxy proxy = new BlurayIsoProxy()) {
            // 4a. Disguised MKV renamed to .iso fast-paths to null
            byte[] disguisedMkv = new byte[4096];
            disguisedMkv[0] = 0x1A;
            disguisedMkv[1] = 0x45;
            disguisedMkv[2] = (byte) 0xDF;
            disguisedMkv[3] = (byte) 0xA3;
            BlurayIsoProxy.Lease mkvLease =
                    proxy.openWithReader(new MemoryIsoReader(disguisedMkv), 5000L);
            check(mkvLease == null, "Bug7: disguised MKV .iso bypasses BlurayIsoProxy");

            // 4b. Data-only ISO-9660 throws iso_no_playable_video cleanly
            boolean threwNoVideo = false;
            try {
                proxy.openWithReader(new MemoryIsoReader(buildDataOnlyIso9660()), 5000L);
            } catch (BlurayIsoProxy.BlurayIsoException ex) {
                threwNoVideo = "iso_no_playable_video".equals(ex.code);
            }
            check(threwNoVideo, "Bug7: data-only ISO throws iso_no_playable_video cleanly");

            // 4c. ISO-9660 Blu-ray mounts clean MPLS (ignoring fake loop) and serves HTTP 206
            BlurayIsoProxy.Lease isoLease =
                    proxy.openWithReader(new MemoryIsoReader(iso9660), 5000L);
            check(
                    isoLease != null
                            && "00001.MPLS".equalsIgnoreCase(isoLease.resolution.playlistName)
                            && isoLease.resolution.totalBytes == expectedConcat.length,
                    "Bug7: ISO-9660 Blu-ray filters fake-loop MPLS and picks clean 2-clip main feature");
            String streamUrl = proxy.leaseUrl(isoLease);

            // Cross-segment HTTP 206 Range read spanning end of clip1 into clip2
            HttpURLConnection rangeConn = (HttpURLConnection) new URL(streamUrl).openConnection();
            rangeConn.setRequestProperty("Range", "bytes=2900-3199");
            int rangeCode = rangeConn.getResponseCode();
            String contentRange = rangeConn.getHeaderField("Content-Range");
            byte[] slice = readAllStream(rangeConn.getInputStream());
            rangeConn.disconnect();
            check(
                    rangeCode == 206
                            && ("bytes 2900-3199/" + expectedConcat.length).equals(contentRange)
                            && Arrays.equals(slice, Arrays.copyOfRange(expectedConcat, 2900, 3200)),
                    "Bug7: BlurayIsoProxy serves exact cross-clip HTTP 206 Range bytes");

            // Out-of-range returns 416
            HttpURLConnection badRange = (HttpURLConnection) new URL(streamUrl).openConnection();
            badRange.setRequestProperty("Range", "bytes=99999-100000");
            int badCode = badRange.getResponseCode();
            badRange.disconnect();
            check(badCode == 416, "Bug7: BlurayIsoProxy returns 416 on out-of-range request");

            // Cross-origin Origin header rejected with 403 (raw socket because JVM
            // HttpURLConnection
            // strips restricted Origin header by default)
            int originCode;
            URL streamParsed = new URL(streamUrl);
            try (java.net.Socket sock =
                    new java.net.Socket(streamParsed.getHost(), streamParsed.getPort())) {
                sock.setSoTimeout(3000);
                String rawReq =
                        "GET "
                                + streamParsed.getFile()
                                + " HTTP/1.1\r\nHost: 127.0.0.1:"
                                + streamParsed.getPort()
                                + "\r\nOrigin: https://evil.example\r\nConnection: close\r\n\r\n";
                sock.getOutputStream().write(rawReq.getBytes(StandardCharsets.US_ASCII));
                sock.getOutputStream().flush();
                java.io.BufferedReader br =
                        new java.io.BufferedReader(
                                new java.io.InputStreamReader(
                                        sock.getInputStream(), StandardCharsets.US_ASCII));
                String statusLine = br.readLine();
                originCode =
                        (statusLine != null && statusLine.startsWith("HTTP/1.1 403")) ? 403 : -1;
            }
            check(originCode == 403, "Bug7: BlurayIsoProxy rejects browser Origin header with 403");

            // Revoked lease returns 410 Gone
            proxy.releaseLease(isoLease.id);
            HttpURLConnection goneReq = (HttpURLConnection) new URL(streamUrl).openConnection();
            int goneCode = goneReq.getResponseCode();
            goneReq.disconnect();
            check(goneCode == 410, "Bug7: revoked BlurayIsoProxy lease returns 410 Gone");

            // 4d. UDF 2.50 Metadata Partition Blu-ray mount & full stream read
            byte[] udfM2ts = new byte[4096];
            for (int i = 0; i < udfM2ts.length; i += 192) {
                if (i + 4 < udfM2ts.length) udfM2ts[i + 4] = 0x47;
                if (i + 5 < udfM2ts.length) udfM2ts[i + 5] = (byte) ((i / 192) & 0xFF);
            }
            BlurayIsoProxy.Lease udfLease =
                    proxy.openWithReader(
                            new MemoryIsoReader(buildSyntheticUdf250Bluray(udfM2ts)), 5000L);
            check(
                    udfLease != null
                            && "00000.m2ts".equalsIgnoreCase(udfLease.resolution.playlistName)
                            && udfLease.resolution.totalBytes == udfM2ts.length,
                    "Bug7: UDF 2.50 Metadata Partition Blu-ray mounts BDMV/STREAM/00000.m2ts");
            HttpURLConnection udfConn =
                    (HttpURLConnection) new URL(proxy.leaseUrl(udfLease)).openConnection();
            int udfCode = udfConn.getResponseCode();
            byte[] udfOut = readAllStream(udfConn.getInputStream());
            udfConn.disconnect();
            check(
                    udfCode == 200 && Arrays.equals(udfOut, udfM2ts),
                    "Bug7: UDF 2.50 BlurayIsoProxy streams exact 192-byte M2TS payload");
            proxy.releaseLease(udfLease.id);
        }

        // 5. Wiring checks
        String pcSrc = readUtf8(new File(srcRoot, "PlaybackController.java"));
        String inlineSrc = readUtf8(new File(srcRoot, "MobileInlinePlayer.java"));
        String netdiskSrc = readUtf8(new File(srcRoot, "PersonalNetdiskLibrary.java"));
        check(
                pcSrc.contains("BlurayIsoProxy.isIsoTarget")
                        && pcSrc.contains("BlurayIsoProxy.releaseInactiveLeases")
                        && pcSrc.contains("resolveVodPrepareTimeoutMs")
                        && inlineSrc.contains("isNetdiskRecoverableError")
                        && netdiskSrc.contains("hasDiscImageVolumeDescriptors"),
                "Bug7 wiring: BlurayIsoProxy, Quark UDF detection, MPV raw-iso guard, and prepare timeouts wired across inline & fullscreen");
    }

    private static void testBug8WatermarkHudAndRecentIssues(File srcRoot) throws Exception {
        // 1. Prefs backup safety + new mobile keys strictly in MOBILE_KEYS (KEYS stays length 46)
        check(
                Prefs.KEYS.length == 46
                        && Arrays.asList(Prefs.MOBILE_KEYS)
                                .contains(Prefs.PLAYER_ARTISTIC_WATERMARK_MODE)
                        && Arrays.asList(Prefs.MOBILE_KEYS)
                                .contains(Prefs.PLAYER_ARTISTIC_WATERMARK_POS)
                        && Arrays.asList(Prefs.MOBILE_KEYS)
                                .contains(Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE)
                        && Arrays.asList(Prefs.MOBILE_KEYS)
                                .contains(Prefs.PLAYER_CORNER_HUD_FOLLOW_CONTROLS)
                        && Arrays.asList(Prefs.MOBILE_KEYS)
                                .contains(Prefs.PLAYER_CORNER_HUD_SAVED_MASK)
                        && Arrays.asList(Prefs.MOBILE_KEYS).contains(Prefs.UPDATE_PREFER_GITHUB),
                "Bug8: Prefs.KEYS stays length 46 and all new mobile settings live in MOBILE_KEYS");

        check(
                Integer.valueOf(1)
                                .equals(
                                        Prefs.sanitizeMobileSetting(
                                                Prefs.PLAYER_ARTISTIC_WATERMARK_MODE, 1))
                        && Prefs.sanitizeMobileSetting(Prefs.PLAYER_ARTISTIC_WATERMARK_MODE, 3)
                                == null
                        && Integer.valueOf(2)
                                .equals(
                                        Prefs.sanitizeMobileSetting(
                                                Prefs.PLAYER_ARTISTIC_WATERMARK_POS, 2))
                        && Prefs.sanitizeMobileSetting(Prefs.PLAYER_ARTISTIC_WATERMARK_POS, -1)
                                == null
                        && Integer.valueOf(145)
                                .equals(
                                        Prefs.sanitizeMobileSetting(
                                                Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE, 145))
                        && Prefs.sanitizeMobileSetting(Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE, 49)
                                == null
                        && Prefs.sanitizeMobileSetting(Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE, 181)
                                == null
                        && Boolean.TRUE.equals(
                                Prefs.sanitizeMobileSetting(
                                        Prefs.PLAYER_CORNER_HUD_FOLLOW_CONTROLS, true))
                        && Boolean.TRUE.equals(
                                Prefs.sanitizeMobileSetting(Prefs.UPDATE_PREFER_GITHUB, true)),
                "Bug8: Prefs.sanitizeMobileSetting validates watermark, HUD follow-controls, and update source priority ranges");

        // 2. Persistent transparent artistic title watermark: modes, corners, linear scale,
        // visibility
        check(
                "不显".equals(MobilePlayerOverlay.watermarkModeLabel(0))
                        && "常显".equals(MobilePlayerOverlay.watermarkModeLabel(1))
                        && "渐隐".equals(MobilePlayerOverlay.watermarkModeLabel(2))
                        && "左上角".equals(MobilePlayerOverlay.watermarkPosLabel(0))
                        && "左下角".equals(MobilePlayerOverlay.watermarkPosLabel(1))
                        && "右下角".equals(MobilePlayerOverlay.watermarkPosLabel(2))
                        && "不显".equals(MobilePlayerOverlay.describeWatermarkSummary(0, 1, 120))
                        && "常显 · 左上角 · 100%"
                                .equals(MobilePlayerOverlay.describeWatermarkSummary(1, 0, 100))
                        && "渐隐 · 右下角 · 160%"
                                .equals(MobilePlayerOverlay.describeWatermarkSummary(2, 2, 160)),
                "Bug8: watermark labels and summary formatting cover 常显/渐隐/不显 and 左上角/左下角/右下角");

        int[] box50 = MobilePlayerOverlay.computeWatermarkBoxPx(50, 2f);
        int[] box100 = MobilePlayerOverlay.computeWatermarkBoxPx(100, 2f);
        int[] box180 = MobilePlayerOverlay.computeWatermarkBoxPx(180, 2f);
        check(
                box50[0] < box100[0]
                        && box100[0] < box180[0]
                        && box50[1] < box100[1]
                        && box100[1] < box180[1]
                        && Math.abs(box100[0] - box50[0] * 2) <= 2,
                "Bug8: watermark linear scale slider scales bounding box monotonically from 50% to 180%");

        MobilePlayerOverlay.CornerPlacement tl =
                MobilePlayerOverlay.computeWatermarkPlacement(
                        1920,
                        1080,
                        288,
                        88,
                        24,
                        12,
                        24,
                        16,
                        MobilePlayerOverlay.WATERMARK_POS_TOP_LEFT,
                        28,
                        24,
                        16);
        MobilePlayerOverlay.CornerPlacement bl =
                MobilePlayerOverlay.computeWatermarkPlacement(
                        1920,
                        1080,
                        288,
                        88,
                        24,
                        12,
                        24,
                        16,
                        MobilePlayerOverlay.WATERMARK_POS_BOTTOM_LEFT,
                        28,
                        24,
                        16);
        MobilePlayerOverlay.CornerPlacement br =
                MobilePlayerOverlay.computeWatermarkPlacement(
                        1920,
                        1080,
                        288,
                        88,
                        24,
                        12,
                        24,
                        16,
                        MobilePlayerOverlay.WATERMARK_POS_BOTTOM_RIGHT,
                        28,
                        24,
                        16);
        check(
                tl.leftPx == 52
                        && tl.topPx == 36
                        && bl.leftPx == 52
                        && bl.topPx == 1080 - 16 - 24 - 16 - 88
                        && br.leftPx == 1920 - 24 - 28 - 288
                        && br.topPx == bl.topPx,
                "Bug8: watermark placement honors safe insets and bottom clearance across all 3 corners");

        check(
                !MobilePlayerOverlay.shouldWatermarkRender(
                                MobilePlayerOverlay.WATERMARK_MODE_OFF, false, false, false, false)
                        && MobilePlayerOverlay.shouldWatermarkRender(
                                MobilePlayerOverlay.WATERMARK_MODE_ALWAYS,
                                false,
                                false,
                                false,
                                true)
                        && !MobilePlayerOverlay.shouldWatermarkRender(
                                MobilePlayerOverlay.WATERMARK_MODE_ALWAYS,
                                false,
                                false,
                                true,
                                false)
                        && MobilePlayerOverlay.shouldWatermarkRender(
                                MobilePlayerOverlay.WATERMARK_MODE_FADE, false, false, false, false)
                        && !MobilePlayerOverlay.shouldWatermarkRender(
                                MobilePlayerOverlay.WATERMARK_MODE_FADE, false, false, false, true)
                        && !MobilePlayerOverlay.shouldWatermarkRender(
                                MobilePlayerOverlay.WATERMARK_MODE_ALWAYS,
                                true,
                                false,
                                false,
                                false),
                "Bug8: watermark visibility handles 常显, 渐隐 timeout, 不显, expanded controls avoidance, and miniMode");

        // 3. Corner HUD one-click master off (including battery) + Issue #243 follow-controls hide
        int allOn =
                Prefs.HUD_CLOCK | Prefs.HUD_BATTERY | Prefs.HUD_NET_SPEED | Prefs.HUD_RESOLUTION;
        check(
                MobilePlayerOverlay.toggleCornerHudMasterMask(allOn, allOn, false) == 0
                        && MobilePlayerOverlay.toggleCornerHudMasterMask(0, allOn, true) == allOn
                        && MobilePlayerOverlay.toggleCornerHudMasterMask(0, 0, true)
                                == (Prefs.HUD_CLOCK | Prefs.HUD_BATTERY | Prefs.HUD_NET_SPEED),
                "Bug8: corner HUD master switch turns OFF all telemetry (including battery) and restores previous mask");

        check(
                !MobilePlayerOverlay.shouldShowCornerHud(false, allOn, false, false, false, true)
                        && !MobilePlayerOverlay.shouldShowCornerHud(
                                false, allOn, false, true, false, true)
                        && !MobilePlayerOverlay.shouldShowCornerHud(
                                true, allOn, false, false, false, true)
                        && MobilePlayerOverlay.shouldShowCornerHud(
                                true, allOn, false, true, false, true)
                        && !MobilePlayerOverlay.shouldShowCornerHud(
                                false, 0, false, false, false, false),
                "Bug8 (#243): followControlsHide hides status HUD when player controls hide (default & custom pos)");

        // 4. Issue #240: Global skip intro/outro fallback when per-video override is 0
        check(
                PlaybackControls.resolveEffectiveSkipSeconds(0, 90) == 90
                        && PlaybackControls.resolveEffectiveSkipSeconds(45, 90) == 45
                        && PlaybackControls.resolveEffectiveSkipSeconds(0, 240) == 180
                        && PlaybackControls.resolveEffectiveSkipSeconds(-5, 0) == 0,
                "Bug8 (#240): PlaybackControls.resolveEffectiveSkipSeconds honors per-video override and falls back to global SKIP_INTRO/OUTRO");

        // 5. Issue #237: CspEngine passes mutable lists to spider.detailContent &
        // spider.playerContent
        List<String> singleId = CspEngine.mutableSingleId("vod-123");
        singleId.add("extra");
        singleId.set(0, "vod-456");
        List<String> flagsFromImmutable =
                CspEngine.mutableFlags(java.util.Collections.singletonList("vip"));
        flagsFromImmutable.add("extra");
        List<String> flagsFromNull = CspEngine.mutableFlags(null);
        flagsFromNull.add("ok");
        check(
                singleId.size() == 2
                        && "vod-456".equals(singleId.get(0))
                        && flagsFromImmutable.size() == 2
                        && flagsFromNull.size() == 1,
                "Bug8 (#237): CspEngine mutableSingleId and mutableFlags return mutable ArrayLists");

        // 6. Issue #214: Search page stability, exit-preservation with hits vs 0-hit drop, scope
        // pills
        check(
                MobileSearchPage.shouldFreezeVisiblePageDuringStream(false, 24, 24, true)
                        && !MobileSearchPage.shouldFreezeVisiblePageDuringStream(true, 24, 24, true)
                        && !MobileSearchPage.shouldFreezeVisiblePageDuringStream(
                                false, 12, 24, true)
                        && !MobileSearchPage.shouldFreezeVisiblePageDuringStream(
                                false, 24, 24, false),
                "Bug8 (#214): search freezes already-full page during streaming to stop card jumping");

        check(
                MobileSearchPage.isCustomScopeSelected(0, 2, 0)
                        && MobileSearchPage.isCustomScopeSelected(1, 0, 3)
                        && !MobileSearchPage.isCustomScopeSelected(3, 0, 3)
                        && !MobileSearchPage.isCustomScopeSelected(0, 0, 3),
                "Bug8 (#214): isCustomScopeSelected drives mutually exclusive highlight between 勾选片源 and 一键全搜");

        MobileSearchPage.invalidateSession();
        Object fakeCfg = new Object();
        long pTok = MobileSearchPage.beginPage();
        MobileSearchPage.SearchSession partial =
                MobileSearchPage.startSession(pTok, "测试片", false, fakeCfg, 1, 1, 3);
        Cms.Site testSite = new Cms.Site();
        testSite.key = "s1";
        testSite.name = "源1";
        Cms.Video testVid = new Cms.Video();
        testVid.id = "v1";
        testVid.title = "测试片";
        check(
                MobileSearchPage.acceptBatchIfCurrent(
                        partial,
                        false,
                        fakeCfg,
                        1,
                        1,
                        java.util.Collections.singletonList(
                                new MobileSearchPage.Hit(testSite, testVid))),
                "Bug8 (#214): partial search accepts initial hits");
        MobileSearchPage.onPageExit();
        check(
                partial.cancelled
                        && partial.preservedOnExit
                        && partial.canRenderResults(false, fakeCfg, 1)
                        && !partial.canRenderResults(true, fakeCfg, 1)
                        && !MobileSearchPage.acceptBatchIfCurrent(
                                partial,
                                false,
                                fakeCfg,
                                1,
                                1,
                                java.util.Collections.singletonList(
                                        new MobileSearchPage.Hit(testSite, testVid)))
                        && MobileSearchPage.cachedSessionFor(false, fakeCfg, 1) == partial,
                "Bug8 (#214): exiting mid-search with hits cancels background pool yet preserves results for pagination on return");
        MobileSearchPage.invalidateSession();

        // 7. Issue #214: UpdatePolicy GitHub-first vs Mirror-first source priority
        String[] mirrorFeeds = UpdatePolicy.feeds("preview", true, false);
        String[] ghFeeds = UpdatePolicy.feeds("preview", true, true);
        String[] baseDl = UpdatePolicy.downloads("0.7.12", true);
        String[] ghDl = UpdatePolicy.reorderDownloads(baseDl, true);
        String[] mirrorDl = UpdatePolicy.reorderDownloads(baseDl, false);
        check(
                mirrorFeeds[0].startsWith(UpdatePolicy.MIRROR)
                        && ghFeeds[0].startsWith(UpdatePolicy.FEED)
                        && ghFeeds[1].startsWith(UpdatePolicy.MIRROR)
                        && mirrorDl[0].startsWith(UpdatePolicy.MIRROR)
                        && ghDl[0].startsWith("https://github.com/")
                        && ghDl[1].startsWith(UpdatePolicy.MIRROR),
                "Bug8 (#214): UpdatePolicy honors GitHub-first vs Mirror-first feed & download ordering");

        // 8. UI & Wiring checks for iOS capsule switches, battery toggle in More menu,
        // #246/#224/#214
        String controlsSrc = readUtf8(new File(srcRoot, "PlaybackControls.java"));
        String settingsSrc = readUtf8(new File(srcRoot, "MobileSettingsScreen.java"));
        String danmuSrc = readUtf8(new File(srcRoot, "DanmuSettingsPanel.java"));
        String stylerSrc = readUtf8(new File(srcRoot, "PluginDialogStyler.java"));
        String updateScreenSrc = readUtf8(new File(srcRoot, "UpdateScreen.java"));
        check(
                controlsSrc.contains("new UiWidgets.IosSwitchView")
                        && !controlsSrc.contains("badge.setText(on ? \"已开启\" : \"已关闭\")")
                        && !controlsSrc.contains("stateBadge.setText(on ? \"显示\" : \"隐藏\")")
                        && controlsSrc.contains("\"显示电池电量\"")
                        && controlsSrc.contains("Prefs.HUD_BATTERY")
                        && controlsSrc.contains("Prefs.PLAYER_CORNER_HUD_FOLLOW_CONTROLS")
                        && controlsSrc.contains("\"透明艺术字\"")
                        && controlsSrc.contains("showMobileHudDisplaySubSheet")
                        && controlsSrc.contains("showMobileAvDisplaySubSheet")
                        && controlsSrc.contains("showMobileTimingAndLoopSubSheet")
                        && controlsSrc.contains("showMobileCastAndModeSubSheet")
                        && settingsSrc.contains("showArtisticWatermarkConfigSheet")
                        && settingsSrc.contains("toggleCornerHudMasterMask")
                        && danmuSrc.contains("new UiWidgets.IosSwitchView")
                        && stylerSrc.contains("ensureMobileDialogScrollable")
                        && stylerSrc.contains("safeTextTop")
                        && updateScreenSrc.contains("pickDownloadSourcePriority"),
                "Bug8 wiring: multi-level More menu, iOS capsule switches, battery/master/watermark toggles, #246 scrollable plugin dialog, #224 QR separation, and #214 interactive update priority wired");
    }
}
