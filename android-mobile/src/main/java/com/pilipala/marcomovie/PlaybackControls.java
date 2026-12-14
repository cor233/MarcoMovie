package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.ClipDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import com.pilipala.marcomovie.hud.PlaybackStateProbe;
import com.pilipala.marcomovie.hud.PlayerHudPrefs;
import com.pilipala.marcomovie.hud.SkipCountdownPill;
import com.pilipala.marcomovie.hud.SleepTimerSheet;

import java.util.*;

/** Independent TV playback controls. Every visible action is wired to playback state. */
final class PlaybackControls {
    static final int ICON_PLAY_PAUSE = 0;
    static final int ICON_NEXT = 1;
    static final int ICON_EPISODES = 2;
    static final int ICON_SUBTITLES = 3;
    static final int ICON_AUDIO = 4;
    static final int ICON_LINES = 5;
    static final int ICON_SPEED = 6;
    static final int ICON_MORE = 7;
    static final int ICON_SKIP_INTRO = 8;
    static final int ICON_SKIP_OUTRO = 9;
    static final int ICON_CAST = 10;

    final MainActivity a;
    final boolean modernTv;
    final Cms.Site site;
    final Cms.Video video;
    final Cms.Episode resolved;
    final LinearLayout dockOverlay;
    final SeekBar timeline;
    final SubtitleOverlayView subtitle;
    VideoOutput surface;
    final PlaybackEffects effects = new PlaybackEffects();
    final DanmakuView danmaku;
    boolean danmakuLoaded;
    private DanmuSegmentCache danmuSegmentCache;
    private DanmuProvider.CancellationToken danmuMatchToken;
    private DanmuProvider.Candidate activeDanmuCandidate;
    private int danmuSessionSerial;
    private String activeDanmuServerSignature = "";
    private String lastObservedDanmuServerSignature = "";
    private boolean lastDanmuTvSeeking;
    private boolean lastDanmuPlaying;
    private float lastDanmuSpeed = 1f;
    private FirstPlayGestureHint firstPlayGestureHint;
    boolean currentMobileLandscape;
    final Map<String, Button> buttons = new LinkedHashMap<>();
    private FrameLayout mobilePrevBtn;
    private FrameLayout mobileNextBtn;
    private LinearLayout mobileDanmuCapsule;
    private MobileIcons.IconView mobileDanmuIcon;
    private TextView mobileDanmuLabel;
    private TextView mobileSpeedLabel;
    private LinearLayout mobileSpeedPill;
    private TextView mobileKernelLabel;
    Button lastFocusedModernButton;
    TextView buttonTooltip;
    private TooltipBubbleDrawable buttonTooltipBg;
    private Button activeTooltipButton;
    private String activeTooltipKey;
    private Runnable pendingTooltipHide;
    Dialog activeDialog;
    View menuAnchor;
    String lastSubtitle = "";
    private java.io.File activeSubtitleFile;
    private volatile List<AiSubtitleTranslator.SrtCue> liveAiSubtitleCues;
    private volatile String[] liveAiSubtitleTranslations;
    private volatile boolean liveAiSubtitleBilingual = true;
    private String lastLiveAiSubtitleText;
    boolean dialogOpen, transitioning;

    void setActiveSubtitleFile(java.io.File file) {
        this.activeSubtitleFile = file;
    }

    java.io.File activeSubtitleFile() {
        return activeSubtitleFile;
    }

    void setLiveAiSubtitles(
            List<AiSubtitleTranslator.SrtCue> cues, String[] translations, boolean bilingual) {
        this.liveAiSubtitleCues = cues;
        this.liveAiSubtitleTranslations = translations;
        this.liveAiSubtitleBilingual = bilingual;
        this.lastLiveAiSubtitleText = null;
        if (a.player != null && a.prepared) {
            renderLiveAiSubtitleAt(a.player.getCurrentPosition());
        }
    }

    boolean hasLiveAiSubtitles() {
        return liveAiSubtitleCues != null && !liveAiSubtitleCues.isEmpty();
    }

    void clearLiveAiSubtitles() {
        this.liveAiSubtitleCues = null;
        this.liveAiSubtitleTranslations = null;
        this.lastLiveAiSubtitleText = null;
        if (subtitle != null) {
            subtitle.setLiveOverrideText(null);
        }
    }

    private void renderLiveAiSubtitleAt(long positionMs) {
        List<AiSubtitleTranslator.SrtCue> cues = liveAiSubtitleCues;
        if (cues == null || subtitle == null) return;
        String text =
                AiSubtitleTranslator.activeCueTextAt(
                        cues, liveAiSubtitleTranslations, positionMs, liveAiSubtitleBilingual);
        if (!text.equals(lastLiveAiSubtitleText)) {
            lastLiveAiSubtitleText = text;
            subtitle.setLiveOverrideText(text);
        }
    }

    private TvMarkerHost markerState;
    private final TvMarkerTailGate markerTail = new TvMarkerTailGate();
    private MoviePlayer markerObservedPlayer;
    static final long SKIP_DOUBLE_CLICK_MS = 420L;
    static final int SKIP_TAP_SCHEDULE_SINGLE = 1;
    static final int SKIP_TAP_TRIGGER_DOUBLE = 2;
    static final int SKIP_TAP_FLUSH_OTHER_AND_SCHEDULE = 3;
    private boolean pendingSkipTapActive;
    private boolean pendingSkipTapIntro;
    private long pendingSkipTapAtMs;
    private Runnable pendingSkipTapRunnable;

    // Session-scoped sleep timer (cold-start default OFF; persists across in-place episode
    // transitions within the same playback session, cleared on exit/destroy/new playback session).
    static final SleepTimerSheet.Controller SESSION_SLEEP_TIMER = new SleepTimerSheet.Controller();
    private static boolean preserveSleepTimerForInPlaceSwitch;
    final SkipCountdownPill skipCountdownPill;
    final SleepTimerSheet.WarningPill sleepWarningPill;
    boolean outroSkipCancelledForEpisode;
    private int pendingIntroSkipMs;
    private boolean lastControlsVisibleForSkip;

    static void markSleepTimerInPlaceSwitch() {
        preserveSleepTimerForInPlaceSwitch = true;
    }

    static void clearSleepTimerOnLeave() {
        preserveSleepTimerForInPlaceSwitch = false;
        SESSION_SLEEP_TIMER.cancel();
    }

    /** Reserved Wave 2 danmu mount hook (null in Wave 1; preserves existing DanmakuView). */
    Runnable danmuMountHook;

    FrameLayout firstPlayGestureHintSlot() {
        return a.playerChrome != null ? a.playerChrome.firstPlayGestureHintSlot : null;
    }

    void setDanmuMountHook(Runnable hook) {
        danmuMountHook = hook;
    }

    void updateSafeTop(int safeTopPx) {
        if (sleepWarningPill != null) {
            sleepWarningPill.updateSafeTop(safeTopPx);
        }
    }

    private void hideSleepWarning() {
        if (sleepWarningPill == null) return;
        boolean hadFocus = sleepWarningPill.hasFocus();
        sleepWarningPill.hide();
        syncSleepWarningTvFocusLinks(false);
        if (hadFocus && a.isTvDevice()) {
            if (a.controlsVisible) {
                if (modernTv
                        && lastFocusedModernButton != null
                        && lastFocusedModernButton.getVisibility() == View.VISIBLE) {
                    lastFocusedModernButton.requestFocus();
                } else if (timeline != null) {
                    timeline.requestFocus();
                }
            } else if (a.root != null) {
                a.root.requestFocus();
            }
        }
    }

    private void syncSleepWarningTvFocusLinks(boolean warningVisible) {
        if (!a.isTvDevice() || sleepWarningPill == null) return;
        int warningExtendId = sleepWarningPill.getExtendButtonId();
        if (modernTv) {
            for (Button b : buttons.values()) {
                if (b instanceof ModernIconButton && b.getVisibility() == View.VISIBLE) {
                    b.setNextFocusUpId(
                            SleepTimerSheet.resolveActionUpFocusId(
                                    warningVisible, warningExtendId, b.getId()));
                }
            }
            if (warningVisible) {
                int downId =
                        lastFocusedModernButton != null
                                        && lastFocusedModernButton.getVisibility() == View.VISIBLE
                                ? lastFocusedModernButton.getId()
                                : (timeline != null ? timeline.getId() : View.NO_ID);
                sleepWarningPill.setDownFocusTargetId(downId);
            }
        } else if (timeline != null) {
            timeline.setNextFocusUpId(
                    SleepTimerSheet.resolveActionUpFocusId(
                            warningVisible, warningExtendId, View.NO_ID));
            if (warningVisible) {
                sleepWarningPill.setDownFocusTargetId(timeline.getId());
            }
        }
    }

    boolean canRunSkipCountdown() {
        boolean inPip = android.os.Build.VERSION.SDK_INT >= 24 && a.isInPictureInPictureMode();
        PlaybackStateProbe.Snapshot snap =
                a.player != null && a.prepared ? PlaybackStateProbe.inspect(a.player) : null;
        boolean playbackIntended = PlaybackStateProbe.isPlaybackIntended(a.playing, snap);
        boolean activeDialogShowing = activeDialog != null && activeDialog.isShowing();
        return PlaybackStateProbe.canRunSkipCountdown(
                a.foreground,
                a.miniMode,
                inPip,
                a.playerLocked,
                a.prepared,
                playbackIntended,
                transitioning,
                activeDialogShowing);
    }

    void syncSkipCountdownLifecycle() {
        if (skipCountdownPill != null) {
            skipCountdownPill.syncPlaybackGuard();
        }
    }

    private static int findDanmakuOverlayIndex(ViewGroup playbackLayer) {
        if (playbackLayer == null) return -1;
        int found = -1;
        for (int i = 0; i < playbackLayer.getChildCount(); i++) {
            View child = playbackLayer.getChildAt(i);
            if (child instanceof DanmakuView || "danmaku-view".equals(child.getTag())) {
                found = i;
            }
        }
        return found;
    }

    /**
     * Enforces strict playback layer Z-order: Video surface (0) -> DanmakuView (1) ->
     * SubtitleOverlayView (2) -> HUD overlays (3+), ensuring subtitles always render above danmaku.
     */
    static void mountMediaOverlaysInZOrder(
            ViewGroup playbackLayer,
            View danmakuView,
            ViewGroup.LayoutParams danmakuLp,
            View subtitleView,
            ViewGroup.LayoutParams subtitleLp) {
        if (playbackLayer == null) return;
        if (danmakuView != null) {
            if (danmakuView.getParent() instanceof ViewGroup) {
                ((ViewGroup) danmakuView.getParent()).removeView(danmakuView);
            }
            int danmakuIndex = Math.min(1, playbackLayer.getChildCount());
            if (danmakuLp != null) {
                playbackLayer.addView(danmakuView, danmakuIndex, danmakuLp);
            } else {
                playbackLayer.addView(danmakuView, danmakuIndex);
            }
        }
        if (subtitleView != null) {
            if (subtitleView.getParent() instanceof ViewGroup) {
                ((ViewGroup) subtitleView.getParent()).removeView(subtitleView);
            }
            int subtitleIndex;
            if (danmakuView != null) {
                int dmIdx = playbackLayer.indexOfChild(danmakuView);
                subtitleIndex = dmIdx >= 0 ? dmIdx + 1 : Math.min(2, playbackLayer.getChildCount());
            } else {
                int existingDmIdx = findDanmakuOverlayIndex(playbackLayer);
                subtitleIndex =
                        existingDmIdx >= 0
                                ? existingDmIdx + 1
                                : Math.min(1, playbackLayer.getChildCount());
            }
            if (subtitleLp != null) {
                playbackLayer.addView(subtitleView, subtitleIndex, subtitleLp);
            } else {
                playbackLayer.addView(subtitleView, subtitleIndex);
            }
        }
    }

    void onScreenLockRequested() {
        if (skipCountdownPill != null) {
            skipCountdownPill.dismissSilently();
        }
        hideFirstPlayGestureHint();
    }

    private boolean subtitlePrefAppliedForEpisode = false;
    private boolean audioPrefAppliedForEpisode = false;

    void resetEpisodeTransientState() {
        cancelPendingSkipTap();
        outroSkipCancelledForEpisode = false;
        subtitlePrefAppliedForEpisode = false;
        audioPrefAppliedForEpisode = false;
        pendingIntroSkipMs = 0;
        if (skipCountdownPill != null) skipCountdownPill.dismissSilently();
        closeSegmentedDanmuSession();
        danmakuLoaded = false;
        hideFirstPlayGestureHint();
    }

    private void cancelPendingSkipTap() {
        if (pendingSkipTapRunnable != null && a != null && a.ui != null) {
            a.ui.removeCallbacks(pendingSkipTapRunnable);
        }
        pendingSkipTapRunnable = null;
        pendingSkipTapActive = false;
    }

    static int decideSkipTap(
            boolean pendingActive,
            boolean pendingIntro,
            long pendingAtMs,
            boolean tappedIntro,
            long nowMs) {
        if (pendingActive && pendingIntro == tappedIntro) {
            long delta = nowMs - pendingAtMs;
            if (delta >= 0L && delta <= SKIP_DOUBLE_CLICK_MS) {
                return SKIP_TAP_TRIGGER_DOUBLE;
            }
        }
        if (pendingActive && pendingIntro != tappedIntro) {
            return SKIP_TAP_FLUSH_OTHER_AND_SCHEDULE;
        }
        return SKIP_TAP_SCHEDULE_SINGLE;
    }

    static int captureSkipSecondsFromPlayback(
            boolean intro, int currentPlayerPosMs, int currentPlayerDurMs) {
        if (currentPlayerPosMs <= 0) return 0;
        if (intro) {
            return VideoSkipStore.clampSkipSeconds(Math.max(1, currentPlayerPosMs / 1000));
        }
        if (currentPlayerDurMs > currentPlayerPosMs) {
            int remain = (currentPlayerDurMs - currentPlayerPosMs) / 1000;
            if (remain <= 0) return 1;
            if (remain > VideoSkipStore.MAX_SKIP_SECONDS) return -1;
            return VideoSkipStore.clampSkipSeconds(remain);
        }
        return VideoSkipStore.clampSkipSeconds(Math.max(1, currentPlayerPosMs / 1000));
    }

    static int resolveSkipDialogWidthPx(int windowWidthPx, int maxWidthPx, int horizontalMarginPx) {
        int safeWin = Math.max(240, windowWidthPx);
        int bounded = safeWin - Math.max(0, horizontalMarginPx);
        return Math.max(240, Math.min(bounded, maxWidthPx));
    }

    TvMarkerHost markers() {
        if (markerState == null) markerState = new TvMarkerHost(a, this);
        return markerState;
    }

    void resetMarkers() {
        if (markerState != null) markerState.abort();
        markerState = null;
        markerTail.reset();
    }

    void refreshMarkerPlaybackMode() {
        if (a.isTvDevice() && a.player != null && a.prepared && !a.isLive() && !a.isCast())
            a.player.setRepeatOne(
                    a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 1
                            && outroPosition(a.player.getDuration()) == 0);
    }

    private int introPosition(int duration) {
        int legacy = getVideoIntro(a, site, video) * 1000;
        return a.isTvDevice() && !a.isLive() && !a.isCast()
                ? (int) Math.min(Integer.MAX_VALUE, markers().effective(true, duration, legacy))
                : legacy;
    }

    private long outroPosition(int duration) {
        int tail = getVideoOutro(a, site, video) * 1000;
        long legacy = tail > 0 && tail < duration ? duration - tail : 0;
        return a.isTvDevice() && !a.isLive() && !a.isCast()
                ? markers().effective(false, a.player == null ? 0 : a.player.getDuration(), legacy)
                : legacy;
    }

    boolean touchSeeking, sliderSeeking;
    long lastSeekTimeMs;
    int lastSeekTargetMs = -1;
    int pendingResumeMs;
    int videoWidth, videoHeight;

    boolean isUserSeeking() {
        return touchSeeking || sliderSeeking;
    }

    void recordUserSeek(int targetMs) {
        lastSeekTimeMs = android.os.SystemClock.uptimeMillis();
        lastSeekTargetMs = Math.max(0, targetMs);
        SeekCommitGuard.forHost(a).beginSeek(lastSeekTargetMs);
        timeline.setProgress(lastSeekTargetMs);
        onDanmuSeekSettled(lastSeekTargetMs);
    }

    void onDanmuSeekInitiated() {
        if (danmaku != null) {
            danmaku.onSeekInitiated();
        }
    }

    void onDanmuSeekSettled(long targetRawPositionMs) {
        if (danmaku != null) {
            danmaku.onSeekSettled(Math.max(0L, targetRawPositionMs));
        }
    }

    void onDanmuPlaySpeedChanged(float speed) {
        if (speed <= 0f) return;
        lastDanmuSpeed = speed;
        if (danmaku != null) {
            danmaku.setPlaySpeed(speed);
        }
    }

    void syncDanmuPlaybackState() {
        if (danmaku == null || danmaku.closed) return;
        reconcileDetachedSegmentedDanmuSession();
        boolean tvSeeking = a.isTvDevice() && a.seekGesture.active;
        if (tvSeeking && !lastDanmuTvSeeking) {
            onDanmuSeekInitiated();
        } else if (!tvSeeking && lastDanmuTvSeeking) {
            long pos = a.player != null && a.prepared ? a.player.getCurrentPosition() : 0L;
            onDanmuSeekSettled(pos);
        }
        lastDanmuTvSeeking = tvSeeking;

        if (a.player != null && a.prepared) {
            float speed = a.player.getSpeed();
            if (speed > 0f && Math.abs(speed - lastDanmuSpeed) > 0.01f) {
                onDanmuPlaySpeedChanged(speed);
            }
        }

        boolean nowPlaying = a.playing && a.player != null && a.prepared;
        if (nowPlaying != lastDanmuPlaying) {
            lastDanmuPlaying = nowPlaying;
            if (danmaku.enabled) {
                if (danmuSegmentCache != null
                        && danmaku.hasSegmentCache()
                        && a.player != null
                        && a.prepared) {
                    danmuSegmentCache.onPlaybackTick(a.player.getCurrentPosition(), nowPlaying);
                }
                danmaku.invalidate();
            }
        }
    }

    static boolean shouldCloseDetachedSegmentCache(
            boolean hasTrackedCache, boolean viewHasSegmentCache) {
        return hasTrackedCache && !viewHasSegmentCache;
    }

    private void reconcileDetachedSegmentedDanmuSession() {
        if (shouldCloseDetachedSegmentCache(
                danmuSegmentCache != null, danmaku != null && danmaku.hasSegmentCache())) {
            closeSegmentedDanmuSession();
        }
    }

    void closeSegmentedDanmuSession() {
        danmuSessionSerial++;
        if (danmuMatchToken != null) {
            danmuMatchToken.cancel();
            danmuMatchToken = null;
        }
        activeDanmuCandidate = null;
        activeDanmuServerSignature = "";
        DanmuSegmentCache cache = danmuSegmentCache;
        danmuSegmentCache = null;
        if (danmaku != null) {
            danmaku.detachSegmentCache();
        }
        if (cache != null) {
            cache.close();
        }
    }

    void loadLocalDanmakuText(String text) {
        closeSegmentedDanmuSession();
        danmaku.enabled(true);
        danmaku.loadText(
                text,
                new DanmakuView.Listener() {
                    public void loaded(int count) {
                        danmakuLoaded = count > 0;
                        syncMobileDanmakuCapsule();
                        a.toast("已加载 " + count + " 条弹幕");
                    }

                    public void error(String message) {
                        a.notice(message);
                    }
                });
    }

    private void maybeShowFirstPlayGestureHint() {
        if (a.isLive() || a.isCast() || a.miniMode || a.playerLocked || transitioning) return;
        FrameLayout slot = firstPlayGestureHintSlot();
        if (slot == null) return;
        if (firstPlayGestureHint == null) {
            firstPlayGestureHint = new FirstPlayGestureHint(a);
            firstPlayGestureHint.setTag("first-play-gesture-hint");
            FrameLayout.LayoutParams lp =
                    new FrameLayout.LayoutParams(
                            FrameLayout.LayoutParams.WRAP_CONTENT,
                            FrameLayout.LayoutParams.WRAP_CONTENT,
                            Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            lp.leftMargin = a.dp(16);
            lp.rightMargin = a.dp(16);
            lp.bottomMargin = a.dp(a.isTvDevice() ? 132 : 96);
            slot.addView(firstPlayGestureHint, lp);
        }
        boolean reducedTransparency =
                a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        boolean shown =
                firstPlayGestureHint.showIfEligible(
                        a.isTvDevice(),
                        a.reduced,
                        reducedTransparency,
                        () -> {
                            FrameLayout s = firstPlayGestureHintSlot();
                            if (s != null) s.setVisibility(View.GONE);
                        });
        slot.setVisibility(shown ? View.VISIBLE : View.GONE);
    }

    private void hideFirstPlayGestureHint() {
        if (firstPlayGestureHint != null) {
            firstPlayGestureHint.hideImmediate();
        }
        FrameLayout slot = firstPlayGestureHintSlot();
        if (slot != null) {
            slot.setVisibility(View.GONE);
        }
    }

    int displayPosition(int actualPositionMs) {
        if (lastSeekTargetMs >= 0
                && android.os.SystemClock.uptimeMillis() - lastSeekTimeMs < 3500
                && Math.abs(actualPositionMs - lastSeekTargetMs) > 2500) {
            return lastSeekTargetMs;
        }
        return actualPositionMs;
    }

    PlaybackControls(
            MainActivity host,
            LinearLayout overlay,
            LinearLayout progress,
            VideoOutput texture,
            Cms.Site s,
            Cms.Video v,
            Cms.Episode ep) {
        a = host;
        boolean preservedSleep = preserveSleepTimerForInPlaceSwitch;
        preserveSleepTimerForInPlaceSwitch = false;
        SESSION_SLEEP_TIMER.onNewPlaybackSession(
                preservedSleep, android.os.SystemClock.uptimeMillis());
        lastControlsVisibleForSkip = a.controlsVisible;
        modernTv = a.isTvDevice() && a.prefs.getInt(Prefs.TV_PLAYER_STYLE, 0) == 0;
        site = s;
        video = v;
        resolved = ep;
        dockOverlay =
                (modernTv && host.playerChrome != null && host.playerChrome.actionHost != null)
                        ? host.playerChrome.actionHost
                        : overlay;
        if (dockOverlay != null) {
            dockOverlay.setMotionEventSplittingEnabled(false);
        }
        surface = texture;
        danmaku =
                new DanmakuView(
                        a,
                        new DanmakuView.Clock() {
                            public int position() {
                                return a.player == null ? 0 : a.player.getCurrentPosition();
                            }

                            public boolean playing() {
                                return a.player != null && a.player.isPlaying();
                            }
                        });
        danmaku.setTag("danmaku-view");
        subtitle = new SubtitleOverlayView(a);
        subtitle.setUserDefaultStyle();
        subtitle.setPadding(a.dp(40), 0, a.dp(40), a.dp(12));
        FrameLayout.LayoutParams caption = new FrameLayout.LayoutParams(-1, -1, Gravity.BOTTOM);
        caption.bottomMargin =
                a.dp(
                        a.isTvDevice()
                                ? 168
                                : Prefs.clampSubtitleBottom(
                                        a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24)));
        mountMediaOverlaysInZOrder(
                a.playbackLayer, danmaku, new FrameLayout.LayoutParams(-1, -1), subtitle, caption);
        DanmuSettingsPanel.DanmuConfig initialDanmuCfg =
                DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
        lastObservedDanmuServerSignature = danmuServerSignature(initialDanmuCfg);
        danmaku.applyConfig(initialDanmuCfg);
        applyMobileDanmakuStyle();
        applySubtitleStyle();
        boolean reducedTransparency =
                a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        skipCountdownPill = new SkipCountdownPill(a, a.isTvDevice());
        skipCountdownPill.setReducedTransparency(reducedTransparency);
        skipCountdownPill.setPlaybackGuard(this::canRunSkipCountdown);
        skipCountdownPill.setTouchInteractionHook(
                () -> {
                    if (a.touchPlayerGesture != null) a.touchPlayerGesture.cancelActiveGesture();
                });
        skipCountdownPill.setSilentDismissListener(
                wasIntro -> {
                    if (!wasIntro && !outroSkipCancelledForEpisode) {
                        // Allow TV outro skip to cleanly re-evaluate when foreground playback
                        // resumes after pause/call/background without marking user-cancelled.
                        markerTail.reset();
                    }
                });
        skipCountdownPill.setCallbacks(
                new SkipCountdownPill.Callbacks() {
                    @Override
                    public void onSkipExecute(boolean intro, int targetPositionMs) {
                        if (intro) pendingIntroSkipMs = 0;
                        executeSkipAction(intro, targetPositionMs);
                    }

                    @Override
                    public void onCancelled(boolean intro) {
                        if (intro) {
                            pendingIntroSkipMs = 0;
                        } else {
                            outroSkipCancelledForEpisode = true;
                        }
                    }

                    @Override
                    public void onTvDialogStateChanged(boolean open) {
                        if (open) {
                            dialogOpen = true;
                            hideButtonTooltip(true);
                        } else if (activeDialog == null || !activeDialog.isShowing()) {
                            dialogOpen = false;
                            if (a.isTvDevice()) {
                                View curFocus = a.getCurrentFocus();
                                boolean focusStillOnSkip =
                                        curFocus == null
                                                || curFocus == skipCountdownPill
                                                || (curFocus.getParent() != null
                                                        && curFocus.getParent().getParent()
                                                                == skipCountdownPill);
                                if (focusStillOnSkip) {
                                    if (a.controlsVisible) {
                                        if (timeline != null) timeline.requestFocus();
                                    } else if (a.root != null) {
                                        a.root.requestFocus();
                                    }
                                }
                                if (a.controlsVisible && a.playing) {
                                    a.scheduleHide();
                                }
                            }
                        }
                    }

                    @Override
                    public void onTvMediaKey(int keyCode) {
                        if (keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
                                || (keyCode == KeyEvent.KEYCODE_MEDIA_PLAY && !a.playing)
                                || (keyCode == KeyEvent.KEYCODE_MEDIA_PAUSE && a.playing)) {
                            a.togglePlayback();
                        }
                        a.showControls(true);
                    }

                    @Override
                    public void onTvMenuKey() {
                        a.showControls(true);
                        focusPrimaryAction();
                    }
                });
        FrameLayout.LayoutParams skipLp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.RIGHT);
        skipLp.rightMargin = a.dp(a.isTvDevice() ? 36 : 20);
        skipLp.bottomMargin = a.dp(a.isTvDevice() ? 96 : 84);
        a.playbackLayer.addView(skipCountdownPill, skipLp);

        sleepWarningPill =
                new SleepTimerSheet.WarningPill(
                        a,
                        a.isTvDevice(),
                        () -> {
                            SESSION_SLEEP_TIMER.extend15Minutes(
                                    android.os.SystemClock.uptimeMillis());
                            hideSleepWarning();
                            a.toast("定时关闭已延长 15 分钟");
                        },
                        () -> {
                            SESSION_SLEEP_TIMER.cancel();
                            hideSleepWarning();
                            a.toast("已取消定时关闭");
                        });
        sleepWarningPill.setReducedTransparency(reducedTransparency);
        sleepWarningPill.setTouchInteractionHook(
                () -> {
                    if (a.touchPlayerGesture != null) a.touchPlayerGesture.cancelActiveGesture();
                });
        FrameLayout.LayoutParams sleepLp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        int initialSafeTop = a.playerChrome != null ? a.playerChrome.windowInsets.top : 0;
        sleepLp.topMargin =
                SleepTimerSheet.computeWarningTopMarginPx(
                        a.isTvDevice(),
                        initialSafeTop,
                        a.getResources().getDisplayMetrics().density);
        a.playbackLayer.addView(sleepWarningPill, sleepLp);

        timeline = new SeekBar(a);
        timeline.setTag("timeline");
        timeline.setBackgroundColor(Color.TRANSPARENT);
        UiCompat.setDefaultFocusHighlightEnabled(timeline, false);
        timeline.setFocusable(true);
        if (modernTv) {
            if (android.os.Build.VERSION.SDK_INT >= 29) {
                timeline.setMinHeight(0);
            }
            timeline.setMinimumHeight(0);
            styleModernTimeline(false);
            timeline.setOnFocusChangeListener((focusedView, f) -> styleModernTimeline(f));
            timeline.setKeyProgressIncrement(15000);
            progress.addView(timeline, new LinearLayout.LayoutParams(-1, PlayerChrome.vp(a, 15)));
        } else if (a.isTvDevice()) {
            timeline.setOnFocusChangeListener(
                    (focusedView, f) ->
                            FocusMotion.style(
                                    a,
                                    timeline,
                                    f,
                                    0,
                                    0x16ffffff,
                                    16,
                                    MainActivity.WHITE,
                                    MainActivity.WHITE,
                                    false,
                                    1));
            UiCompat.tintSeekBar(timeline, 0xfff5f5f7, Color.WHITE);
            timeline.setKeyProgressIncrement(15000);
            progress.addView(timeline, new LinearLayout.LayoutParams(-1, a.dp(32)));
        } else {
            timeline.setFocusable(false);
            if (android.os.Build.VERSION.SDK_INT >= 29) {
                timeline.setMinHeight(0);
            }
            timeline.setMinimumHeight(0);
            styleMobileTimeline();
            timeline.setKeyProgressIncrement(15000);
            if (a.playerChrome != null && a.playerChrome.mobileSeekSlot != null) {
                a.playerChrome.mobileSeekSlot.removeAllViews();
                a.playerChrome.mobileSeekSlot.addView(
                        timeline, new FrameLayout.LayoutParams(-1, a.dp(30), Gravity.CENTER));
            } else {
                progress.addView(timeline, new LinearLayout.LayoutParams(-1, a.dp(30)));
            }
        }
        if (!a.isTvDevice()) {
            a.playbackLayer
                    .getViewTreeObserver()
                    .addOnGlobalLayoutListener(
                            () -> {
                                if (a.playbackControls == this && a.controlsVisible)
                                    alignMobileCaptions(true);
                            });
        }
        timeline.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    public void onStartTrackingTouch(SeekBar b) {
                        if (a.touchPlayerGesture != null) {
                            a.touchPlayerGesture.cancelActiveGesture();
                        }
                        sliderSeeking = true;
                        onDanmuSeekInitiated();
                        a.finishSeek(false);
                        a.scheduleHide();
                    }

                    public void onStopTrackingTouch(SeekBar b) {
                        boolean wasDragging = sliderSeeking;
                        sliderSeeking = false;
                        if (wasDragging && a.prepared && a.player != null) {
                            int target = b.getProgress();
                            recordUserSeek(target);
                            a.player.seekTo(target);
                            if (a.playClock != null && a.player.getDuration() > 0) {
                                a.playClock.setText(
                                        PlaybackController.formatTime(target)
                                                + " / "
                                                + PlaybackController.formatTime(
                                                        a.player.getDuration()));
                            }
                        } else if (wasDragging) {
                            onDanmuSeekSettled(
                                    a.player != null && a.prepared
                                            ? a.player.getCurrentPosition()
                                            : 0L);
                        }
                        a.scheduleHide();
                    }

                    public void onProgressChanged(SeekBar b, int position, boolean user) {
                        if (user && a.prepared && a.player != null) {
                            if (sliderSeeking) {
                                if (a.playClock != null && a.player.getDuration() > 0) {
                                    a.playClock.setText(
                                            PlaybackController.formatTime(position)
                                                    + " / "
                                                    + PlaybackController.formatTime(
                                                            a.player.getDuration()));
                                }
                            } else {
                                recordUserSeek(position);
                                a.player.seekTo(position);
                            }
                            a.scheduleHide();
                        }
                    }
                });
        boolean mobileLandscape = !a.isTvDevice() && !a.isPortrait();
        currentMobileLandscape = mobileLandscape;
        LinearLayout row = a.row();
        boolean live = "live".equals(site.key);
        String savedToolbarOrder =
                a.prefs != null ? a.prefs.getString(Prefs.TV_PLAYER_TOOLBAR_ORDER, "") : "";
        if (modernTv) {
            for (String actionKey : TvPlayerToolbarOrder.resolveOrder(savedToolbarOrder, true)) {
                addModernToolbarAction(row, actionKey, live);
            }
            registerHiddenAction("decoder", this::decoderMenu);
            registerHiddenAction("aspect", this::aspect);
        } else if (a.isTvDevice()) {
            for (String actionKey : TvPlayerToolbarOrder.resolveOrder(savedToolbarOrder, false)) {
                addClassicToolbarAction(row, actionKey, live);
            }
            // Keep aspect/subtitles action references in map for programmatic callers
            registerHiddenAction("aspect", this::aspect);
            registerHiddenAction("subtitles", () -> tracks(3));
        } else {
            // Mobile uses the horizontal high-frequency bottom deck built in rebuildToolDock;
            // register hidden action anchors for programmatic callers & compatibility.
            registerHiddenAction(
                    "episodes",
                    () -> {
                        if (live) a.chooseLiveChannel();
                        else chooseEpisodes();
                    });
            registerHiddenAction(
                    "lines",
                    () -> {
                        if (live) a.chooseLiveStream();
                        else chooseLine();
                    });
            registerHiddenAction("speed", this::speed);
            registerHiddenAction("subtitles", this::showMobileSubtitleSheet);
            registerHiddenAction("decoder", this::decoderMenu);
            registerHiddenAction("aspect", this::aspect);
            registerHiddenAction("audio-tracks", () -> tracks(1));
            registerHiddenAction("danmaku-tool", this::openDanmuSettingsPanel);
            registerHiddenAction("more", this::more);
        }
        timeline.setId(UiCompat.generateViewId());
        List<Button> all = new ArrayList<>();
        for (int i = 0; i < row.getChildCount(); i++) {
            View child = row.getChildAt(i);
            if (child instanceof Button) all.add((Button) child);
        }
        for (Button b : all) b.setId(UiCompat.generateViewId());
        if (!modernTv && !all.isEmpty()) {
            for (Button b : all) b.setNextFocusUpId(timeline.getId());
            timeline.setNextFocusDownId(all.get(0).getId());
            all.get(0).setNextFocusLeftId(all.get(all.size() - 1).getId());
            all.get(all.size() - 1).setNextFocusRightId(all.get(0).getId());
            all.get(0)
                    .setOnKeyListener(
                            (view, key, event) -> {
                                if (key != KeyEvent.KEYCODE_DPAD_LEFT) return false;
                                if (event.getAction() == KeyEvent.ACTION_DOWN)
                                    all.get(all.size() - 1).requestFocus();
                                return true;
                            });
            all.get(all.size() - 1)
                    .setOnKeyListener(
                            (view, key, event) -> {
                                if (key != KeyEvent.KEYCODE_DPAD_RIGHT) return false;
                                if (event.getAction() == KeyEvent.ACTION_DOWN)
                                    all.get(0).requestFocus();
                                return true;
                            });
        }
        rebuildToolDock(mobileLandscape);
        initButtonTooltip();
        updateLabels();
    }

    private void addModernToolbarAction(LinearLayout row, String key, boolean live) {
        switch (key) {
            case TvPlayerToolbarOrder.KEY_PLAY_PAUSE:
                addModernIcon(
                        row,
                        "播放 / 暂停",
                        TvPlayerToolbarOrder.KEY_PLAY_PAUSE,
                        ICON_PLAY_PAUSE,
                        () -> {
                            a.togglePlayback();
                            a.showControls(true);
                        });
                break;
            case TvPlayerToolbarOrder.KEY_NEXT_EPISODE:
                addModernIcon(
                        row,
                        live ? "下台" : "下一集",
                        TvPlayerToolbarOrder.KEY_NEXT_EPISODE,
                        ICON_NEXT,
                        () -> {
                            if (live) a.liveStep(1);
                            else if (!step(1))
                                showBubble("无下集", new String[] {"知道了"}, -1, i -> {}, "");
                        });
                break;
            case TvPlayerToolbarOrder.KEY_EPISODES:
                addModernIcon(
                        row,
                        live ? "频道" : "选集",
                        TvPlayerToolbarOrder.KEY_EPISODES,
                        ICON_EPISODES,
                        () -> {
                            if (live) a.chooseLiveChannel();
                            else chooseEpisodes();
                        });
                break;
            case TvPlayerToolbarOrder.KEY_SUBTITLES:
                addModernIcon(
                        row,
                        "字幕",
                        TvPlayerToolbarOrder.KEY_SUBTITLES,
                        ICON_SUBTITLES,
                        this::subtitleQuickMenu);
                break;
            case TvPlayerToolbarOrder.KEY_AUDIO_TRACKS:
                addModernIcon(
                        row,
                        "音轨",
                        TvPlayerToolbarOrder.KEY_AUDIO_TRACKS,
                        ICON_AUDIO,
                        () -> tracks(1));
                break;
            case TvPlayerToolbarOrder.KEY_LINES:
                addModernIcon(
                        row,
                        live ? "线路" : "换源",
                        TvPlayerToolbarOrder.KEY_LINES,
                        ICON_LINES,
                        () -> {
                            if (live) a.chooseLiveStream();
                            else chooseLine();
                        });
                break;
            case TvPlayerToolbarOrder.KEY_SPEED:
                addModernIcon(row, "倍速", TvPlayerToolbarOrder.KEY_SPEED, ICON_SPEED, this::speed);
                break;
            case TvPlayerToolbarOrder.KEY_SKIP_INTRO:
                addModernIcon(
                        row,
                        "片头",
                        TvPlayerToolbarOrder.KEY_SKIP_INTRO,
                        ICON_SKIP_INTRO,
                        () -> skip(true));
                break;
            case TvPlayerToolbarOrder.KEY_SKIP_OUTRO:
                addModernIcon(
                        row,
                        "片尾",
                        TvPlayerToolbarOrder.KEY_SKIP_OUTRO,
                        ICON_SKIP_OUTRO,
                        () -> skip(false));
                break;
            case TvPlayerToolbarOrder.KEY_MORE:
                addModernIcon(row, "更多", TvPlayerToolbarOrder.KEY_MORE, ICON_MORE, this::more);
                break;
        }
    }

    private void addClassicToolbarAction(LinearLayout row, String key, boolean live) {
        switch (key) {
            case TvPlayerToolbarOrder.KEY_NEXT_EPISODE:
                add(
                        row,
                        live ? "下台" : "下一集",
                        TvPlayerToolbarOrder.KEY_NEXT_EPISODE,
                        () -> {
                            if (live) a.liveStep(1);
                            else if (!step(1))
                                showBubble("无下集", new String[] {"知道了"}, -1, i -> {}, "");
                        });
                break;
            case TvPlayerToolbarOrder.KEY_EPISODES:
                add(
                        row,
                        live ? "频道" : "选集",
                        TvPlayerToolbarOrder.KEY_EPISODES,
                        () -> {
                            if (live) a.chooseLiveChannel();
                            else chooseEpisodes();
                        });
                break;
            case TvPlayerToolbarOrder.KEY_LINES:
                add(
                        row,
                        live ? "线路" : "换源",
                        TvPlayerToolbarOrder.KEY_LINES,
                        () -> {
                            if (live) a.chooseLiveStream();
                            else chooseLine();
                        });
                break;
            case TvPlayerToolbarOrder.KEY_SPEED:
                add(row, "倍速", TvPlayerToolbarOrder.KEY_SPEED, this::speed);
                break;
            case TvPlayerToolbarOrder.KEY_AUDIO_TRACKS:
                add(row, "音轨", TvPlayerToolbarOrder.KEY_AUDIO_TRACKS, () -> tracks(1));
                break;
            case TvPlayerToolbarOrder.KEY_DECODER:
                add(row, "解码", TvPlayerToolbarOrder.KEY_DECODER, this::decoderMenu);
                break;
            case TvPlayerToolbarOrder.KEY_SKIP_INTRO:
                add(row, "片头", TvPlayerToolbarOrder.KEY_SKIP_INTRO, () -> skip(true));
                break;
            case TvPlayerToolbarOrder.KEY_SKIP_OUTRO:
                add(row, "片尾", TvPlayerToolbarOrder.KEY_SKIP_OUTRO, () -> skip(false));
                break;
            case TvPlayerToolbarOrder.KEY_MORE:
                add(row, "更多", TvPlayerToolbarOrder.KEY_MORE, this::more);
                break;
        }
    }

    private void initButtonTooltip() {
        if (!a.isTvDevice() || a.playerChrome == null || a.playerChrome.overlay == null) return;
        float u = PlayerChrome.modernUnit(a);
        boolean reducedTrans =
                a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        int arrowH = modernTv ? PlayerChrome.vp(a, 5f) : a.dp(5f);
        float arrowHalfW = modernTv ? u * 5f : a.dp(5f);
        float cornerRadius = modernTv ? u * 8.5f : a.dp(8.5f);
        float strokeW = Math.max(1f, modernTv ? u * 0.75f : a.dp(0.8f));
        int fillColor = reducedTrans ? 0xf61d212a : 0xec1b1f29;
        buttonTooltipBg =
                new TooltipBubbleDrawable(
                        fillColor, 0x3dffffff, strokeW, cornerRadius, arrowH, arrowHalfW);
        TextView tip = a.text("", 12f, 0xfff5f7fb);
        tip.setTag("player-button-tooltip");
        tip.setFocusable(false);
        tip.setClickable(false);
        tip.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        tip.setSingleLine(true);
        tip.setIncludeFontPadding(false);
        tip.setGravity(Gravity.CENTER);
        if (modernTv) {
            tip.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 11.2f);
            tip.setTypeface(
                    android.graphics.Typeface.create(
                            "sans-serif-medium", android.graphics.Typeface.NORMAL));
            int padH = PlayerChrome.vp(a, 10.5f);
            int padTop = PlayerChrome.vp(a, 4.5f);
            tip.setPadding(padH, padTop, padH, padTop + arrowH);
        } else {
            tip.setTextSize(12f);
            tip.setTypeface(
                    android.graphics.Typeface.create(
                            "sans-serif-medium", android.graphics.Typeface.BOLD));
            int padH = a.dp(11);
            int padTop = a.dp(5);
            tip.setPadding(padH, padTop, padH, padTop + arrowH);
        }
        tip.setBackground(buttonTooltipBg);
        UiCompat.setElevation(tip, modernTv ? PlayerChrome.vp(a, 14) : a.dp(14));
        tip.setVisibility(View.GONE);
        tip.setAlpha(0f);
        a.playerChrome.overlay.addView(
                tip, new FrameLayout.LayoutParams(-2, -2, Gravity.LEFT | Gravity.TOP));
        buttonTooltip = tip;
    }

    private String tooltipLabelFor(String key) {
        boolean live = "live".equals(site.key);
        float rate = a.prefs != null ? a.prefs.getFloat(Prefs.PLAY_SPEED, 1f) : 1f;
        int introSec = live ? 0 : getVideoIntro(a, site, video);
        int outroSec = live ? 0 : getVideoOutro(a, site, video);
        int engineMode = a.prefs != null ? a.prefs.getInt(Prefs.PLAYER_ENGINE, 0) : 0;
        return TvPlayerToolbarOrder.tooltipLabel(
                key, live, a.playing, rate, introSec, outroSec, engineMode);
    }

    void showButtonTooltip(final Button anchor, final String key) {
        if (!a.isTvDevice()
                || buttonTooltip == null
                || a.playerChrome == null
                || a.playerChrome.overlay == null
                || anchor == null
                || key == null) {
            return;
        }
        if (pendingTooltipHide != null && a.ui != null) {
            a.ui.removeCallbacks(pendingTooltipHide);
            pendingTooltipHide = null;
        }
        if (!a.controlsVisible
                || dialogOpen
                || a.miniMode
                || a.playerChrome.progressOnlyMode
                || anchor.getVisibility() != View.VISIBLE) {
            hideButtonTooltip(true);
            return;
        }
        String label = tooltipLabelFor(key);
        if (label.isEmpty()) {
            hideButtonTooltip(true);
            return;
        }
        activeTooltipButton = anchor;
        activeTooltipKey = key;
        if (!label.contentEquals(buttonTooltip.getText())) {
            buttonTooltip.setText(label);
        }
        final FrameLayout overlay = a.playerChrome.overlay;
        if (overlay.getWidth() > 0 && anchor.getWidth() > 0 && anchor.isAttachedToWindow()) {
            positionButtonTooltip(anchor, true);
        }
        anchor.post(
                () -> {
                    if (a.isFinishing()
                            || a.playbackControls != this
                            || activeTooltipButton != anchor
                            || !anchor.hasFocus()
                            || !a.controlsVisible
                            || dialogOpen
                            || a.miniMode
                            || (a.playerChrome != null && a.playerChrome.progressOnlyMode)) {
                        return;
                    }
                    positionButtonTooltip(anchor, buttonTooltip.getVisibility() != View.VISIBLE);
                });
    }

    private void positionButtonTooltip(Button anchor, boolean animateIfNewlyShown) {
        if (buttonTooltip == null
                || buttonTooltipBg == null
                || a.playerChrome == null
                || a.playerChrome.overlay == null
                || anchor == null
                || !anchor.isAttachedToWindow()) {
            return;
        }
        FrameLayout overlay = a.playerChrome.overlay;
        int contentW = overlay.getWidth() - overlay.getPaddingLeft() - overlay.getPaddingRight();
        int contentH = overlay.getHeight() - overlay.getPaddingTop() - overlay.getPaddingBottom();
        if (contentW <= 0 || contentH <= 0 || anchor.getWidth() <= 0) return;

        int edgeMargin = modernTv ? PlayerChrome.vp(a, 12) : a.dp(12);
        int maxTipW = Math.max(1, contentW - edgeMargin * 2);
        buttonTooltip.measure(
                View.MeasureSpec.makeMeasureSpec(maxTipW, View.MeasureSpec.AT_MOST),
                View.MeasureSpec.makeMeasureSpec(contentH, View.MeasureSpec.AT_MOST));
        int tipW = buttonTooltip.getMeasuredWidth();
        int tipH = buttonTooltip.getMeasuredHeight();
        if (tipW <= 0 || tipH <= 0) return;

        int[] overlayLoc = new int[2];
        int[] anchorLoc = new int[2];
        overlay.getLocationInWindow(overlayLoc);
        anchor.getLocationInWindow(anchorLoc);
        int anchorTopWindowY = anchorLoc[1];
        if (a.playerChrome.dock != null
                && a.playerChrome.dock.getVisibility() == View.VISIBLE
                && a.playerChrome.dock.getHeight() > 0) {
            int[] dockLoc = new int[2];
            a.playerChrome.dock.getLocationInWindow(dockLoc);
            if (dockLoc[1] > 0) {
                anchorTopWindowY = Math.min(anchorLoc[1], dockLoc[1]);
            }
        }
        int anchorCenterX =
                (anchorLoc[0] + anchor.getWidth() / 2) - overlayLoc[0] - overlay.getPaddingLeft();
        int anchorTopY = anchorTopWindowY - overlayLoc[1] - overlay.getPaddingTop();
        int gapPx = modernTv ? PlayerChrome.vp(a, 4.5f) : a.dp(4);
        float minArrowInset = buttonTooltipBg.cornerRadius + buttonTooltipBg.arrowHalfWidth;
        TvPlayerToolbarOrder.TooltipPlacement place =
                TvPlayerToolbarOrder.computeTooltipPlacement(
                        contentW,
                        contentH,
                        anchorCenterX,
                        anchorTopY,
                        tipW,
                        tipH,
                        edgeMargin,
                        gapPx,
                        minArrowInset);

        buttonTooltipBg.setArrowCenterX(place.arrowCenterX);
        buttonTooltip.invalidate();
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) buttonTooltip.getLayoutParams();
        if (lp.leftMargin != place.left || lp.topMargin != place.top) {
            lp.leftMargin = place.left;
            lp.topMargin = place.top;
            buttonTooltip.setLayoutParams(lp);
        }

        boolean wasVisible = buttonTooltip.getVisibility() == View.VISIBLE;
        buttonTooltip.animate().cancel();
        if (!wasVisible) {
            buttonTooltip.setVisibility(View.VISIBLE);
            if (animateIfNewlyShown && !a.reduced) {
                buttonTooltip.setAlpha(0f);
                buttonTooltip.setTranslationY(modernTv ? PlayerChrome.vp(a, 4) : a.dp(4));
                buttonTooltip
                        .animate()
                        .alpha(1f)
                        .translationY(0f)
                        .setDuration(110)
                        .setInterpolator(MotionTokens.createDecelerateInterpolator())
                        .start();
            } else {
                buttonTooltip.setAlpha(1f);
                buttonTooltip.setTranslationY(0f);
            }
        } else {
            buttonTooltip.setAlpha(1f);
            buttonTooltip.setTranslationY(0f);
        }
    }

    private void repositionActiveTooltipIfVisible() {
        if (buttonTooltip == null
                || buttonTooltip.getVisibility() != View.VISIBLE
                || activeTooltipButton == null
                || !activeTooltipButton.hasFocus()) {
            return;
        }
        positionButtonTooltip(activeTooltipButton, false);
    }

    private void scheduleHideButtonTooltip() {
        if (!a.isTvDevice() || buttonTooltip == null) return;
        if (pendingTooltipHide != null && a.ui != null) {
            a.ui.removeCallbacks(pendingTooltipHide);
        }
        pendingTooltipHide =
                () -> {
                    pendingTooltipHide = null;
                    if (a.isFinishing() || a.playbackControls != this) return;
                    if (activeTooltipButton != null
                            && activeTooltipButton.hasFocus()
                            && activeTooltipButton.getVisibility() == View.VISIBLE
                            && a.controlsVisible
                            && !dialogOpen
                            && !a.miniMode
                            && (a.playerChrome == null || !a.playerChrome.progressOnlyMode)) {
                        return;
                    }
                    hideButtonTooltip(false);
                };
        if (a.ui != null) {
            a.ui.post(pendingTooltipHide);
        } else {
            pendingTooltipHide.run();
        }
    }

    void hideButtonTooltip(boolean immediate) {
        if (pendingTooltipHide != null && a.ui != null) {
            a.ui.removeCallbacks(pendingTooltipHide);
            pendingTooltipHide = null;
        }
        activeTooltipButton = null;
        activeTooltipKey = null;
        if (buttonTooltip == null) return;
        buttonTooltip.animate().cancel();
        if (immediate || a.reduced || buttonTooltip.getVisibility() != View.VISIBLE) {
            buttonTooltip.setAlpha(0f);
            buttonTooltip.setTranslationY(0f);
            buttonTooltip.setVisibility(View.GONE);
            return;
        }
        long dur = 90L;
        UiCompat.startWithEndAction(
                buttonTooltip.animate().alpha(0f).setDuration(dur),
                buttonTooltip,
                dur,
                () -> {
                    if (buttonTooltip != null && activeTooltipButton == null) {
                        buttonTooltip.setVisibility(View.GONE);
                        buttonTooltip.setTranslationY(0f);
                    }
                });
    }

    void refreshTooltipForCurrentFocus() {
        if (!a.isTvDevice() || buttonTooltip == null) return;
        if (!a.controlsVisible
                || dialogOpen
                || a.miniMode
                || (a.playerChrome != null && a.playerChrome.progressOnlyMode)) {
            hideButtonTooltip(true);
            return;
        }
        for (Map.Entry<String, Button> entry : buttons.entrySet()) {
            Button btn = entry.getValue();
            if (btn != null && btn.getVisibility() == View.VISIBLE && btn.hasFocus()) {
                showButtonTooltip(btn, entry.getKey());
                return;
            }
        }
        hideButtonTooltip(true);
    }

    static final class TooltipBubbleDrawable extends Drawable {
        final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Path path = new Path();
        final RectF arcBox = new RectF();
        final float cornerRadius;
        final float arrowHeight;
        final float arrowHalfWidth;
        final float strokeWidth;
        float arrowCenterX = -1f;

        TooltipBubbleDrawable(
                int fillColor,
                int strokeColor,
                float strokeWidth,
                float cornerRadius,
                float arrowHeight,
                float arrowHalfWidth) {
            this.strokeWidth = strokeWidth;
            this.cornerRadius = cornerRadius;
            this.arrowHeight = arrowHeight;
            this.arrowHalfWidth = arrowHalfWidth;
            fillPaint.setStyle(Paint.Style.FILL);
            fillPaint.setColor(fillColor);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setColor(strokeColor);
            strokePaint.setStrokeWidth(strokeWidth);
            strokePaint.setStrokeJoin(Paint.Join.ROUND);
        }

        void setArrowCenterX(float x) {
            if (Math.abs(arrowCenterX - x) > 0.25f) {
                arrowCenterX = x;
                invalidateSelf();
            }
        }

        @Override
        public void draw(Canvas c) {
            Rect b = getBounds();
            if (b.width() <= 0 || b.height() <= 0) return;
            float halfStroke = strokeWidth * 0.5f;
            float l = b.left + halfStroke;
            float t = b.top + halfStroke;
            float r = b.right - halfStroke;
            float pb = b.bottom - arrowHeight - halfStroke;
            float tipY = b.bottom - halfStroke;
            if (r <= l || pb <= t) return;
            float rad = Math.min(cornerRadius, Math.min((r - l) * 0.5f, (pb - t) * 0.5f));
            float minArrowX = l + rad + arrowHalfWidth;
            float maxArrowX = r - rad - arrowHalfWidth;
            float cx = arrowCenterX >= 0f ? arrowCenterX : (l + r) * 0.5f;

            path.reset();
            path.moveTo(l + rad, t);
            path.lineTo(r - rad, t);
            arcBox.set(r - 2f * rad, t, r, t + 2f * rad);
            path.arcTo(arcBox, -90f, 90f, false);
            path.lineTo(r, pb - rad);
            arcBox.set(r - 2f * rad, pb - 2f * rad, r, pb);
            path.arcTo(arcBox, 0f, 90f, false);
            if (minArrowX <= maxArrowX && arrowHeight > 0f) {
                float ax = Math.max(minArrowX, Math.min(maxArrowX, cx));
                path.lineTo(ax + arrowHalfWidth, pb);
                path.lineTo(ax, tipY);
                path.lineTo(ax - arrowHalfWidth, pb);
            }
            path.lineTo(l + rad, pb);
            arcBox.set(l, pb - 2f * rad, l + 2f * rad, pb);
            path.arcTo(arcBox, 90f, 90f, false);
            path.lineTo(l, t + rad);
            arcBox.set(l, t, l + 2f * rad, t + 2f * rad);
            path.arcTo(arcBox, 180f, 90f, false);
            path.close();

            c.drawPath(path, fillPaint);
            if (strokeWidth > 0f) {
                c.drawPath(path, strokePaint);
            }
        }

        @Override
        public void setAlpha(int alpha) {
            fillPaint.setAlpha(alpha);
            strokePaint.setAlpha(alpha);
        }

        @Override
        public void setColorFilter(android.graphics.ColorFilter colorFilter) {
            fillPaint.setColorFilter(colorFilter);
            strokePaint.setColorFilter(colorFilter);
        }

        @Override
        public int getOpacity() {
            return android.graphics.PixelFormat.TRANSLUCENT;
        }
    }

    private void styleModernTimeline(boolean focused) {
        float u = PlayerChrome.modernUnit(a);
        final int barH = Math.max(2, Math.round(u * (focused ? 3.6f : 2.3f)));
        GradientDrawable trackBg = new GradientDrawable();
        trackBg.setColor(focused ? 0x4affffff : 0x32ffffff);
        trackBg.setCornerRadius(barH * .5f);
        GradientDrawable secBg = new GradientDrawable();
        secBg.setColor(0x56ffffff);
        secBg.setCornerRadius(barH * .5f);
        GradientDrawable progBg = new GradientDrawable();
        progBg.setColor(0xfff5f7fb);
        progBg.setCornerRadius(barH * .5f);
        Drawable[] layers =
                new Drawable[] {
                    trackBg,
                    new ClipDrawable(secBg, Gravity.LEFT, ClipDrawable.HORIZONTAL),
                    new ClipDrawable(progBg, Gravity.LEFT, ClipDrawable.HORIZONTAL)
                };
        LayerDrawable ld =
                new LayerDrawable(layers) {
                    @Override
                    protected void onBoundsChange(Rect bounds) {
                        int cy = bounds.centerY();
                        int top = cy - barH / 2;
                        int bottom = top + barH;
                        for (int i = 0; i < getNumberOfLayers(); i++) {
                            getDrawable(i).setBounds(bounds.left, top, bounds.right, bottom);
                        }
                    }
                };
        ld.setId(0, android.R.id.background);
        ld.setId(1, android.R.id.secondaryProgress);
        ld.setId(2, android.R.id.progress);
        int curProg = timeline.getProgress();
        int curMax = timeline.getMax();
        timeline.setProgressDrawable(ld);
        if (curMax > 0) timeline.setMax(curMax);
        timeline.setProgress(curProg);

        int thumbSize = Math.max(6, Math.round(u * (focused ? 10.5f : 7.2f)));
        GradientDrawable thumb = new GradientDrawable();
        thumb.setShape(GradientDrawable.OVAL);
        thumb.setSize(thumbSize, thumbSize);
        thumb.setColor(Color.WHITE);
        if (focused) {
            thumb.setStroke(Math.max(1, Math.round(u * 1.6f)), 0x55ffffff);
        }
        timeline.setThumb(thumb);
        timeline.setThumbOffset(0);
        if (android.os.Build.VERSION.SDK_INT >= 21) {
            timeline.setSplitTrack(false);
        }
        int padH = Math.max(4, Math.round(u * 5.5f));
        timeline.setPadding(padH, 0, padH, 0);
    }

    void refreshPlayPauseGlyph() {
        Button pp = buttons.get("play-pause");
        if (pp != null) {
            pp.setContentDescription(a.playing ? "暂停" : "播放");
            pp.invalidate();
            if (activeTooltipButton == pp && pp.hasFocus()) {
                showButtonTooltip(pp, TvPlayerToolbarOrder.KEY_PLAY_PAUSE);
            }
        }
    }

    void focusPrimaryAction() {
        if (modernTv) {
            if (lastFocusedModernButton != null
                    && lastFocusedModernButton.getVisibility() == View.VISIBLE) {
                lastFocusedModernButton.requestFocus();
                return;
            }
            for (Button b : buttons.values()) {
                if (b instanceof ModernIconButton && b.getVisibility() == View.VISIBLE) {
                    b.requestFocus();
                    return;
                }
            }
        }
        for (Button b : buttons.values()) {
            if (b.getVisibility() == View.VISIBLE) {
                b.requestFocus();
                return;
            }
        }
    }

    void syncModernActionVisibility() {
        if (!modernTv) return;
        boolean live = "live".equals(site.key);
        boolean multiOrLive =
                live
                        || (a.activeLine != null
                                && a.activeLine.episodes != null
                                && a.activeLine.episodes.size() > 1);
        Button nextBtn = buttons.get("next-episode");
        Button epBtn = buttons.get("episodes");
        Button introBtn = buttons.get("skip-intro-tool");
        Button outroBtn = buttons.get("skip-outro-tool");
        Button speedBtn = buttons.get("speed");
        if (nextBtn != null) nextBtn.setVisibility(multiOrLive ? View.VISIBLE : View.GONE);
        if (epBtn != null) epBtn.setVisibility(multiOrLive ? View.VISIBLE : View.GONE);
        if (introBtn != null) introBtn.setVisibility(live ? View.GONE : View.VISIBLE);
        if (outroBtn != null) outroBtn.setVisibility(live ? View.GONE : View.VISIBLE);
        if (speedBtn != null) speedBtn.setVisibility(live ? View.GONE : View.VISIBLE);

        final List<Button> vis = new ArrayList<>();
        for (Button b : buttons.values()) {
            if (b instanceof ModernIconButton && b.getVisibility() == View.VISIBLE) {
                vis.add(b);
            }
        }
        if (vis.isEmpty()) return;
        boolean sleepVisible = sleepWarningPill != null && sleepWarningPill.isShowing();
        int sleepExtendId =
                sleepWarningPill != null ? sleepWarningPill.getExtendButtonId() : View.NO_ID;
        for (int i = 0; i < vis.size(); i++) {
            final Button cur = vis.get(i);
            final Button prev = vis.get((i - 1 + vis.size()) % vis.size());
            final Button nxt = vis.get((i + 1) % vis.size());
            cur.setNextFocusLeftId(prev.getId());
            cur.setNextFocusRightId(nxt.getId());
            cur.setNextFocusUpId(
                    SleepTimerSheet.resolveActionUpFocusId(
                            sleepVisible, sleepExtendId, cur.getId()));
            cur.setNextFocusDownId(live ? cur.getId() : timeline.getId());
            final boolean isFirst = i == 0;
            final boolean isLast = i == vis.size() - 1;
            cur.setOnKeyListener(
                    (view, key, event) -> {
                        if (isFirst && key == KeyEvent.KEYCODE_DPAD_LEFT) {
                            if (event.getAction() == KeyEvent.ACTION_DOWN) prev.requestFocus();
                            return true;
                        }
                        if (isLast && key == KeyEvent.KEYCODE_DPAD_RIGHT) {
                            if (event.getAction() == KeyEvent.ACTION_DOWN) nxt.requestFocus();
                            return true;
                        }
                        return false;
                    });
        }
        if (lastFocusedModernButton == null
                || lastFocusedModernButton.getVisibility() != View.VISIBLE) {
            lastFocusedModernButton = vis.get(0);
        }
        timeline.setNextFocusUpId(lastFocusedModernButton.getId());
        timeline.setNextFocusDownId(lastFocusedModernButton.getId());
        refreshTooltipForCurrentFocus();
    }

    /**
     * Pure-JVM ordering resolver for the mobile horizontal high-frequency bottom control bar.
     * Consolidates the legacy 21-button right-edge strip down to the core touch pills while
     * honoring user ordering in {@link Prefs#PLAYER_BUTTON_ORDER}.
     */
    static List<String> resolveMobileHighFrequencyOrder(String savedOrderCsv, boolean live) {
        String[] allowed =
                live
                        ? new String[] {"episodes", "lines", "decoder"}
                        : new String[] {"episodes", "lines", "speed", "subtitles", "decoder"};
        Set<String> allowedSet = new LinkedHashSet<>(Arrays.asList(allowed));
        List<String> out = new ArrayList<>();
        String sanitized = Prefs.sanitizeButtonOrder(savedOrderCsv);
        if (sanitized != null && !sanitized.isEmpty()) {
            for (String raw : sanitized.split(",")) {
                String k = raw.trim();
                if (allowedSet.contains(k) && !out.contains(k)) {
                    out.add(k);
                }
            }
        }
        for (String fallback : allowed) {
            if (!out.contains(fallback)) {
                out.add(fallback);
            }
        }
        return out;
    }

    /**
     * Pure-JVM policy: mobile prev/next steppers appear only on live channels or multi-episode VOD,
     * keeping single-episode movie HUDs free of dead controls.
     */
    static boolean shouldShowEpisodeSteppers(boolean live, int episodeCount) {
        return live || episodeCount > 1;
    }

    private void styleMobileTimeline() {
        final int barH = Math.max(2, a.dp(3f));
        final int accent = MobileTheme.of(a).accent;
        GradientDrawable trackBg = new GradientDrawable();
        trackBg.setColor(0x3DFFFFFF);
        trackBg.setCornerRadius(barH * 0.5f);
        GradientDrawable secBg = new GradientDrawable();
        secBg.setColor(0x66FFFFFF);
        secBg.setCornerRadius(barH * 0.5f);
        GradientDrawable progBg = new GradientDrawable();
        progBg.setColor(accent);
        progBg.setCornerRadius(barH * 0.5f);

        final Paint markerPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        markerPaint.setStyle(Paint.Style.FILL);
        markerPaint.setColor(0xFFFFC766);

        Drawable[] layers =
                new Drawable[] {
                    trackBg,
                    new ClipDrawable(secBg, Gravity.LEFT, ClipDrawable.HORIZONTAL),
                    new ClipDrawable(progBg, Gravity.LEFT, ClipDrawable.HORIZONTAL)
                };
        LayerDrawable ld =
                new LayerDrawable(layers) {
                    private final RectF tickRect = new RectF();

                    @Override
                    protected void onBoundsChange(Rect bounds) {
                        int cy = bounds.centerY();
                        int top = cy - barH / 2;
                        int bottom = top + barH;
                        for (int i = 0; i < getNumberOfLayers(); i++) {
                            getDrawable(i).setBounds(bounds.left, top, bounds.right, bottom);
                        }
                    }

                    @Override
                    public void draw(Canvas canvas) {
                        super.draw(canvas);
                        if (a.isLive() || timeline == null) return;
                        int max = timeline.getMax();
                        if (max <= 1000) return;
                        Rect b = getBounds();
                        float span = b.width();
                        if (span <= 0f) return;
                        float cy = b.centerY();
                        float halfW = a.dp(1.6f);
                        float halfH = a.dp(3.4f);
                        int introMs = getVideoIntro(a, site, video) * 1000;
                        if (introMs > 0 && introMs < max - 1000) {
                            float x = b.left + span * (introMs / (float) max);
                            tickRect.set(x - halfW, cy - halfH, x + halfW, cy + halfH);
                            canvas.drawRoundRect(tickRect, halfW, halfW, markerPaint);
                        }
                        int outroMs = getVideoOutro(a, site, video) * 1000;
                        if (outroMs > 0 && outroMs < max - 1000) {
                            float x = b.left + span * ((max - outroMs) / (float) max);
                            tickRect.set(x - halfW, cy - halfH, x + halfW, cy + halfH);
                            canvas.drawRoundRect(tickRect, halfW, halfW, markerPaint);
                        }
                    }
                };
        ld.setId(0, android.R.id.background);
        ld.setId(1, android.R.id.secondaryProgress);
        ld.setId(2, android.R.id.progress);
        int curProg = timeline.getProgress();
        int curMax = timeline.getMax();
        timeline.setProgressDrawable(ld);
        if (curMax > 0) timeline.setMax(curMax);
        timeline.setProgress(curProg);

        int thumbSize = a.dp(13);
        GradientDrawable thumb = new GradientDrawable();
        thumb.setShape(GradientDrawable.OVAL);
        thumb.setSize(thumbSize, thumbSize);
        thumb.setColor(Color.WHITE);
        thumb.setStroke(a.dp(2), MobileTheme.withAlpha(accent, 0x66));
        timeline.setThumb(thumb);
        timeline.setThumbOffset(0);
        if (android.os.Build.VERSION.SDK_INT >= 21) {
            timeline.setSplitTrack(false);
        }
        int padH = a.dp(6);
        timeline.setPadding(padH, 0, padH, 0);
    }

    private FrameLayout buildMobileDeckIconBtn(int icon, String desc, Runnable action) {
        FrameLayout btn = new FrameLayout(a);
        btn.setContentDescription(desc);
        btn.setClickable(true);
        btn.setFocusable(false);
        btn.setBackground(a.bg(0x26FFFFFF, 999));
        MobileIcons.IconView iv = MobileIcons.create(a, icon, 17f, MainActivity.WHITE);
        iv.setStrokeWidthUnits(2.0f);
        btn.addView(iv, new FrameLayout.LayoutParams(a.dp(17), a.dp(17), Gravity.CENTER));
        MobileMotion.bindPress(btn, 0.92f);
        btn.setOnClickListener(
                v -> {
                    if (a.touchPlayerGesture != null) {
                        a.touchPlayerGesture.cancelActiveGesture();
                    }
                    action.run();
                });
        return btn;
    }

    private LinearLayout buildMobileDeckPill(
            String key, String text, int icon, TextView[] labelOut, Runnable action) {
        LinearLayout pill = a.row();
        pill.setTag("mobile-deck-" + key);
        pill.setGravity(Gravity.CENTER_VERTICAL);
        pill.setClickable(true);
        pill.setFocusable(false);
        float padH = currentMobileLandscape ? 10f : 7.5f;
        pill.setPadding(a.dp(padH), 0, a.dp(padH), 0);
        GradientDrawable bg = a.bg(0x26FFFFFF, 999);
        bg.setStroke(MobileTheme.hairlinePx(a), 0x24FFFFFF);
        pill.setBackground(bg);

        if (icon > 0) {
            float icDp = currentMobileLandscape ? 14f : 13f;
            MobileIcons.IconView iv = MobileIcons.create(a, icon, icDp, 0xEBF3F5F9);
            iv.setStrokeWidthUnits(1.9f);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(a.dp(icDp), a.dp(icDp));
            ilp.rightMargin = a.dp(currentMobileLandscape ? 4 : 3);
            pill.addView(iv, ilp);
        }
        TextView tv = a.text(text, currentMobileLandscape ? 12f : 11.5f, 0xFFF3F5F9);
        tv.setTypeface(
                android.graphics.Typeface.create(
                        "sans-serif-medium", android.graphics.Typeface.NORMAL));
        tv.setSingleLine(true);
        tv.setIncludeFontPadding(false);
        pill.addView(tv, new LinearLayout.LayoutParams(-2, -2));
        if (labelOut != null && labelOut.length > 0) {
            labelOut[0] = tv;
        }
        MobileMotion.bindPress(pill, 0.92f);
        pill.setOnClickListener(
                v -> {
                    if (a.touchPlayerGesture != null) {
                        a.touchPlayerGesture.cancelActiveGesture();
                    }
                    menuAnchor = pill;
                    action.run();
                });
        return pill;
    }

    private LinearLayout buildMobileCustomDeckPill(String key, boolean live) {
        if ("episodes".equals(key)) {
            return buildMobileDeckPill(
                    key,
                    live ? "频道" : "选集",
                    0,
                    null,
                    () -> {
                        if (live) a.chooseLiveChannel();
                        else chooseEpisodes();
                    });
        } else if ("lines".equals(key)) {
            return buildMobileDeckPill(
                    key,
                    "换源",
                    0,
                    null,
                    () -> {
                        if (live) a.chooseLiveStream();
                        else chooseLine();
                    });
        } else if ("speed".equals(key)) {
            TextView[] holder = new TextView[1];
            LinearLayout pill = buildMobileDeckPill(key, "1.0×", 0, holder, this::speed);
            mobileSpeedPill = pill;
            mobileSpeedLabel = holder[0];
            return pill;
        } else if ("subtitles".equals(key)) {
            return buildMobileDeckPill(
                    key, "字幕", MobileIcons.IC_SUBTITLE, null, this::showMobileSubtitleSheet);
        } else if ("decoder".equals(key)) {
            TextView[] holder = new TextView[1];
            LinearLayout pill =
                    buildMobileDeckPill(
                            key, "内核", MobileIcons.IC_ENGINE, holder, this::decoderMenu);
            mobileKernelLabel = holder[0];
            return pill;
        } else if ("quality".equals(key)) {
            return buildMobileDeckPill(
                    key, "画质", MobileIcons.IC_SLIDERS, null, this::showQualityAndVideoTrackSheet);
        } else if ("aspect".equals(key)) {
            return buildMobileDeckPill(key, "比例", MobileIcons.IC_ASPECT, null, this::aspect);
        } else if ("audio-tracks".equals(key)) {
            return buildMobileDeckPill(
                    key, "音轨", MobileIcons.IC_AUDIO_TRACK, null, () -> tracks(1));
        } else if ("online-sub".equals(key)) {
            return buildMobileDeckPill(
                    key, "在线字幕", MobileIcons.IC_SUBTITLE, null, () -> showOnlineSubtitles(false));
        } else if ("picture-effect".equals(key)) {
            return buildMobileDeckPill(
                    key, "色彩", MobileIcons.IC_PALETTE, null, this::pictureEffect);
        } else if ("skip-tool".equals(key)) {
            return buildMobileDeckPill(
                    key,
                    "跳过",
                    MobileIcons.IC_SKIP,
                    null,
                    () -> {
                        int introSec = live ? 0 : getVideoIntro(a, site, video);
                        int outroSec = live ? 0 : getVideoOutro(a, site, video);
                        choose(
                                "片头片尾设置（本片独立）",
                                new String[] {
                                    "设置跳过片头 · " + skipLabel(introSec),
                                    "设置跳过片尾 · " + skipLabel(outroSec)
                                },
                                -1,
                                n -> skip(n == 0));
                    });
        } else if ("sleep-timer".equals(key)) {
            return buildMobileDeckPill(key, "定时", MobileIcons.IC_TIMER, null, this::sleepTimerMenu);
        } else if ("repeat-tool".equals(key)) {
            return buildMobileDeckPill(key, "循环", MobileIcons.IC_REPEAT, null, this::repeat);
        } else if ("external-player".equals(key)) {
            return buildMobileDeckPill(
                    key, "外部播", MobileIcons.IC_EXTERNAL, null, this::openInExternalPlayer);
        } else if ("restart-tool".equals(key)) {
            return buildMobileDeckPill(
                    key,
                    "重播",
                    MobileIcons.IC_REPLAY,
                    null,
                    () -> {
                        pendingResumeMs = 0;
                        if (a.playingBookmark != null) a.playingBookmark.position = 0;
                        if (a.player != null && a.prepared) {
                            recordUserSeek(0);
                            a.player.seekTo(0);
                            a.player.start();
                            a.playing = true;
                        } else {
                            a.resumeAt = -1;
                            reload(false);
                        }
                    });
        } else if ("pip-tool".equals(key)) {
            return buildMobileDeckPill(
                    key,
                    "小窗",
                    MobileIcons.IC_PIP,
                    null,
                    () -> {
                        if (!a.enterAppPip()) a.toast("当前设备或安卓版本不支持画中画小窗");
                    });
        } else if ("cast-tool".equals(key)) {
            return buildMobileDeckPill(
                    key, "投屏", MobileIcons.IC_CAST, null, this::chooseCastDevice);
        }
        return null;
    }

    private void syncMobileDanmakuCapsule() {
        if (mobileDanmuCapsule == null) return;
        boolean on = danmaku != null && danmaku.enabled;
        int accent = MobileTheme.of(a).accent;
        GradientDrawable bg = a.bg(on ? MobileTheme.withAlpha(accent, 0x52) : 0x24FFFFFF, 999);
        bg.setStroke(
                MobileTheme.hairlinePx(a), on ? MobileTheme.withAlpha(accent, 0xCC) : 0x24FFFFFF);
        mobileDanmuCapsule.setBackground(bg);
        if (mobileDanmuIcon != null) {
            mobileDanmuIcon.setTint(on ? 0xFFFFFFFF : 0xB8E5E7EB);
        }
        if (mobileDanmuLabel != null) {
            if (currentMobileLandscape) {
                mobileDanmuLabel.setText(on ? "弹幕 开" : "弹幕 关");
            } else {
                mobileDanmuLabel.setText("弹幕");
            }
            mobileDanmuLabel.setTextColor(on ? 0xFFFFFFFF : 0xB8E5E7EB);
            mobileDanmuLabel.setTypeface(
                    android.graphics.Typeface.create(
                            "sans-serif-medium",
                            on
                                    ? android.graphics.Typeface.BOLD
                                    : android.graphics.Typeface.NORMAL));
        }
    }

    boolean isDanmakuEnabled() {
        return danmaku != null && danmaku.enabled;
    }

    void toggleMobileDanmakuFromDeck() {
        toggleMobileDanmakuQuick();
    }

    private void toggleMobileDanmakuQuick() {
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.cancelActiveGesture();
        }
        applyMobileDanmakuStyle();
        boolean currentlyOn = danmaku != null && danmaku.enabled;
        DanmuSettingsPanel.DanmuConfig cur = DanmuSettingsPanel.loadConfig(a, false);
        if (currentlyOn) {
            closeSegmentedDanmuSession();
            if (danmaku != null) danmaku.enabled(false);
            DanmuSettingsPanel.DanmuConfig.Builder b = cur.toBuilder();
            b.enabled = false;
            DanmuSettingsPanel.saveConfig(a, b.build());
            syncMobileDanmakuCapsule();
            a.toast("已关闭弹幕");
            return;
        }
        DanmuSettingsPanel.DanmuConfig.Builder b = cur.toBuilder();
        b.enabled = true;
        DanmuSettingsPanel.DanmuConfig enabledCfg = b.build();
        DanmuSettingsPanel.saveConfig(a, enabledCfg);
        if (danmaku != null) {
            danmaku.applyConfig(enabledCfg);
            danmaku.enabled(true);
        }
        if (danmakuLoaded) {
            syncMobileDanmakuCapsule();
            a.toast("已开启弹幕");
            return;
        }
        List<String> dmCandidates = collectResolvedDanmakuUrls();
        if (dmCandidates.isEmpty()) {
            String recentDm = CspEngine.consumeRecentPluginDanmaku(120000L);
            if (!recentDm.isEmpty()) {
                String rewritten = LocalProxy.rewrite(recentDm);
                try {
                    resolved.media.put("danmaku", rewritten);
                } catch (Exception ignored) {
                }
                if (rewritten != null && !rewritten.isEmpty()) {
                    dmCandidates = Collections.singletonList(rewritten);
                }
            }
        }
        if (!dmCandidates.isEmpty()) {
            closeSegmentedDanmuSession();
            loadDanmakuCandidateChain(dmCandidates, 0, true);
        } else if (!enabledCfg.serverUrls.isEmpty()) {
            startSegmentedDanmuSession(enabledCfg, true);
        } else {
            a.toast("已开启弹幕，点右侧「设置」配置弹幕源或导入本地文件");
        }
        syncMobileDanmakuCapsule();
    }

    void relayout(boolean mobileLandscape) {
        if (mobileLandscape != currentMobileLandscape || dockOverlay.getChildCount() == 0) {
            currentMobileLandscape = mobileLandscape;
            rebuildToolDock(mobileLandscape);
        }
        updateLabels();
        Button fsTool = buttons.get("fullscreen-tool");
        if (fsTool != null) {
            fsTool.setText(mobileLandscape ? "竖屏" : "全屏");
        }
        if (a.isTvDevice()) {
            repositionActiveTooltipIfVisible();
        }
    }

    private void rebuildToolDock(boolean mobileLandscape) {
        dockOverlay.removeAllViews();
        boolean tv = a.isTvDevice();
        Button fsTool = buttons.get("fullscreen-tool");
        if (fsTool != null) {
            fsTool.setText(mobileLandscape ? "竖屏" : "全屏");
        }
        if (!tv) {
            boolean live = "live".equals(site.key);
            LinearLayout deckRow = a.row();
            deckRow.setTag("mobile-horizontal-deck");
            deckRow.setMotionEventSplittingEnabled(false);
            deckRow.setGravity(Gravity.CENTER_VERTICAL);
            deckRow.setClipChildren(false);
            deckRow.setClipToPadding(false);
            deckRow.setPadding(0, a.dp(2), 0, a.dp(2));

            int pillH = a.dp(32);
            int epCount =
                    a.activeLine != null && a.activeLine.episodes != null
                            ? a.activeLine.episodes.size()
                            : 0;
            int hudToggles =
                    MobilePlayerHudButtons.clampToggles(
                            a.mobilePrefs()
                                    .getInt(
                                            Prefs.MOBILE_HUD_TOGGLES,
                                            MobilePlayerHudButtons.TOGGLE_ALL));
            boolean portraitRailActive =
                    !mobileLandscape
                            && a.playerChrome != null
                            && a.playerChrome.isPortraitRailShown();
            boolean showSteppers =
                    !portraitRailActive
                            && shouldShowEpisodeSteppers(live, epCount)
                            && MobilePlayerHudButtons.isToggleEnabled(
                                    hudToggles, MobilePlayerHudButtons.TOGGLE_LEFT_STEPPERS);

            // Left cluster: [IC_PREV_EP] [IC_NEXT_EP] + Dual-segment Danmaku capsule
            FrameLayout prevBtn =
                    buildMobileDeckIconBtn(
                            MobileIcons.IC_PREV_EP,
                            live ? "上一频道" : "上一集",
                            () -> {
                                if (live) a.liveStep(-1);
                                else if (!step(-1)) a.toast("已经是第一集");
                            });
            prevBtn.setVisibility(showSteppers ? View.VISIBLE : View.GONE);
            mobilePrevBtn = prevBtn;
            LinearLayout.LayoutParams prevLp = new LinearLayout.LayoutParams(pillH, pillH);
            prevLp.rightMargin = a.dp(6);
            deckRow.addView(prevBtn, prevLp);

            FrameLayout nextBtn =
                    buildMobileDeckIconBtn(
                            MobileIcons.IC_NEXT_EP,
                            live ? "下一频道" : "下一集",
                            () -> {
                                if (live) a.liveStep(1);
                                else if (!step(1)) a.toast("已经是最后一集");
                            });
            nextBtn.setVisibility(showSteppers ? View.VISIBLE : View.GONE);
            mobileNextBtn = nextBtn;
            LinearLayout.LayoutParams nextLp = new LinearLayout.LayoutParams(pillH, pillH);
            nextLp.rightMargin = a.dp(mobileLandscape ? 8 : 6);
            deckRow.addView(nextBtn, nextLp);

            boolean showDanmu =
                    !live
                            && MobilePlayerHudButtons.isToggleEnabled(
                                    hudToggles, MobilePlayerHudButtons.TOGGLE_LEFT_DANMAKU);
            if (showDanmu) {
                mobileDanmuCapsule = a.row();
                mobileDanmuCapsule.setTag("mobile-danmaku-capsule");
                mobileDanmuCapsule.setGravity(Gravity.CENTER_VERTICAL);
                mobileDanmuCapsule.setMotionEventSplittingEnabled(false);

                LinearLayout dmToggleHalf = a.row();
                dmToggleHalf.setGravity(Gravity.CENTER_VERTICAL);
                dmToggleHalf.setClickable(true);
                dmToggleHalf.setFocusable(false);
                dmToggleHalf.setPadding(
                        a.dp(mobileLandscape ? 9 : 7), 0, a.dp(mobileLandscape ? 8 : 6), 0);
                mobileDanmuIcon =
                        MobileIcons.create(
                                a,
                                MobileIcons.IC_DANMAKU,
                                mobileLandscape ? 14.5f : 13.5f,
                                MainActivity.WHITE);
                mobileDanmuIcon.setStrokeWidthUnits(1.9f);
                int dmIcPx = a.dp(mobileLandscape ? 15 : 13.5f);
                LinearLayout.LayoutParams dmIconLp = new LinearLayout.LayoutParams(dmIcPx, dmIcPx);
                dmIconLp.rightMargin = a.dp(mobileLandscape ? 4 : 3);
                dmToggleHalf.addView(mobileDanmuIcon, dmIconLp);
                mobileDanmuLabel =
                        a.text(
                                mobileLandscape ? "弹幕 关" : "弹幕",
                                mobileLandscape ? 12f : 11.5f,
                                MainActivity.WHITE);
                mobileDanmuLabel.setTypeface(
                        android.graphics.Typeface.create(
                                "sans-serif-medium", android.graphics.Typeface.NORMAL));
                mobileDanmuLabel.setIncludeFontPadding(false);
                mobileDanmuLabel.setSingleLine(true);
                dmToggleHalf.addView(mobileDanmuLabel, new LinearLayout.LayoutParams(-2, -2));
                MobileMotion.bindPress(dmToggleHalf, 0.92f);
                dmToggleHalf.setOnClickListener(v -> toggleMobileDanmakuQuick());
                mobileDanmuCapsule.addView(dmToggleHalf, new LinearLayout.LayoutParams(-2, -1));

                View divider = new View(a);
                divider.setBackgroundColor(0x38FFFFFF);
                mobileDanmuCapsule.addView(
                        divider,
                        new LinearLayout.LayoutParams(MobileTheme.hairlinePx(a), a.dp(14)));

                TextView dmSettingsHalf = a.text(mobileLandscape ? "设置" : "设", 11.5f, 0xE6E5E7EB);
                dmSettingsHalf.setTag("mobile-danmaku-settings");
                dmSettingsHalf.setGravity(Gravity.CENTER);
                dmSettingsHalf.setIncludeFontPadding(false);
                dmSettingsHalf.setSingleLine(true);
                dmSettingsHalf.setClickable(true);
                dmSettingsHalf.setFocusable(false);
                dmSettingsHalf.setPadding(
                        a.dp(mobileLandscape ? 8 : 6.5f), 0, a.dp(mobileLandscape ? 10 : 7.5f), 0);
                MobileMotion.bindPress(dmSettingsHalf, 0.92f);
                dmSettingsHalf.setOnClickListener(
                        v -> {
                            if (a.touchPlayerGesture != null) {
                                a.touchPlayerGesture.cancelActiveGesture();
                            }
                            openDanmuSettingsPanel();
                        });
                mobileDanmuCapsule.addView(dmSettingsHalf, new LinearLayout.LayoutParams(-2, -1));

                LinearLayout.LayoutParams dmCapLp = new LinearLayout.LayoutParams(-2, pillH);
                dmCapLp.rightMargin = a.dp(mobileLandscape ? 8 : 4);
                deckRow.addView(mobileDanmuCapsule, dmCapLp);
                syncMobileDanmakuCapsule();
            } else {
                mobileDanmuCapsule = null;
                mobileDanmuIcon = null;
                mobileDanmuLabel = null;
            }

            // Flexible spacer spreads left & right clusters in landscape while staying compact on
            // narrow portrait
            View flexSpacer = new View(a);
            flexSpacer.setMinimumWidth(a.dp(mobileLandscape ? 6 : 4));
            deckRow.addView(flexSpacer, new LinearLayout.LayoutParams(0, 1, 1f));

            // Right cluster: customizable bottom HUD pills (add/remove + reorder)
            String customCsv = a.mobilePrefs().getString(Prefs.MOBILE_HUD_BUTTONS, "");
            String orderCsv =
                    a.mobilePrefs()
                            .getString(
                                    Prefs.PLAYER_BUTTON_ORDER, Prefs.DEFAULT_PLAYER_BUTTON_ORDER);
            List<String> keys =
                    MobilePlayerHudButtons.resolveActiveButtons(
                            customCsv, orderCsv, live, a.privateMode, a.isCast());
            mobileSpeedLabel = null;
            mobileSpeedPill = null;
            mobileKernelLabel = null;
            for (int i = 0; i < keys.size(); i++) {
                String key = keys.get(i);
                LinearLayout pill = buildMobileCustomDeckPill(key, live);
                if (pill == null) continue;
                LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, pillH);
                if (i + 1 < keys.size()) {
                    plp.rightMargin = a.dp(mobileLandscape ? 6 : 4);
                }
                deckRow.addView(pill, plp);
            }

            HorizontalScrollView hScroller =
                    new HorizontalScrollView(a) {
                        @Override
                        public boolean onInterceptTouchEvent(MotionEvent ev) {
                            if (getParent() != null) {
                                getParent().requestDisallowInterceptTouchEvent(true);
                            }
                            return super.onInterceptTouchEvent(ev);
                        }

                        @Override
                        public boolean onTouchEvent(MotionEvent ev) {
                            if (getParent() != null) {
                                getParent().requestDisallowInterceptTouchEvent(true);
                            }
                            return super.onTouchEvent(ev);
                        }
                    };
            hScroller.setHorizontalScrollBarEnabled(false);
            hScroller.setOverScrollMode(View.OVER_SCROLL_NEVER);
            hScroller.setFillViewport(true);
            hScroller.setClipChildren(false);
            hScroller.setClipToPadding(false);
            hScroller.addView(deckRow, new FrameLayout.LayoutParams(-1, -2));
            dockOverlay.addView(hScroller, new LinearLayout.LayoutParams(-1, -2));
            return;
        }
        if (modernTv) {
            LinearLayout row = a.row();
            row.setGravity(Gravity.CENTER_VERTICAL | Gravity.RIGHT);
            row.setClipChildren(false);
            row.setClipToPadding(false);
            int d = PlayerChrome.vp(a, 31);
            int mH = PlayerChrome.vp(a, 3.2f);
            int mV = PlayerChrome.vp(a, 1.5f);
            for (Button b : buttons.values()) {
                if (!(b instanceof ModernIconButton)) continue;
                if (b.getParent() instanceof ViewGroup) {
                    ((ViewGroup) b.getParent()).removeView(b);
                }
                LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(d, d);
                size.setMargins(mH, mV, mH, mV);
                row.addView(b, size);
            }
            dockOverlay.addView(row, new LinearLayout.LayoutParams(-2, -2));
            syncModernActionVisibility();
            return;
        }
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER);
        row.setClipChildren(false);
        row.setClipToPadding(false);
        row.setPadding(a.dp(1), a.dp(1), a.dp(1), a.dp(1));
        for (Button b : buttons.values()) {
            if (b.getVisibility() == View.GONE) continue;
            if (b.getParent() instanceof ViewGroup) {
                ((ViewGroup) b.getParent()).removeView(b);
            }
            b.setSingleLine(true);
            int padH = a.dp(4);
            b.setPadding(padH, 0, padH, 0);
            int w = a.dp(58);
            int h = a.dp(42);
            LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(w, h);
            size.setMargins(a.dp(3), a.dp(4), a.dp(3), a.dp(4));
            row.addView(b, size);
        }
        HorizontalScrollView scroller =
                new HorizontalScrollView(a) {
                    @Override
                    protected void dispatchDraw(Canvas canvas) {
                        int save = canvas.save();
                        canvas.clipRect(getScrollX(), 0, getScrollX() + getWidth(), getHeight());
                        super.dispatchDraw(canvas);
                        canvas.restoreToCount(save);
                    }

                    @Override
                    protected void onScrollChanged(int l, int t, int oldl, int oldt) {
                        super.onScrollChanged(l, t, oldl, oldt);
                        repositionActiveTooltipIfVisible();
                    }
                };
        scroller.setHorizontalScrollBarEnabled(false);
        scroller.setFillViewport(true);
        scroller.setClipChildren(true);
        scroller.setClipToPadding(true);
        scroller.addView(row);
        dockOverlay.addView(scroller, new LinearLayout.LayoutParams(-1, -2));
    }

    void registerHiddenAction(String key, Runnable action) {
        Button b =
                a.button(
                        key,
                        key,
                        () -> {
                            menuAnchor = buttons.get("more");
                            action.run();
                        });
        b.setVisibility(View.GONE);
        buttons.put(key, b);
    }

    Button addModernIcon(
            LinearLayout row, String label, String key, int iconKind, Runnable action) {
        ModernIconButton b = new ModernIconButton(iconKind);
        b.setTag(key);
        b.setContentDescription(label);
        b.setText(label);
        b.setHorizontallyScrolling(false);
        b.setGravity(Gravity.LEFT | Gravity.TOP);
        b.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, 0f);
        b.setTextColor(Color.TRANSPARENT);
        UiCompat.setDefaultFocusHighlightEnabled(b, false);
        b.setFocusable(true);
        b.setFocusableInTouchMode(true);
        b.setClickable(true);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        b.setPadding(0, 0, 0, 0);
        int d = PlayerChrome.vp(a, 31);
        final int radiusDp =
                Math.max(12, Math.round((d * .5f) / a.getResources().getDisplayMetrics().density));
        GradientDrawable idleCircle = new GradientDrawable();
        idleCircle.setColor(0x20ffffff);
        idleCircle.setCornerRadius(d * .5f);
        b.setBackground(idleCircle);
        a.pressFeedback(b);
        b.setOnClickListener(
                v -> {
                    if (a.touchPlayerGesture != null) {
                        a.touchPlayerGesture.cancelActiveGesture();
                    }
                    menuAnchor = buttons.get(key);
                    action.run();
                });
        b.setOnFocusChangeListener(
                (view, focused) -> {
                    if (focused) {
                        lastFocusedModernButton = b;
                        timeline.setNextFocusUpId(b.getId());
                        timeline.setNextFocusDownId(b.getId());
                        showButtonTooltip(b, key);
                    } else {
                        scheduleHideButtonTooltip();
                    }
                    FocusMotion.style(
                            a,
                            b,
                            focused,
                            0x20ffffff,
                            MainActivity.WHITE,
                            radiusDp,
                            Color.TRANSPARENT,
                            Color.TRANSPARENT,
                            false,
                            1.06f);
                    b.setPadding(0, 0, 0, 0);
                    b.invalidate();
                });
        int mH = PlayerChrome.vp(a, 3.2f);
        int mV = PlayerChrome.vp(a, 1.5f);
        LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(d, d);
        size.setMargins(mH, mV, mH, mV);
        row.addView(b, size);
        buttons.put(key, b);
        return b;
    }

    final class ModernIconButton extends Button {
        final int kind;
        final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Path path = new Path();
        final RectF box = new RectF();

        ModernIconButton(int kind) {
            super(a);
            this.kind = kind;
            setIncludeFontPadding(false);
            setAllCaps(false);
            UiCompat.setDefaultFocusHighlightEnabled(this, false);
        }

        @Override
        protected void onDraw(Canvas c) {
            int w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            float cx = getScrollX() + w * .5f, cy = getScrollY() + h * .5f;
            float r = Math.min(w, h) * .5f;
            boolean focused = hasFocus();
            int fg = focused ? 0xff14161b : 0xfff3f6fb;
            int cut = focused ? MainActivity.WHITE : 0xff282b34;
            p.reset();
            p.setAntiAlias(true);
            p.setColor(fg);
            p.setStrokeCap(Paint.Cap.ROUND);
            p.setStrokeJoin(Paint.Join.ROUND);

            switch (kind) {
                case ICON_PLAY_PAUSE:
                    p.setStyle(Paint.Style.FILL);
                    if (a.playing) {
                        float bw = r * .14f, bh = r * .29f, gap = r * .105f, cr = r * .065f;
                        box.set(cx - gap - bw, cy - bh, cx - gap, cy + bh);
                        c.drawRoundRect(box, cr, cr, p);
                        box.set(cx + gap, cy - bh, cx + gap + bw, cy + bh);
                        c.drawRoundRect(box, cr, cr, p);
                    } else {
                        path.reset();
                        path.moveTo(cx - r * .17f, cy - r * .29f);
                        path.lineTo(cx + r * .29f, cy);
                        path.lineTo(cx - r * .17f, cy + r * .29f);
                        path.close();
                        p.setStrokeWidth(Math.max(1.5f, r * .075f));
                        p.setStyle(Paint.Style.FILL_AND_STROKE);
                        c.drawPath(path, p);
                    }
                    break;
                case ICON_NEXT:
                    p.setStyle(Paint.Style.FILL_AND_STROKE);
                    p.setStrokeWidth(Math.max(1.4f, r * .065f));
                    path.reset();
                    path.moveTo(cx - r * .27f, cy - r * .25f);
                    path.lineTo(cx + r * .09f, cy);
                    path.lineTo(cx - r * .27f, cy + r * .25f);
                    path.close();
                    c.drawPath(path, p);
                    p.setStyle(Paint.Style.FILL);
                    box.set(cx + r * .17f, cy - r * .27f, cx + r * .28f, cy + r * .27f);
                    c.drawRoundRect(box, r * .055f, r * .055f, p);
                    break;
                case ICON_EPISODES:
                    {
                        float sw = Math.max(1.8f, r * .095f);
                        p.setStrokeWidth(sw);
                        float[] ys = {cy - r * .23f, cy, cy + r * .23f};
                        for (float y : ys) {
                            p.setStyle(Paint.Style.FILL);
                            c.drawCircle(cx - r * .29f, y, r * .068f, p);
                            p.setStyle(Paint.Style.STROKE);
                            c.drawLine(cx - r * .13f, y, cx + r * .31f, y, p);
                        }
                        break;
                    }
                case ICON_SUBTITLES:
                    {
                        p.setStyle(Paint.Style.FILL);
                        box.set(cx - r * .37f, cy - r * .275f, cx + r * .37f, cy + r * .275f);
                        c.drawRoundRect(box, r * .11f, r * .11f, p);
                        p.setColor(cut);
                        float cr = r * .04f;
                        box.set(cx - r * .26f, cy + r * .005f, cx + r * .09f, cy + r * .085f);
                        c.drawRoundRect(box, cr, cr, p);
                        box.set(cx + r * .15f, cy + r * .005f, cx + r * .26f, cy + r * .085f);
                        c.drawRoundRect(box, cr, cr, p);
                        box.set(cx - r * .26f, cy + r * .13f, cx - r * .01f, cy + r * .21f);
                        c.drawRoundRect(box, cr, cr, p);
                        box.set(cx + r * .05f, cy + r * .13f, cx + r * .26f, cy + r * .21f);
                        c.drawRoundRect(box, cr, cr, p);
                        break;
                    }
                case ICON_AUDIO:
                    {
                        p.setStyle(Paint.Style.STROKE);
                        p.setStrokeWidth(Math.max(1.8f, r * .095f));
                        float[] xs = {
                            cx - r * .29f, cx - r * .145f, cx, cx + r * .145f, cx + r * .29f
                        };
                        float[] hs = {r * .11f, r * .22f, r * .33f, r * .20f, r * .11f};
                        for (int i = 0; i < xs.length; i++) {
                            c.drawLine(xs[i], cy - hs[i], xs[i], cy + hs[i], p);
                        }
                        break;
                    }
                case ICON_LINES:
                    {
                        p.setStyle(Paint.Style.STROKE);
                        p.setStrokeWidth(Math.max(1.7f, r * .088f));
                        float xl = cx - r * .34f, xr = cx + r * .34f;
                        float[] ys = {cy - r * .23f, cy, cy + r * .23f};
                        float[] ks = {cx - r * .11f, cx + r * .13f, cx - r * .06f};
                        for (int i = 0; i < 3; i++) {
                            c.drawLine(xl, ys[i], xr, ys[i], p);
                            c.drawLine(ks[i], ys[i] - r * .095f, ks[i], ys[i] + r * .095f, p);
                        }
                        break;
                    }
                case ICON_SPEED:
                    {
                        p.setStyle(Paint.Style.STROKE);
                        p.setStrokeWidth(Math.max(1.8f, r * .095f));
                        box.set(cx - r * .35f, cy - r * .31f, cx + r * .35f, cy + r * .39f);
                        c.drawArc(box, 155f, 230f, false, p);
                        c.drawLine(cx, cy + r * .06f, cx + r * .20f, cy - r * .15f, p);
                        p.setStyle(Paint.Style.FILL);
                        c.drawCircle(cx, cy + r * .06f, r * .08f, p);
                        break;
                    }
                case ICON_SKIP_INTRO:
                    {
                        boolean active = getVideoIntro(a, site, video) > 0;
                        float sw = Math.max(1.75f, r * .092f);
                        p.setStyle(Paint.Style.STROKE);
                        p.setStrokeWidth(sw);
                        // Left opening timeline bracket '['
                        p.setColor(active ? (focused ? 0xff059669 : 0xff34d399) : fg);
                        path.reset();
                        path.moveTo(cx - r * .13f, cy - r * .28f);
                        path.lineTo(cx - r * .33f, cy - r * .28f);
                        path.lineTo(cx - r * .33f, cy + r * .28f);
                        path.lineTo(cx - r * .13f, cy + r * .28f);
                        c.drawPath(path, p);
                        // Forward jump arrow '→' emerging from the opening boundary
                        p.setColor(active && !focused ? 0xff6ee7b7 : fg);
                        c.drawLine(cx - r * .11f, cy, cx + r * .33f, cy, p);
                        path.reset();
                        path.moveTo(cx + r * .14f, cy - r * .18f);
                        path.lineTo(cx + r * .33f, cy);
                        path.lineTo(cx + r * .14f, cy + r * .18f);
                        c.drawPath(path, p);
                        break;
                    }
                case ICON_SKIP_OUTRO:
                    {
                        boolean active = getVideoOutro(a, site, video) > 0;
                        float sw = Math.max(1.75f, r * .092f);
                        p.setStyle(Paint.Style.STROKE);
                        p.setStrokeWidth(sw);
                        // Right closing timeline bracket ']'
                        p.setColor(active ? (focused ? 0xff059669 : 0xff34d399) : fg);
                        path.reset();
                        path.moveTo(cx + r * .13f, cy - r * .28f);
                        path.lineTo(cx + r * .33f, cy - r * .28f);
                        path.lineTo(cx + r * .33f, cy + r * .28f);
                        path.lineTo(cx + r * .13f, cy + r * .28f);
                        c.drawPath(path, p);
                        // Tail offset arrow '←' measured inward from the ending boundary
                        p.setColor(active && !focused ? 0xff6ee7b7 : fg);
                        c.drawLine(cx + r * .11f, cy, cx - r * .33f, cy, p);
                        path.reset();
                        path.moveTo(cx - r * .14f, cy - r * .18f);
                        path.lineTo(cx - r * .33f, cy);
                        path.lineTo(cx - r * .14f, cy + r * .18f);
                        c.drawPath(path, p);
                        break;
                    }
                case ICON_CAST:
                    {
                        float sw = Math.max(1.75f, r * .09f);
                        p.setStyle(Paint.Style.STROKE);
                        p.setStrokeWidth(sw);
                        p.setStrokeCap(Paint.Cap.ROUND);
                        p.setStrokeJoin(Paint.Join.ROUND);
                        float left = cx - r * .38f;
                        float right = cx + r * .38f;
                        float top = cy - r * .28f;
                        float bottom = cy + r * .28f;
                        // Screen frame leaving lower-left corner open for cast waves
                        path.reset();
                        path.moveTo(left, cy - r * .08f);
                        path.lineTo(left, top);
                        path.lineTo(right, top);
                        path.lineTo(right, bottom);
                        path.lineTo(cx + r * .06f, bottom);
                        c.drawPath(path, p);
                        // Two cast arcs + origin dot in lower-left corner
                        box.set(
                                left - r * .24f,
                                bottom - r * .24f,
                                left + r * .24f,
                                bottom + r * .24f);
                        c.drawArc(box, -90f, 90f, false, p);
                        box.set(
                                left - r * .40f,
                                bottom - r * .40f,
                                left + r * .40f,
                                bottom + r * .40f);
                        c.drawArc(box, -90f, 90f, false, p);
                        p.setStyle(Paint.Style.FILL);
                        c.drawCircle(
                                left + r * .04f, bottom - r * .04f, Math.max(1.4f, r * .065f), p);
                        break;
                    }
                case ICON_MORE:
                default:
                    {
                        p.setStyle(Paint.Style.FILL);
                        float dr = Math.max(1.5f, r * .08f);
                        c.drawCircle(cx - r * .24f, cy, dr, p);
                        c.drawCircle(cx, cy, dr, p);
                        c.drawCircle(cx + r * .24f, cy, dr, p);
                        break;
                    }
            }
        }
    }

    Button add(LinearLayout row, String title, String key, Runnable action) {
        Button b =
                a.button(
                        title,
                        key,
                        () -> {
                            if (a.touchPlayerGesture != null) {
                                a.touchPlayerGesture.cancelActiveGesture();
                            }
                            menuAnchor = buttons.get(key);
                            action.run();
                        });
        b.setSingleLine(true);
        b.setEllipsize(android.text.TextUtils.TruncateAt.END);
        b.setTextSize(a.isTvDevice() ? 12.5f : 13f);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinHeight(a.dp(42));
        b.setMinimumHeight(a.dp(42));
        b.setBackground(a.bg(0x16ffffff, 19));
        int padH = a.dp(a.isTvDevice() ? 4 : 6);
        b.setPadding(padH, 0, padH, 0);
        b.setOnFocusChangeListener(
                (view, focused) -> {
                    if (a.isTvDevice()) {
                        if (focused) showButtonTooltip(b, key);
                        else scheduleHideButtonTooltip();
                    }
                    FocusMotion.style(
                            a,
                            b,
                            focused,
                            0x16ffffff,
                            MainActivity.WHITE,
                            19,
                            MainActivity.WHITE,
                            MainActivity.DARK,
                            false,
                            1.025f);
                    b.setPadding(padH, 0, padH, 0);
                });
        int btnWidth = a.dp(a.isTvDevice() ? 58 : 68);
        int marginH = a.dp(a.isTvDevice() ? 3 : 4);
        LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(btnWidth, a.dp(42));
        size.setMargins(marginH, a.dp(4), marginH, a.dp(4));
        row.addView(b, size);
        buttons.put(key, b);
        return b;
    }

    int lineIndex() {
        if (a.activeLine == null || video == null || video.lines == null) return -1;
        int direct = video.lines.indexOf(a.activeLine);
        if (direct >= 0) return direct;
        Cms.Line rebound =
                PlaybackLineRules.resolveActiveLineAfterApply(
                        video.lines, a.activeLine, a.activeEpisode);
        if (rebound != null) {
            int idx = video.lines.indexOf(rebound);
            if (idx >= 0) {
                a.activeLine = rebound;
                return idx;
            }
        }
        return -1;
    }

    int episodeIndex() {
        lineIndex();
        if (a.activeLine == null || a.activeEpisode == null) return -1;
        int direct = a.activeLine.episodes.indexOf(a.activeEpisode);
        if (direct >= 0) return direct;
        if (a.activeEpisode.url != null && !a.activeEpisode.url.isEmpty()) {
            for (int i = 0; i < a.activeLine.episodes.size(); i++) {
                Cms.Episode ep = a.activeLine.episodes.get(i);
                if (ep != null && a.activeEpisode.url.equals(ep.url)) {
                    a.activeEpisode = ep;
                    return i;
                }
            }
        }
        return -1;
    }

    void choose(String title, String[] labels, int selected, PlayerBubble.IntAction action) {
        showBubble(title, labels, selected, action, "");
    }

    void message(String text) {
        showBubble("播放提示", new String[] {"完成"}, -1, i -> {}, text);
    }

    private Dialog openMobilePlayerSheet(String title, View content) {
        return openMobilePlayerSheet(title, content, null);
    }

    private Dialog openMobilePlayerSheet(String title, View content, Runnable onBack) {
        if (activeDialog != null) {
            activeDialog.dismiss();
            activeDialog = null;
        }
        if (skipCountdownPill != null) {
            skipCountdownPill.dismissSilently();
        }
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.onDialogOpened();
        }
        dialogOpen = true;
        hideButtonTooltip(true);
        if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
        final Dialog[] holder = new Dialog[1];
        holder[0] = MobileBottomSheet.showPlayerSheet(a, title, content, true, onBack);
        holder[0].setOnDismissListener(
                d -> {
                    if (activeDialog == holder[0]) {
                        activeDialog = null;
                        dialogOpen = false;
                        if (!a.isFinishing()
                                && (android.os.Build.VERSION.SDK_INT < 17 || !a.isDestroyed())) {
                            a.scheduleHide();
                        }
                    }
                });
        activeDialog = holder[0];
        return holder[0];
    }

    private void showMobileChoiceSheet(
            String title,
            String[] labels,
            int selected,
            PlayerBubble.IntAction action,
            String message) {
        final int accent = MobileTheme.of(a).accent;
        final Dialog[] dlgRef = new Dialog[1];
        LinearLayout body = a.vertical();
        body.setPadding(0, a.dp(2), 0, a.dp(4));

        if (message != null && !message.isEmpty()) {
            TextView msgView = a.text(message, 13.5f, 0xFFD1D5DB);
            msgView.setLineSpacing(a.dp(4), 1f);
            msgView.setPadding(a.dp(4), a.dp(2), a.dp(4), a.dp(12));
            body.addView(msgView, new LinearLayout.LayoutParams(-1, -2));
        }

        if (labels != null) {
            int hairlinePx = MobileTheme.hairlinePx(a);
            for (int i = 0; i < labels.length; i++) {
                final int idx = i;
                String raw = labels[i] == null ? "" : labels[i];
                final boolean active = (i == selected) || raw.startsWith("✓");
                String display = raw.replaceFirst("^✓\\s*", "");

                LinearLayout optRow = a.row();
                optRow.setGravity(Gravity.CENTER_VERTICAL);
                optRow.setMinimumHeight(a.dp(46));
                optRow.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
                if (active) {
                    optRow.setBackground(a.bg(MobileTheme.withAlpha(accent, 0x33), 12));
                } else {
                    MobileSectionGroup.bindPressHighlight(optRow, 0x1EFFFFFF);
                }

                TextView lbl = a.text(display, 14f, active ? MainActivity.WHITE : 0xFFE5E7EB);
                lbl.setTypeface(
                        null,
                        active ? android.graphics.Typeface.BOLD : android.graphics.Typeface.NORMAL);
                lbl.setSingleLine(false);
                lbl.setMaxLines(2);
                lbl.setEllipsize(TextUtils.TruncateAt.END);
                optRow.addView(lbl, new LinearLayout.LayoutParams(0, -2, 1f));

                if (active) {
                    MobileIcons.IconView check =
                            MobileIcons.create(a, MobileIcons.IC_CHECK, 17f, accent);
                    check.setStrokeWidthUnits(2.3f);
                    LinearLayout.LayoutParams clp =
                            new LinearLayout.LayoutParams(a.dp(17), a.dp(17));
                    clp.leftMargin = a.dp(10);
                    optRow.addView(check, clp);
                }

                optRow.setOnClickListener(
                        v -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            if (action != null) action.accept(idx);
                        });
                body.addView(optRow, new LinearLayout.LayoutParams(-1, -2));

                boolean nextActive =
                        (i + 1 < labels.length)
                                && ((i + 1 == selected)
                                        || (labels[i + 1] != null
                                                && labels[i + 1].startsWith("✓")));
                if (i + 1 < labels.length && !active && !nextActive) {
                    View div = new View(a);
                    div.setBackgroundColor(0x14FFFFFF);
                    LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(-1, hairlinePx);
                    dlp.leftMargin = a.dp(12);
                    dlp.rightMargin = a.dp(12);
                    body.addView(div, dlp);
                }
            }
        }
        dlgRef[0] = openMobilePlayerSheet(title, body);
    }

    /**
     * Unified 3-in-1 Mobile Subtitle Sheet: [内封/外挂轨 | 在线字幕搜索 | AI 双语字幕] + [样式调校] footer.
     */
    void showMobileSubtitleSheet() {
        final MobileTheme.Palette p = MobileTheme.of(a);
        final Dialog[] dlgRef = new Dialog[1];

        LinearLayout root = a.vertical();
        root.setTag("mobile-unified-subtitle-sheet");

        // 2-tab when AI Lab locked; 3-tab [内封/外挂轨 | 在线字幕 | AI 双语] ONLY when unlocked.
        final boolean aiUnlocked = AiBetaGate.isUnlocked(a);
        final String[] tabLabels =
                aiUnlocked
                        ? new String[] {"内封/外挂轨", "在线字幕", "AI 双语"}
                        : new String[] {"内封/外挂轨", "在线字幕"};
        final int[] activeTab = {0};

        final LinearLayout tabBody = a.vertical();
        tabBody.setMinimumHeight(a.dp(88));

        final Runnable[] renderTab = new Runnable[1];
        renderTab[0] =
                () -> {
                    tabBody.removeAllViews();
                    if (activeTab[0] == 0) {
                        populateEmbeddedSubtitleTab(tabBody, dlgRef, p);
                    } else if (activeTab[0] == 1) {
                        populateOnlineSubtitleTab(tabBody, dlgRef, p, false);
                    } else if (aiUnlocked && AiBetaGate.isUnlocked(a)) {
                        populateAiBilingualSubtitleTab(tabBody, dlgRef, p);
                    }
                };

        LinearLayout segBar =
                MobileSectionGroup.segmentedControl(
                        a,
                        tabLabels,
                        activeTab[0],
                        idx -> {
                            if (activeTab[0] != idx) {
                                int dir = idx > activeTab[0] ? 1 : -1;
                                activeTab[0] = idx;
                                renderTab[0].run();
                                MobileMotion.animatePageSwap(tabBody, dir, 10f);
                            }
                        });
        LinearLayout.LayoutParams segLp = new LinearLayout.LayoutParams(-1, -2);
        segLp.bottomMargin = a.dp(12);
        root.addView(segBar, segLp);
        root.addView(tabBody, new LinearLayout.LayoutParams(-1, -2));
        renderTab[0].run();

        // Divider + Footer Action: 样式调校
        View footerDiv = new View(a);
        footerDiv.setBackgroundColor(0x1CFFFFFF);
        LinearLayout.LayoutParams fDivLp =
                new LinearLayout.LayoutParams(-1, MobileTheme.hairlinePx(a));
        fDivLp.topMargin = a.dp(12);
        fDivLp.bottomMargin = a.dp(10);
        root.addView(footerDiv, fDivLp);

        LinearLayout styleRow = a.row();
        styleRow.setTag("mobile-subtitle-style-footer");
        styleRow.setGravity(Gravity.CENTER_VERTICAL);
        styleRow.setPadding(a.dp(12), a.dp(11), a.dp(12), a.dp(11));
        styleRow.setBackground(a.bg(0x1CFFFFFF, 12));
        MobileMotion.bindPress(styleRow, 0.96f);

        MobileIcons.IconView sliderIc =
                MobileIcons.create(a, MobileIcons.IC_SLIDERS, 17f, p.accent);
        LinearLayout.LayoutParams sicLp = new LinearLayout.LayoutParams(a.dp(17), a.dp(17));
        sicLp.rightMargin = a.dp(10);
        styleRow.addView(sliderIc, sicLp);

        TextView styleTitle = a.text("样式调校", 14f, MainActivity.WHITE);
        styleTitle.setTypeface(null, android.graphics.Typeface.BOLD);
        styleRow.addView(styleTitle, new LinearLayout.LayoutParams(0, -2, 1f));

        TextView styleMeta =
                a.text(subtitleSizeLabel() + " · " + subtitleStyleLabel(), 12f, 0xFF949BA8);
        styleMeta.setSingleLine(true);
        styleRow.addView(styleMeta, new LinearLayout.LayoutParams(-2, -2));

        MobileIcons.IconView chev =
                MobileIcons.create(a, MobileIcons.IC_CHEVRON_RIGHT, 15f, 0xFF949BA8);
        LinearLayout.LayoutParams chLp = new LinearLayout.LayoutParams(a.dp(15), a.dp(15));
        chLp.leftMargin = a.dp(6);
        styleRow.addView(chev, chLp);

        styleRow.setOnClickListener(
                v -> {
                    if (dlgRef[0] != null) dlgRef[0].dismiss();
                    showSubtitleAdjuster(a, subtitle, this::applySubtitleStyle);
                });
        root.addView(styleRow, new LinearLayout.LayoutParams(-1, -2));

        dlgRef[0] = openMobilePlayerSheet("字幕", root);
    }

    private void populateEmbeddedSubtitleTab(
            LinearLayout container, Dialog[] dlgRef, MobileTheme.Palette p) {
        List<String> rawTracks =
                (a.player != null && a.prepared)
                        ? a.player.trackLabels(3)
                        : Collections.emptyList();
        int selectedIdx = -1;
        List<String> cleanNames = new ArrayList<>();
        for (int i = 0; i < rawTracks.size(); i++) {
            String raw = rawTracks.get(i);
            if (raw != null && raw.startsWith("✓")) {
                selectedIdx = i;
                raw = raw.replaceFirst("^✓\\s*", "");
            }
            cleanNames.add(raw == null ? ("字幕轨 " + (i + 1)) : raw);
        }

        final boolean liveAiActive = hasLiveAiSubtitles();
        boolean hasMountedAiTrack = false;
        for (int i = 0; i < cleanNames.size(); i++) {
            if (a.player != null && a.player.isAppGeneratedAiSubtitleTrack(i)) {
                hasMountedAiTrack = true;
                break;
            }
        }

        // Row 0: 关闭字幕
        addDarkCheckRow(
                container,
                "关闭字幕",
                !liveAiActive && selectedIdx < 0,
                p.accent,
                () -> {
                    selectAndRememberSubtitle(-2, null);
                    if (dlgRef[0] != null) dlgRef[0].dismiss();
                });

        if (liveAiActive && !hasMountedAiTrack) {
            addDarkCheckRow(
                    container,
                    AiSubtitleTranslator.AI_TRACK_NAME,
                    true,
                    p.accent,
                    () -> {
                        if (dlgRef[0] != null) dlgRef[0].dismiss();
                    });
        }

        for (int i = 0; i < cleanNames.size(); i++) {
            final int trackIdx = i;
            final String label = cleanNames.get(i);
            boolean rowSelected =
                    liveAiActive
                            ? (a.player != null && a.player.isAppGeneratedAiSubtitleTrack(trackIdx))
                            : (trackIdx == selectedIdx);
            addDarkCheckRow(
                    container,
                    label,
                    rowSelected,
                    p.accent,
                    () -> {
                        selectAndRememberSubtitle(trackIdx, label);
                        if (dlgRef[0] != null) dlgRef[0].dismiss();
                    });
        }
        if (cleanNames.isEmpty() && !liveAiActive) {
            TextView empty = a.text("当前视频流未包含内封字幕轨", 12.5f, 0xFF949BA8);
            empty.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
            container.addView(empty, new LinearLayout.LayoutParams(-1, -2));
        }

        // Import local subtitle action
        LinearLayout importRow = a.row();
        importRow.setGravity(Gravity.CENTER_VERTICAL);
        importRow.setPadding(a.dp(12), a.dp(11), a.dp(12), a.dp(11));
        importRow.setBackground(a.bg(0x16FFFFFF, 11));
        MobileMotion.bindPress(importRow, 0.96f);
        MobileIcons.IconView folderIc = MobileIcons.create(a, MobileIcons.IC_FOLDER, 17f, p.accent);
        LinearLayout.LayoutParams flp = new LinearLayout.LayoutParams(a.dp(17), a.dp(17));
        flp.rightMargin = a.dp(10);
        importRow.addView(folderIc, flp);
        TextView importTxt = a.text("导入本地外挂字幕 (.srt / .ass / .vtt)", 13.5f, MainActivity.WHITE);
        importRow.addView(importTxt, new LinearLayout.LayoutParams(0, -2, 1f));
        importRow.setOnClickListener(
                v -> {
                    if (dlgRef[0] != null) dlgRef[0].dismiss();
                    AiSubtitleTranslator.cancelActiveTranslation();
                    clearLiveAiSubtitles();
                    if (a.player != null) a.player.cancelPendingSubtitleMount();
                    a.pickSubtitle();
                });
        LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(-1, -2);
        ilp.topMargin = a.dp(8);
        container.addView(importRow, ilp);
    }

    private void populateOnlineSubtitleTab(
            LinearLayout container, Dialog[] dlgRef, MobileTheme.Palette p, boolean aiBilingual) {
        String assrt = a.secretsPrefs().getString(Prefs.SECRET_ASSRT_TOKEN, "").trim();
        String osKey = a.secretsPrefs().getString(Prefs.SECRET_OPENSUBTITLES_KEY, "").trim();
        if (assrt.isEmpty() && osKey.isEmpty()) {
            TextView hint =
                    a.text(
                            "请先在「设置 → 字幕与弹幕」填入射手网 Token 或 OpenSubtitles API Key 后，即可在此一键检索在线字幕。",
                            13f,
                            0xFFB8C0CE);
            hint.setLineSpacing(a.dp(4), 1f);
            hint.setPadding(a.dp(12), a.dp(14), a.dp(12), a.dp(14));
            hint.setBackground(a.bg(0x14FFFFFF, 12));
            container.addView(hint, new LinearLayout.LayoutParams(-1, -2));
            return;
        }
        final LinearLayout resultsBox = a.vertical();
        final TextView status =
                a.text("正在检索「" + (video != null ? video.title : "") + "」在线字幕…", 12.5f, 0xFFB8C0CE);
        status.setPadding(a.dp(6), a.dp(8), a.dp(6), a.dp(8));
        resultsBox.addView(status, new LinearLayout.LayoutParams(-1, -2));
        container.addView(resultsBox, new LinearLayout.LayoutParams(-1, -2));

        OnlineSubtitleDanmakuService.searchOnlineSubtitlesAsync(
                a,
                video != null ? video.title : "",
                list -> {
                    if (a.isFinishing() || (dlgRef[0] != null && !dlgRef[0].isShowing())) return;
                    resultsBox.removeAllViews();
                    if (list == null || list.isEmpty()) {
                        TextView empty =
                                a.text("未检索到匹配在线字幕，可切换至「内封/外挂轨」导入本地文件。", 12.5f, 0xFF949BA8);
                        empty.setPadding(a.dp(8), a.dp(12), a.dp(8), a.dp(12));
                        resultsBox.addView(empty, new LinearLayout.LayoutParams(-1, -2));
                        return;
                    }
                    int limit = Math.min(12, list.size());
                    for (int i = 0; i < limit; i++) {
                        final OnlineSubtitleDanmakuService.SubtitleCandidate cand = list.get(i);
                        String label =
                                "["
                                        + cand.provider.toUpperCase(Locale.ROOT)
                                        + " · "
                                        + cand.language
                                        + "] "
                                        + cand.title;
                        addDarkCheckRow(
                                resultsBox,
                                label,
                                false,
                                p.accent,
                                () -> {
                                    if (dlgRef[0] != null) dlgRef[0].dismiss();
                                    if (!aiBilingual) {
                                        AiSubtitleTranslator.cancelActiveTranslation();
                                        clearLiveAiSubtitles();
                                        if (a.player != null) a.player.cancelPendingSubtitleMount();
                                    }
                                    OnlineSubtitleDanmakuService.downloadAndAttachSubtitleAsync(
                                            a, cand, aiBilingual);
                                });
                    }
                });
    }

    private void populateAiBilingualSubtitleTab(
            LinearLayout container, Dialog[] dlgRef, MobileTheme.Palette p) {
        if (!AiBetaGate.isUnlocked(a)) {
            return;
        }
        boolean bilingualOn = a.mobilePrefs().getBoolean(Prefs.SUBTITLE_BILINGUAL, true);
        LinearLayout toggleRow = a.row();
        toggleRow.setGravity(Gravity.CENTER_VERTICAL);
        toggleRow.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        toggleRow.setBackground(a.bg(0x18FFFFFF, 12));
        MobileIcons.IconView spark = MobileIcons.create(a, MobileIcons.IC_SPARKLE, 17f, p.accent);
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(a.dp(17), a.dp(17));
        slp.rightMargin = a.dp(10);
        toggleRow.addView(spark, slp);
        TextView lbl = a.text("AI 双语同屏字幕", 14f, MainActivity.WHITE);
        lbl.setTypeface(null, android.graphics.Typeface.BOLD);
        toggleRow.addView(lbl, new LinearLayout.LayoutParams(0, -2, 1f));
        UiWidgets.IosSwitchView sw = new UiWidgets.IosSwitchView(a, bilingualOn);
        toggleRow.addView(sw, new LinearLayout.LayoutParams(a.dp(46), a.dp(27)));
        toggleRow.setOnClickListener(
                v -> {
                    boolean next = !sw.isChecked();
                    sw.setChecked(next, !MobileMotion.isReduced(a));
                    a.mobilePrefs().edit().putBoolean(Prefs.SUBTITLE_BILINGUAL, next).apply();
                    a.toast(next ? "已开启 AI 双语同屏字幕" : "已关闭 AI 双语同屏字幕");
                });
        LinearLayout.LayoutParams trLp = new LinearLayout.LayoutParams(-1, -2);
        trLp.bottomMargin = a.dp(10);
        container.addView(toggleRow, trLp);

        if (!AiAssistantService.isConfigured(a)) {
            String hintMsg =
                    AiBetaGate.isUnlocked(a)
                            ? "尚未配置 AI 模型凭据。请前往「设置 → AI 观影实验室」填写 API Key 或登录 OpenRouter 账号后，即可为整集在线字幕实时生成滑动窗口双语译文。"
                            : "AI 全片双语字幕属于「AI 观影实验室」内测功能。请前往「设置 → 网盘、追剧与 AI 助手」输入内测口令开启。";
            TextView hint = a.text(hintMsg, 12.5f, 0xFFB8C0CE);
            hint.setLineSpacing(a.dp(4), 1f);
            hint.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
            hint.setBackground(a.bg(0x14FFFFFF, 12));
            container.addView(hint, new LinearLayout.LayoutParams(-1, -2));
            return;
        }
        populateOnlineSubtitleTab(container, dlgRef, p, true);
    }

    private void addDarkCheckRow(
            LinearLayout parent, String text, boolean active, int accent, Runnable onClick) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(a.dp(44));
        row.setPadding(a.dp(12), a.dp(9), a.dp(12), a.dp(9));
        if (active) {
            row.setBackground(a.bg(MobileTheme.withAlpha(accent, 0x33), 11));
        } else {
            MobileSectionGroup.bindPressHighlight(row, 0x1EFFFFFF);
        }
        TextView tv = a.text(text, 13.5f, active ? MainActivity.WHITE : 0xFFE5E7EB);
        tv.setTypeface(
                null, active ? android.graphics.Typeface.BOLD : android.graphics.Typeface.NORMAL);
        tv.setMaxLines(2);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        row.addView(tv, new LinearLayout.LayoutParams(0, -2, 1f));
        if (active) {
            MobileIcons.IconView check = MobileIcons.create(a, MobileIcons.IC_CHECK, 16f, accent);
            check.setStrokeWidthUnits(2.3f);
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(a.dp(16), a.dp(16));
            clp.leftMargin = a.dp(8);
            row.addView(check, clp);
        }
        row.setOnClickListener(v -> onClick.run());
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
        rlp.bottomMargin = a.dp(4);
        parent.addView(row, rlp);
    }

    private LinearLayout buildMobileMoreToolRow(
            int icon, String title, String value, Runnable onClick) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(a.dp(46));
        row.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        MobileSectionGroup.bindPressHighlight(row, 0x1EFFFFFF);

        MobileIcons.IconView iv = MobileIcons.create(a, icon, 18f, 0xFFE5E7EB);
        iv.setStrokeWidthUnits(1.9f);
        LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(a.dp(18), a.dp(18));
        ilp.rightMargin = a.dp(12);
        row.addView(iv, ilp);

        TextView titleView = a.text(title, 14f, MainActivity.WHITE);
        titleView.setSingleLine(true);
        titleView.setEllipsize(TextUtils.TruncateAt.END);
        row.addView(titleView, new LinearLayout.LayoutParams(0, -2, 1f));

        if (value != null && !value.isEmpty()) {
            TextView valView = a.text(value, 12.5f, 0xFF949BA8);
            valView.setSingleLine(true);
            valView.setEllipsize(TextUtils.TruncateAt.END);
            valView.setMaxWidth(a.dp(140));
            LinearLayout.LayoutParams vlp = new LinearLayout.LayoutParams(-2, -2);
            vlp.leftMargin = a.dp(8);
            row.addView(valView, vlp);
        }

        MobileIcons.IconView chev =
                MobileIcons.create(a, MobileIcons.IC_CHEVRON_RIGHT, 14f, 0x80FFFFFF);
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
        clp.leftMargin = a.dp(6);
        row.addView(chev, clp);

        row.setOnClickListener(v -> onClick.run());
        return row;
    }

    private void addMoreGroupCard(LinearLayout parent, List<View> rows) {
        if (rows.isEmpty()) return;
        LinearLayout card = a.vertical();
        card.setBackground(a.bg(0x14FFFFFF, 14));
        int hairlinePx = MobileTheme.hairlinePx(a);
        for (int i = 0; i < rows.size(); i++) {
            card.addView(rows.get(i), new LinearLayout.LayoutParams(-1, -2));
            if (i + 1 < rows.size()) {
                View div = new View(a);
                div.setBackgroundColor(0x14FFFFFF);
                LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(-1, hairlinePx);
                dlp.leftMargin = a.dp(42);
                card.addView(div, dlp);
            }
        }
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-1, -2);
        clp.bottomMargin = a.dp(12);
        parent.addView(card, clp);
    }

    static LinearLayout buildHudButtonsEditorContent(
            final MainActivity a,
            final boolean darkSurface,
            final List<String> editableKeys,
            final int[] toggleMaskHolder,
            final Runnable onSave,
            final Runnable onReset) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        final int accent = p.accent;
        final int textPrimary = darkSurface ? MainActivity.WHITE : p.textPrimary;
        final int textSecondary = darkSurface ? 0xFF9CA3AF : p.textSecondary;
        final int rowBg = darkSurface ? 0x16FFFFFF : p.bgSubtle;
        final int pillBg = darkSurface ? 0x22FFFFFF : p.bgCard;

        LinearLayout root = a.vertical();
        root.setPadding(a.dp(2), a.dp(2), a.dp(2), a.dp(4));

        TextView desc = a.text("可自由添加、移除与调整底部 HUD 功能按钮顺序，并控制顶部/左侧快捷按钮显隐。", 12.5f, textSecondary);
        desc.setLineSpacing(a.dp(2), 1f);
        desc.setPadding(a.dp(2), 0, a.dp(2), a.dp(10));
        root.addView(desc, new LinearLayout.LayoutParams(-1, -2));

        TextView activeHeader = a.text("已显示在底栏的按钮", 12.5f, accent);
        activeHeader.setTypeface(null, android.graphics.Typeface.BOLD);
        activeHeader.setPadding(a.dp(2), 0, a.dp(2), a.dp(6));
        root.addView(activeHeader);

        final LinearLayout activeList = a.vertical();
        root.addView(activeList, new LinearLayout.LayoutParams(-1, -2));

        TextView addHeader = a.text("可添加到 HUD 底栏的按钮", 12.5f, accent);
        addHeader.setTypeface(null, android.graphics.Typeface.BOLD);
        addHeader.setPadding(a.dp(2), a.dp(10), a.dp(2), a.dp(6));
        root.addView(addHeader);

        final LinearLayout availableList = a.vertical();
        root.addView(availableList, new LinearLayout.LayoutParams(-1, -2));

        final Runnable[] rebuild = new Runnable[1];
        rebuild[0] =
                () -> {
                    activeList.removeAllViews();
                    if (editableKeys.isEmpty()) {
                        TextView empty =
                                a.text("已清空全部底栏按钮（可在下方重新添加，或通过右上角「更多」打开工具）", 12.5f, textSecondary);
                        empty.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
                        empty.setBackground(a.bg(rowBg, 11));
                        activeList.addView(empty, new LinearLayout.LayoutParams(-1, -2));
                    } else {
                        for (int i = 0; i < editableKeys.size(); i++) {
                            final int idx = i;
                            final String tk = editableKeys.get(i);
                            MobilePlayerHudButtons.Spec spec = MobilePlayerHudButtons.findSpec(tk);
                            String name = spec != null ? spec.label : tk;

                            LinearLayout row = a.row();
                            row.setGravity(Gravity.CENTER_VERTICAL);
                            row.setPadding(a.dp(12), a.dp(8), a.dp(8), a.dp(8));
                            row.setBackground(a.bg(rowBg, 11));

                            TextView tv = a.text((i + 1) + ". " + name, 13.5f, textPrimary);
                            tv.setSingleLine(true);
                            tv.setEllipsize(TextUtils.TruncateAt.END);
                            row.addView(tv, new LinearLayout.LayoutParams(0, -2, 1f));

                            if (i > 0) {
                                TextView up = a.text("↑", 13f, accent);
                                up.setTypeface(null, android.graphics.Typeface.BOLD);
                                up.setPadding(a.dp(10), a.dp(4), a.dp(10), a.dp(4));
                                up.setBackground(a.bg(pillBg, 999));
                                MobileMotion.bindPress(up, 0.92f);
                                up.setOnClickListener(
                                        v -> {
                                            if (MobilePlayerHudButtons.move(
                                                    editableKeys, idx, -1)) {
                                                rebuild[0].run();
                                            }
                                        });
                                LinearLayout.LayoutParams ulp =
                                        new LinearLayout.LayoutParams(-2, -2);
                                ulp.rightMargin = a.dp(5);
                                row.addView(up, ulp);
                            }
                            if (i < editableKeys.size() - 1) {
                                TextView dn = a.text("↓", 13f, 0xFF93C5FD);
                                dn.setTypeface(null, android.graphics.Typeface.BOLD);
                                dn.setPadding(a.dp(10), a.dp(4), a.dp(10), a.dp(4));
                                dn.setBackground(a.bg(pillBg, 999));
                                MobileMotion.bindPress(dn, 0.92f);
                                dn.setOnClickListener(
                                        v -> {
                                            if (MobilePlayerHudButtons.move(editableKeys, idx, 1)) {
                                                rebuild[0].run();
                                            }
                                        });
                                LinearLayout.LayoutParams dlp =
                                        new LinearLayout.LayoutParams(-2, -2);
                                dlp.rightMargin = a.dp(5);
                                row.addView(dn, dlp);
                            }
                            TextView rm = a.text("移除", 12f, p.danger);
                            rm.setTypeface(null, android.graphics.Typeface.BOLD);
                            rm.setPadding(a.dp(9), a.dp(4), a.dp(9), a.dp(4));
                            rm.setBackground(a.bg(MobileTheme.withAlpha(p.danger, 0x26), 999));
                            MobileMotion.bindPress(rm, 0.92f);
                            rm.setOnClickListener(
                                    v -> {
                                        if (MobilePlayerHudButtons.remove(editableKeys, tk)) {
                                            rebuild[0].run();
                                        }
                                    });
                            row.addView(rm);

                            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                            rlp.bottomMargin = a.dp(6);
                            activeList.addView(row, rlp);
                        }
                    }

                    availableList.removeAllViews();
                    List<String> avail = MobilePlayerHudButtons.availableToAdd(editableKeys);
                    if (avail.isEmpty()) {
                        TextView allAdded = a.text("全部功能按钮均已添加到播放页底栏", 12.5f, textSecondary);
                        allAdded.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
                        allAdded.setBackground(a.bg(rowBg, 11));
                        availableList.addView(allAdded, new LinearLayout.LayoutParams(-1, -2));
                    } else {
                        for (final String tk : avail) {
                            MobilePlayerHudButtons.Spec spec = MobilePlayerHudButtons.findSpec(tk);
                            String name = spec != null ? spec.label : tk;

                            LinearLayout row = a.row();
                            row.setGravity(Gravity.CENTER_VERTICAL);
                            row.setPadding(a.dp(12), a.dp(8), a.dp(8), a.dp(8));
                            row.setBackground(a.bg(rowBg, 11));

                            TextView tv = a.text(name, 13.5f, textPrimary);
                            tv.setSingleLine(true);
                            tv.setEllipsize(TextUtils.TruncateAt.END);
                            row.addView(tv, new LinearLayout.LayoutParams(0, -2, 1f));

                            TextView addBtn = a.text("+ 添加", 12f, p.accentOnFill);
                            addBtn.setTypeface(null, android.graphics.Typeface.BOLD);
                            addBtn.setPadding(a.dp(11), a.dp(5), a.dp(11), a.dp(5));
                            addBtn.setBackground(a.bg(accent, 999));
                            MobileMotion.bindPress(addBtn, 0.92f);
                            addBtn.setOnClickListener(
                                    v -> {
                                        if (MobilePlayerHudButtons.add(editableKeys, tk)) {
                                            rebuild[0].run();
                                        }
                                    });
                            row.addView(addBtn);

                            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                            rlp.bottomMargin = a.dp(6);
                            availableList.addView(row, rlp);
                        }
                    }
                };
        rebuild[0].run();

        TextView quickHeader = a.text("顶部与左侧快捷按钮显示", 12.5f, accent);
        quickHeader.setTypeface(null, android.graphics.Typeface.BOLD);
        quickHeader.setPadding(a.dp(2), a.dp(10), a.dp(2), a.dp(6));
        root.addView(quickHeader);

        final int[] toggleFlags = {
            MobilePlayerHudButtons.TOGGLE_TOP_PIP,
            MobilePlayerHudButtons.TOGGLE_TOP_CAST,
            MobilePlayerHudButtons.TOGGLE_LEFT_STEPPERS,
            MobilePlayerHudButtons.TOGGLE_LEFT_DANMAKU,
            MobilePlayerHudButtons.TOGGLE_LEFT_LOCK
        };
        final String[] toggleNames = {
            "顶部「画中画」图标按钮", "顶部「无线投屏」图标按钮", "底栏左侧「上/下集」按钮", "底栏左侧「弹幕开/关」胶囊", "画面左侧「锁屏」按钮"
        };
        for (int i = 0; i < toggleFlags.length; i++) {
            final int flag = toggleFlags[i];
            final boolean[] checked = {
                MobilePlayerHudButtons.isToggleEnabled(toggleMaskHolder[0], flag)
            };
            LinearLayout tRow = a.row();
            tRow.setGravity(Gravity.CENTER_VERTICAL);
            tRow.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
            tRow.setBackground(a.bg(rowBg, 11));
            TextView lbl = a.text(toggleNames[i], 13.5f, textPrimary);
            tRow.addView(lbl, new LinearLayout.LayoutParams(0, -2, 1f));
            final UiWidgets.IosSwitchView iosSw = new UiWidgets.IosSwitchView(a, checked[0]);
            iosSw.setForceDarkSurface(darkSurface);
            iosSw.setTag("ios-switch-view");
            LinearLayout.LayoutParams swLp = new LinearLayout.LayoutParams(a.dp(46), a.dp(27));
            swLp.leftMargin = a.dp(10);
            tRow.addView(iosSw, swLp);
            MobileMotion.bindPress(tRow, 0.97f);
            tRow.setOnClickListener(
                    v -> {
                        checked[0] = !checked[0];
                        if (checked[0]) toggleMaskHolder[0] |= flag;
                        else toggleMaskHolder[0] &= ~flag;
                        iosSw.setChecked(checked[0], !MobileMotion.isReduced(a));
                    });
            LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(-1, -2);
            tlp.bottomMargin = a.dp(6);
            root.addView(tRow, tlp);
        }

        LinearLayout actions = a.row();
        actions.setGravity(Gravity.CENTER_VERTICAL);
        TextView resetBtn = a.text("恢复默认", 13f, textPrimary);
        resetBtn.setGravity(Gravity.CENTER);
        resetBtn.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
        resetBtn.setBackground(a.bg(pillBg, 11));
        MobileMotion.bindPress(resetBtn, 0.95f);
        resetBtn.setOnClickListener(v -> onReset.run());
        LinearLayout.LayoutParams rstLp = new LinearLayout.LayoutParams(0, -2, 1f);
        rstLp.rightMargin = a.dp(8);
        actions.addView(resetBtn, rstLp);

        TextView saveBtn = a.text("保存设置", 13f, p.accentOnFill);
        saveBtn.setTypeface(null, android.graphics.Typeface.BOLD);
        saveBtn.setGravity(Gravity.CENTER);
        saveBtn.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
        saveBtn.setBackground(a.bg(accent, 11));
        MobileMotion.bindPress(saveBtn, 0.95f);
        saveBtn.setOnClickListener(v -> onSave.run());
        actions.addView(saveBtn, new LinearLayout.LayoutParams(0, -2, 1.3f));

        LinearLayout.LayoutParams actLp = new LinearLayout.LayoutParams(-1, -2);
        actLp.topMargin = a.dp(8);
        root.addView(actions, actLp);
        return root;
    }

    private void showMobileToolbarOrderSheet() {
        String customCsv = a.mobilePrefs().getString(Prefs.MOBILE_HUD_BUTTONS, "");
        String legacyCsv =
                a.mobilePrefs()
                        .getString(Prefs.PLAYER_BUTTON_ORDER, Prefs.DEFAULT_PLAYER_BUTTON_ORDER);
        final List<String> tokens =
                MobilePlayerHudButtons.resolveEditableButtons(customCsv, legacyCsv);
        final int[] toggleMask = {
            MobilePlayerHudButtons.clampToggles(
                    a.mobilePrefs()
                            .getInt(Prefs.MOBILE_HUD_TOGGLES, MobilePlayerHudButtons.TOGGLE_ALL))
        };
        final Dialog[] dlgRef = new Dialog[1];

        LinearLayout root =
                buildHudButtonsEditorContent(
                        a,
                        true,
                        tokens,
                        toggleMask,
                        () -> {
                            String encoded = MobilePlayerHudButtons.encode(tokens);
                            a.mobilePrefs()
                                    .edit()
                                    .putString(Prefs.MOBILE_HUD_BUTTONS, encoded)
                                    .putInt(
                                            Prefs.MOBILE_HUD_TOGGLES,
                                            MobilePlayerHudButtons.clampToggles(toggleMask[0]))
                                    .apply();
                            rebuildToolDock(currentMobileLandscape);
                            updateLabels();
                            if (a.playerChrome != null) {
                                a.playerChrome.syncMobileHudButtonVisibility();
                            }
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            a.toast("已更新播放页 HUD 按钮配置");
                        },
                        () -> {
                            a.mobilePrefs()
                                    .edit()
                                    .putString(Prefs.MOBILE_HUD_BUTTONS, "")
                                    .putString(
                                            Prefs.PLAYER_BUTTON_ORDER,
                                            Prefs.DEFAULT_PLAYER_BUTTON_ORDER)
                                    .putInt(
                                            Prefs.MOBILE_HUD_TOGGLES,
                                            MobilePlayerHudButtons.TOGGLE_ALL)
                                    .apply();
                            rebuildToolDock(currentMobileLandscape);
                            updateLabels();
                            if (a.playerChrome != null) {
                                a.playerChrome.syncMobileHudButtonVisibility();
                            }
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            a.toast("已恢复默认播放页 HUD 按钮");
                        });

        dlgRef[0] = openMobilePlayerSheet("自定义 HUD 按钮", root, this::showMobileMoreSheet);
    }

    private void showMobileCornerHudPositionSheet() {
        showMobileCornerHudPositionSheet(this::showMobileHudDisplaySubSheet);
    }

    private void showMobileCornerHudPositionSheet(Runnable onBack) {
        final int accent = MobileTheme.of(a).accent;
        final Dialog[] dlgRef = new Dialog[1];
        final int[] curAnchor = {
            MobilePlayerOverlay.clampAnchor(
                    a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_ANCHOR, 0))
        };
        final int[] curX = {
            MobilePlayerOverlay.clampOffsetXDp(
                    a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_X, 0))
        };
        final int[] curY = {
            MobilePlayerOverlay.clampOffsetYDp(
                    a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_Y, 0))
        };

        LinearLayout root = a.vertical();
        TextView hint = a.text("可选择停靠角落并用滑块微调位置，或直接点下方按钮在播放画面上拖动。", 12.5f, 0xFF9CA3AF);
        hint.setLineSpacing(a.dp(2), 1f);
        hint.setPadding(a.dp(2), 0, a.dp(2), a.dp(10));
        root.addView(hint);

        final TextView coordBadge =
                a.text(
                        MobilePlayerOverlay.describeCornerPosition(curAnchor[0], curX[0], curY[0]),
                        13f,
                        MainActivity.WHITE);
        coordBadge.setTypeface(null, android.graphics.Typeface.BOLD);
        coordBadge.setPadding(a.dp(12), a.dp(9), a.dp(12), a.dp(9));
        coordBadge.setBackground(a.bg(0x18FFFFFF, 11));
        LinearLayout.LayoutParams cbLp = new LinearLayout.LayoutParams(-1, -2);
        cbLp.bottomMargin = a.dp(10);
        root.addView(coordBadge, cbLp);

        TextView dragNowBtn = a.text("直接在画面上拖动位置", 13.5f, MobileTheme.of(a).accentOnFill);
        dragNowBtn.setTypeface(null, android.graphics.Typeface.BOLD);
        dragNowBtn.setGravity(Gravity.CENTER);
        dragNowBtn.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
        dragNowBtn.setBackground(a.bg(accent, 12));
        MobileMotion.bindPress(dragNowBtn, 0.96f);
        dragNowBtn.setOnClickListener(
                v -> {
                    if (dlgRef[0] != null) dlgRef[0].dismiss();
                    if (a.mobilePlayerOverlay != null) {
                        a.mobilePlayerOverlay.startPositionDragMode();
                    }
                });
        LinearLayout.LayoutParams dragLp = new LinearLayout.LayoutParams(-1, -2);
        dragLp.bottomMargin = a.dp(12);
        root.addView(dragNowBtn, dragLp);

        final int[] anchors = {
            MobilePlayerOverlay.ANCHOR_TOP_RIGHT,
            MobilePlayerOverlay.ANCHOR_TOP_LEFT,
            MobilePlayerOverlay.ANCHOR_TOP_CENTER,
            MobilePlayerOverlay.ANCHOR_BOTTOM_RIGHT,
            MobilePlayerOverlay.ANCHOR_BOTTOM_LEFT
        };
        final TextView[] chipViews = new TextView[anchors.length];
        LinearLayout chipRow = a.row();
        chipRow.setGravity(Gravity.CENTER_VERTICAL);
        final Runnable syncUi =
                () -> {
                    coordBadge.setText(
                            MobilePlayerOverlay.describeCornerPosition(
                                    curAnchor[0], curX[0], curY[0]));
                    for (int i = 0; i < anchors.length; i++) {
                        boolean sel = anchors[i] == curAnchor[0];
                        chipViews[i].setTextColor(
                                sel ? MobileTheme.of(a).accentOnFill : 0xFFE5E7EB);
                        chipViews[i].setBackground(a.bg(sel ? accent : 0x1EFFFFFF, 999));
                    }
                };
        final Runnable persistAndApply =
                () -> {
                    a.mobilePrefs()
                            .edit()
                            .putInt(Prefs.PLAYER_CORNER_HUD_ANCHOR, curAnchor[0])
                            .putInt(Prefs.PLAYER_CORNER_HUD_OFFSET_X, curX[0])
                            .putInt(Prefs.PLAYER_CORNER_HUD_OFFSET_Y, curY[0])
                            .apply();
                    syncUi.run();
                    if (a.mobilePlayerOverlay != null) {
                        a.mobilePlayerOverlay.applyPositionPrefsNow();
                    }
                };
        for (int i = 0; i < anchors.length; i++) {
            final int anchorVal = anchors[i];
            TextView chip = a.text(MobilePlayerOverlay.anchorLabel(anchorVal), 12f, 0xFFE5E7EB);
            chip.setGravity(Gravity.CENTER);
            chip.setSingleLine(true);
            chip.setPadding(a.dp(6), a.dp(8), a.dp(6), a.dp(8));
            MobileMotion.bindPress(chip, 0.94f);
            chip.setOnClickListener(
                    v -> {
                        curAnchor[0] = anchorVal;
                        persistAndApply.run();
                    });
            chipViews[i] = chip;
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
            if (i > 0) clp.leftMargin = a.dp(5);
            chipRow.addView(chip, clp);
        }
        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(-1, -2);
        rowLp.bottomMargin = a.dp(12);
        root.addView(chipRow, rowLp);

        final TextView xLbl =
                a.text(
                        "左右微调 (X)：" + (curX[0] >= 0 ? "+" : "") + curX[0] + " dp",
                        12.5f,
                        0xFFD1D5DB);
        root.addView(xLbl);
        final SeekBar xBar = new SeekBar(a);
        xBar.setMax(MobilePlayerOverlay.MAX_OFFSET_X_DP - MobilePlayerOverlay.MIN_OFFSET_X_DP);
        xBar.setProgress(curX[0] - MobilePlayerOverlay.MIN_OFFSET_X_DP);
        UiCompat.tintSeekBar(xBar, accent, Color.WHITE);
        xBar.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    @Override
                    public void onProgressChanged(SeekBar sb, int prog, boolean fromUser) {
                        if (!fromUser) return;
                        curX[0] =
                                MobilePlayerOverlay.clampOffsetXDp(
                                        prog + MobilePlayerOverlay.MIN_OFFSET_X_DP);
                        xLbl.setText("左右微调 (X)：" + (curX[0] >= 0 ? "+" : "") + curX[0] + " dp");
                        persistAndApply.run();
                    }

                    @Override
                    public void onStartTrackingTouch(SeekBar sb) {}

                    @Override
                    public void onStopTrackingTouch(SeekBar sb) {}
                });
        LinearLayout.LayoutParams xbLp = new LinearLayout.LayoutParams(-1, a.dp(32));
        xbLp.bottomMargin = a.dp(8);
        root.addView(xBar, xbLp);

        final TextView yLbl =
                a.text(
                        "上下微调 (Y)：" + (curY[0] >= 0 ? "+" : "") + curY[0] + " dp",
                        12.5f,
                        0xFFD1D5DB);
        root.addView(yLbl);
        final SeekBar yBar = new SeekBar(a);
        yBar.setMax(MobilePlayerOverlay.MAX_OFFSET_Y_DP - MobilePlayerOverlay.MIN_OFFSET_Y_DP);
        yBar.setProgress(curY[0] - MobilePlayerOverlay.MIN_OFFSET_Y_DP);
        UiCompat.tintSeekBar(yBar, accent, Color.WHITE);
        yBar.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    @Override
                    public void onProgressChanged(SeekBar sb, int prog, boolean fromUser) {
                        if (!fromUser) return;
                        curY[0] =
                                MobilePlayerOverlay.clampOffsetYDp(
                                        prog + MobilePlayerOverlay.MIN_OFFSET_Y_DP);
                        yLbl.setText("上下微调 (Y)：" + (curY[0] >= 0 ? "+" : "") + curY[0] + " dp");
                        persistAndApply.run();
                    }

                    @Override
                    public void onStartTrackingTouch(SeekBar sb) {}

                    @Override
                    public void onStopTrackingTouch(SeekBar sb) {}
                });
        LinearLayout.LayoutParams ybLp = new LinearLayout.LayoutParams(-1, a.dp(32));
        ybLp.bottomMargin = a.dp(10);
        root.addView(yBar, ybLp);

        TextView resetBtn = a.text("恢复默认右上角", 13f, 0xFFD1D5DB);
        resetBtn.setGravity(Gravity.CENTER);
        resetBtn.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
        resetBtn.setBackground(a.bg(0x1CFFFFFF, 11));
        MobileMotion.bindPress(resetBtn, 0.95f);
        resetBtn.setOnClickListener(
                v -> {
                    curAnchor[0] = MobilePlayerOverlay.ANCHOR_TOP_RIGHT;
                    curX[0] = 0;
                    curY[0] = 0;
                    xBar.setProgress(-MobilePlayerOverlay.MIN_OFFSET_X_DP);
                    yBar.setProgress(-MobilePlayerOverlay.MIN_OFFSET_Y_DP);
                    xLbl.setText("左右微调 (X)：+0 dp");
                    yLbl.setText("上下微调 (Y)：+0 dp");
                    persistAndApply.run();
                    a.toast("已恢复右上角默认位置");
                });
        root.addView(resetBtn, new LinearLayout.LayoutParams(-1, -2));

        syncUi.run();
        dlgRef[0] = openMobilePlayerSheet("状态信息显示位置", root, onBack);
    }

    private String lastVideoTrackSelectionRecord = "";

    private interface ToggleStateAction {
        void onToggle(boolean enabled);
    }

    private View buildMobileMoreToggleRow(
            int icon, String title, boolean initialOn, ToggleStateAction action) {
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(11));
        MobileIcons.IconView iv = MobileIcons.create(a, icon, 18f, 0xFFD8DEE9);
        LinearLayout.LayoutParams iLp = new LinearLayout.LayoutParams(a.dp(18), a.dp(18));
        iLp.rightMargin = a.dp(12);
        row.addView(iv, iLp);
        TextView titleView = a.text(title, 14f, MainActivity.WHITE);
        titleView.setSingleLine(true);
        titleView.setEllipsize(TextUtils.TruncateAt.END);
        row.addView(titleView, new LinearLayout.LayoutParams(0, -2, 1f));
        final UiWidgets.IosSwitchView iosSw = new UiWidgets.IosSwitchView(a, initialOn);
        iosSw.setForceDarkSurface(true);
        iosSw.setTag("ios-switch-view");
        LinearLayout.LayoutParams swLp = new LinearLayout.LayoutParams(a.dp(46), a.dp(27));
        swLp.leftMargin = a.dp(10);
        row.addView(iosSw, swLp);
        MobileMotion.bindPress(row, 0.98f);
        row.setOnClickListener(
                v -> {
                    boolean next = !iosSw.isChecked();
                    iosSw.setChecked(next, !MobileMotion.isReduced(a));
                    action.onToggle(next);
                });
        return row;
    }

    static LinearLayout buildArtisticWatermarkConfigContent(
            final MainActivity a,
            final boolean darkSheet,
            final String previewTitle,
            final Runnable onChanged) {
        final MobileTheme.Palette p = MobileTheme.of(a);
        final int accent = p.accent;
        final int textPrimary = darkSheet ? MainActivity.WHITE : p.textPrimary;
        final int textSecondary = darkSheet ? 0xFFB8C0D2 : p.textSecondary;
        final int pillBg = darkSheet ? 0x1EFFFFFF : (p.isDark ? 0x1EFFFFFF : 0x14000000);

        final int[] curMode = {
            MobilePlayerOverlay.clampWatermarkMode(
                    a.mobilePrefs()
                            .getInt(
                                    Prefs.PLAYER_ARTISTIC_WATERMARK_MODE,
                                    MobilePlayerOverlay.WATERMARK_MODE_ALWAYS))
        };
        final int[] curPos = {
            MobilePlayerOverlay.clampWatermarkPos(
                    a.mobilePrefs()
                            .getInt(
                                    Prefs.PLAYER_ARTISTIC_WATERMARK_POS,
                                    MobilePlayerOverlay.WATERMARK_POS_TOP_LEFT))
        };
        final int[] curScale = {
            MobilePlayerOverlay.clampWatermarkScale(
                    a.mobilePrefs()
                            .getInt(
                                    Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE,
                                    MobilePlayerOverlay.WATERMARK_SCALE_DEFAULT))
        };

        LinearLayout root = a.vertical();
        root.setTag("artistic-watermark-config");

        TextView desc =
                a.text(
                        "播放时在角落浮现透明片名艺术字（支持 TMDB ClearLogo 与自动排版），播放栏展开时自动避让。",
                        12.5f,
                        textSecondary);
        desc.setPadding(a.dp(2), 0, a.dp(2), a.dp(10));
        root.addView(desc);

        // Live 16:9 cinema preview box
        final FrameLayout previewStage = new FrameLayout(a);
        previewStage.setBackground(a.bg(0xFF0A0E16, 12));
        final String sampleText =
                previewTitle != null && !previewTitle.trim().isEmpty()
                        ? previewTitle.trim()
                        : "MARCO 影院";
        final MobileArtisticTitleView previewWm = new MobileArtisticTitleView(a);
        previewWm.showFallbackNow(sampleText, "");
        FrameLayout.LayoutParams pvWmLp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.LEFT);
        previewStage.addView(previewWm, pvWmLp);
        final TextView previewBadge = a.text("", 10.5f, 0xCCFFFFFF);
        previewBadge.setPadding(a.dp(8), a.dp(3), a.dp(8), a.dp(3));
        previewBadge.setBackground(a.bg(0x70000000, 999));
        FrameLayout.LayoutParams pvBadgeLp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.RIGHT);
        pvBadgeLp.setMargins(0, a.dp(8), a.dp(8), 0);
        previewStage.addView(previewBadge, pvBadgeLp);
        LinearLayout.LayoutParams stageLp = new LinearLayout.LayoutParams(-1, a.dp(122));
        stageLp.bottomMargin = a.dp(12);
        root.addView(previewStage, stageLp);

        // Mode selector (常显 / 渐隐 / 不显)
        TextView modeHdr = a.text("显示模式", 13f, textPrimary);
        modeHdr.setTypeface(null, android.graphics.Typeface.BOLD);
        modeHdr.setPadding(a.dp(2), 0, a.dp(2), a.dp(7));
        root.addView(modeHdr);

        final int[] modes = {
            MobilePlayerOverlay.WATERMARK_MODE_ALWAYS,
            MobilePlayerOverlay.WATERMARK_MODE_FADE,
            MobilePlayerOverlay.WATERMARK_MODE_OFF
        };
        final TextView[] modeChips = new TextView[modes.length];
        LinearLayout modeRow = a.row();
        modeRow.setGravity(Gravity.CENTER_VERTICAL);

        // Position selector (左上角 / 左下角 / 右下角)
        TextView posHdr = a.text("显示位置", 13f, textPrimary);
        posHdr.setTypeface(null, android.graphics.Typeface.BOLD);
        posHdr.setPadding(a.dp(2), a.dp(10), a.dp(2), a.dp(7));

        final int[] positions = {
            MobilePlayerOverlay.WATERMARK_POS_TOP_LEFT,
            MobilePlayerOverlay.WATERMARK_POS_BOTTOM_LEFT,
            MobilePlayerOverlay.WATERMARK_POS_BOTTOM_RIGHT
        };
        final TextView[] posChips = new TextView[positions.length];
        LinearLayout posRow = a.row();
        posRow.setGravity(Gravity.CENTER_VERTICAL);

        // Linear scale slider (50% - 180%)
        LinearLayout scaleHeader = a.row();
        scaleHeader.setGravity(Gravity.CENTER_VERTICAL);
        scaleHeader.setPadding(a.dp(2), a.dp(12), a.dp(2), a.dp(4));
        TextView scaleTitle = a.text("艺术字大小", 13f, textPrimary);
        scaleTitle.setTypeface(null, android.graphics.Typeface.BOLD);
        scaleHeader.addView(scaleTitle, new LinearLayout.LayoutParams(0, -2, 1f));
        final TextView scaleValLbl = a.text(curScale[0] + "%", 12.5f, accent);
        scaleValLbl.setTypeface(null, android.graphics.Typeface.BOLD);
        scaleHeader.addView(scaleValLbl);

        final SeekBar scaleBar = new SeekBar(a);
        scaleBar.setMax(
                MobilePlayerOverlay.WATERMARK_SCALE_MAX - MobilePlayerOverlay.WATERMARK_SCALE_MIN);
        scaleBar.setProgress(curScale[0] - MobilePlayerOverlay.WATERMARK_SCALE_MIN);
        UiCompat.tintSeekBar(scaleBar, accent, Color.WHITE);

        final Runnable refreshPreview =
                () -> {
                    for (int i = 0; i < modes.length; i++) {
                        boolean sel = modes[i] == curMode[0];
                        modeChips[i].setTextColor(sel ? p.accentOnFill : textPrimary);
                        modeChips[i].setBackground(a.bg(sel ? accent : pillBg, 999));
                    }
                    boolean enabled = curMode[0] != MobilePlayerOverlay.WATERMARK_MODE_OFF;
                    posRow.setAlpha(enabled ? 1f : 0.45f);
                    scaleBar.setEnabled(enabled);
                    scaleHeader.setAlpha(enabled ? 1f : 0.45f);
                    for (int i = 0; i < positions.length; i++) {
                        boolean sel = positions[i] == curPos[0];
                        posChips[i].setTextColor(sel ? p.accentOnFill : textPrimary);
                        posChips[i].setBackground(a.bg(sel ? accent : pillBg, 999));
                    }
                    scaleValLbl.setText(curScale[0] + "%");
                    previewBadge.setText(
                            MobilePlayerOverlay.describeWatermarkSummary(
                                    curMode[0], curPos[0], curScale[0]));
                    if (!enabled) {
                        previewWm.setVisibility(View.GONE);
                        return;
                    }
                    previewWm.setVisibility(View.VISIBLE);
                    previewWm.setAlpha(
                            curMode[0] == MobilePlayerOverlay.WATERMARK_MODE_FADE
                                    ? MobilePlayerOverlay.WATERMARK_ALPHA_FADE
                                    : MobilePlayerOverlay.WATERMARK_ALPHA_ALWAYS);
                    float density = Math.max(1f, a.getResources().getDisplayMetrics().density);
                    int[] fullBox = MobilePlayerOverlay.computeWatermarkBoxPx(curScale[0], density);
                    int pvW = Math.max(a.dp(42), Math.round(fullBox[0] * 0.56f));
                    int pvH = Math.max(a.dp(16), Math.round(fullBox[1] * 0.56f));
                    previewWm.configureWatermarkLayout(
                            pvW,
                            pvH,
                            curPos[0] == MobilePlayerOverlay.WATERMARK_POS_BOTTOM_RIGHT,
                            curPos[0] == MobilePlayerOverlay.WATERMARK_POS_TOP_LEFT,
                            (curScale[0] / 100f) * 0.62f,
                            true);
                    previewStage.post(
                            () -> {
                                int sw = previewStage.getWidth();
                                int sh = previewStage.getHeight();
                                if (sw <= 0 || sh <= 0) return;
                                previewWm.measure(
                                        View.MeasureSpec.makeMeasureSpec(
                                                pvW, View.MeasureSpec.AT_MOST),
                                        View.MeasureSpec.makeMeasureSpec(
                                                pvH, View.MeasureSpec.AT_MOST));
                                int mw = Math.max(a.dp(24), previewWm.getMeasuredWidth());
                                int mh = Math.max(a.dp(14), previewWm.getMeasuredHeight());
                                MobilePlayerOverlay.CornerPlacement cp =
                                        MobilePlayerOverlay.computeWatermarkPlacement(
                                                sw, sh, mw, mh, 0, 0, 0, 0, curPos[0], a.dp(10),
                                                a.dp(10), a.dp(4));
                                FrameLayout.LayoutParams flp =
                                        (FrameLayout.LayoutParams) previewWm.getLayoutParams();
                                flp.gravity = Gravity.TOP | Gravity.LEFT;
                                flp.setMargins(cp.leftPx, cp.topPx, 0, 0);
                                previewWm.setLayoutParams(flp);
                            });
                };

        final Runnable persistAndApply =
                () -> {
                    a.mobilePrefs()
                            .edit()
                            .putInt(Prefs.PLAYER_ARTISTIC_WATERMARK_MODE, curMode[0])
                            .putInt(Prefs.PLAYER_ARTISTIC_WATERMARK_POS, curPos[0])
                            .putInt(Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE, curScale[0])
                            .apply();
                    refreshPreview.run();
                    if (a.mobilePlayerOverlay != null) {
                        a.mobilePlayerOverlay.applyWatermarkPrefsNow();
                    }
                    if (onChanged != null) onChanged.run();
                };

        for (int i = 0; i < modes.length; i++) {
            final int modeVal = modes[i];
            TextView chip =
                    a.text(MobilePlayerOverlay.watermarkModeLabel(modeVal), 13f, textPrimary);
            chip.setTypeface(null, android.graphics.Typeface.BOLD);
            chip.setGravity(Gravity.CENTER);
            chip.setSingleLine(true);
            chip.setPadding(a.dp(8), a.dp(9), a.dp(8), a.dp(9));
            MobileMotion.bindPress(chip, 0.94f);
            chip.setOnClickListener(
                    v -> {
                        curMode[0] = modeVal;
                        persistAndApply.run();
                    });
            modeChips[i] = chip;
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
            if (i > 0) clp.leftMargin = a.dp(8);
            modeRow.addView(chip, clp);
        }
        root.addView(modeRow, new LinearLayout.LayoutParams(-1, -2));

        root.addView(posHdr);
        for (int i = 0; i < positions.length; i++) {
            final int posVal = positions[i];
            TextView chip = a.text(MobilePlayerOverlay.watermarkPosLabel(posVal), 13f, textPrimary);
            chip.setGravity(Gravity.CENTER);
            chip.setSingleLine(true);
            chip.setPadding(a.dp(8), a.dp(9), a.dp(8), a.dp(9));
            MobileMotion.bindPress(chip, 0.94f);
            chip.setOnClickListener(
                    v -> {
                        curPos[0] = posVal;
                        if (curMode[0] == MobilePlayerOverlay.WATERMARK_MODE_OFF) {
                            curMode[0] = MobilePlayerOverlay.WATERMARK_MODE_ALWAYS;
                        }
                        persistAndApply.run();
                    });
            posChips[i] = chip;
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
            if (i > 0) clp.leftMargin = a.dp(8);
            posRow.addView(chip, clp);
        }
        root.addView(posRow, new LinearLayout.LayoutParams(-1, -2));

        root.addView(scaleHeader, new LinearLayout.LayoutParams(-1, -2));
        scaleBar.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    @Override
                    public void onProgressChanged(SeekBar sb, int prog, boolean fromUser) {
                        if (!fromUser) return;
                        curScale[0] =
                                MobilePlayerOverlay.clampWatermarkScale(
                                        prog + MobilePlayerOverlay.WATERMARK_SCALE_MIN);
                        persistAndApply.run();
                    }

                    @Override
                    public void onStartTrackingTouch(SeekBar sb) {}

                    @Override
                    public void onStopTrackingTouch(SeekBar sb) {}
                });
        LinearLayout.LayoutParams sbLp = new LinearLayout.LayoutParams(-1, a.dp(34));
        sbLp.bottomMargin = a.dp(4);
        root.addView(scaleBar, sbLp);

        LinearLayout scaleAxis = a.row();
        TextView minAxis = a.text("50% 小巧", 11f, textSecondary);
        TextView midAxis = a.text("100% 标准", 11f, textSecondary);
        midAxis.setGravity(Gravity.CENTER);
        TextView maxAxis = a.text("180% 醒目", 11f, textSecondary);
        maxAxis.setGravity(Gravity.RIGHT);
        scaleAxis.addView(minAxis, new LinearLayout.LayoutParams(0, -2, 1f));
        scaleAxis.addView(midAxis, new LinearLayout.LayoutParams(0, -2, 1f));
        scaleAxis.addView(maxAxis, new LinearLayout.LayoutParams(0, -2, 1f));
        LinearLayout.LayoutParams axisLp = new LinearLayout.LayoutParams(-1, -2);
        axisLp.bottomMargin = a.dp(12);
        root.addView(scaleAxis, axisLp);

        TextView resetBtn = a.text("恢复默认（常显 · 左上角 · 100%）", 13f, textPrimary);
        resetBtn.setGravity(Gravity.CENTER);
        resetBtn.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
        resetBtn.setBackground(a.bg(pillBg, 11));
        MobileMotion.bindPress(resetBtn, 0.95f);
        resetBtn.setOnClickListener(
                v -> {
                    curMode[0] = MobilePlayerOverlay.WATERMARK_MODE_ALWAYS;
                    curPos[0] = MobilePlayerOverlay.WATERMARK_POS_TOP_LEFT;
                    curScale[0] = MobilePlayerOverlay.WATERMARK_SCALE_DEFAULT;
                    scaleBar.setProgress(curScale[0] - MobilePlayerOverlay.WATERMARK_SCALE_MIN);
                    persistAndApply.run();
                    a.toast("已恢复透明艺术字默认设置");
                });
        root.addView(resetBtn, new LinearLayout.LayoutParams(-1, -2));

        refreshPreview.run();
        return root;
    }

    private void showMobileArtisticWatermarkSheet() {
        String title = video != null && video.title != null ? video.title : "";
        LinearLayout content = buildArtisticWatermarkConfigContent(a, true, title, null);
        openMobilePlayerSheet("透明艺术字", content, this::showMobileMoreSheet);
    }

    private static String summarizeCornerHudShort(int mask) {
        int visible = mask & MobilePlayerOverlay.REAL_CORNER_HUD_MASK;
        if (visible == 0) return "已关闭";
        List<String> parts = new ArrayList<>();
        if ((visible & Prefs.HUD_CLOCK) != 0) parts.add("时间");
        if ((visible & Prefs.HUD_BATTERY) != 0) parts.add("电量");
        if ((visible & Prefs.HUD_NET_SPEED) != 0) parts.add("网速");
        if ((visible & Prefs.HUD_RESOLUTION) != 0) parts.add("分辨率");
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < parts.size(); i++) {
            if (i > 0) sb.append("·");
            sb.append(parts.get(i));
        }
        return sb.toString();
    }

    private void addMoreSectionLabel(LinearLayout parent, String label) {
        TextView tv = a.text(label, 12f, 0xFF8B93A7);
        tv.setTypeface(null, android.graphics.Typeface.BOLD);
        tv.setPadding(a.dp(6), a.dp(2), a.dp(6), a.dp(6));
        parent.addView(tv, new LinearLayout.LayoutParams(-1, -2));
    }

    /** Level 2 — Picture, aspect ratio, color style, audio track & danmu/AI tools. */
    private void showMobileAvDisplaySubSheet() {
        final boolean live = "live".equals(site.key);
        final Dialog[] dlgRef = new Dialog[1];
        LinearLayout body = a.vertical();
        body.setTag("mobile-more-sub-av");

        String[] aspectNames = {"适应画面", "铺满屏幕", "16:9", "4:3", "裁切填充"};
        int aspectIdx =
                Math.max(0, Math.min(aspectNames.length - 1, a.prefs.getInt(Prefs.ASPECT, 0)));
        String[] picNames = {"原始色彩", "明亮鲜活", "影院质感", "柔和护眼"};
        int picIdx =
                Math.max(0, Math.min(picNames.length - 1, a.prefs.getInt(Prefs.PICTURE_EFFECT, 0)));

        List<View> visualRows = new ArrayList<>();
        visualRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_ASPECT,
                        "画面比例",
                        aspectNames[aspectIdx],
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            aspect();
                        }));
        visualRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_PALETTE,
                        "画面色彩",
                        picNames[picIdx],
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            pictureEffect();
                        }));
        if (!live) {
            visualRows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_AUDIO_TRACK,
                            "音轨选择",
                            "",
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                tracks(1);
                            }));
        }
        addMoreGroupCard(body, visualRows);

        if (!live) {
            List<View> assistRows = new ArrayList<>();
            assistRows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_DANMAKU,
                            "手动匹配本集弹幕",
                            "",
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                openManualDanmuMatch();
                            }));
            if (AiBetaGate.isUnlocked(a)) {
                assistRows.add(
                        buildMobileMoreToolRow(
                                MobileIcons.IC_SPARKLE,
                                "AI 剧情与台词助手",
                                "防剧透 · 问答",
                                () -> {
                                    if (dlgRef[0] != null) dlgRef[0].dismiss();
                                    long curPos =
                                            a.player != null && a.prepared
                                                    ? Math.max(0L, a.player.getCurrentPosition())
                                                    : 0L;
                                    AiCinemaCopilot.showPlayerCopilotSheet(
                                            a, video, a.activeEpisode, curPos, activeSubtitleFile);
                                }));
            }
            addMoreGroupCard(body, assistRows);
        }

        dlgRef[0] = openMobilePlayerSheet("画面与音轨", body, this::showMobileMoreSheet);
    }

    /** Level 2 — Corner HUD switches (one-click master off incl. battery), follow-controls hide (#243), position & slim bar. */
    private void showMobileHudDisplaySubSheet() {
        final boolean live = "live".equals(site.key);
        final Dialog[] dlgRef = new Dialog[1];
        LinearLayout body = a.vertical();
        body.setTag("mobile-more-sub-hud");

        final int[] hudMaskHolder = {a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD, 7)};
        boolean masterHudOn = (hudMaskHolder[0] & MobilePlayerOverlay.REAL_CORNER_HUD_MASK) != 0;
        boolean clockOn = (hudMaskHolder[0] & Prefs.HUD_CLOCK) != 0;
        boolean batteryOn = (hudMaskHolder[0] & Prefs.HUD_BATTERY) != 0;
        boolean netSpeedOn = (hudMaskHolder[0] & Prefs.HUD_NET_SPEED) != 0;
        boolean resolutionOn = (hudMaskHolder[0] & Prefs.HUD_RESOLUTION) != 0;
        boolean followControlsOn =
                a.mobilePrefs().getBoolean(Prefs.PLAYER_CORNER_HUD_FOLLOW_CONTROLS, false);
        boolean slimBarOn =
                com.pilipala.marcomovie.hud.PlayerHudPrefs.isUnifiedSlimProgressEnabled(
                        a, a.mobilePrefs());

        final UiWidgets.IosSwitchView[] masterSwRef = new UiWidgets.IosSwitchView[1];
        final UiWidgets.IosSwitchView[] subSwRefs = new UiWidgets.IosSwitchView[4];
        final int[] subBits = {
            Prefs.HUD_CLOCK, Prefs.HUD_BATTERY, Prefs.HUD_NET_SPEED, Prefs.HUD_RESOLUTION
        };
        final Runnable applyCornerMaskAndSync =
                () -> {
                    int m = hudMaskHolder[0] & MobilePlayerOverlay.REAL_CORNER_HUD_MASK;
                    android.content.SharedPreferences.Editor ed =
                            a.mobilePrefs().edit().putInt(Prefs.PLAYER_CORNER_HUD, m);
                    if (m != 0) {
                        ed.putInt(Prefs.PLAYER_CORNER_HUD_SAVED_MASK, m);
                    }
                    ed.apply();
                    a.prefs
                            .edit()
                            .putBoolean(Prefs.PLAYER_ALWAYS_SHOW_CLOCK, (m & Prefs.HUD_CLOCK) != 0)
                            .apply();
                    boolean animate = !MobileMotion.isReduced(a);
                    if (masterSwRef[0] != null && masterSwRef[0].isChecked() != (m != 0)) {
                        masterSwRef[0].setChecked(m != 0, animate);
                    }
                    for (int idx = 0; idx < subBits.length; idx++) {
                        boolean bitOn = (m & subBits[idx]) != 0;
                        if (subSwRefs[idx] != null && subSwRefs[idx].isChecked() != bitOn) {
                            subSwRefs[idx].setChecked(bitOn, animate);
                        }
                    }
                    if (a.mobilePlayerOverlay != null) {
                        a.mobilePlayerOverlay.syncControlsVisibility();
                    }
                    if (a.playerChrome != null) a.playerChrome.syncClockViews();
                };

        addMoreSectionLabel(body, "小悬浮窗状态项");
        List<View> statusRows = new ArrayList<>();
        View masterHudRow =
                buildMobileMoreToggleRow(
                        MobileIcons.IC_INFO,
                        "悬浮状态信息",
                        masterHudOn,
                        on -> {
                            int prev = hudMaskHolder[0] & MobilePlayerOverlay.REAL_CORNER_HUD_MASK;
                            if (!on && prev != 0) {
                                a.mobilePrefs()
                                        .edit()
                                        .putInt(Prefs.PLAYER_CORNER_HUD_SAVED_MASK, prev)
                                        .apply();
                            }
                            int saved =
                                    a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_SAVED_MASK, 7);
                            hudMaskHolder[0] =
                                    MobilePlayerOverlay.toggleCornerHudMasterMask(prev, saved, on);
                            applyCornerMaskAndSync.run();
                        });
        masterSwRef[0] = MobileSectionGroup.findSwitch(masterHudRow);
        statusRows.add(masterHudRow);

        View clockRow =
                buildMobileMoreToggleRow(
                        MobileIcons.IC_TIMER,
                        "显示系统时间",
                        clockOn,
                        on -> {
                            hudMaskHolder[0] =
                                    on
                                            ? (hudMaskHolder[0] | Prefs.HUD_CLOCK)
                                            : (hudMaskHolder[0] & ~Prefs.HUD_CLOCK);
                            applyCornerMaskAndSync.run();
                        });
        subSwRefs[0] = MobileSectionGroup.findSwitch(clockRow);
        statusRows.add(clockRow);

        View batteryRow =
                buildMobileMoreToggleRow(
                        MobileIcons.IC_BATTERY,
                        "显示电池电量",
                        batteryOn,
                        on -> {
                            hudMaskHolder[0] =
                                    on
                                            ? (hudMaskHolder[0] | Prefs.HUD_BATTERY)
                                            : (hudMaskHolder[0] & ~Prefs.HUD_BATTERY);
                            applyCornerMaskAndSync.run();
                        });
        subSwRefs[1] = MobileSectionGroup.findSwitch(batteryRow);
        statusRows.add(batteryRow);

        View netRow =
                buildMobileMoreToggleRow(
                        MobileIcons.IC_SPEED,
                        "显示实时网速",
                        netSpeedOn,
                        on -> {
                            hudMaskHolder[0] =
                                    on
                                            ? (hudMaskHolder[0] | Prefs.HUD_NET_SPEED)
                                            : (hudMaskHolder[0] & ~Prefs.HUD_NET_SPEED);
                            applyCornerMaskAndSync.run();
                        });
        subSwRefs[2] = MobileSectionGroup.findSwitch(netRow);
        statusRows.add(netRow);

        View resRow =
                buildMobileMoreToggleRow(
                        MobileIcons.IC_ASPECT,
                        "显示视频分辨率",
                        resolutionOn,
                        on -> {
                            hudMaskHolder[0] =
                                    on
                                            ? (hudMaskHolder[0] | Prefs.HUD_RESOLUTION)
                                            : (hudMaskHolder[0] & ~Prefs.HUD_RESOLUTION);
                            applyCornerMaskAndSync.run();
                        });
        subSwRefs[3] = MobileSectionGroup.findSwitch(resRow);
        statusRows.add(resRow);

        statusRows.add(
                buildMobileMoreToggleRow(
                        MobileIcons.IC_EXIT_FULLSCREEN,
                        "随播放栏同步隐藏",
                        followControlsOn,
                        on -> {
                            a.mobilePrefs()
                                    .edit()
                                    .putBoolean(Prefs.PLAYER_CORNER_HUD_FOLLOW_CONTROLS, on)
                                    .apply();
                            if (a.mobilePlayerOverlay != null) {
                                a.mobilePlayerOverlay.syncControlsVisibility();
                            }
                        }));
        addMoreGroupCard(body, statusRows);

        addMoreSectionLabel(body, "位置与进度显示");
        List<View> layoutRows = new ArrayList<>();
        String posDesc =
                MobilePlayerOverlay.describeCornerPosition(
                        a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_ANCHOR, 0),
                        a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_X, 0),
                        a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_Y, 0));
        layoutRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_ASPECT,
                        "状态信息位置",
                        posDesc,
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showMobileCornerHudPositionSheet(this::showMobileHudDisplaySubSheet);
                        }));
        if (!live) {
            layoutRows.add(
                    buildMobileMoreToggleRow(
                            MobileIcons.IC_SLIDERS,
                            "底部进度细线",
                            slimBarOn,
                            on -> {
                                com.pilipala.marcomovie.hud.PlayerHudPrefs
                                        .setUnifiedSlimProgressEnabled(a, a.mobilePrefs(), on);
                                if (a.mobilePlayerOverlay != null) {
                                    a.mobilePlayerOverlay.syncControlsVisibility();
                                }
                                if (a.playerChrome != null) a.playerChrome.update();
                            }));
        }
        layoutRows.add(
                buildMobileMoreToggleRow(
                        MobileIcons.IC_ASPECT,
                        "折叠屏半折分屏",
                        a.mobilePrefs().getBoolean(Prefs.FOLDABLE_TABLETOP_SPLIT_HUD, true),
                        on -> {
                            a.mobilePrefs()
                                    .edit()
                                    .putBoolean(Prefs.FOLDABLE_TABLETOP_SPLIT_HUD, on)
                                    .apply();
                            if (a.foldableTabletop != null) {
                                a.foldableTabletop.onPreferenceChanged();
                            }
                        }));
        addMoreGroupCard(body, layoutRows);

        dlgRef[0] = openMobilePlayerSheet("悬浮状态与进度", body, this::showMobileMoreSheet);
    }

    /** Level 2 — Intro/outro skip, sleep timer, loop mode & replay. */
    private void showMobileTimingAndLoopSubSheet() {
        final boolean live = "live".equals(site.key);
        final Dialog[] dlgRef = new Dialog[1];
        LinearLayout body = a.vertical();
        body.setTag("mobile-more-sub-timing");

        String[] repeatNames = {"关闭", "单集循环", "列表循环"};
        int repeatIdx =
                Math.max(0, Math.min(repeatNames.length - 1, a.prefs.getInt(Prefs.REPEAT_MODE, 0)));
        String sleepSummary =
                SESSION_SLEEP_TIMER.summaryLabel(android.os.SystemClock.uptimeMillis());
        int introSec = live ? 0 : getVideoIntro(a, site, video);
        int outroSec = live ? 0 : getVideoOutro(a, site, video);

        List<View> rows = new ArrayList<>();
        if (!live) {
            rows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_SKIP,
                            "跳过片头",
                            skipLabel(introSec),
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                skip(true);
                            }));
            rows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_SKIP,
                            "跳过片尾",
                            skipLabel(outroSec),
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                skip(false);
                            }));
        }
        rows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_TIMER,
                        "睡眠定时",
                        sleepSummary,
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            sleepTimerMenu();
                        }));
        if (!live) {
            rows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_REPEAT,
                            "循环播放",
                            repeatNames[repeatIdx],
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                repeat();
                            }));
            rows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_REPLAY,
                            "重播本集",
                            "",
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                pendingResumeMs = 0;
                                if (a.playingBookmark != null) a.playingBookmark.position = 0;
                                if (a.player != null && a.prepared) {
                                    recordUserSeek(0);
                                    a.player.seekTo(0);
                                    a.player.start();
                                    a.playing = true;
                                } else {
                                    a.resumeAt = -1;
                                    reload(false);
                                }
                            }));
        }
        addMoreGroupCard(body, rows);

        dlgRef[0] = openMobilePlayerSheet("定时与片头片尾", body, this::showMobileMoreSheet);
    }

    /** Level 2 — Portrait short-drama mode, TV casting & external player handoff. */
    private void showMobileCastAndModeSubSheet() {
        final boolean live = "live".equals(site.key);
        final Dialog[] dlgRef = new Dialog[1];
        LinearLayout body = a.vertical();
        body.setTag("mobile-more-sub-cast");

        List<View> rows = new ArrayList<>();
        if (!live) {
            boolean inShortDrama = PlaybackController.isShortDramaMode(a) || a.isPortrait();
            rows.add(
                    buildMobileMoreToolRow(
                            inShortDrama ? MobileIcons.IC_FULLSCREEN : MobileIcons.IC_SHORT_DRAMA,
                            inShortDrama ? "横屏影院模式" : "短剧竖屏模式",
                            inShortDrama ? "当前竖屏" : "单手竖屏",
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                a.togglePlayerOrientation();
                            }));
        }
        if (!a.privateMode && !a.isCast()) {
            rows.add(
                    buildMobileMoreToolRow(
                            MobileIcons.IC_CAST,
                            "投屏到电视",
                            "搜索局域网",
                            () -> {
                                if (dlgRef[0] != null) dlgRef[0].dismiss();
                                chooseCastDevice();
                            }));
        }
        rows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_EXTERNAL,
                        "外部播放器打开",
                        "",
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            openInExternalPlayer();
                        }));
        addMoreGroupCard(body, rows);

        dlgRef[0] = openMobilePlayerSheet("投屏与播放模式", body, this::showMobileMoreSheet);
    }

    void showQualityAndVideoTrackSheet() {
        final boolean isLiveMode = "live".equals(site.key);
        final org.json.JSONArray qualities =
                resolved != null && resolved.media != null
                        ? resolved.media.optJSONArray("qualities")
                        : null;
        final int qCount = qualities != null && qualities.length() > 1 ? qualities.length() : 0;
        final int currentQualityIdx =
                resolved != null && resolved.media != null
                        ? resolved.media.optInt("_qualityIdx", 0)
                        : 0;
        final List<VideoTrackOption> videoTracks =
                (a.player != null && a.prepared)
                        ? a.player.listVideoTracks()
                        : Collections.emptyList();
        final VideoTrackOption.SelectionState vtState =
                (a.player != null && a.prepared)
                        ? a.player.videoTrackSelectionState()
                        : new VideoTrackOption.SelectionState(true, -1, -1, "");
        final String activeRes = vtState.decodedResolution;

        if (qCount == 0 && videoTracks.size() < 2) {
            message(
                    activeRes.isEmpty()
                            ? "当前流未提供可切换的画质或视频轨道。"
                            : ("当前流仅包含单视频轨（当前解码 " + activeRes + "）。"));
            return;
        }

        List<String> items = new ArrayList<>();
        final int qStart = items.size();
        for (int q = 0; q < qCount; q++) {
            org.json.JSONObject qObj = qualities.optJSONObject(q);
            String qName = qObj != null ? qObj.optString("name", "画质 " + (q + 1)) : "画质 " + (q + 1);
            items.add("片源画质 · " + qName + (q == currentQualityIdx ? "（当前）" : ""));
        }
        final int vTrackStart = items.size();
        if (videoTracks.size() > 1) {
            items.add(vtState.formatAutoOptionLabel(videoTracks));
            for (int t = 0; t < videoTracks.size(); t++) {
                VideoTrackOption opt = videoTracks.get(t);
                items.add(vtState.formatTrackOptionLabel(opt));
            }
        }
        int selected =
                videoTracks.size() > 1
                        ? (vTrackStart + vtState.menuSelectedOffset())
                        : (qCount > 0 ? qStart + currentQualityIdx : -1);
        String title =
                videoTracks.size() > 1
                        ? ("画质与视频轨 · " + vtState.policySummary(videoTracks))
                        : (activeRes.isEmpty() ? "画质与视频轨" : ("画质与视频轨 · 当前解码 " + activeRes));
        choose(
                title,
                items.toArray(new String[0]),
                selected,
                idx -> {
                    int qChoice = idx - qStart;
                    if (qChoice >= 0 && qChoice < qCount && qualities != null) {
                        org.json.JSONObject qObj = qualities.optJSONObject(qChoice);
                        if (qObj != null) {
                            String nextUrl = qObj.optString("url", "");
                            String qName = qObj.optString("name", "画质 " + (qChoice + 1));
                            if (!nextUrl.isEmpty()) {
                                int curPos =
                                        a.prepared && a.player != null
                                                ? a.player.getCurrentPosition()
                                                : 0;
                                boolean playingNow =
                                        a.prepared && a.player != null && a.player.isPlaying();
                                VideoTrackOption.SwitchState sw =
                                        VideoTrackOption.SwitchState.capture(
                                                isLiveMode, a.prepared, curPos, playingNow);
                                try {
                                    resolved.media.put("_qualityIdx", qChoice);
                                } catch (Exception ignored) {
                                }
                                PlaybackController.applyCandidateHeaders(site, resolved, qObj);
                                a.resumeAt = sw.resumePositionMs;
                                SeekCommitGuard.forHost(a).pendingStartPaused = sw.startPaused;
                                lastVideoTrackSelectionRecord =
                                        "已选画质: "
                                                + qName
                                                + " | 保留位置: "
                                                + PlaybackController.formatTime(sw.resumePositionMs)
                                                + (sw.startPaused ? "（暂停）" : "");
                                markSleepTimerInPlaceSwitch();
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
                    int vtChoice = idx - vTrackStart;
                    if (videoTracks.size() > 1
                            && vtChoice >= 0
                            && vtChoice <= videoTracks.size()
                            && a.player != null
                            && a.prepared) {
                        final VideoTrackOption chosen =
                                vtChoice == 0 ? null : videoTracks.get(vtChoice - 1);
                        a.player.selectTrack(2, vtChoice == 0 ? -1 : vtChoice - 1);
                        lastVideoTrackSelectionRecord =
                                VideoTrackOption.formatSelectionRecord(
                                        chosen,
                                        a.player.getVideoWidth(),
                                        a.player.getVideoHeight());
                        a.toast(
                                chosen == null
                                        ? "已切换为自动优选视频轨"
                                        : ("已请求视频轨：" + chosen.formatLabel()));
                        if (a.playerChrome != null) a.playerChrome.update();
                        a.ui.postDelayed(
                                () -> {
                                    if (a.player != null && a.prepared) {
                                        lastVideoTrackSelectionRecord =
                                                VideoTrackOption.formatSelectionRecord(
                                                        chosen,
                                                        a.player.getVideoWidth(),
                                                        a.player.getVideoHeight());
                                        if (a.playerChrome != null) a.playerChrome.update();
                                    }
                                },
                                700L);
                    }
                });
    }

    /** Layer 4 — Hierarchical multi-level Frosted Side/Bottom Panel housing cinema tools. */
    void showMobileMoreSheet() {
        final boolean live = "live".equals(site.key);
        final Dialog[] dlgRef = new Dialog[1];
        LinearLayout body = a.vertical();
        body.setTag("mobile-more-sheet");

        String[] aspectNames = {"适应", "铺满", "16:9", "4:3", "裁切"};
        int aspectIdx =
                Math.max(0, Math.min(aspectNames.length - 1, a.prefs.getInt(Prefs.ASPECT, 0)));
        String[] picNames = {"原始", "明亮", "影院", "柔和"};
        int picIdx =
                Math.max(0, Math.min(picNames.length - 1, a.prefs.getInt(Prefs.PICTURE_EFFECT, 0)));
        String sleepSummary =
                SESSION_SLEEP_TIMER.summaryLabel(android.os.SystemClock.uptimeMillis());
        int introSec = live ? 0 : getVideoIntro(a, site, video);
        int outroSec = live ? 0 : getVideoOutro(a, site, video);
        String timingSummary;
        if (live) {
            timingSummary = sleepSummary;
        } else if (introSec > 0 || outroSec > 0) {
            timingSummary = "头 " + skipLabel(introSec) + " · 尾 " + skipLabel(outroSec);
        } else if (!"关闭".equals(sleepSummary) && !sleepSummary.isEmpty()) {
            timingSummary = sleepSummary;
        } else {
            timingSummary = "未设置";
        }
        String qualitySummary =
                (a.player != null && a.prepared) ? a.player.activeDecodedResolution() : "";
        String wmSummary =
                MobilePlayerOverlay.describeWatermarkSummary(
                        a.mobilePrefs()
                                .getInt(
                                        Prefs.PLAYER_ARTISTIC_WATERMARK_MODE,
                                        MobilePlayerOverlay.WATERMARK_MODE_ALWAYS),
                        a.mobilePrefs()
                                .getInt(
                                        Prefs.PLAYER_ARTISTIC_WATERMARK_POS,
                                        MobilePlayerOverlay.WATERMARK_POS_TOP_LEFT),
                        a.mobilePrefs()
                                .getInt(
                                        Prefs.PLAYER_ARTISTIC_WATERMARK_SCALE,
                                        MobilePlayerOverlay.WATERMARK_SCALE_DEFAULT));
        int hudMask = a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD, 7);
        String hudSummary = summarizeCornerHudShort(hudMask);

        // Level 1 · Group 1: 画面与音频
        addMoreSectionLabel(body, "画面与音频");
        List<View> avRows = new ArrayList<>();
        avRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_SLIDERS,
                        "画质 / 视频轨",
                        qualitySummary.isEmpty() ? "切换" : qualitySummary,
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showQualityAndVideoTrackSheet();
                        }));
        avRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_PALETTE,
                        live ? "画面比例与色彩" : "画面、音轨与弹幕",
                        aspectNames[aspectIdx] + " · " + picNames[picIdx],
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showMobileAvDisplaySubSheet();
                        }));
        addMoreGroupCard(body, avRows);

        // Level 1 · Group 2: 显示与浮窗 (Transparent Artistic Watermark + Floating HUD + Buttons)
        addMoreSectionLabel(body, "显示与浮窗");
        List<View> displayRows = new ArrayList<>();
        displayRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_SPARKLE,
                        "透明艺术字",
                        wmSummary,
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showMobileArtisticWatermarkSheet();
                        }));
        displayRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_BATTERY,
                        "悬浮状态与进度",
                        hudSummary,
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showMobileHudDisplaySubSheet();
                        }));
        displayRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_SORT,
                        "自定义 HUD 按钮",
                        MobilePlayerHudButtons.summary(
                                a.mobilePrefs().getString(Prefs.MOBILE_HUD_BUTTONS, ""),
                                a.mobilePrefs()
                                        .getString(
                                                Prefs.PLAYER_BUTTON_ORDER,
                                                Prefs.DEFAULT_PLAYER_BUTTON_ORDER),
                                a.mobilePrefs()
                                        .getInt(
                                                Prefs.MOBILE_HUD_TOGGLES,
                                                MobilePlayerHudButtons.TOGGLE_ALL)),
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showMobileToolbarOrderSheet();
                        }));
        addMoreGroupCard(body, displayRows);

        // Level 1 · Group 3: 播放与扩展
        addMoreSectionLabel(body, "播放与扩展");
        List<View> utilRows = new ArrayList<>();
        utilRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_TIMER,
                        live ? "睡眠定时" : "定时与片头片尾",
                        timingSummary,
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            if (live) sleepTimerMenu();
                            else showMobileTimingAndLoopSubSheet();
                        }));
        utilRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_CAST,
                        "投屏与播放模式",
                        live ? "投屏 · 外播" : "竖屏 · 投屏 · 外播",
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            showMobileCastAndModeSubSheet();
                        }));
        utilRows.add(
                buildMobileMoreToolRow(
                        MobileIcons.IC_INFO,
                        "播放信息",
                        a.player != null ? a.player.activeEngineShortLabel() : "",
                        () -> {
                            if (dlgRef[0] != null) dlgRef[0].dismiss();
                            String extraTrack =
                                    lastVideoTrackSelectionRecord.isEmpty()
                                            ? ""
                                            : ("\n" + lastVideoTrackSelectionRecord);
                            message(
                                    a.player == null
                                            ? "播放器尚未准备好。"
                                            : a.player.playbackInfo()
                                                    + "\n"
                                                    + surface.outputName()
                                                    + extraTrack);
                        }));
        addMoreGroupCard(body, utilRows);

        dlgRef[0] = openMobilePlayerSheet(live ? "直播更多工具" : "更多工具", body);
    }

    void showBubble(
            String title,
            String[] labels,
            int selected,
            PlayerBubble.IntAction action,
            String message) {
        if (!a.isTvDevice()) {
            showMobileChoiceSheet(title, labels, selected, action, message);
            return;
        }
        if (activeDialog != null) {
            activeDialog.dismiss();
            activeDialog = null;
        }
        if (skipCountdownPill != null) {
            skipCountdownPill.dismissSilently();
        }
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.onDialogOpened();
        }
        if (menuAnchor == null || !UiCompat.isAttached(menuAnchor))
            menuAnchor = buttons.get("more");
        dialogOpen = true;
        hideButtonTooltip(true);
        if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
        final Dialog[] holder = new Dialog[1];
        holder[0] =
                PlayerBubble.show(
                        a,
                        menuAnchor,
                        title,
                        labels,
                        selected,
                        action,
                        () -> {
                            if (activeDialog == holder[0]) {
                                activeDialog = null;
                                dialogOpen = false;
                                a.scheduleHide();
                                if (a.ui != null) {
                                    a.ui.post(
                                            () -> {
                                                if (a.playbackControls == this && !dialogOpen) {
                                                    refreshTooltipForCurrentFocus();
                                                }
                                            });
                                }
                            }
                        },
                        message);
        activeDialog = holder[0];
    }

    static final int EPISODE_GROUP_SIZE = 50;

    void chooseEpisodes() {
        int l = lineIndex();
        if (l < 0) {
            message("此内容没有可切换的剧集。");
            return;
        }
        Cms.Line line = video.lines.get(l);
        int total = line.episodes.size();
        int current = episodeIndex();
        if (total <= EPISODE_GROUP_SIZE) {
            String[] labels = new String[total];
            for (int i = 0; i < total; i++) labels[i] = line.episodes.get(i).name;
            choose(
                    line.name + " · 选集",
                    labels,
                    current,
                    i -> {
                        markSleepTimerInPlaceSwitch();
                        a.changeEpisode(site, video, line, line.episodes.get(i), 0);
                    });
            return;
        }
        int page = EpisodeSelection.pageFor(Math.max(0, current), total, false);
        chooseEpisodePage(line, page);
    }

    void chooseEpisodePage(Cms.Line line, int page) {
        int total = line.episodes.size();
        int groups = Math.max(1, (total + EPISODE_GROUP_SIZE - 1) / EPISODE_GROUP_SIZE);
        int safePage = Math.max(0, Math.min(page, groups - 1));
        int start = safePage * EPISODE_GROUP_SIZE;
        int end = Math.min(total, start + EPISODE_GROUP_SIZE);
        int count = end - start;
        String[] labels = new String[count + 1];
        labels[0] = "切换选集分组（当前 " + (start + 1) + "-" + end + " / 共 " + total + " 集）";
        int current = episodeIndex();
        int selected = 0;
        for (int i = 0; i < count; i++) {
            int epIndex = start + i;
            labels[i + 1] = line.episodes.get(epIndex).name;
            if (epIndex == current) selected = i + 1;
        }
        choose(
                line.name + " · 选集 (" + (start + 1) + "-" + end + ")",
                labels,
                selected,
                i -> {
                    if (i == 0) {
                        chooseEpisodeGroupList(line, safePage);
                    } else {
                        int target = start + (i - 1);
                        if (target >= 0 && target < total) {
                            markSleepTimerInPlaceSwitch();
                            a.changeEpisode(site, video, line, line.episodes.get(target), 0);
                        }
                    }
                });
    }

    void chooseEpisodeGroupList(Cms.Line line, int currentGroup) {
        int total = line.episodes.size();
        int groups = Math.max(1, (total + EPISODE_GROUP_SIZE - 1) / EPISODE_GROUP_SIZE);
        String[] groupLabels = new String[groups];
        for (int g = 0; g < groups; g++) {
            int gStart = g * EPISODE_GROUP_SIZE + 1;
            int gEnd = Math.min(total, (g + 1) * EPISODE_GROUP_SIZE);
            groupLabels[g] = "第 " + gStart + " - " + gEnd + " 集";
        }
        choose(line.name + " · 选择分组", groupLabels, currentGroup, g -> chooseEpisodePage(line, g));
    }

    void chooseLine() {
        org.json.JSONArray qualities =
                resolved != null && resolved.media != null
                        ? resolved.media.optJSONArray("qualities")
                        : null;
        int qCount = qualities != null && qualities.length() > 1 ? qualities.length() : 0;
        final List<VideoTrackOption> videoTracks =
                (a.player != null && a.prepared)
                        ? a.player.listVideoTracks()
                        : Collections.emptyList();
        final VideoTrackOption.SelectionState vtState =
                (a.player != null && a.prepared)
                        ? a.player.videoTrackSelectionState()
                        : new VideoTrackOption.SelectionState(true, -1, -1, "");
        int vTrackMenuCount = videoTracks.size() > 1 ? videoTracks.size() + 1 : 0;
        boolean isLiveMode = "live".equals(site.key);
        boolean canCrossSearch =
                video != null
                        && video.title != null
                        && !video.title.trim().isEmpty()
                        && !isLiveMode;
        boolean canManageLines = !isLiveMode && video != null && !video.lines.isEmpty();
        boolean canEpg = isLiveMode && a.liveSession != null && a.liveSession.index >= 0;
        if (video.lines.isEmpty()
                && qCount == 0
                && vTrackMenuCount == 0
                && !canCrossSearch
                && !canEpg) {
            message("此内容只有当前地址。");
            return;
        }
        List<String> items = new ArrayList<>();
        final int epgIndex = canEpg ? items.size() : -1;
        if (canEpg) {
            items.add("节目单与回看 (EPG)");
        }
        final int vTrackStart = items.size();
        if (vTrackMenuCount > 0) {
            items.add(vtState.formatAutoOptionLabel(videoTracks));
            for (int t = 0; t < videoTracks.size(); t++) {
                VideoTrackOption opt = videoTracks.get(t);
                items.add(vtState.formatTrackOptionLabel(opt));
            }
        }
        final int qStart = items.size();
        int currentQualityIdx =
                resolved != null && resolved.media != null
                        ? resolved.media.optInt("_qualityIdx", 0)
                        : 0;
        String qPrefix = isLiveMode ? "直播源 · " : "画质 · ";
        for (int q = 0; q < qCount; q++) {
            org.json.JSONObject qObj = qualities.optJSONObject(q);
            String qName = qObj != null ? qObj.optString("name", "线路 " + (q + 1)) : "线路 " + (q + 1);
            items.add(qPrefix + qName + (q == currentQualityIdx ? "（当前）" : ""));
        }
        final int lineStart = items.size();
        for (int i = 0; i < video.lines.size(); i++) {
            items.add((qCount > 0 ? "线路 · " : "") + video.lines.get(i).name);
        }
        final int manageLinesIndex = canManageLines ? items.size() : -1;
        if (canManageLines) {
            items.add("管理本片播放线路（重命名 / 排序 / 删除）");
        }
        final int crossSearchIndex = canCrossSearch ? items.size() : -1;
        if (canCrossSearch) {
            items.add("搜索同名其他片源 · " + video.title);
        }
        int curLine = lineIndex();
        int selected =
                qCount > 0
                        ? (qStart + currentQualityIdx)
                        : (vTrackMenuCount > 0
                                ? (vTrackStart + vtState.menuSelectedOffset())
                                : (canEpg ? 0 : (curLine >= 0 ? lineStart + curLine : -1)));
        final int finalVTrackMenuCount = vTrackMenuCount;
        final int finalQCount = qCount;
        final org.json.JSONArray finalQualities = qualities;
        choose(
                qCount > 0 || vTrackMenuCount > 0 || canEpg ? "选择画质、线路或节目单" : "换源 · 选择线路或片源",
                items.toArray(new String[0]),
                selected,
                i -> {
                    if (epgIndex >= 0 && i == epgIndex) {
                        LiveController.showEpgAndCatchupDialog(a);
                        return;
                    }
                    if (manageLinesIndex >= 0 && i == manageLinesIndex) {
                        Cms.Line targetLine =
                                curLine >= 0 && curLine < video.lines.size()
                                        ? video.lines.get(curLine)
                                        : video.lines.get(0);
                        PlaybackLineRules.showManageLineSheet(
                                a, site, video, targetLine, () -> chooseLine());
                        return;
                    }
                    if (crossSearchIndex >= 0 && i == crossSearchIndex) {
                        clearSleepTimerOnLeave();
                        a.leavePlayback();
                        a.crossSearch(Cms.searchTitle(video));
                        return;
                    }
                    if (finalVTrackMenuCount > 0
                            && i >= vTrackStart
                            && i < vTrackStart + finalVTrackMenuCount) {
                        int vtChoice = i - vTrackStart;
                        if (a.player != null && a.prepared) {
                            final VideoTrackOption chosen =
                                    vtChoice == 0 ? null : videoTracks.get(vtChoice - 1);
                            a.player.selectTrack(2, vtChoice == 0 ? -1 : vtChoice - 1);
                            lastVideoTrackSelectionRecord =
                                    VideoTrackOption.formatSelectionRecord(
                                            chosen,
                                            a.player.getVideoWidth(),
                                            a.player.getVideoHeight());
                            a.toast(
                                    chosen == null
                                            ? "已切换为自动优选画质"
                                            : ("已请求视频轨：" + chosen.formatLabel()));
                            if (a.playerChrome != null) a.playerChrome.update();
                            a.ui.postDelayed(
                                    () -> {
                                        if (a.player != null && a.prepared) {
                                            lastVideoTrackSelectionRecord =
                                                    VideoTrackOption.formatSelectionRecord(
                                                            chosen,
                                                            a.player.getVideoWidth(),
                                                            a.player.getVideoHeight());
                                            if (a.playerChrome != null) a.playerChrome.update();
                                        }
                                    },
                                    700L);
                        }
                        return;
                    }
                    int qChoice = i - qStart;
                    if (qChoice >= 0 && qChoice < finalQCount && finalQualities != null) {
                        org.json.JSONObject qObj = finalQualities.optJSONObject(qChoice);
                        if (qObj != null) {
                            String nextUrl = qObj.optString("url", "");
                            String qName = qObj.optString("name", "画质 " + (qChoice + 1));
                            if (!nextUrl.isEmpty()) {
                                int curPos =
                                        a.prepared && a.player != null
                                                ? a.player.getCurrentPosition()
                                                : 0;
                                boolean playingNow =
                                        a.prepared && a.player != null && a.player.isPlaying();
                                VideoTrackOption.SwitchState sw =
                                        VideoTrackOption.SwitchState.capture(
                                                isLiveMode, a.prepared, curPos, playingNow);
                                try {
                                    resolved.media.put("_qualityIdx", qChoice);
                                } catch (Exception ignored) {
                                }
                                PlaybackController.applyCandidateHeaders(site, resolved, qObj);
                                a.resumeAt = sw.resumePositionMs;
                                SeekCommitGuard.forHost(a).pendingStartPaused = sw.startPaused;
                                lastVideoTrackSelectionRecord =
                                        "已选画质: "
                                                + qName
                                                + " | 保留位置: "
                                                + PlaybackController.formatTime(sw.resumePositionMs)
                                                + (sw.startPaused ? "（暂停）" : "");
                                markSleepTimerInPlaceSwitch();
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
                    if (lineIdx >= 0 && lineIdx < video.lines.size()) {
                        Cms.Line line = video.lines.get(lineIdx);
                        if (!line.episodes.isEmpty()) {
                            int n = Math.min(Math.max(0, episodeIndex()), line.episodes.size() - 1);
                            markSleepTimerInPlaceSwitch();
                            a.changeEpisode(site, video, line, line.episodes.get(n), 0);
                        }
                    }
                });
    }

    boolean hasAdjacentEpisode(int direction) {
        return peekAdjacentEpisode(direction) != null;
    }

    String peekAdjacentEpisodeName(int direction) {
        Cms.Episode next = peekAdjacentEpisode(direction);
        return next != null && next.name != null ? next.name.trim() : "";
    }

    private Cms.Episode peekAdjacentEpisode(int direction) {
        int i = episodeIndex(), l = lineIndex();
        if (l < 0 || i < 0 || video == null || video.lines == null || l >= video.lines.size()) {
            return null;
        }
        Cms.Line line = video.lines.get(l);
        if (line == null || line.episodes == null || line.episodes.isEmpty()) return null;
        int next = i + direction;
        if (a.prefs != null && a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 2) {
            next = (next + line.episodes.size()) % line.episodes.size();
        }
        if (next < 0 || next >= line.episodes.size()) return null;
        return line.episodes.get(next);
    }

    boolean isSkipCountdownActive() {
        return skipCountdownPill != null && skipCountdownPill.isActive();
    }

    boolean step(int direction) {
        int i = episodeIndex(), l = lineIndex();
        if (l < 0 || i < 0) return false;
        Cms.Line line = video.lines.get(l);
        int next = i + direction;
        if (a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 2)
            next = (next + line.episodes.size()) % line.episodes.size();
        if (next < 0 || next >= line.episodes.size()) return false;
        transitioning = true;
        resetEpisodeTransientState();
        markSleepTimerInPlaceSwitch();
        if (a.touchPlayerGesture != null) a.touchPlayerGesture.onEpisodeSwitch();
        a.changeEpisode(site, video, line, line.episodes.get(next), 0);
        return true;
    }

    void replaceSurface(VideoOutput nextSurface) {
        if (nextSurface == null) return;
        this.surface = nextSurface;
        if (videoWidth > 0 && videoHeight > 0) {
            resize(videoWidth, videoHeight);
        }
    }

    void reload(boolean preserve) {
        int position =
                preserve && a.prepared && a.player != null ? a.player.getCurrentPosition() : 0;
        if (position <= 0 && preserve && a.playingBookmark != null) {
            position = Math.max(0, a.playingBookmark.position);
        }
        markSleepTimerInPlaceSwitch();
        if (resolved != null && resolved.media != null) {
            PlaybackController.clearAllManualSwitchFlags(resolved.media);
        }
        if (a.activeEpisode != null && a.activeEpisode.media != null) {
            PlaybackController.clearAllManualSwitchFlags(a.activeEpisode.media);
        }
        if (PlaybackController.swapFullscreenPlayerInPlace(
                a, site, video, resolved, position, true)) {
            return;
        }
        if (a.activeLine != null && a.activeEpisode != null)
            a.changeEpisode(site, video, a.activeLine, a.activeEpisode, position);
        else {
            a.resumeAt = position;
            a.playerPage(site, video, resolved);
        }
    }

    void speed() {
        if (a.player == null) return;
        float[] speeds = {.5f, .75f, 1f, 1.25f, 1.5f, 1.75f, 2f};
        String[] labels = {"0.5×", "0.75×", "1.0×", "1.25×", "1.5×", "1.75×", "2.0×"};
        int current = 2;
        for (int i = 0; i < speeds.length; i++) if (speeds[i] == a.player.getSpeed()) current = i;
        choose(
                "播放速度",
                labels,
                current,
                i -> {
                    if (a.player != null) a.player.setSpeed(speeds[i]);
                    onDanmuPlaySpeedChanged(speeds[i]);
                    a.prefs.edit().putFloat(Prefs.PLAY_SPEED, speeds[i]).apply();
                    if (a.touchPlayerGesture != null) {
                        a.touchPlayerGesture.onManualSpeedChanged();
                    }
                    updateLabels();
                });
    }

    void aspect() {
        String[] labels = {"适应画面", "铺满屏幕", "16:9", "4:3", "裁切填充"};
        choose(
                "画面比例",
                labels,
                a.prefs.getInt(Prefs.ASPECT, 0),
                i -> {
                    a.prefs.edit().putInt(Prefs.ASPECT, i).apply();
                    resize(videoWidth, videoHeight);
                    updateLabels();
                });
    }

    void engine() {
        int cur = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
        final int[] vals = {0, 3, 2, 1};
        int selected = cur == 3 ? 1 : (cur == 2 ? 2 : (cur == 1 ? 3 : 0));
        choose(
                "选择播放器内核",
                new String[] {
                    "Exo 播放器 (Media3 · 默认)",
                    "MPV 高画质内核 (libmpv · HDR / Anime4K / ASS)",
                    "IJK 兼容模式 (Media3 + FFmpeg)",
                    "系统播放器 (Android Native)"
                },
                selected,
                i -> {
                    if (i >= 0 && i < vals.length) {
                        a.prefs.edit().putInt(Prefs.PLAYER_ENGINE, vals[i]).apply();
                        updateLabels();
                        reload(true);
                    }
                });
    }

    void output() {
        choose(
                "画面输出",
                new String[] {"保真输出 · HDR 与流畅度优先", "兼容输出 · 支持应用内调色"},
                a.prefs.getInt(Prefs.VIDEO_OUTPUT, 0),
                i -> {
                    a.prefs.edit().putInt(Prefs.VIDEO_OUTPUT, i).apply();
                    reload(true);
                });
    }

    void decoder() {
        choose(
                "选择解码方式",
                new String[] {"自动选择（默认）", "设备硬件解码", "软件解码优先（高分辨率可能较慢）"},
                a.prefs.getInt(Prefs.DECODER_MODE, 0),
                i -> {
                    a.prefs.edit().putInt(Prefs.DECODER_MODE, i).apply();
                    updateLabels();
                    reload(true);
                });
    }

    void decoderMenu() {
        int decMode = a.prefs.getInt(Prefs.DECODER_MODE, 0);
        int engMode = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
        int outMode = a.prefs.getInt(Prefs.VIDEO_OUTPUT, 0);
        boolean anime4k = a.prefs.getBoolean(Prefs.ANIME4K_ENABLED, false);
        String engLabel =
                engMode == 3 ? "MPV" : (engMode == 2 ? "IJK" : (engMode == 1 ? "系统" : "Media3"));
        String activeLabel = a.player != null ? a.player.activeEngineShortLabel() : engLabel;
        String menuTitle =
                activeLabel.equals(engLabel)
                        ? ("播放器与解码 (" + engLabel + ")")
                        : ("播放器与解码 (全局: " + engLabel + " · 本次: " + activeLabel + ")");
        String[] items = {
            (engMode == 0 ? "✓ " : "") + "播放器内核 · Exo (Media3)",
            (engMode == 3 ? "✓ " : "") + "播放器内核 · MPV 高画质 (HDR / Anime4K / ASS)",
            (engMode == 2 ? "✓ " : "") + "播放器内核 · IJK 兼容模式 (Media3 + FFmpeg)",
            (engMode == 1 ? "✓ " : "") + "播放器内核 · 系统播放器",
            (decMode == 0 ? "✓ " : "") + "解码方式 · 自动解码（默认）",
            (decMode == 1 ? "✓ " : "") + "解码方式 · 设备硬件解码 (HW)",
            (decMode == 2 ? "✓ " : "") + "解码方式 · 软件解码优先 (SW)",
            "画面输出 · " + (outMode == 0 ? "保真输出 (HDR)" : "兼容输出 (调色)"),
            "Anime4K 实时超分 (MPV) · " + (anime4k ? "已开启" : "已关闭")
        };
        int curIdx = engMode == 3 ? 1 : (engMode == 2 ? 2 : (engMode == 1 ? 3 : 0));
        choose(
                menuTitle,
                items,
                curIdx,
                i -> {
                    if (i >= 0 && i <= 3) {
                        int nextEng = i == 1 ? 3 : (i == 2 ? 2 : (i == 3 ? 1 : 0));
                        a.prefs.edit().putInt(Prefs.PLAYER_ENGINE, nextEng).apply();
                        updateLabels();
                        reload(true);
                    } else if (i >= 4 && i <= 6) {
                        a.prefs.edit().putInt(Prefs.DECODER_MODE, i - 4).apply();
                        updateLabels();
                        reload(true);
                    } else if (i == 7) {
                        output();
                    } else if (i == 8) {
                        a.prefs.edit().putBoolean(Prefs.ANIME4K_ENABLED, !anime4k).apply();
                        message(!anime4k ? "已开启 Anime4K 实时超分（MPV 内核生效）" : "已关闭 Anime4K 实时超分");
                        if (engMode == 3) reload(true);
                    }
                });
    }

    private DanmuProvider.MatchQuery buildDanmuMatchQuery() {
        String rawTitle = video != null && video.title != null ? video.title.trim() : "";
        SeasonParser.SeasonMeta sm = SeasonParser.parseSeasonMeta(rawTitle);
        String cleanBase = EpisodeNameCleaner.cleanSearchTitle(sm.baseTitle);
        String title = cleanBase.isEmpty() ? rawTitle : cleanBase;
        Cms.Episode ep = a.activeEpisode != null ? a.activeEpisode : resolved;
        String epTitle = ep != null && ep.name != null ? ep.name.trim() : "";
        int totalEps =
                a.activeLine != null && a.activeLine.episodes != null
                        ? a.activeLine.episodes.size()
                        : 0;
        int rawIdx = episodeIndex();
        boolean desc = a.prefs != null && a.prefs.getBoolean(Prefs.EPISODES_DESCENDING, false);
        int fallbackEp =
                totalEps <= 1
                        ? 0
                        : (desc && rawIdx >= 0
                                ? Math.max(1, totalEps - rawIdx)
                                : Math.max(1, rawIdx + 1));
        EpisodeNameCleaner.CleanedEpisode cleaned =
                EpisodeNameCleaner.clean(epTitle, title, fallbackEp);
        int epNum = cleaned.episodeNumber;
        if (totalEps <= 1 && epNum == 0) {
            // Movie / single-episode item: keep 0 so we don't synthesize "E01"
            epNum = 0;
        }
        long durSec =
                (a.player != null && a.prepared && a.player.getDuration() > 0)
                        ? (a.player.getDuration() / 1000L)
                        : 0L;
        return new DanmuProvider.MatchQuery(title, epTitle, sm.seasonNumber, epNum, durSec);
    }

    void openManualDanmuMatch() {
        DanmuProvider.MatchQuery q = buildDanmuMatchQuery();
        DanmuSourceManager.showManualMatchSheet(
                a,
                q.title,
                q.seasonNumber,
                q.episodeIndex,
                q.durationSec,
                this::bindManualDanmuCandidate);
    }

    private void bindManualDanmuCandidate(final DanmuProvider.Candidate cand) {
        if (cand == null
                || cand.boundEpisodeId == null
                || cand.boundEpisodeId.isEmpty()
                || danmaku == null
                || danmaku.closed) {
            return;
        }
        closeSegmentedDanmuSession();
        DanmuSettingsPanel.DanmuConfig cur = DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
        DanmuSettingsPanel.DanmuConfig.Builder b = cur.toBuilder();
        b.enabled = true;
        DanmuSettingsPanel.DanmuConfig enabledCfg = b.build();
        DanmuSettingsPanel.saveConfig(a, enabledCfg);
        DandanplayProvider provider = enabledCfg.createProvider();
        DanmuSegmentCache cache = new DanmuSegmentCache(provider);
        danmuSegmentCache = cache;
        danmakuLoaded = false;
        activeDanmuCandidate = cand;
        danmaku.applyConfig(enabledCfg);
        danmaku.attachSegmentCache(cache);
        danmaku.enabled(true);
        cache.bindSession(cand.boundEpisodeId);
        if (a.player != null && a.prepared) {
            danmaku.setPlaySpeed(a.player.getSpeed());
            cache.onPlaybackTick(a.player.getCurrentPosition(), a.player.isPlaying());
        }
        syncMobileDanmakuCapsule();
        String badge =
                DanmuSourceManager.formatCandidateSourceBadge(
                        cand.sourceOrigin, DanmuSourceManager.loadUnifiedSources(a));
        String label =
                (cand.animeTitle.isEmpty() ? "" : cand.animeTitle)
                        + (cand.episodeTitle.isEmpty() ? "" : " · " + cand.episodeTitle);
        a.toast("已加载弹幕：" + label + "（" + badge + "）");
    }

    static String danmuServerSignature(DanmuSettingsPanel.DanmuConfig cfg) {
        if (cfg == null) return "";
        return cfg.serverUrls + "|" + cfg.appId + "|" + cfg.appSecret;
    }

    static boolean shouldApplyAsyncMatchResult(
            DanmuSettingsPanel.DanmuConfig requestCfg, DanmuSettingsPanel.DanmuConfig latestCfg) {
        if (requestCfg == null || latestCfg == null || !latestCfg.enabled) {
            return false;
        }
        return danmuServerSignature(requestCfg).equals(danmuServerSignature(latestCfg));
    }

    static boolean shouldStartSegmentedSessionOnConfigUpdate(
            boolean enabled,
            String serverUrls,
            boolean hasActiveSegmentedSession,
            boolean hasLegacyLoadedDanmaku,
            String previousServerSignature,
            String nextServerSignature) {
        if (!enabled || serverUrls == null || serverUrls.trim().isEmpty()) {
            return false;
        }
        String prev = previousServerSignature == null ? "" : previousServerSignature;
        String next = nextServerSignature == null ? "" : nextServerSignature;
        boolean serverChanged = !prev.equals(next);
        if (hasLegacyLoadedDanmaku) {
            return serverChanged;
        }
        return !hasActiveSegmentedSession || serverChanged;
    }

    private void startSegmentedDanmuSession(
            final DanmuSettingsPanel.DanmuConfig cfg, final boolean showFeedback) {
        closeSegmentedDanmuSession();
        if (cfg == null || !cfg.enabled) {
            danmaku.enabled(false);
            return;
        }
        danmaku.applyConfig(cfg);
        final DandanplayProvider provider = cfg.createProvider();
        if (provider.getConfiguredOrigins().isEmpty()) {
            if (showFeedback) {
                a.toast("未配置自定义弹幕服务源，请在弹幕设置中填写服务地址或导入本地文件");
            }
            return;
        }
        final int serial = ++danmuSessionSerial;
        final DanmuProvider.CancellationToken token = new DanmuProvider.CancellationToken();
        danmuMatchToken = token;
        String sig = danmuServerSignature(cfg);
        activeDanmuServerSignature = sig;
        lastObservedDanmuServerSignature = sig;
        final DanmuProvider.MatchQuery query = buildDanmuMatchQuery();
        a.worker.execute(
                () -> {
                    try {
                        List<DanmuProvider.Candidate> candidates =
                                provider.matchOrSearch(query, token);
                        final DanmuProvider.Candidate best =
                                (candidates != null && !candidates.isEmpty())
                                        ? candidates.get(0)
                                        : null;
                        a.ui.post(
                                () -> {
                                    if (token.isCancelled()
                                            || serial != danmuSessionSerial
                                            || a.playbackControls != PlaybackControls.this
                                            || danmaku.closed) {
                                        return;
                                    }
                                    danmuMatchToken = null;
                                    DanmuSettingsPanel.DanmuConfig latestCfg =
                                            DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
                                    if (!shouldApplyAsyncMatchResult(cfg, latestCfg)) {
                                        return;
                                    }
                                    if (best == null
                                            || best.boundEpisodeId == null
                                            || best.boundEpisodeId.isEmpty()) {
                                        if (showFeedback) {
                                            a.toast("未匹配到弹幕剧集，可调整自定义服务源或导入本地文件");
                                        }
                                        return;
                                    }
                                    DanmuSegmentCache cache = new DanmuSegmentCache(provider);
                                    danmuSegmentCache = cache;
                                    danmakuLoaded = false;
                                    activeDanmuCandidate = best;
                                    danmaku.applyConfig(latestCfg);
                                    danmaku.attachSegmentCache(cache);
                                    danmaku.enabled(true);
                                    cache.bindSession(best.boundEpisodeId);
                                    if (a.player != null && a.prepared) {
                                        danmaku.setPlaySpeed(a.player.getSpeed());
                                        cache.onPlaybackTick(
                                                a.player.getCurrentPosition(),
                                                a.player.isPlaying());
                                    }
                                    syncMobileDanmakuCapsule();
                                    if (showFeedback) {
                                        String label =
                                                best.animeTitle
                                                        + (best.episodeTitle.isEmpty()
                                                                ? ""
                                                                : " · " + best.episodeTitle);
                                        a.toast("已匹配分片弹幕：" + label);
                                    }
                                });
                    } catch (DanmuProvider.CancelledException ignored) {
                    } catch (Exception error) {
                        AppLog.w("PlaybackControls", "Segmented danmu match failed", error);
                        if (showFeedback) {
                            a.ui.post(
                                    () -> {
                                        if (!token.isCancelled()
                                                && serial == danmuSessionSerial
                                                && a.playbackControls == PlaybackControls.this) {
                                            a.toast("弹幕服务连接失败，请检查自定义服务地址");
                                        }
                                    });
                        }
                    }
                });
    }

    private void onDanmuConfigUpdated(DanmuSettingsPanel.DanmuConfig config) {
        if (config == null || danmaku.closed) return;
        danmaku.applyConfig(config);
        syncMobileDanmakuCapsule();
        String prevSig = lastObservedDanmuServerSignature;
        String nextSig = danmuServerSignature(config);
        lastObservedDanmuServerSignature = nextSig;
        if (!config.enabled) {
            closeSegmentedDanmuSession();
            return;
        }
        if (a.isLive() || a.isCast()) return;
        if (config.serverUrls.isEmpty()) {
            if (danmuSegmentCache != null) {
                closeSegmentedDanmuSession();
            }
            return;
        }
        if (shouldStartSegmentedSessionOnConfigUpdate(
                config.enabled,
                config.serverUrls,
                danmuSegmentCache != null || danmuMatchToken != null,
                danmakuLoaded,
                prevSig,
                nextSig)) {
            startSegmentedDanmuSession(config, false);
        }
    }

    void openDanmuSettingsPanel() {
        if (activeDialog != null) {
            activeDialog.dismiss();
            activeDialog = null;
        }
        if (skipCountdownPill != null) {
            skipCountdownPill.dismissSilently();
        }
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.onDialogOpened();
        }
        lastObservedDanmuServerSignature =
                danmuServerSignature(DanmuSettingsPanel.loadConfig(a, a.isTvDevice()));
        dialogOpen = true;
        hideButtonTooltip(true);
        if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
        final Dialog[] holder = new Dialog[1];
        Dialog dlg = DanmuSettingsPanel.showDialog(a, a.isTvDevice(), this::onDanmuConfigUpdated);
        holder[0] = dlg;
        dlg.setOnDismissListener(
                d -> {
                    if (activeDialog == holder[0]) {
                        activeDialog = null;
                        dialogOpen = false;
                        if (!a.isFinishing()
                                && (android.os.Build.VERSION.SDK_INT < 17 || !a.isDestroyed())) {
                            a.scheduleHide();
                            if (a.isTvDevice() && a.controlsVisible) {
                                if (modernTv
                                        && lastFocusedModernButton != null
                                        && lastFocusedModernButton.getVisibility()
                                                == View.VISIBLE) {
                                    lastFocusedModernButton.requestFocus();
                                } else if (timeline != null) {
                                    timeline.requestFocus();
                                }
                            }
                            if (a.ui != null) {
                                a.ui.post(
                                        () -> {
                                            if (a.playbackControls == this && !dialogOpen) {
                                                refreshTooltipForCurrentFocus();
                                            }
                                        });
                            }
                        }
                    }
                });
        activeDialog = dlg;
    }

    void applyMobileDanmakuStyle() {
        if (a.isTvDevice() || danmaku == null) return;
        android.content.SharedPreferences mainPrefs =
                a.getSharedPreferences(
                        DanmuSettingsPanel.PREFS_FILE, android.content.Context.MODE_PRIVATE);
        if (mainPrefs.contains(DanmuSettingsPanel.KEY_OPACITY)
                || mainPrefs.contains(DanmuSettingsPanel.KEY_DISPLAY_AREA)
                || mainPrefs.contains(DanmuSettingsPanel.KEY_FONT_SIZE)) {
            DanmuSettingsPanel.DanmuConfig cfg = DanmuSettingsPanel.loadConfig(a, false);
            danmaku.opacity = cfg.opacity;
            danmaku.area = cfg.displayArea;
            danmaku.textSize = cfg.fontSizeSp;
            danmaku.speedMultiplier = cfg.speedMultiplier;
            danmaku.invalidate();
            return;
        }
        int areaIdx = a.mobilePrefs().getInt(Prefs.DANMAKU_AREA, 1);
        float[] areas = {0.25f, 0.50f, 0.75f, 0.95f};
        int opPct = Math.max(0, Math.min(100, a.mobilePrefs().getInt(Prefs.DANMAKU_OPACITY, 85)));
        int spd = a.mobilePrefs().getInt(Prefs.DANMAKU_SPEED, 1);
        danmaku.setMobileStyle(areas[Math.max(0, Math.min(3, areaIdx))], opPct, spd);
    }

    void showOnlineSubtitles(final boolean aiBilingual) {
        String assrt = a.secretsPrefs().getString(Prefs.SECRET_ASSRT_TOKEN, "").trim();
        String osKey = a.secretsPrefs().getString(Prefs.SECRET_OPENSUBTITLES_KEY, "").trim();
        if (assrt.isEmpty() && osKey.isEmpty()) {
            message("请先在手机「设置 → 字幕与弹幕」中填入射手网(伪) Token 或 OpenSubtitles API Key。");
            return;
        }
        if (aiBilingual && !AiAssistantService.isConfigured(a)) {
            message("请先在手机「设置 → 刮削、账号与 AI 服务」中启用并配置 AI 大模型，再使用实时双语翻译。");
            return;
        }
        a.toast("正在检索在线字幕：" + video.title);
        OnlineSubtitleDanmakuService.searchOnlineSubtitlesAsync(
                a,
                video.title,
                list -> {
                    if (list == null || list.isEmpty()) {
                        message("未检索到匹配的在线字幕，可尝试导入本地 .srt / .ass 字幕。");
                        return;
                    }
                    String[] labels = new String[list.size()];
                    for (int i = 0; i < list.size(); i++) {
                        OnlineSubtitleDanmakuService.SubtitleCandidate c = list.get(i);
                        labels[i] =
                                "["
                                        + c.provider.toUpperCase(Locale.ROOT)
                                        + " · "
                                        + c.language
                                        + "] "
                                        + c.title;
                    }
                    choose(
                            aiBilingual ? "选择字幕并生成 AI 双语译文" : "在线字幕搜索结果",
                            labels,
                            -1,
                            idx ->
                                    OnlineSubtitleDanmakuService.downloadAndAttachSubtitleAsync(
                                            a, list.get(idx), aiBilingual));
                });
    }

    void openInExternalPlayer() {
        PlaybackController.launchExternalPlayer(a, video, resolved);
    }

    void danmaku() {
        applyMobileDanmakuStyle();
        DanmuSettingsPanel.DanmuConfig dmCur = DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
        choose(
                "弹幕",
                new String[] {
                    "弹幕设置（" + DanmuSettingsPanel.formatCompactStatus(dmCur) + "）",
                    "手动匹配本集弹幕（改片名 / 选季集 / 来源服务）",
                    "搜索并添加新弹幕源（探测端口与子路径）",
                    "开启 / 重新加载来源弹幕",
                    "关闭弹幕",
                    "导入本地弹幕 XML / JSON"
                },
                -1,
                i -> {
                    if (i == 0) {
                        openDanmuSettingsPanel();
                        return;
                    }
                    if (i == 1) {
                        openManualDanmuMatch();
                        return;
                    }
                    if (i == 2) {
                        DanmuSourceManager.showDiscoverAndAddServiceSheet(
                                a, () -> openManualDanmuMatch());
                        return;
                    }
                    if (i == 4) {
                        closeSegmentedDanmuSession();
                        danmaku.enabled(false);
                        DanmuSettingsPanel.DanmuConfig cur =
                                DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
                        DanmuSettingsPanel.DanmuConfig.Builder b = cur.toBuilder();
                        b.enabled = false;
                        DanmuSettingsPanel.saveConfig(a, b.build());
                        syncMobileDanmakuCapsule();
                        return;
                    }
                    if (i == 5) {
                        a.pickDanmaku();
                        return;
                    }
                    List<String> dmCandidates = collectResolvedDanmakuUrls();
                    if (dmCandidates.isEmpty()) {
                        String recentDm = CspEngine.consumeRecentPluginDanmaku(120000L);
                        if (!recentDm.isEmpty()) {
                            String rewritten = LocalProxy.rewrite(recentDm);
                            try {
                                resolved.media.put("danmaku", rewritten);
                            } catch (Exception ignored) {
                            }
                            if (rewritten != null && !rewritten.isEmpty()) {
                                dmCandidates = Collections.singletonList(rewritten);
                            }
                        }
                    }
                    if (!dmCandidates.isEmpty()) {
                        closeSegmentedDanmuSession();
                        loadDanmakuCandidateChain(dmCandidates, 0, true);
                        return;
                    }
                    DanmuSettingsPanel.DanmuConfig cur =
                            DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
                    DanmuSettingsPanel.DanmuConfig.Builder b = cur.toBuilder();
                    b.enabled = true;
                    DanmuSettingsPanel.DanmuConfig enabledCfg = b.build();
                    DanmuSettingsPanel.saveConfig(a, enabledCfg);
                    if (!enabledCfg.serverUrls.isEmpty()) {
                        startSegmentedDanmuSession(enabledCfg, true);
                    } else {
                        DanmuSourceManager.showDiscoverAndAddServiceSheet(
                                a, () -> openManualDanmuMatch());
                        a.toast("请先搜索添加弹幕服务源，或导入本地 XML / JSON");
                    }
                });
    }

    void soundEffect() {
        choose(
                "音效",
                new String[] {"原声", "影院", "人声清晰", "柔和低音"},
                a.prefs.getInt(Prefs.AUDIO_EFFECT, 0),
                i -> {
                    try {
                        if (a.player == null) throw new IllegalStateException();
                        effects.audio(a.player.getAudioSessionId(), i);
                        int boost = a.prefs.getInt(Prefs.LOUDNESS_BOOST, 0);
                        if (a.player instanceof MpvPlayer) {
                            ((MpvPlayer) a.player).applyLoudnessBoost(boost);
                        } else {
                            effects.applyLoudness(a.player.getAudioSessionId(), boost);
                        }
                        a.prefs.edit().putInt(Prefs.AUDIO_EFFECT, i).apply();
                    } catch (Exception error) {
                        message("这台设备当前音轨未提供可用音效接口。");
                    }
                });
    }

    void pictureEffect() {
        choose(
                "画面色彩",
                new String[] {"原始画面", "明亮", "影院", "柔和"},
                a.prefs.getInt(Prefs.PICTURE_EFFECT, 0),
                i -> {
                    if (i > 0 && !surface.supportsPicture()) {
                        message("当前使用保真输出，保留原始色彩。需要应用内调色时，可在“播放器与解码”选择兼容输出；HDR 内容建议保持保真输出。");
                        return;
                    }
                    PlaybackEffects.picture(surface, i);
                    a.prefs.edit().putInt(Prefs.PICTURE_EFFECT, i).apply();
                });
    }

    void close() {
        AiSubtitleTranslator.cancelActiveTranslation();
        clearLiveAiSubtitles();
        if (a.player != null) {
            a.player.cancelPendingSubtitleMount();
        }
        cancelPendingSkipTap();
        hideButtonTooltip(true);
        if (buttonTooltip != null && buttonTooltip.getParent() instanceof ViewGroup) {
            ((ViewGroup) buttonTooltip.getParent()).removeView(buttonTooltip);
        }
        buttonTooltip = null;
        buttonTooltipBg = null;
        if (markerObservedPlayer != null) markerObservedPlayer.setOnSeekPositionListener(null);
        markerObservedPlayer = null;
        resetMarkers(); // Drop unidentified-media session markers with their owning player
        // controls.
        surface.setFrameAdvancing(false);
        if (activeDialog != null) {
            activeDialog.dismiss();
            activeDialog = null;
        }
        if (skipCountdownPill != null) skipCountdownPill.dismissSilently();
        hideSleepWarning();
        boolean preserveSleep =
                preserveSleepTimerForInPlaceSwitch
                        && !a.isFinishing()
                        && (android.os.Build.VERSION.SDK_INT < 17 || !a.isDestroyed());
        SESSION_SLEEP_TIMER.onPlayerSessionClosed(preserveSleep);
        if (preserveSleep && a.ui != null) {
            // If an in-place switch was aborted or left playback before constructing a replacement
            // PlaybackControls, clear the sleep timer on the very next UI frame.
            a.ui.post(
                    () -> {
                        if (a.playbackControls == null || a.current == null || !a.current.player) {
                            clearSleepTimerOnLeave();
                        }
                    });
        } else {
            preserveSleepTimerForInPlaceSwitch = false;
        }
        effects.close();
        closeSegmentedDanmuSession();
        hideFirstPlayGestureHint();
        danmaku.close();
    }

    static final int[] SUBTITLE_SIZES = {28, 35, 45, 55, 65};
    static final String[] SUBTITLE_SIZE_LABELS = {"极小", "小", "标准", "大", "超大"};
    static final int[] SUBTITLE_BOTTOMS = {8, 24, 48, 76, 110, 148};
    static final String[] SUBTITLE_BOTTOM_LABELS = {"贴底", "标准", "略高", "中下", "偏高", "较高"};

    void applySubtitleStyle() {
        int size = Prefs.clampSubtitleSize(a.prefs.getInt(Prefs.SUBTITLE_SIZE, 45));
        int bottomDp = Prefs.clampSubtitleBottom(a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24));
        int stylePreset = Prefs.clampSubtitleStyle(a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
        int weight = Prefs.clampSubtitleWeight(a.prefs.getInt(Prefs.SUBTITLE_WEIGHT, 50));
        int offsetX = Prefs.clampSubtitleOffsetX(a.prefs.getInt(Prefs.SUBTITLE_OFFSET_X, 0));
        subtitle.applyStylePreset(stylePreset, weight);
        subtitle.setSubtitleSizeValue(size);
        subtitle.setSubtitleBottomDp(bottomDp);
        subtitle.setHorizontalOffsetPercent(offsetX);
        if (danmaku != null) {
            danmaku.setSubtitleBottomClearanceDp(bottomDp + 28f);
        }
        visible(a.controlsVisible);
    }

    String subtitleSizeLabel() {
        int size = Prefs.clampSubtitleSize(a.prefs.getInt(Prefs.SUBTITLE_SIZE, 45));
        for (int i = 0; i < SUBTITLE_SIZES.length; i++) {
            if (SUBTITLE_SIZES[i] == size) return SUBTITLE_SIZE_LABELS[i];
        }
        return size + "";
    }

    String subtitleBottomLabel() {
        int bottomDp = Prefs.clampSubtitleBottom(a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24));
        for (int i = 0; i < SUBTITLE_BOTTOMS.length; i++) {
            if (SUBTITLE_BOTTOMS[i] == bottomDp) return SUBTITLE_BOTTOM_LABELS[i];
        }
        return bottomDp + "dp";
    }

    String subtitleStyleLabel() {
        int style = Prefs.clampSubtitleStyle(a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
        return SubtitleOverlayView.STYLE_LABELS[style];
    }

    void subtitleSizeDialog() {
        showSubtitleAdjuster(a, subtitle, this::applySubtitleStyle);
    }

    void subtitleBottomDialog() {
        showSubtitleAdjuster(a, subtitle, this::applySubtitleStyle);
    }

    static void showSubtitleStyleDrawer(
            MainActivity a, int selectedIndex, PlayerBubble.IntAction onSelect) {
        if (!a.isTvDevice()) {
            MobileShell.showDrawerPicker(
                    a,
                    "选择字幕颜色与样式",
                    "选择后实时套用至全屏字幕预览与后续播放",
                    SubtitleOverlayView.STYLE_LABELS,
                    selectedIndex,
                    onSelect);
            return;
        }
        final Dialog drawer = new Dialog(a);
        drawer.requestWindowFeature(Window.FEATURE_NO_TITLE);
        if (drawer.getWindow() != null) {
            drawer.getWindow().getDecorView().setTag("app-dialog");
            drawer.getWindow()
                    .setBackgroundDrawable(
                            new android.graphics.drawable.ColorDrawable(Color.TRANSPARENT));
            drawer.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            drawer.getWindow()
                    .setLayout(
                            WindowManager.LayoutParams.MATCH_PARENT,
                            WindowManager.LayoutParams.MATCH_PARENT);
        }
        FrameLayout root = new FrameLayout(a);
        root.setBackgroundColor(0x55000000);
        root.setOnClickListener(v -> drawer.dismiss());

        LinearLayout sheet = a.vertical();
        sheet.setPadding(a.dp(22), a.dp(24), a.dp(22), a.dp(24));
        android.graphics.drawable.GradientDrawable bg = a.bg(0xf2151d1a, 24);
        bg.setStroke(a.dp(1), 0x38ffffff);
        sheet.setBackground(bg);
        sheet.setClickable(true);

        TextView head = a.text("字幕颜色与样式（抽屉菜单）", 18, MainActivity.WHITE);
        head.setTypeface(null, android.graphics.Typeface.BOLD);
        sheet.addView(head);
        a.gap(sheet, 4);
        sheet.addView(a.text("上下移动实时预览，按确认键完成选择", 12, MainActivity.MUTED));
        a.gap(sheet, 14);

        ScrollView scroll = new ScrollView(a);
        scroll.setVerticalScrollBarEnabled(false);
        LinearLayout list = a.vertical();
        Button initialFocus = null;
        for (int i = 0; i < SubtitleOverlayView.STYLE_LABELS.length; i++) {
            final int idx = i;
            String label =
                    (i == selectedIndex ? "✓  " : "    ") + SubtitleOverlayView.STYLE_LABELS[i];
            Button item =
                    a.button(
                            label,
                            "sub-style-" + i,
                            () -> {
                                onSelect.accept(idx);
                                drawer.dismiss();
                            });
            item.setGravity(Gravity.LEFT | Gravity.CENTER_VERTICAL);
            item.setTextSize(14);
            item.setMinHeight(a.dp(44));
            item.setMinimumHeight(a.dp(44));
            item.setTextColor(SubtitleOverlayView.STYLE_COLORS[i]);
            item.setOnFocusChangeListener(
                    (v, focused) -> {
                        FocusMotion.style(
                                a,
                                item,
                                focused,
                                0xff202a26,
                                MainActivity.WHITE,
                                14,
                                SubtitleOverlayView.STYLE_COLORS[idx],
                                MainActivity.DARK,
                                false,
                                1.02f);
                        if (focused) {
                            onSelect.accept(idx);
                        }
                    });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, a.dp(44));
            lp.bottomMargin = a.dp(8);
            list.addView(item, lp);
            if (i == selectedIndex) initialFocus = item;
        }
        scroll.addView(list, new ScrollView.LayoutParams(-1, -2));
        sheet.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1f));

        FrameLayout.LayoutParams sheetLp =
                new FrameLayout.LayoutParams(
                        a.dp(360),
                        WindowManager.LayoutParams.MATCH_PARENT,
                        Gravity.RIGHT | Gravity.CENTER_VERTICAL);
        sheetLp.setMargins(0, a.dp(20), a.dp(20), a.dp(20));
        root.addView(sheet, sheetLp);
        drawer.setContentView(root, new ViewGroup.LayoutParams(a.windowWidth(), a.windowHeight()));
        drawer.show();
        if (drawer.getWindow() != null) {
            drawer.getWindow()
                    .setLayout(
                            WindowManager.LayoutParams.MATCH_PARENT,
                            WindowManager.LayoutParams.MATCH_PARENT);
        }
        if (initialFocus != null) initialFocus.requestFocus();
    }

    static int computeSubtitleAdjusterCardWidthPx(
            int windowWidthPx, int safeHorizontalInsetPx, int marginPx, int maxCardWidthPx) {
        int avail =
                Math.max(
                        220,
                        windowWidthPx
                                - Math.max(0, safeHorizontalInsetPx)
                                - Math.max(0, marginPx) * 2);
        return Math.min(Math.max(220, maxCardWidthPx), avail);
    }

    static void showSubtitleAdjuster(
            MainActivity a, SubtitleOverlayView liveSub, Runnable onChanged) {
        final Dialog dlg = new Dialog(a);
        dlg.requestWindowFeature(Window.FEATURE_NO_TITLE);
        if (dlg.getWindow() != null) {
            dlg.getWindow()
                    .getDecorView()
                    .setTag(a.isTvDevice() ? "app-dialog" : MobileBottomSheet.DRAWER_TAG);
            dlg.getWindow()
                    .setBackgroundDrawable(
                            new android.graphics.drawable.ColorDrawable(Color.TRANSPARENT));
            dlg.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            if (!a.isTvDevice()) {
                dlg.getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            }
            dlg.getWindow()
                    .setLayout(
                            WindowManager.LayoutParams.MATCH_PARENT,
                            WindowManager.LayoutParams.MATCH_PARENT);
        }
        if (liveSub != null) {
            liveSub.setVisibility(View.INVISIBLE);
            if (a.controlsVisible) a.showControls(false);
        }

        FrameLayout fullRoot = new FrameLayout(a);
        if (liveSub == null) {
            fullRoot.setBackgroundColor(0xee080e0c);
        } else {
            fullRoot.setBackgroundColor(0x28000000);
        }

        final SubtitleOverlayView previewCanvas = new SubtitleOverlayView(a);
        previewCanvas.setPreviewActive(true);
        previewCanvas.setShowAxisGuides(true);
        fullRoot.addView(previewCanvas, new FrameLayout.LayoutParams(-1, -1));

        final SeekBar[] sizeBarRef = new SeekBar[1];
        final SeekBar[] weightBarRef = new SeekBar[1];
        final TextView[] sizeValRef = new TextView[1];
        final TextView[] weightValRef = new TextView[1];
        final TextView[] posValRef = new TextView[1];
        final TextView[] styleBtnTextRef = new TextView[1];
        final Runnable[] syncStyleChipsRef = new Runnable[1];
        final View[] initialTvFocusRef = new View[1];
        final boolean[] internalSync = {false};
        final int savedScrollY = a.scroll != null ? a.scroll.getScrollY() : 0;
        final String savedFocusTag =
                a.getCurrentFocus() != null && a.getCurrentFocus().getTag() instanceof String
                        ? (String) a.getCurrentFocus().getTag()
                        : (a.current != null ? a.current.focus : null);
        final int savedDescendantFocus =
                a.scroll != null
                        ? a.scroll.getDescendantFocusability()
                        : ViewGroup.FOCUS_AFTER_DESCENDANTS;
        if (a.scroll != null && liveSub == null) {
            a.scroll.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        }

        final Runnable syncState =
                () -> {
                    int sz = Prefs.clampSubtitleSize(a.prefs.getInt(Prefs.SUBTITLE_SIZE, 45));
                    int bt = Prefs.clampSubtitleBottom(a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24));
                    int st = Prefs.clampSubtitleStyle(a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
                    int wt = Prefs.clampSubtitleWeight(a.prefs.getInt(Prefs.SUBTITLE_WEIGHT, 50));
                    int ox = Prefs.clampSubtitleOffsetX(a.prefs.getInt(Prefs.SUBTITLE_OFFSET_X, 0));

                    previewCanvas.applyStylePreset(st, wt);
                    previewCanvas.setSubtitleSizeValue(sz);
                    previewCanvas.setSubtitleBottomDp(bt);
                    previewCanvas.setHorizontalOffsetPercent(ox);

                    internalSync[0] = true;
                    if (sizeBarRef[0] != null) sizeBarRef[0].setProgress(sz - 25);
                    if (weightBarRef[0] != null) weightBarRef[0].setProgress(wt);
                    internalSync[0] = false;

                    if (sizeValRef[0] != null) sizeValRef[0].setText(sz + "");
                    if (weightValRef[0] != null) weightValRef[0].setText(wt + "");
                    if (posValRef[0] != null) {
                        posValRef[0].setText(
                                "高度 "
                                        + bt
                                        + "dp · "
                                        + (Math.abs(ox) <= 2
                                                ? "中轴线居中 ✓"
                                                : ("水平 " + (ox > 0 ? "+" : "") + ox)));
                    }
                    if (styleBtnTextRef[0] != null) {
                        styleBtnTextRef[0].setText(
                                "字幕颜色与样式  ·  " + SubtitleOverlayView.STYLE_LABELS[st] + "  ▸");
                        styleBtnTextRef[0].setTextColor(SubtitleOverlayView.STYLE_COLORS[st]);
                    }
                    if (syncStyleChipsRef[0] != null) {
                        syncStyleChipsRef[0].run();
                    }
                    if (liveSub != null && onChanged != null) onChanged.run();
                };

        final Runnable resetDefaults =
                () -> {
                    a.prefs
                            .edit()
                            .putInt(Prefs.SUBTITLE_SIZE, 45)
                            .putInt(Prefs.SUBTITLE_BOTTOM, 24)
                            .putInt(Prefs.SUBTITLE_WEIGHT, 50)
                            .putInt(Prefs.SUBTITLE_OFFSET_X, 0)
                            .putInt(Prefs.SUBTITLE_STYLE, 0)
                            .apply();
                    syncState.run();
                };

        if (!a.isTvDevice()) {
            // =================================================================
            // MOBILE FULL-SCREEN INTERACTIVE SUBTITLE DEBUGGER
            // - Two-finger pinch-to-zoom for font size (25..65)
            // - One-finger press & drag for 2D position with center-axis snap
            // - Center-axis guide lines (中轴线指引)
            // - Dedicated sliders & drawer picker for color/style
            // =================================================================
            final float[] pinchSize = {
                Prefs.clampSubtitleSize(a.prefs.getInt(Prefs.SUBTITLE_SIZE, 45))
            };
            final boolean[] isScaling = {false};
            final float[] downXY = new float[2];
            final int[] startPos = new int[2];

            final ScaleGestureDetector scaleDetector =
                    new ScaleGestureDetector(
                            a,
                            new ScaleGestureDetector.SimpleOnScaleGestureListener() {
                                @Override
                                public boolean onScaleBegin(ScaleGestureDetector detector) {
                                    isScaling[0] = true;
                                    pinchSize[0] =
                                            Prefs.clampSubtitleSize(
                                                    a.prefs.getInt(Prefs.SUBTITLE_SIZE, 45));
                                    return true;
                                }

                                @Override
                                public boolean onScale(ScaleGestureDetector detector) {
                                    pinchSize[0] =
                                            Math.max(
                                                    25f,
                                                    Math.min(
                                                            65f,
                                                            pinchSize[0]
                                                                    * detector.getScaleFactor()));
                                    int nextSz = Prefs.clampSubtitleSize(Math.round(pinchSize[0]));
                                    a.prefs.edit().putInt(Prefs.SUBTITLE_SIZE, nextSz).apply();
                                    syncState.run();
                                    return true;
                                }

                                @Override
                                public void onScaleEnd(ScaleGestureDetector detector) {
                                    isScaling[0] = false;
                                }
                            });

            previewCanvas.setOnTouchListener(
                    (v, event) -> {
                        scaleDetector.onTouchEvent(event);
                        int action = event.getActionMasked();
                        if (action == MotionEvent.ACTION_DOWN) {
                            downXY[0] = event.getRawX();
                            downXY[1] = event.getRawY();
                            startPos[0] =
                                    Prefs.clampSubtitleOffsetX(
                                            a.prefs.getInt(Prefs.SUBTITLE_OFFSET_X, 0));
                            startPos[1] =
                                    Prefs.clampSubtitleBottom(
                                            a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24));
                            previewCanvas.setShowAxisGuides(true);
                            return true;
                        }
                        if (action == MotionEvent.ACTION_POINTER_DOWN) {
                            isScaling[0] = true;
                            return true;
                        }
                        if (action == MotionEvent.ACTION_MOVE) {
                            if (isScaling[0] || event.getPointerCount() > 1) return true;
                            float dx = event.getRawX() - downXY[0];
                            float dy = event.getRawY() - downXY[1];
                            float maxShiftX = Math.max(a.dp(80), previewCanvas.getWidth() * 0.30f);
                            int nextOx =
                                    Prefs.clampSubtitleOffsetX(
                                            startPos[0] + Math.round((dx / maxShiftX) * 100f));
                            if (Math.abs(nextOx) <= 4) {
                                nextOx = 0; // Magnetic snap to vertical center axis (中轴线吸附)
                            }
                            int nextBt =
                                    Prefs.clampSubtitleBottom(
                                            startPos[1]
                                                    - Math.round(dy / Math.max(1f, a.dp(2.2f))));
                            if (Math.abs(nextBt - 24) <= 2) {
                                nextBt = 24;
                            }
                            a.prefs
                                    .edit()
                                    .putInt(Prefs.SUBTITLE_OFFSET_X, nextOx)
                                    .putInt(Prefs.SUBTITLE_BOTTOM, nextBt)
                                    .apply();
                            syncState.run();
                            return true;
                        }
                        return true;
                    });

            final MobileTheme.Palette p = MobileTheme.of(a);
            final int maxConsoleH = Math.max(a.dp(170), Math.round(a.windowHeight() * 0.56f));
            final int cardWidth =
                    computeSubtitleAdjusterCardWidthPx(
                            a.windowWidth(), a.dp(24), a.dp(12), a.dp(380));

            ScrollView hudScroll =
                    new ScrollView(a) {
                        @Override
                        protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
                            int capped =
                                    View.MeasureSpec.makeMeasureSpec(
                                            maxConsoleH, View.MeasureSpec.AT_MOST);
                            super.onMeasure(widthMeasureSpec, capped);
                        }
                    };
            hudScroll.setTag("mobile-subtitle-adjuster-card");
            hudScroll.setVerticalScrollBarEnabled(false);
            hudScroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
            android.graphics.drawable.GradientDrawable cardBg = a.bg(0xEA121620, 18);
            cardBg.setStroke(MobileTheme.hairlinePx(a), 0x2CFFFFFF);
            hudScroll.setBackground(cardBg);

            LinearLayout ctrlCard = a.vertical();
            ctrlCard.setPadding(a.dp(14), a.dp(11), a.dp(14), a.dp(12));

            // Compact header bar (Title + Position + Reset + Done)
            LinearLayout topBar = a.row();
            topBar.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout titleCol = a.vertical();
            TextView t1 = a.text("字幕调校", 14.5f, MainActivity.WHITE);
            t1.setTypeface(null, android.graphics.Typeface.BOLD);
            titleCol.addView(t1);
            TextView posInline = a.text("", 10.5f, 0xFF94A3B8);
            posInline.setSingleLine(true);
            posInline.setEllipsize(android.text.TextUtils.TruncateAt.END);
            posValRef[0] = posInline;
            titleCol.addView(posInline);
            topBar.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

            TextView resetBtn = a.text("重置", 11.5f, 0xFFE5E7EB);
            resetBtn.setGravity(Gravity.CENTER);
            resetBtn.setPadding(a.dp(10), a.dp(5), a.dp(10), a.dp(5));
            resetBtn.setBackground(a.bg(0x22FFFFFF, 999));
            UiWidgets.bindTouchFeedback(resetBtn);
            resetBtn.setOnClickListener(v -> resetDefaults.run());
            LinearLayout.LayoutParams resetLp = new LinearLayout.LayoutParams(-2, -2);
            resetLp.rightMargin = a.dp(6);
            topBar.addView(resetBtn, resetLp);

            TextView doneBtn = a.text("完成", 11.5f, p.accentOnFill);
            doneBtn.setTypeface(null, android.graphics.Typeface.BOLD);
            doneBtn.setGravity(Gravity.CENTER);
            doneBtn.setPadding(a.dp(13), a.dp(5), a.dp(13), a.dp(5));
            doneBtn.setBackground(a.bg(p.accent, 999));
            UiWidgets.bindTouchFeedback(doneBtn);
            doneBtn.setOnClickListener(v -> dlg.dismiss());
            topBar.addView(doneBtn, new LinearLayout.LayoutParams(-2, -2));
            ctrlCard.addView(topBar, new LinearLayout.LayoutParams(-1, -2));

            TextView hintTv = a.text("单指拖拽位置(中轴吸附) · 双指捏合字号", 10.5f, 0xFF949BA8);
            hintTv.setSingleLine(true);
            hintTv.setEllipsize(android.text.TextUtils.TruncateAt.END);
            hintTv.setPadding(0, a.dp(3), 0, a.dp(8));
            ctrlCard.addView(hintTv, new LinearLayout.LayoutParams(-1, -2));

            // Size slider row
            LinearLayout szRow = a.row();
            szRow.setGravity(Gravity.CENTER_VERTICAL);
            TextView szLbl = a.text("字号", 12f, MainActivity.WHITE);
            szRow.addView(szLbl, new LinearLayout.LayoutParams(a.dp(34), -2));
            SeekBar szBar = new SeekBar(a);
            szBar.setMax(40);
            UiCompat.tintSeekBar(szBar, p.accent, Color.WHITE);
            sizeBarRef[0] = szBar;
            szRow.addView(szBar, new LinearLayout.LayoutParams(0, -2, 1f));
            TextView szVal = a.text("45", 12f, p.accent);
            szVal.setGravity(Gravity.RIGHT);
            sizeValRef[0] = szVal;
            szRow.addView(szVal, new LinearLayout.LayoutParams(a.dp(30), -2));
            ctrlCard.addView(szRow, new LinearLayout.LayoutParams(-1, -2));

            a.gap(ctrlCard, 5);

            // Weight slider row
            LinearLayout wtRow = a.row();
            wtRow.setGravity(Gravity.CENTER_VERTICAL);
            TextView wtLbl = a.text("粗细", 12f, MainActivity.WHITE);
            wtRow.addView(wtLbl, new LinearLayout.LayoutParams(a.dp(34), -2));
            SeekBar wtBar = new SeekBar(a);
            wtBar.setMax(100);
            UiCompat.tintSeekBar(wtBar, 0xff5ac8fa, Color.WHITE);
            weightBarRef[0] = wtBar;
            wtRow.addView(wtBar, new LinearLayout.LayoutParams(0, -2, 1f));
            TextView wtVal = a.text("50", 12f, 0xff5ac8fa);
            wtVal.setGravity(Gravity.RIGHT);
            weightValRef[0] = wtVal;
            wtRow.addView(wtVal, new LinearLayout.LayoutParams(a.dp(30), -2));
            ctrlCard.addView(wtRow, new LinearLayout.LayoutParams(-1, -2));

            a.gap(ctrlCard, 8);

            // Inline horizontal style preset chips (replaces overflowing second popup sheet)
            HorizontalScrollView styleScroll = new HorizontalScrollView(a);
            styleScroll.setHorizontalScrollBarEnabled(false);
            LinearLayout styleRow = a.row();
            styleRow.setGravity(Gravity.CENTER_VERTICAL);
            final TextView[] styleChips = new TextView[SubtitleOverlayView.STYLE_LABELS.length];
            for (int i = 0; i < SubtitleOverlayView.STYLE_LABELS.length; i++) {
                final int stIdx = i;
                final TextView chip =
                        a.text(
                                SubtitleOverlayView.STYLE_LABELS[i],
                                11f,
                                SubtitleOverlayView.STYLE_COLORS[i]);
                chip.setSingleLine(true);
                chip.setPadding(a.dp(10), a.dp(5), a.dp(10), a.dp(5));
                UiWidgets.bindTouchFeedback(chip);
                chip.setOnClickListener(
                        v -> {
                            a.prefs.edit().putInt(Prefs.SUBTITLE_STYLE, stIdx).apply();
                            syncState.run();
                        });
                LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-2, -2);
                if (i + 1 < SubtitleOverlayView.STYLE_LABELS.length) clp.rightMargin = a.dp(6);
                styleChips[i] = chip;
                styleRow.addView(chip, clp);
            }
            syncStyleChipsRef[0] =
                    () -> {
                        int activeSt =
                                Prefs.clampSubtitleStyle(a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
                        for (int i = 0; i < styleChips.length; i++) {
                            boolean act = i == activeSt;
                            android.graphics.drawable.GradientDrawable cBg =
                                    a.bg(
                                            act
                                                    ? MobileTheme.withAlpha(p.accent, 0x3D)
                                                    : 0x1EFFFFFF,
                                            999);
                            if (act) {
                                cBg.setStroke(a.dp(1), p.accent);
                            }
                            styleChips[i].setBackground(cBg);
                            styleChips[i].setTypeface(
                                    null,
                                    act
                                            ? android.graphics.Typeface.BOLD
                                            : android.graphics.Typeface.NORMAL);
                        }
                    };
            styleScroll.addView(styleRow);
            ctrlCard.addView(styleScroll, new LinearLayout.LayoutParams(-1, -2));

            szBar.setOnSeekBarChangeListener(
                    new SeekBar.OnSeekBarChangeListener() {
                        @Override
                        public void onProgressChanged(SeekBar b, int p, boolean fromUser) {
                            if (!fromUser || internalSync[0]) return;
                            a.prefs.edit().putInt(Prefs.SUBTITLE_SIZE, 25 + p).apply();
                            syncState.run();
                        }

                        @Override
                        public void onStartTrackingTouch(SeekBar b) {}

                        @Override
                        public void onStopTrackingTouch(SeekBar b) {}
                    });
            wtBar.setOnSeekBarChangeListener(
                    new SeekBar.OnSeekBarChangeListener() {
                        @Override
                        public void onProgressChanged(SeekBar b, int p, boolean fromUser) {
                            if (!fromUser || internalSync[0]) return;
                            a.prefs.edit().putInt(Prefs.SUBTITLE_WEIGHT, p).apply();
                            syncState.run();
                        }

                        @Override
                        public void onStartTrackingTouch(SeekBar b) {}

                        @Override
                        public void onStopTrackingTouch(SeekBar b) {}
                    });

            hudScroll.addView(ctrlCard, new FrameLayout.LayoutParams(-1, -2));
            FrameLayout.LayoutParams ctrlLp =
                    new FrameLayout.LayoutParams(
                            cardWidth, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
            int topInset =
                    Math.max(a.dp(8), a.isPortrait() ? a.statusBarHeight() + a.dp(6) : a.dp(8));
            ctrlLp.setMargins(a.dp(12), topInset, a.dp(12), 0);
            fullRoot.addView(hudScroll, ctrlLp);
        } else {
            // =================================================================
            // TV FULL-SCREEN SUBTITLE PREVIEW & ADJUSTER
            // - D-Pad 2D position adjustment with center-axis guide lines
            // - Dedicated SeekBar slider for Subtitle Size (字幕大小)
            // - Dedicated SeekBar slider for Subtitle Weight (字体粗细)
            // - Slide-in Drawer Menu for Subtitle Color & Style (字幕颜色与样式)
            // =================================================================
            LinearLayout tvPanel = a.vertical();
            tvPanel.setPadding(a.dp(22), a.dp(16), a.dp(22), a.dp(16));
            android.graphics.drawable.GradientDrawable bg = a.bg(0xe4141c19, 22);
            bg.setStroke(a.dp(1), 0x40ffffff);
            tvPanel.setBackground(bg);

            LinearLayout headerRow = a.row();
            headerRow.setGravity(Gravity.CENTER_VERTICAL);
            TextView title = a.text("全屏字幕实时预览与调节", 17, MainActivity.WHITE);
            title.setTypeface(null, android.graphics.Typeface.BOLD);
            headerRow.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));
            TextView posStatus = a.text("", 12.5f, 0xff34d399);
            posValRef[0] = posStatus;
            headerRow.addView(posStatus);
            tvPanel.addView(headerRow, new LinearLayout.LayoutParams(-1, -2));
            a.gap(tvPanel, 10);

            // 1. D-Pad Position Control Row (Interactive 2D D-Pad Mode + Quick Step Buttons)
            final boolean[] posDpadActive = {false};
            LinearLayout posRow = a.row();
            posRow.setGravity(Gravity.CENTER_VERTICAL);
            final Button posDpadBtn = a.button("十字方向键调位置（点击进入全向微调）", "tv-sub-pos-mode", () -> {});
            posDpadBtn.setId(View.generateViewId());
            posDpadBtn.setNextFocusUpId(posDpadBtn.getId());
            posDpadBtn.setNextFocusLeftId(posDpadBtn.getId());
            posDpadBtn.setTextSize(13f);
            posDpadBtn.setMinHeight(a.dp(40));
            posDpadBtn.setMinimumHeight(a.dp(40));
            initialTvFocusRef[0] = posDpadBtn;

            final Runnable updatePosModeUi =
                    () -> {
                        boolean active = posDpadActive[0];
                        posDpadBtn.setText(
                                active ? "● 正在用 ▲▼◀▶ 调节位置（按确认键或返回键退出位置模式）" : "十字方向键调位置（点击进入全向微调）");
                        int selfId = posDpadBtn.getId();
                        posDpadBtn.setNextFocusUpId(selfId);
                        posDpadBtn.setNextFocusLeftId(selfId);
                        posDpadBtn.setNextFocusDownId(active ? selfId : View.NO_ID);
                        posDpadBtn.setNextFocusRightId(active ? selfId : View.NO_ID);
                    };

            posDpadBtn.setOnClickListener(
                    v -> {
                        posDpadActive[0] = !posDpadActive[0];
                        updatePosModeUi.run();
                        posDpadBtn.requestFocus();
                    });

            final View.OnKeyListener posModeKeyHandler =
                    (v, keyCode, event) -> {
                        if (!posDpadActive[0]) {
                            return false;
                        }
                        int action = event.getAction();
                        if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
                            if (action == KeyEvent.ACTION_DOWN) {
                                int bt =
                                        Prefs.clampSubtitleBottom(
                                                a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24) + 4);
                                a.prefs.edit().putInt(Prefs.SUBTITLE_BOTTOM, bt).apply();
                                syncState.run();
                            }
                            return true;
                        }
                        if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                            if (action == KeyEvent.ACTION_DOWN) {
                                int bt =
                                        Prefs.clampSubtitleBottom(
                                                a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24) - 4);
                                a.prefs.edit().putInt(Prefs.SUBTITLE_BOTTOM, bt).apply();
                                syncState.run();
                            }
                            return true;
                        }
                        if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) {
                            if (action == KeyEvent.ACTION_DOWN) {
                                int ox =
                                        Prefs.clampSubtitleOffsetX(
                                                a.prefs.getInt(Prefs.SUBTITLE_OFFSET_X, 0) - 4);
                                if (Math.abs(ox) <= 2) ox = 0;
                                a.prefs.edit().putInt(Prefs.SUBTITLE_OFFSET_X, ox).apply();
                                syncState.run();
                            }
                            return true;
                        }
                        if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                            if (action == KeyEvent.ACTION_DOWN) {
                                int ox =
                                        Prefs.clampSubtitleOffsetX(
                                                a.prefs.getInt(Prefs.SUBTITLE_OFFSET_X, 0) + 4);
                                if (Math.abs(ox) <= 2) ox = 0;
                                a.prefs.edit().putInt(Prefs.SUBTITLE_OFFSET_X, ox).apply();
                                syncState.run();
                            }
                            return true;
                        }
                        if (keyCode == KeyEvent.KEYCODE_BACK
                                || keyCode == KeyEvent.KEYCODE_ESCAPE
                                || keyCode == KeyEvent.KEYCODE_DPAD_CENTER
                                || keyCode == KeyEvent.KEYCODE_ENTER
                                || keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) {
                            if (action == KeyEvent.ACTION_UP) {
                                posDpadActive[0] = false;
                                updatePosModeUi.run();
                                posDpadBtn.requestFocus();
                            }
                            return true;
                        }
                        return true;
                    };

            posDpadBtn.setOnKeyListener(posModeKeyHandler);
            dlg.setOnKeyListener(
                    (d, keyCode, event) -> posModeKeyHandler.onKey(posDpadBtn, keyCode, event));
            LinearLayout.LayoutParams posBtnLp = new LinearLayout.LayoutParams(0, a.dp(40), 1f);
            posBtnLp.rightMargin = a.dp(8);
            posRow.addView(posDpadBtn, posBtnLp);

            Button upBtn =
                    a.button(
                            "▲ 上移",
                            "tv-sub-up",
                            () -> {
                                int bt =
                                        Prefs.clampSubtitleBottom(
                                                a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24) + 6);
                                a.prefs.edit().putInt(Prefs.SUBTITLE_BOTTOM, bt).apply();
                                syncState.run();
                            });
            upBtn.setId(View.generateViewId());
            upBtn.setNextFocusUpId(upBtn.getId());
            upBtn.setTextSize(12.5f);
            upBtn.setMinHeight(a.dp(40));
            upBtn.setMinimumHeight(a.dp(40));
            LinearLayout.LayoutParams upLp = new LinearLayout.LayoutParams(-2, a.dp(40));
            upLp.rightMargin = a.dp(6);
            posRow.addView(upBtn, upLp);

            Button downBtn =
                    a.button(
                            "▼ 下移",
                            "tv-sub-down",
                            () -> {
                                int bt =
                                        Prefs.clampSubtitleBottom(
                                                a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24) - 6);
                                a.prefs.edit().putInt(Prefs.SUBTITLE_BOTTOM, bt).apply();
                                syncState.run();
                            });
            downBtn.setId(View.generateViewId());
            downBtn.setNextFocusUpId(downBtn.getId());
            downBtn.setNextFocusRightId(downBtn.getId());
            downBtn.setTextSize(12.5f);
            downBtn.setMinHeight(a.dp(40));
            downBtn.setMinimumHeight(a.dp(40));
            posRow.addView(downBtn, new LinearLayout.LayoutParams(-2, a.dp(40)));
            tvPanel.addView(posRow, new LinearLayout.LayoutParams(-1, -2));

            a.gap(tvPanel, 8);

            // 2. Dedicated SeekBar Slider for Subtitle Size (字幕大小)
            LinearLayout sizeRow = a.row();
            sizeRow.setGravity(Gravity.CENTER_VERTICAL);
            sizeRow.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
            sizeRow.setBackground(a.bg(0x1fffffff, 12));
            TextView sizeLbl = a.text("字幕大小（◀ ▶ 滑动）", 13.5f, MainActivity.WHITE);
            sizeRow.addView(sizeLbl, new LinearLayout.LayoutParams(a.dp(150), -2));
            final SeekBar tvSizeBar = new SeekBar(a);
            tvSizeBar.setMax(40);
            tvSizeBar.setKeyProgressIncrement(2);
            UiCompat.setDefaultFocusHighlightEnabled(tvSizeBar, false);
            tvSizeBar.setFocusable(true);
            UiCompat.tintSeekBar(tvSizeBar, 0xff34d399, Color.WHITE);
            tvSizeBar.setOnFocusChangeListener(
                    (v, f) ->
                            FocusMotion.style(
                                    a,
                                    sizeRow,
                                    f,
                                    0x1fffffff,
                                    0x3834d399,
                                    12,
                                    MainActivity.WHITE,
                                    MainActivity.WHITE,
                                    false,
                                    1.01f));
            sizeBarRef[0] = tvSizeBar;
            sizeRow.addView(tvSizeBar, new LinearLayout.LayoutParams(0, -2, 1f));
            TextView tvSizeVal = a.text("45", 13.5f, 0xff34d399);
            tvSizeVal.setGravity(Gravity.RIGHT);
            sizeValRef[0] = tvSizeVal;
            sizeRow.addView(tvSizeVal, new LinearLayout.LayoutParams(a.dp(40), -2));
            tvPanel.addView(sizeRow, new LinearLayout.LayoutParams(-1, -2));

            a.gap(tvPanel, 8);

            // 3. Dedicated SeekBar Slider for Subtitle Weight / Thickness (字体粗细)
            LinearLayout weightRow = a.row();
            weightRow.setGravity(Gravity.CENTER_VERTICAL);
            weightRow.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
            weightRow.setBackground(a.bg(0x1fffffff, 12));
            TextView weightLbl = a.text("字体粗细（◀ ▶ 滑动）", 13.5f, MainActivity.WHITE);
            weightRow.addView(weightLbl, new LinearLayout.LayoutParams(a.dp(150), -2));
            final SeekBar tvWeightBar = new SeekBar(a);
            tvWeightBar.setMax(100);
            tvWeightBar.setKeyProgressIncrement(5);
            UiCompat.setDefaultFocusHighlightEnabled(tvWeightBar, false);
            tvWeightBar.setFocusable(true);
            UiCompat.tintSeekBar(tvWeightBar, 0xff5ac8fa, Color.WHITE);
            tvWeightBar.setOnFocusChangeListener(
                    (v, f) ->
                            FocusMotion.style(
                                    a,
                                    weightRow,
                                    f,
                                    0x1fffffff,
                                    0x385ac8fa,
                                    12,
                                    MainActivity.WHITE,
                                    MainActivity.WHITE,
                                    false,
                                    1.01f));
            weightBarRef[0] = tvWeightBar;
            weightRow.addView(tvWeightBar, new LinearLayout.LayoutParams(0, -2, 1f));
            TextView tvWeightVal = a.text("50", 13.5f, 0xff5ac8fa);
            tvWeightVal.setGravity(Gravity.RIGHT);
            weightValRef[0] = tvWeightVal;
            weightRow.addView(tvWeightVal, new LinearLayout.LayoutParams(a.dp(40), -2));
            tvPanel.addView(weightRow, new LinearLayout.LayoutParams(-1, -2));

            tvSizeBar.setOnSeekBarChangeListener(
                    new SeekBar.OnSeekBarChangeListener() {
                        @Override
                        public void onProgressChanged(SeekBar b, int p, boolean fromUser) {
                            if (internalSync[0]) return;
                            a.prefs.edit().putInt(Prefs.SUBTITLE_SIZE, 25 + p).apply();
                            syncState.run();
                        }

                        @Override
                        public void onStartTrackingTouch(SeekBar b) {}

                        @Override
                        public void onStopTrackingTouch(SeekBar b) {}
                    });
            tvWeightBar.setOnSeekBarChangeListener(
                    new SeekBar.OnSeekBarChangeListener() {
                        @Override
                        public void onProgressChanged(SeekBar b, int p, boolean fromUser) {
                            if (internalSync[0]) return;
                            a.prefs.edit().putInt(Prefs.SUBTITLE_WEIGHT, p).apply();
                            syncState.run();
                        }

                        @Override
                        public void onStartTrackingTouch(SeekBar b) {}

                        @Override
                        public void onStopTrackingTouch(SeekBar b) {}
                    });

            a.gap(tvPanel, 8);

            // 4. Drawer Menu Button for Subtitle Color & Style + Reset & Done Buttons
            LinearLayout bottomRow = a.row();
            bottomRow.setGravity(Gravity.CENTER_VERTICAL);
            Button styleDrawerBtn =
                    a.button(
                            "字幕颜色与样式",
                            "tv-sub-style-drawer",
                            () -> {
                                int curSt =
                                        Prefs.clampSubtitleStyle(
                                                a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
                                showSubtitleStyleDrawer(
                                        a,
                                        curSt,
                                        idx -> {
                                            a.prefs
                                                    .edit()
                                                    .putInt(Prefs.SUBTITLE_STYLE, idx)
                                                    .apply();
                                            syncState.run();
                                        });
                            });
            styleDrawerBtn.setId(View.generateViewId());
            styleDrawerBtn.setNextFocusDownId(styleDrawerBtn.getId());
            styleDrawerBtn.setNextFocusLeftId(styleDrawerBtn.getId());
            styleDrawerBtn.setTextSize(13f);
            styleDrawerBtn.setMinHeight(a.dp(42));
            styleDrawerBtn.setMinimumHeight(a.dp(42));
            styleBtnTextRef[0] = styleDrawerBtn;
            LinearLayout.LayoutParams styleLp = new LinearLayout.LayoutParams(0, a.dp(42), 1f);
            styleLp.rightMargin = a.dp(8);
            bottomRow.addView(styleDrawerBtn, styleLp);

            Button resetBtn = a.button("恢复默认", "tv-sub-reset", resetDefaults);
            resetBtn.setId(View.generateViewId());
            resetBtn.setNextFocusDownId(resetBtn.getId());
            resetBtn.setTextSize(13f);
            resetBtn.setMinHeight(a.dp(42));
            resetBtn.setMinimumHeight(a.dp(42));
            LinearLayout.LayoutParams resetLp = new LinearLayout.LayoutParams(-2, a.dp(42));
            resetLp.rightMargin = a.dp(8);
            bottomRow.addView(resetBtn, resetLp);

            Button doneBtn = a.button("完成", "tv-sub-done", dlg::dismiss);
            doneBtn.setId(View.generateViewId());
            doneBtn.setNextFocusDownId(doneBtn.getId());
            doneBtn.setNextFocusRightId(doneBtn.getId());
            doneBtn.setTextSize(13f);
            doneBtn.setMinHeight(a.dp(42));
            doneBtn.setMinimumHeight(a.dp(42));
            bottomRow.addView(doneBtn, new LinearLayout.LayoutParams(-2, a.dp(42)));
            tvPanel.addView(bottomRow, new LinearLayout.LayoutParams(-1, -2));

            FrameLayout.LayoutParams panelLp =
                    new FrameLayout.LayoutParams(
                            Math.min(a.windowWidth() - a.dp(48), a.dp(660)),
                            -2,
                            Gravity.TOP | Gravity.CENTER_HORIZONTAL);
            panelLp.topMargin = a.dp(24);
            fullRoot.addView(tvPanel, panelLp);
        }

        syncState.run();

        dlg.setOnDismissListener(
                d -> {
                    if (a.scroll != null && liveSub == null) {
                        a.scroll.setDescendantFocusability(savedDescendantFocus);
                        a.scroll.scrollTo(0, savedScrollY);
                    }
                    if (a.current != null && liveSub == null) {
                        if (savedFocusTag != null) a.current.focus = savedFocusTag;
                        a.current.scroll = savedScrollY;
                    }
                    if (liveSub != null) {
                        liveSub.setPreviewActive(false);
                        liveSub.setVisibility(View.VISIBLE);
                    }
                    if (onChanged != null) onChanged.run();
                });
        dlg.setContentView(fullRoot, new ViewGroup.LayoutParams(a.windowWidth(), a.windowHeight()));
        dlg.show();
        if (dlg.getWindow() != null) {
            dlg.getWindow()
                    .setLayout(
                            WindowManager.LayoutParams.MATCH_PARENT,
                            WindowManager.LayoutParams.MATCH_PARENT);
        }
        if (initialTvFocusRef[0] != null) {
            initialTvFocusRef[0].requestFocus();
            initialTvFocusRef[0].post(initialTvFocusRef[0]::requestFocus);
        }
    }

    void subtitleQuickMenu() {
        List<String> rawTracks =
                (a.player != null && a.prepared)
                        ? a.player.trackLabels(3)
                        : Collections.emptyList();
        List<String> labels = new ArrayList<>();
        labels.add("关闭");
        int selectedIdx = 0;
        for (int k = 0; k < rawTracks.size(); k++) {
            String raw = rawTracks.get(k);
            if (raw != null && raw.startsWith("✓")) {
                selectedIdx = 1 + k;
                raw = raw.replaceFirst("^✓\\s*", "");
            }
            labels.add(raw);
        }
        final int trackEnd = labels.size();
        labels.add("字幕大小与位置调节");
        labels.add("字幕颜色与样式 · " + subtitleStyleLabel());
        labels.add("导入字幕文件…");
        choose(
                "字幕",
                labels.toArray(new String[0]),
                selectedIdx,
                i -> {
                    if (i == 0) {
                        selectAndRememberSubtitle(-2, null);
                    } else if (i < trackEnd) {
                        selectAndRememberSubtitle(i - 1, labels.get(i));
                    } else if (i == trackEnd) {
                        showSubtitleAdjuster(a, subtitle, this::applySubtitleStyle);
                    } else if (i == trackEnd + 1) {
                        int cur = Prefs.clampSubtitleStyle(a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
                        choose(
                                "字幕颜色与样式",
                                SubtitleOverlayView.STYLE_LABELS,
                                cur,
                                sIdx -> {
                                    a.prefs.edit().putInt(Prefs.SUBTITLE_STYLE, sIdx).apply();
                                    applySubtitleStyle();
                                });
                    } else {
                        a.pickSubtitle();
                    }
                });
    }

    void tracks(int type) {
        if (type == 3) {
            List<String> tracks =
                    (a.player != null && a.prepared)
                            ? a.player.trackLabels(3)
                            : Collections.emptyList();
            List<String> labels = new ArrayList<>();
            labels.add(
                    "方向键直调字幕（大小 "
                            + subtitleSizeLabel()
                            + " · 位置 "
                            + subtitleBottomLabel()
                            + " · "
                            + subtitleStyleLabel()
                            + "）");
            labels.add("字幕样式 · " + subtitleStyleLabel());
            final String clockKey =
                    a.isTvDevice() ? Prefs.TV_PLAYER_TOP_RIGHT_HUD : Prefs.PLAYER_ALWAYS_SHOW_CLOCK;
            boolean alwaysClock = a.prefs.getBoolean(clockKey, a.isTvDevice());
            labels.add(
                    (a.isTvDevice() ? "右上角进度与时间 · " : "播放页常显时间 · ") + (alwaysClock ? "开启" : "关闭"));
            labels.add("关闭字幕");
            labels.addAll(tracks);
            labels.add("导入字幕文件…");
            choose(
                    "字幕与显示设置",
                    labels.toArray(new String[0]),
                    -1,
                    i -> {
                        if (i == 0) {
                            showSubtitleAdjuster(a, subtitle, this::applySubtitleStyle);
                        } else if (i == 1) {
                            int cur =
                                    Prefs.clampSubtitleStyle(
                                            a.prefs.getInt(Prefs.SUBTITLE_STYLE, 0));
                            choose(
                                    "字幕样式（默认透明底描边）",
                                    SubtitleOverlayView.STYLE_LABELS,
                                    cur,
                                    sIdx -> {
                                        a.prefs.edit().putInt(Prefs.SUBTITLE_STYLE, sIdx).apply();
                                        applySubtitleStyle();
                                    });
                        } else if (i == 2) {
                            a.prefs.edit().putBoolean(clockKey, !alwaysClock).apply();
                            if (a.playerChrome != null) a.playerChrome.syncClockViews();
                        } else if (i == labels.size() - 1) {
                            a.pickSubtitle();
                        } else if (a.player != null && a.prepared) {
                            if (i == 3) {
                                selectAndRememberSubtitle(-2, null);
                            } else {
                                int trackIdx = i - 4;
                                String rawLabel =
                                        trackIdx >= 0 && trackIdx < tracks.size()
                                                ? tracks.get(trackIdx)
                                                : "";
                                selectAndRememberSubtitle(trackIdx, rawLabel);
                            }
                        }
                    });
            return;
        }
        if (a.player == null || !a.prepared) {
            message("请等待视频开始播放。");
            return;
        }
        List<String> tracks = a.player.trackLabels(type);
        List<String> labels = new ArrayList<>();
        labels.add("自动选择默认音轨");
        int selectedIdx = 0;
        for (int k = 0; k < tracks.size(); k++) {
            String raw = tracks.get(k);
            if (raw != null && raw.startsWith("✓")) {
                selectedIdx = 1 + k;
                raw = raw.replaceFirst("^✓\\s*", "");
            }
            labels.add(raw);
        }
        final int trackOptionCount = labels.size();
        int audioPref = a.prefs.getInt(Prefs.AUDIO_TRACK_PREFERENCE, 0);
        String audioPrefText =
                audioPref == SubtitlePreferenceStore.AUDIO_PREF_CHINESE
                        ? "优先中文 / 国语"
                        : audioPref == SubtitlePreferenceStore.AUDIO_PREF_ORIGINAL
                                ? "优先原声 / 默认"
                                : "智能默认";
        labels.add("自动选轨策略：" + audioPrefText);
        boolean swAudio = a.prefs.getBoolean(Prefs.SOFTWARE_AUDIO, false);
        labels.add("兼容音频解码：" + (swAudio ? "已开启" : "关闭"));
        labels.add("音效模式 · 设置");
        choose(
                "音轨与音频",
                labels.toArray(new String[0]),
                selectedIdx,
                i -> {
                    if (i < trackOptionCount) {
                        if (type == 1) {
                            if (i == 0) {
                                selectAndRememberAudio(-1, null);
                            } else {
                                selectAndRememberAudio(i - 1, labels.get(i));
                            }
                        } else if (a.player != null) {
                            a.player.selectTrack(type, i == 0 ? -1 : i - 1);
                        }
                    } else if (i == trackOptionCount) {
                        int nextPref = (audioPref + 1) % 3;
                        a.prefs.edit().putInt(Prefs.AUDIO_TRACK_PREFERENCE, nextPref).apply();
                        String nextName =
                                nextPref == SubtitlePreferenceStore.AUDIO_PREF_CHINESE
                                        ? "优先中文 / 国语"
                                        : nextPref == SubtitlePreferenceStore.AUDIO_PREF_ORIGINAL
                                                ? "优先原声 / 默认"
                                                : "智能默认";
                        a.toast("自动选轨策略已切换为：" + nextName);
                        audioPrefAppliedForEpisode = false;
                        applyPreferredAudioIfNeeded();
                    } else if (i == trackOptionCount + 1) {
                        a.prefs.edit().putBoolean(Prefs.SOFTWARE_AUDIO, !swAudio).apply();
                        reload(true);
                    } else {
                        soundEffect();
                    }
                });
    }

    static int resolveEffectiveSkipSeconds(int perVideoSeconds, int globalSeconds) {
        int per = Prefs.clampSkipSeconds(perVideoSeconds);
        if (per > 0) return per;
        return Prefs.clampSkipSeconds(globalSeconds);
    }

    static int getVideoIntro(MainActivity a, Cms.Site site, Cms.Video video) {
        if (a == null) return 0;
        String siteKey = site == null ? "" : site.key;
        String videoId = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        int perVideo;
        if (a.privateMode) {
            perVideo = VideoSkipStore.getPrivateSkip(siteKey, videoId, true);
        } else if (a.prefs != null) {
            perVideo =
                    VideoSkipStore.readIntro(
                            a.prefs.getString(Prefs.VIDEO_SKIP_RECORDS, "[]"), siteKey, videoId);
        } else {
            perVideo = 0;
        }
        int global = a.prefs != null ? a.prefs.getInt(Prefs.SKIP_INTRO, 0) : 0;
        return resolveEffectiveSkipSeconds(perVideo, global);
    }

    static int getVideoOutro(MainActivity a, Cms.Site site, Cms.Video video) {
        if (a == null) return 0;
        String siteKey = site == null ? "" : site.key;
        String videoId = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        int perVideo;
        if (a.privateMode) {
            perVideo = VideoSkipStore.getPrivateSkip(siteKey, videoId, false);
        } else if (a.prefs != null) {
            perVideo =
                    VideoSkipStore.readOutro(
                            a.prefs.getString(Prefs.VIDEO_SKIP_RECORDS, "[]"), siteKey, videoId);
        } else {
            perVideo = 0;
        }
        int global = a.prefs != null ? a.prefs.getInt(Prefs.SKIP_OUTRO, 0) : 0;
        return resolveEffectiveSkipSeconds(perVideo, global);
    }

    static void setVideoSkip(
            MainActivity a, Cms.Site site, Cms.Video video, boolean intro, int seconds) {
        if (a == null) return;
        if (a.isTvDevice() && !a.privateMode && VideoMarkerRepository.clearing()) {
            a.toast("正在保存清除结果，请稍候");
            return;
        }
        String siteKey = site == null ? "" : site.key;
        String videoId = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        if (a.privateMode) {
            VideoSkipStore.setPrivateSkip(siteKey, videoId, intro, seconds);
            return;
        }
        if (a.prefs == null) return;
        String updated =
                VideoSkipStore.writeSkip(
                        a.prefs.getString(Prefs.VIDEO_SKIP_RECORDS, "[]"),
                        siteKey,
                        videoId,
                        intro,
                        seconds,
                        System.currentTimeMillis());
        a.prefs.edit().putString(Prefs.VIDEO_SKIP_RECORDS, updated).apply();
    }

    static int countVideoSkipRecords(MainActivity a) {
        if (a == null) return 0;
        if (a.privateMode) return VideoSkipStore.countPrivateRecords();
        if (a.prefs == null) return 0;
        return VideoSkipStore.countRecords(a.prefs.getString(Prefs.VIDEO_SKIP_RECORDS, "[]"));
    }

    static void clearVideoSkipRecords(MainActivity a, Runnable onChanged) {
        if (a == null || a.switchingPrivacy || a.isDestroyed()) return;
        if (!a.isTvDevice()) {
            if (a.privateMode) VideoSkipStore.clearPrivateRecords();
            else if (a.prefs != null) a.prefs.edit().remove(Prefs.VIDEO_SKIP_RECORDS).apply();
            else return;
            a.toast("已清除全部影片的片头片尾记录");
            if (onChanged != null) onChanged.run();
            return;
        }
        if (VideoMarkerRepository.clearing()) {
            a.toast("正在保存清除结果，请稍候");
            return;
        }
        if (a.markerHost != null) a.markerHost.abort();
        if (a.playbackControls != null) a.playbackControls.resetMarkers();
        if (a.privateMode) {
            VideoMarkerRepository.clearPrivate();
            VideoSkipStore.clearPrivateRecords();
            a.toast("已清除当前空间的片头片尾记录");
            if (onChanged != null) onChanged.run();
            return;
        }
        final android.content.SharedPreferences capturedPrefs = a.prefs;
        if (capturedPrefs == null) return;
        final int generation = a.generation;
        final TvSearchContext context = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
        final MarkerClearTask.Write clear =
                VideoMarkerRepository.preparePublicClear(a.getFilesDir());
        if (clear == null) return;
        a.toast("正在清除当前空间的记录");
        try {
            MarkerClearTask.submit(
                    clear,
                    () -> MarkerLegacyCommit.clear(capturedPrefs),
                    (newer, failure) -> {
                        // Release even if the old Activity is destroyed and its UI queue is
                        // discarded.
                        VideoMarkerRepository.finishClear();
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || a.isDestroyed()
                                            || a.switchingPrivacy
                                            || a.generation != generation
                                            || a.prefs != capturedPrefs
                                            || !context.matches(
                                                    a.config, a.privateMode, a.engineEpoch)) return;
                                    if (a.playbackControls != null)
                                        a.playbackControls.resetMarkers();
                                    if (failure != null) {
                                        a.notice(
                                                newer
                                                        ? "新标记已清空，旧记录写盘未确认，请重新检查"
                                                        : "新标记清除未确认，旧记录保留：" + failure.getMessage());
                                        return;
                                    }
                                    a.toast("已清除当前空间的片头片尾记录");
                                    if (onChanged != null) onChanged.run();
                                });
                    });
        } catch (RuntimeException rejected) {
            VideoMarkerRepository.finishClear();
            a.notice("清除任务未启动，原记录保留");
        }
    }

    void skip(boolean intro) {
        if (a.isTvDevice() && !a.isLive() && !a.isCast()) {
            long now = android.os.SystemClock.uptimeMillis();
            int decision =
                    decideSkipTap(
                            pendingSkipTapActive,
                            pendingSkipTapIntro,
                            pendingSkipTapAtMs,
                            intro,
                            now);
            if (decision == SKIP_TAP_TRIGGER_DOUBLE) {
                cancelPendingSkipTap();
                openSkipEditDialog(intro);
                return;
            }
            if (decision == SKIP_TAP_FLUSH_OTHER_AND_SCHEDULE) {
                boolean prevIntro = pendingSkipTapIntro;
                cancelPendingSkipTap();
                applyDirectSkipCurrentTime(prevIntro);
            }
            pendingSkipTapActive = true;
            pendingSkipTapIntro = intro;
            pendingSkipTapAtMs = now;
            final boolean targetIntro = intro;
            pendingSkipTapRunnable =
                    () -> {
                        pendingSkipTapRunnable = null;
                        pendingSkipTapActive = false;
                        if (a.isFinishing() || a.playbackControls != this) return;
                        applyDirectSkipCurrentTime(targetIntro);
                    };
            a.ui.postDelayed(pendingSkipTapRunnable, SKIP_DOUBLE_CLICK_MS);
            return;
        }
        openSkipEditDialog(intro);
    }

    private void applyDirectSkipCurrentTime(boolean intro) {
        if (site == null || video == null || a.player == null || !a.prepared) {
            a.toast("播放尚未就绪，双击" + (intro ? "片头" : "片尾") + "可手动编辑");
            return;
        }
        int curPos = a.player.getCurrentPosition();
        int curDur = a.player.getDuration();
        if (curPos <= 0) {
            a.toast("当前播放时间无效，双击" + (intro ? "片头" : "片尾") + "可手动编辑");
            return;
        }
        int sec = captureSkipSecondsFromPlayback(intro, curPos, curDur);
        if (sec < 0) {
            a.toast("当前距片尾超过 20 分钟，请临近片尾再单击，或双击手动编辑");
            return;
        }
        setVideoSkip(a, site, video, intro, sec);
        if (a.isTvDevice() && !a.isLive() && !a.isCast()) {
            markers().inheritLegacy(intro);
        }
        refreshMarkerPlaybackMode();
        updateLabels();
        if (intro) {
            a.toast("已设片头为 " + PlaybackController.formatTime(sec * 1000) + "（双击可编辑）");
        } else {
            a.toast("已设片尾为当前位置 · 结束前 " + PlaybackController.formatTime(sec * 1000) + "（双击可编辑）");
        }
    }

    private void openSkipEditDialog(boolean intro) {
        int curPos = a.player != null && a.prepared ? a.player.getCurrentPosition() : 0;
        int curDur = a.player != null && a.prepared ? a.player.getDuration() : 0;
        showSkipAdjuster(
                a,
                site,
                video,
                intro,
                curPos,
                curDur,
                () -> {
                    if (a.isTvDevice() && !a.isLive() && !a.isCast()) {
                        markers().inheritLegacy(intro);
                    }
                    refreshMarkerPlaybackMode();
                    updateLabels();
                });
    }

    static void showSkipAdjuster(
            MainActivity a,
            boolean intro,
            int currentPlayerPosMs,
            int currentPlayerDurMs,
            Runnable onChanged) {
        showVideoSkipRecordsDialog(a, onChanged);
    }

    static void showVideoSkipRecordsDialog(MainActivity a, Runnable onChanged) {
        if (a == null) return;
        int count = countVideoSkipRecords(a);
        if (!a.isTvDevice()) {
            final MobileTheme.Palette p = MobileTheme.of(a);
            final MobileBottomSheet.SheetHandle[] sheetRef = new MobileBottomSheet.SheetHandle[1];
            LinearLayout box = a.vertical();
            box.setPadding(0, a.dp(2), 0, a.dp(4));

            TextView info =
                    a.text(
                            "每部影片在播放页面设置「片头」或「片尾」时，会默认记录当前播放时间并支持按秒微调。记录仅对当前影片独立生效，不会全局影响其他影视。",
                            13.5f,
                            p.textSecondary);
            info.setLineSpacing(a.dp(3.5f), 1f);
            box.addView(info, new LinearLayout.LayoutParams(-1, -2));
            a.gap(box, 12);

            LinearLayout statCard = a.row();
            statCard.setGravity(Gravity.CENTER_VERTICAL);
            statCard.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(12));
            statCard.setBackground(MobileTheme.subtleBg(a, 14));
            MobileIcons.IconView skipIcon =
                    MobileIcons.create(a, MobileIcons.IC_SKIP, 18f, p.accent);
            LinearLayout.LayoutParams icLp = new LinearLayout.LayoutParams(a.dp(18), a.dp(18));
            icLp.rightMargin = a.dp(10);
            statCard.addView(skipIcon, icLp);
            TextView statLabel = a.text("本机已保存片头片尾记录", 14f, p.textPrimary);
            statCard.addView(statLabel, new LinearLayout.LayoutParams(0, -2, 1f));
            TextView statVal = a.text(count + " 部影片", 14f, count > 0 ? p.accent : p.textSecondary);
            statVal.setTypeface(null, android.graphics.Typeface.BOLD);
            statCard.addView(statVal, new LinearLayout.LayoutParams(-2, -2));
            box.addView(statCard, new LinearLayout.LayoutParams(-1, -2));

            if (count > 0) {
                a.gap(box, 16);
                TextView clearBtn = a.text("清空全部记录", 15f, 0xFFFFFFFF);
                clearBtn.setTypeface(null, android.graphics.Typeface.BOLD);
                clearBtn.setGravity(Gravity.CENTER);
                clearBtn.setMinimumHeight(a.dp(46));
                clearBtn.setPadding(a.dp(16), a.dp(12), a.dp(16), a.dp(12));
                clearBtn.setBackground(a.bg(p.danger, 14));
                MobileMotion.bindPress(clearBtn, 0.96f);
                clearBtn.setOnClickListener(
                        v ->
                                MobileBottomSheet.showConfirm(
                                        a,
                                        "清空全部跳过记录",
                                        "将删除本机已保存的 " + count + " 部影片片头片尾记录，删除后无法恢复。",
                                        "清空全部",
                                        true,
                                        () -> {
                                            if (sheetRef[0] != null) sheetRef[0].dismiss();
                                            clearVideoSkipRecords(a, onChanged);
                                        }));
                box.addView(clearBtn, new LinearLayout.LayoutParams(-1, -2));
            }
            sheetRef[0] = MobileBottomSheet.showHandle(a, "片头片尾独立记录", null, null, null, box, false);
            return;
        }
        int v2Count = VideoMarkerRepository.count(a);
        AppDialog.Builder b =
                new AppDialog.Builder(a)
                        .setTitle("片头片尾独立记录")
                        .setMessage(
                                "旧记录为片头持续秒数/片尾剩余秒数；新标记为本集本线路绝对毫秒节点，互不改写。\n旧记录："
                                        + count
                                        + "，新标记："
                                        + (v2Count < 0 ? "读取失败，原文件保留" : v2Count)
                                        + "。\n清空将删除本空间两代记录及当前会话标记；不影响另一空间或远端。")
                        .setNegativeButton("关闭", null);
        b.setPositiveButton(
                "清空全部记录",
                (d, w) -> {
                    clearVideoSkipRecords(a, onChanged);
                });
        b.show();
    }

    static void showSkipAdjuster(
            MainActivity a,
            Cms.Site site,
            Cms.Video video,
            boolean intro,
            int currentPlayerPosMs,
            int currentPlayerDurMs,
            Runnable onChanged) {
        if (site == null || video == null) {
            showVideoSkipRecordsDialog(a, onChanged);
            return;
        }
        final int savedSec = intro ? getVideoIntro(a, site, video) : getVideoOutro(a, site, video);
        final int captureSec =
                captureSkipSecondsFromPlayback(intro, currentPlayerPosMs, currentPlayerDurMs);
        final boolean hasCapture = captureSec > 0;
        final boolean tv = a.isTvDevice();
        final int skipAccent = tv ? 0xff34d399 : MobileTheme.of(a).accent;
        final int cardWidth =
                resolveSkipDialogWidthPx(a.windowWidth(), a.dp(tv ? 452 : 368), a.dp(tv ? 96 : 36));

        final Dialog dlg = new Dialog(a);
        dlg.requestWindowFeature(Window.FEATURE_NO_TITLE);
        final PlaybackControls owner = a.playbackControls;
        if (owner != null) {
            if (owner.activeDialog != null) owner.activeDialog.dismiss();
            owner.activeDialog = dlg;
            owner.dialogOpen = true;
            owner.hideButtonTooltip(true);
            if (a.hideControls != null) a.ui.removeCallbacks(a.hideControls);
        }

        LinearLayout card = a.vertical();
        card.setTag("skip-adjuster-card");
        card.setClipChildren(true);
        card.setClipToPadding(true);
        card.setPadding(a.dp(20), a.dp(16), a.dp(20), a.dp(16));
        android.graphics.drawable.GradientDrawable bg =
                new android.graphics.drawable.GradientDrawable(
                        android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                        new int[] {0xf723252d, 0xfa15161c});
        bg.setCornerRadius(a.dp(20));
        bg.setStroke(Math.max(1, a.dp(0.9f)), 0x36ffffff);
        card.setBackground(bg);

        // Header row: compact title + live time readout
        LinearLayout headRow = a.row();
        headRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView title = a.text(intro ? "片头时间编辑" : "片尾时间编辑", 16f, MainActivity.WHITE);
        title.setTypeface(null, android.graphics.Typeface.BOLD);
        title.setSingleLine(true);
        headRow.addView(title);
        TextView scope = a.text("  · 仅本片", 11.5f, MainActivity.MUTED);
        scope.setSingleLine(true);
        headRow.addView(scope, new LinearLayout.LayoutParams(0, -2, 1f));

        final TextView valueLabel = a.text("", 15.5f, skipAccent);
        valueLabel.setTypeface(null, android.graphics.Typeface.BOLD);
        valueLabel.setSingleLine(true);
        valueLabel.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        headRow.addView(valueLabel, new LinearLayout.LayoutParams(-2, -2));
        card.addView(headRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(card, 4);

        TextView sub =
                a.text(
                        tv
                                ? (intro ? "单击片头键直接设为当前时间，双击打开此面板微调" : "单击片尾键直接设为当前位置，双击打开此面板微调")
                                : "仅对当前影片生效，不全局同步其他影视",
                        11.5f,
                        0xa8ebebf5);
        sub.setSingleLine(true);
        sub.setEllipsize(TextUtils.TruncateAt.END);
        card.addView(sub, new LinearLayout.LayoutParams(-1, -2));
        a.gap(card, 12);

        // Compact SeekBar row with min/max labels
        LinearLayout barRow = a.row();
        barRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView minTv = a.text("00:00", 11f, MainActivity.MUTED);
        minTv.setSingleLine(true);
        barRow.addView(minTv, new LinearLayout.LayoutParams(-2, -2));

        final SeekBar bar = new SeekBar(a);
        bar.setId(View.generateViewId());
        bar.setMax(VideoSkipStore.MAX_SKIP_SECONDS);
        bar.setKeyProgressIncrement(5);
        UiCompat.tintSeekBar(bar, skipAccent, Color.WHITE);
        UiCompat.setDefaultFocusHighlightEnabled(bar, false);
        bar.setProgress(savedSec);
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(0, a.dp(30), 1f);
        barLp.leftMargin = a.dp(8);
        barLp.rightMargin = a.dp(8);
        barRow.addView(bar, barLp);

        TextView maxTv =
                a.text(
                        PlaybackController.formatTime(VideoSkipStore.MAX_SKIP_SECONDS * 1000),
                        11f,
                        MainActivity.MUTED);
        maxTv.setSingleLine(true);
        barRow.addView(maxTv, new LinearLayout.LayoutParams(-2, -2));
        card.addView(barRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(card, 12);

        final int[] currentSecRef = {savedSec};
        final boolean[] mutatedRef = {false};
        final PlayerBubble.IntAction renderSec =
                sec -> {
                    int clamped = VideoSkipStore.clampSkipSeconds(sec);
                    currentSecRef[0] = clamped;
                    if (bar.getProgress() != clamped) bar.setProgress(clamped);
                    if (clamped <= 0) {
                        valueLabel.setText("未设置");
                        valueLabel.setTextColor(MainActivity.MUTED);
                    } else {
                        String fmt = PlaybackController.formatTime(clamped * 1000);
                        valueLabel.setText(intro ? fmt : "结束前 " + fmt);
                        valueLabel.setTextColor(skipAccent);
                    }
                };
        final PlayerBubble.IntAction commitSec =
                sec -> {
                    int clamped = VideoSkipStore.clampSkipSeconds(sec);
                    mutatedRef[0] = true;
                    setVideoSkip(a, site, video, intro, clamped);
                    if (a.isTvDevice() && owner != null && !a.isLive() && !a.isCast()) {
                        owner.markers().inheritLegacy(intro);
                    }
                    if (!intro && a.player != null && !"live".equals(site.key)) {
                        if (a.isTvDevice() && owner != null) owner.refreshMarkerPlaybackMode();
                        else
                            a.player.setRepeatOne(
                                    a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 1 && clamped == 0);
                    }
                    renderSec.accept(clamped);
                };
        renderSec.accept(savedSec);

        // Row 1: 6 equal-weight step buttons (mathematically guaranteed zero overflow)
        final int[] deltas = {-15, -5, -1, 1, 5, 15};
        final String[] stepLabels = {"-15s", "-5s", "-1s", "+1s", "+5s", "+15s"};
        LinearLayout stepRow = a.row();
        stepRow.setTag("skip-step-row");
        stepRow.setWeightSum(deltas.length);
        stepRow.setGravity(Gravity.CENTER_VERTICAL);
        final TextView[] stepBtns = new TextView[deltas.length];
        for (int i = 0; i < deltas.length; i++) {
            final int delta = deltas[i];
            final TextView b = a.text(stepLabels[i], 12.5f, MainActivity.WHITE);
            b.setId(View.generateViewId());
            b.setTag("skip-step:" + delta);
            b.setTypeface(null, android.graphics.Typeface.BOLD);
            b.setGravity(Gravity.CENTER);
            b.setSingleLine(true);
            b.setEllipsize(TextUtils.TruncateAt.END);
            b.setMinWidth(0);
            b.setMinimumWidth(0);
            b.setPadding(0, 0, 0, 0);
            b.setFocusable(true);
            b.setClickable(true);
            UiCompat.setDefaultFocusHighlightEnabled(b, false);
            styleSkipDialogPill(a, b, false, 0x22ffffff, MainActivity.WHITE);
            b.setOnFocusChangeListener(
                    (v, f) -> styleSkipDialogPill(a, b, f, 0x22ffffff, MainActivity.WHITE));
            b.setOnClickListener(v -> commitSec.accept(currentSecRef[0] + delta));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, a.dp(36), 1f);
            if (i + 1 < deltas.length) lp.rightMargin = a.dp(5);
            stepRow.addView(b, lp);
            stepBtns[i] = b;
        }
        card.addView(stepRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(card, 10);

        // Row 2: 3 equal-weight action buttons (设为当前 / 清除 / 完成) — zero overflow
        LinearLayout actionRow = a.row();
        actionRow.setTag("skip-action-row");
        actionRow.setWeightSum(3f);
        actionRow.setGravity(Gravity.CENTER_VERTICAL);

        String captureLabel =
                hasCapture
                        ? ("设为当前 " + PlaybackController.formatTime(captureSec * 1000))
                        : "设为当前时间";
        final TextView captureBtn =
                makeSkipDialogAction(
                        a,
                        captureLabel,
                        "skip-confirm-current",
                        tv ? 0x2a34d399 : MobileTheme.withAlpha(skipAccent, 0x33),
                        tv ? 0xff6ee7b7 : skipAccent,
                        () -> {
                            if (captureSec > 0) {
                                commitSec.accept(captureSec);
                            } else if (captureSec < 0) {
                                a.toast("当前距片尾超过 20 分钟，请使用上方按键微调");
                            } else {
                                a.toast("播放尚未就绪，请先播放后再记录当前时间");
                            }
                        });
        LinearLayout.LayoutParams capLp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        capLp.rightMargin = a.dp(8);
        actionRow.addView(captureBtn, capLp);

        final TextView clearBtn =
                makeSkipDialogAction(
                        a, "清除本片", "skip-clear", 0x24ffffff, 0xe6f5f5f7, () -> commitSec.accept(0));
        LinearLayout.LayoutParams clrLp = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        clrLp.rightMargin = a.dp(8);
        actionRow.addView(clearBtn, clrLp);

        final TextView doneBtn =
                makeSkipDialogAction(
                        a, "完成", "skip-done", 0xff1e7b52, MainActivity.WHITE, dlg::dismiss);
        actionRow.addView(doneBtn, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
        card.addView(actionRow, new LinearLayout.LayoutParams(-1, -2));

        // Explicit D-pad navigation across SeekBar <-> Step Row <-> Action Row
        TextView[] actionBtns = {captureBtn, clearBtn, doneBtn};
        bar.setNextFocusDownId(stepBtns[3].getId());
        bar.setNextFocusUpId(bar.getId());
        for (int i = 0; i < stepBtns.length; i++) {
            stepBtns[i].setNextFocusLeftId(stepBtns[Math.max(0, i - 1)].getId());
            stepBtns[i].setNextFocusRightId(stepBtns[Math.min(stepBtns.length - 1, i + 1)].getId());
            stepBtns[i].setNextFocusUpId(bar.getId());
            stepBtns[i].setNextFocusDownId(actionBtns[Math.min(2, i / 2)].getId());
        }
        for (int i = 0; i < actionBtns.length; i++) {
            actionBtns[i].setNextFocusLeftId(actionBtns[Math.max(0, i - 1)].getId());
            actionBtns[i].setNextFocusRightId(
                    actionBtns[Math.min(actionBtns.length - 1, i + 1)].getId());
            actionBtns[i].setNextFocusUpId(
                    stepBtns[Math.min(stepBtns.length - 1, i * 2 + 1)].getId());
            actionBtns[i].setNextFocusDownId(actionBtns[i].getId());
        }

        bar.setOnSeekBarChangeListener(
                new SeekBar.OnSeekBarChangeListener() {
                    public void onStartTrackingTouch(SeekBar s) {}

                    public void onStopTrackingTouch(SeekBar s) {}

                    public void onProgressChanged(SeekBar s, int progress, boolean fromUser) {
                        if (fromUser) commitSec.accept(progress);
                    }
                });

        dlg.setOnDismissListener(
                d -> {
                    if (owner != null) {
                        if (owner.activeDialog == dlg) {
                            owner.activeDialog = null;
                            owner.dialogOpen = false;
                            a.scheduleHide();
                            if (a.ui != null) {
                                a.ui.post(
                                        () -> {
                                            if (a.playbackControls == owner && !owner.dialogOpen) {
                                                owner.refreshTooltipForCurrentFocus();
                                            }
                                        });
                            }
                        }
                    }
                    if (mutatedRef[0] && onChanged != null) {
                        onChanged.run();
                    }
                });

        dlg.setContentView(
                card,
                new android.view.ViewGroup.LayoutParams(
                        cardWidth, android.view.ViewGroup.LayoutParams.WRAP_CONTENT));
        dlg.show();
        final Window window = dlg.getWindow();
        if (window != null) {
            window.getDecorView().setTag("app-dialog");
            window.getDecorView().setPadding(0, 0, 0, 0);
            window.getDecorView().setMinimumWidth(0);
            window.setBackgroundDrawableResource(android.R.color.transparent);
            window.setLayout(cardWidth, android.view.WindowManager.LayoutParams.WRAP_CONTENT);
            window.setGravity(Gravity.CENTER);
            android.view.WindowManager.LayoutParams lp = window.getAttributes();
            lp.dimAmount = 0.60f;
            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            window.setAttributes(lp);
        }
        card.post(
                () -> {
                    if (savedSec == 0 && hasCapture) {
                        captureBtn.requestFocus();
                    } else {
                        stepBtns[3].requestFocus();
                    }
                });
    }

    private static TextView makeSkipDialogAction(
            MainActivity a, String label, String tag, int idleBg, int idleFg, Runnable onClick) {
        final TextView b = a.text(label, 12.5f, idleFg);
        b.setId(View.generateViewId());
        b.setTag(tag);
        b.setTypeface(null, android.graphics.Typeface.BOLD);
        b.setGravity(Gravity.CENTER);
        b.setSingleLine(true);
        b.setEllipsize(TextUtils.TruncateAt.END);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setPadding(a.dp(6), 0, a.dp(6), 0);
        b.setFocusable(true);
        b.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(b, false);
        styleSkipDialogPill(a, b, false, idleBg, idleFg);
        b.setOnFocusChangeListener((v, f) -> styleSkipDialogPill(a, b, f, idleBg, idleFg));
        b.setOnClickListener(v -> onClick.run());
        return b;
    }

    private static void styleSkipDialogPill(
            MainActivity a, TextView b, boolean focused, int idleBg, int idleFg) {
        android.graphics.drawable.GradientDrawable gd =
                a.bg(focused ? MainActivity.WHITE : idleBg, 11);
        gd.setStroke(Math.max(1, a.dp(focused ? 1.5f : 0.7f)), focused ? 0xff34d399 : 0x24ffffff);
        b.setBackground(gd);
        b.setTextColor(focused ? 0xff101614 : idleFg);
    }

    void repeat() {
        choose(
                "循环播放",
                new String[] {"关闭", "单集循环", "列表循环"},
                a.prefs.getInt(Prefs.REPEAT_MODE, 0),
                i -> {
                    a.prefs.edit().putInt(Prefs.REPEAT_MODE, i).apply();
                    if (a.player != null)
                        a.player.setRepeatOne(
                                i == 1
                                        && (a.isTvDevice()
                                                ? outroPosition(a.player.getDuration()) == 0
                                                : getVideoOutro(a, site, video) == 0));
                    updateLabels();
                });
    }

    void sleepTimerMenu() {
        long now = android.os.SystemClock.uptimeMillis();
        choose(
                "定时关闭（" + SESSION_SLEEP_TIMER.summaryLabel(now) + "）",
                SleepTimerSheet.PRESET_LABELS,
                SESSION_SLEEP_TIMER.getMode(),
                idx -> {
                    long t = android.os.SystemClock.uptimeMillis();
                    SESSION_SLEEP_TIMER.selectPreset(idx, t);
                    if (sleepWarningPill != null) sleepWarningPill.hide();
                    a.toast(
                            idx == SleepTimerSheet.MODE_OFF
                                    ? "已关闭定时停止"
                                    : "已开启定时关闭：" + SleepTimerSheet.PRESET_LABELS[idx]);
                });
    }

    private void triggerSleepExpiry() {
        if (sleepWarningPill != null) sleepWarningPill.hide();
        if (skipCountdownPill != null) skipCountdownPill.dismissSilently();
        if (a.player != null && a.prepared) {
            try {
                a.player.pause();
            } catch (Exception ignored) {
            }
        }
        a.playing = false;
        if (a.getWindow() != null) {
            a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
        if (a.playStatus != null) {
            a.playStatus.setText("定时关闭已触发 · 已暂停播放");
        }
        a.toast("定时关闭已到点，已暂停播放");
        a.showControls(true);
    }

    private void executeSkipAction(boolean intro, int targetPositionMs) {
        if (a.player == null || !a.prepared || transitioning || !canRunSkipCountdown()) return;
        if (intro) {
            int duration = a.player.getDuration();
            if (duration > 0 && targetPositionMs > 0 && targetPositionMs < duration - 1000) {
                recordUserSeek(targetPositionMs);
                a.player.seekTo(targetPositionMs);
                a.toast("已跳过片头");
            }
            return;
        }
        if (SESSION_SLEEP_TIMER.onEpisodeCompleted()) {
            triggerSleepExpiry();
            return;
        }
        int duration = a.player.getDuration();
        long tailNode = outroPosition(duration);
        if (a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 1) {
            int target = introPosition(duration);
            if (a.isTvDevice()) {
                if (tailNode > 0 && target >= tailNode) target = 0;
                recordUserSeek(target);
            }
            a.player.seekTo(target);
        } else if (!step(1)) {
            transitioning = true;
            a.player.pause();
            a.playing = false;
            a.playStatus.setText("已跳过片尾");
            a.showControls(true);
        }
    }

    void chooseCastDevice() {
        if (a.privateMode) {
            a.toast("隐私空间已隔离局域网投屏");
            return;
        }
        String castUrl = resolved == null || resolved.url == null ? "" : resolved.url.trim();
        String rawUrl =
                a.activeEpisode != null && a.activeEpisode.url != null
                        ? a.activeEpisode.url.trim()
                        : "";
        Map<String, String> mediaHeaders =
                Cms.inheritedHeaders(
                        site != null ? site.api : "",
                        castUrl.isEmpty() ? rawUrl : castUrl,
                        site != null ? site.headers : null);
        if (resolved != null) {
            Cms.mergeHeaders(mediaHeaders, resolved.headers);
        }
        String declaredMime =
                resolved != null && resolved.media != null ? MediaOptions.mime(resolved.media) : "";
        DlnaCastClient.CastTarget target =
                DlnaCastClient.prepareCastTarget(
                        castUrl,
                        rawUrl,
                        mediaHeaders,
                        declaredMime,
                        DlnaCastClient.findLocalLanIpv4(),
                        null);
        if (target.url.isEmpty()) {
            a.toast(target.errorMessage);
            return;
        }
        String displayTitle =
                video != null && video.title != null && !video.title.trim().isEmpty()
                        ? video.title.trim()
                        : (resolved != null && resolved.name != null
                                ? resolved.name.trim()
                                : "Marco Movie");
        if (a.activeEpisode != null
                && a.activeEpisode.name != null
                && !a.activeEpisode.name.trim().isEmpty()
                && !displayTitle.contains(a.activeEpisode.name.trim())) {
            displayTitle = displayTitle + " · " + a.activeEpisode.name.trim();
        }
        DlnaCastClient.showCastDevicePicker(
                a,
                target.url,
                displayTitle,
                () -> {
                    if (a.player != null && a.prepared && a.playing) {
                        try {
                            a.player.pause();
                            a.playing = false;
                            if (a.playerChrome != null) a.playerChrome.update();
                        } catch (Throwable ignored) {
                        }
                    }
                });
    }

    void more() {
        if (!a.isTvDevice()) {
            showMobileMoreSheet();
            return;
        }
        if ("live".equals(site.key)) {
            final String clockKey =
                    a.isTvDevice() ? Prefs.TV_PLAYER_TOP_RIGHT_HUD : Prefs.PLAYER_ALWAYS_SHOW_CLOCK;
            boolean alwaysClock = a.prefs.getBoolean(clockKey, a.isTvDevice());
            String sleepSummary =
                    SESSION_SLEEP_TIMER.summaryLabel(android.os.SystemClock.uptimeMillis());
            boolean offerCast = !a.isTvDevice() && !a.privateMode && !a.isCast();
            List<String> liveList = new ArrayList<>();
            if (offerCast) liveList.add("投屏 · 选择设备");
            liveList.add("上一频道");
            liveList.add("选择频道");
            liveList.add("播放线路");
            liveList.add("播放器与解码");
            liveList.add("画面色彩");
            liveList.add("定时关闭：" + sleepSummary);
            liveList.add((a.isTvDevice() ? "右上角进度与时间：" : "播放页常显时间：") + (alwaysClock ? "开启" : "关闭"));
            liveList.add("播放信息");
            liveList.add("返回频道列表");
            final int liveOffset = offerCast ? 1 : 0;
            choose(
                    "直播设置",
                    liveList.toArray(new String[0]),
                    -1,
                    i -> {
                        if (offerCast && i == 0) {
                            chooseCastDevice();
                            return;
                        }
                        switch (i - liveOffset) {
                            case 0:
                                a.liveStep(-1);
                                break;
                            case 1:
                                a.chooseLiveChannel();
                                break;
                            case 2:
                                a.chooseLiveStream();
                                break;
                            case 3:
                                choose(
                                        "播放器与解码",
                                        new String[] {"切换播放器", "切换解码方式", "画面输出"},
                                        -1,
                                        n -> {
                                            if (n == 0) engine();
                                            else if (n == 1) decoder();
                                            else output();
                                        });
                                break;
                            case 4:
                                pictureEffect();
                                break;
                            case 5:
                                sleepTimerMenu();
                                break;
                            case 6:
                                a.prefs.edit().putBoolean(clockKey, !alwaysClock).apply();
                                if (a.playerChrome != null) a.playerChrome.syncClockViews();
                                break;
                            case 7:
                                message(
                                        a.player == null
                                                ? "播放器尚未准备好。"
                                                : a.player.playbackInfo()
                                                        + "\n"
                                                        + surface.outputName());
                                break;
                            case 8:
                                clearSleepTimerOnLeave();
                                a.leavePlayback();
                                break;
                        }
                    });
            return;
        }
        final String clockKey =
                a.isTvDevice() ? Prefs.TV_PLAYER_TOP_RIGHT_HUD : Prefs.PLAYER_ALWAYS_SHOW_CLOCK;
        boolean alwaysClock = a.prefs.getBoolean(clockKey, a.isTvDevice());
        boolean slimProgress =
                a.isTvDevice()
                        ? PlayerHudPrefs.isSlimProgressEnabled(a)
                        : PlayerHudPrefs.isUnifiedSlimProgressEnabled(a, a.mobilePrefs());
        String sleepSummary =
                SESSION_SLEEP_TIMER.summaryLabel(android.os.SystemClock.uptimeMillis());
        boolean offerCast = !a.isTvDevice() && !a.privateMode && !a.isCast();
        List<String> labelList = new ArrayList<>();
        if (offerCast) labelList.add("投屏 · 选择设备");
        labelList.add("画面比例");
        labelList.add("字幕与显示");
        labelList.add("刷新播放");
        labelList.add("从头重播");
        labelList.add("上一集");
        labelList.add("跳过片头 / 片尾（本片独立）");
        labelList.add("定时关闭：" + sleepSummary);
        labelList.add("弹幕");
        labelList.add(modernTv ? "播放器与解码" : "音效");
        labelList.add("画面色彩");
        labelList.add("循环播放");
        labelList.add("自动播放下集：" + (a.prefs.getBoolean(Prefs.AUTO_NEXT, true) ? "开启" : "关闭"));
        labelList.add((a.isTvDevice() ? "右上角进度与时间：" : "播放页常显时间：") + (alwaysClock ? "开启" : "关闭"));
        labelList.add("底部细进度条：" + (slimProgress ? "开启" : "关闭"));
        labelList.add("播放信息");
        labelList.add("返回详情");
        final int vodOffset = offerCast ? 1 : 0;
        choose(
                "更多",
                labelList.toArray(new String[0]),
                -1,
                i -> {
                    if (offerCast && i == 0) {
                        chooseCastDevice();
                        return;
                    }
                    switch (i - vodOffset + 1) {
                        case 1:
                            aspect();
                            break;
                        case 2:
                            tracks(3);
                            break;
                        case 3:
                            reload(true);
                            break;
                        case 4:
                            pendingResumeMs = 0;
                            if (a.playingBookmark != null) a.playingBookmark.position = 0;
                            if (a.player != null && a.prepared) {
                                recordUserSeek(0);
                                a.player.seekTo(0);
                                a.player.start();
                                a.playing = true;
                            } else {
                                a.resumeAt = -1;
                                reload(false);
                            }
                            break;
                        case 5:
                            if (!step(-1)) message("已经是第一集。");
                            break;
                        case 6:
                            choose(
                                    "本片自动跳过（独立记录）",
                                    new String[] {
                                        a.isTvDevice()
                                                ? "片头 · 标记与旧记录"
                                                : "本片片头 · "
                                                        + skipLabel(getVideoIntro(a, site, video)),
                                        a.isTvDevice()
                                                ? "片尾 · 标记与旧记录"
                                                : "本片片尾 · "
                                                        + skipLabel(getVideoOutro(a, site, video))
                                    },
                                    -1,
                                    n -> skip(n == 0));
                            break;
                        case 7:
                            sleepTimerMenu();
                            break;
                        case 8:
                            danmaku();
                            break;
                        case 9:
                            if (modernTv) decoderMenu();
                            else soundEffect();
                            break;
                        case 10:
                            pictureEffect();
                            break;
                        case 11:
                            repeat();
                            break;
                        case 12:
                            a.prefs
                                    .edit()
                                    .putBoolean(
                                            Prefs.AUTO_NEXT,
                                            !a.prefs.getBoolean(Prefs.AUTO_NEXT, true))
                                    .apply();
                            break;
                        case 13:
                            a.prefs.edit().putBoolean(clockKey, !alwaysClock).apply();
                            if (a.playerChrome != null) a.playerChrome.syncClockViews();
                            break;
                        case 14:
                            boolean nextSlim = !slimProgress;
                            if (a.isTvDevice()) {
                                PlayerHudPrefs.setSlimProgressEnabled(a, nextSlim);
                            } else {
                                PlayerHudPrefs.setUnifiedSlimProgressEnabled(
                                        a, a.mobilePrefs(), nextSlim);
                            }
                            if (a.mobilePlayerOverlay != null) {
                                a.mobilePlayerOverlay.syncControlsVisibility();
                            }
                            if (a.playerChrome != null) a.playerChrome.update();
                            a.toast(nextSlim ? "已开启播放中底部细进度条" : "已关闭播放中底部细进度条");
                            break;
                        case 15:
                            message(
                                    a.player == null
                                            ? "播放器尚未准备好。"
                                            : a.player.playbackInfo()
                                                    + "\n"
                                                    + surface.outputName());
                            break;
                        case 16:
                            clearSleepTimerOnLeave();
                            a.leavePlayback();
                            break;
                    }
                });
    }

    void updateLabels() {
        float rate = a.prefs.getFloat(Prefs.PLAY_SPEED, 1f);
        Button speedBtn = buttons.get("speed");
        if (speedBtn != null) {
            if (speedBtn instanceof ModernIconButton) {
                speedBtn.setContentDescription(
                        Math.abs(rate - 1f) < 0.01f ? "倍速" : "倍速 " + rate + "×");
            } else if (a.isTvDevice()) {
                speedBtn.setText(Math.abs(rate - 1f) < 0.01f ? "倍速" : rate + "×");
            } else {
                speedBtn.setText(rate + "×");
            }
        }
        Button introBtn = buttons.get("skip-intro-tool");
        if (introBtn != null) {
            int s = getVideoIntro(a, site, video);
            if (a.isTvDevice()) {
                String fmt = s > 0 ? PlaybackController.formatTime(s * 1000) : "";
                introBtn.setContentDescription(
                        s > 0 ? ("片头 " + fmt + " · 单击设当前 / 双击编辑") : "片头 · 单击设当前 / 双击编辑");
                if (!(introBtn instanceof ModernIconButton)) {
                    introBtn.setText(s > 0 ? "片头 " + fmt : "片头");
                }
                introBtn.invalidate();
            } else if (introBtn instanceof ModernIconButton) {
                introBtn.setContentDescription(s > 0 ? "片头 " + s + "s" : "片头");
                introBtn.invalidate();
            } else {
                introBtn.setText(s > 0 ? s + "s" : "片头");
            }
        }
        Button outroBtn = buttons.get("skip-outro-tool");
        if (outroBtn != null) {
            int s = getVideoOutro(a, site, video);
            if (a.isTvDevice()) {
                String fmt = s > 0 ? PlaybackController.formatTime(s * 1000) : "";
                outroBtn.setContentDescription(
                        s > 0 ? ("片尾 结束前 " + fmt + " · 单击设当前 / 双击编辑") : "片尾 · 单击设当前 / 双击编辑");
                if (!(outroBtn instanceof ModernIconButton)) {
                    outroBtn.setText(s > 0 ? "片尾 " + fmt : "片尾");
                }
                outroBtn.invalidate();
            } else if (outroBtn instanceof ModernIconButton) {
                outroBtn.setContentDescription(s > 0 ? "片尾 " + s + "s" : "片尾");
                outroBtn.invalidate();
            } else {
                outroBtn.setText(s > 0 ? s + "s" : "片尾");
            }
        }
        Button decBtn = buttons.get("decoder");
        String engineLabel;
        if (a.player != null) {
            engineLabel = a.player.activeEngineShortLabel();
        } else {
            int eng = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
            engineLabel = eng == 3 ? "MPV" : (eng == 2 ? "IJK" : (eng == 1 ? "系统" : "Media3"));
        }
        if (decBtn != null) {
            decBtn.setText(engineLabel);
        }
        if (mobileSpeedLabel != null) {
            boolean customSpeed = Math.abs(rate - 1f) >= 0.01f;
            mobileSpeedLabel.setText(customSpeed ? (rate + "×") : "倍速");
            if (mobileSpeedPill != null) {
                int accent = MobileTheme.of(a).accent;
                GradientDrawable spBg =
                        a.bg(customSpeed ? MobileTheme.withAlpha(accent, 0x42) : 0x26FFFFFF, 999);
                spBg.setStroke(
                        MobileTheme.hairlinePx(a),
                        customSpeed ? MobileTheme.withAlpha(accent, 0xAA) : 0x24FFFFFF);
                mobileSpeedPill.setBackground(spBg);
            }
        }
        if (mobileKernelLabel != null) {
            mobileKernelLabel.setText(engineLabel);
        }
        if (!a.isTvDevice() && (mobilePrevBtn != null || mobileNextBtn != null)) {
            boolean isLive = site != null && "live".equals(site.key);
            int epCount =
                    a.activeLine != null && a.activeLine.episodes != null
                            ? a.activeLine.episodes.size()
                            : 0;
            int hudToggles =
                    MobilePlayerHudButtons.clampToggles(
                            a.mobilePrefs()
                                    .getInt(
                                            Prefs.MOBILE_HUD_TOGGLES,
                                            MobilePlayerHudButtons.TOGGLE_ALL));
            boolean portraitRailActive =
                    !currentMobileLandscape
                            && a.playerChrome != null
                            && a.playerChrome.isPortraitRailShown();
            boolean showSteppers =
                    !portraitRailActive
                            && shouldShowEpisodeSteppers(isLive, epCount)
                            && MobilePlayerHudButtons.isToggleEnabled(
                                    hudToggles, MobilePlayerHudButtons.TOGGLE_LEFT_STEPPERS);
            int stepVis = showSteppers ? View.VISIBLE : View.GONE;
            if (mobilePrevBtn != null && mobilePrevBtn.getVisibility() != stepVis) {
                mobilePrevBtn.setVisibility(stepVis);
            }
            if (mobileNextBtn != null && mobileNextBtn.getVisibility() != stepVis) {
                mobileNextBtn.setVisibility(stepVis);
            }
        }
        syncMobileDanmakuCapsule();
        if (!a.isTvDevice() && timeline != null) {
            timeline.invalidate();
        }
        if (!a.isTvDevice() && a.playerChrome != null) {
            a.playerChrome.refreshMobileHeaderBadges();
        }
        if (!a.isTvDevice() && a.foldableTabletop != null) {
            a.foldableTabletop.syncDynamicStates();
        }
        if (a.isTvDevice() && activeTooltipButton != null && activeTooltipButton.hasFocus()) {
            refreshTooltipForCurrentFocus();
        }
    }

    String skipLabel(int seconds) {
        return seconds == 0 ? "关闭" : a.time(seconds * 1000);
    }

    void applyExternalDanmaku(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return;
        String candidate = rawUrl.trim();
        if (candidate.startsWith("[") || candidate.startsWith("{")) {
            try {
                org.json.JSONObject wrapper = new org.json.JSONObject().put("danmaku", candidate);
                String extracted = MediaOptions.extractDanmakuUrl(wrapper);
                if (!extracted.isEmpty()) candidate = extracted;
            } catch (Exception ignored) {
            }
        }
        String rewritten = LocalProxy.rewrite(candidate);
        if (rewritten == null || rewritten.isEmpty()) return;
        String previous = resolved.media.optString("danmaku");
        try {
            resolved.media.put("danmaku", rewritten);
        } catch (Exception ignored) {
        }
        if (a.prefs.getBoolean(Prefs.DANMAKU_DEFAULT, true)
                && (!danmakuLoaded || !rewritten.equals(previous))) {
            closeSegmentedDanmuSession();
            danmaku.enabled(true);
            danmaku.load(
                    rewritten,
                    DanmakuView.sanitizeDanmakuHeaders(rewritten, resolved.url, resolved.headers),
                    new DanmakuView.Listener() {
                        public void loaded(int count) {
                            danmakuLoaded = count > 0;
                            if (count > 0) a.toast("已加载 " + count + " 条弹幕");
                        }

                        public void error(String message) {
                            danmakuLoaded = false;
                            if (!a.isLive() && !a.isCast()) {
                                DanmuSettingsPanel.DanmuConfig dmCfg =
                                        DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
                                if (dmCfg.enabled && !dmCfg.serverUrls.isEmpty()) {
                                    startSegmentedDanmuSession(dmCfg, false);
                                }
                            }
                        }
                    });
        }
    }

    private List<String> collectResolvedDanmakuUrls() {
        LinkedHashSet<String> out = new LinkedHashSet<>();
        if (resolved != null && resolved.media != null) {
            org.json.JSONArray list = resolved.media.optJSONArray("danmakuList");
            if (list != null) {
                for (int i = 0; i < list.length(); i++) {
                    String u = list.optString(i, "").trim();
                    if (!u.isEmpty()) out.add(u);
                }
            }
            String primary = resolved.media.optString("danmaku", "").trim();
            if (!primary.isEmpty()) out.add(primary);
        }
        return new ArrayList<>(out);
    }

    private void loadDanmakuCandidateChain(
            final List<String> candidates, final int index, final boolean showUserError) {
        if (candidates == null || index >= candidates.size()) {
            danmakuLoaded = false;
            if (!a.isLive() && !a.isCast()) {
                DanmuSettingsPanel.DanmuConfig dmCfg =
                        DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
                danmaku.applyConfig(dmCfg);
                if (dmCfg.enabled && !dmCfg.serverUrls.isEmpty()) {
                    startSegmentedDanmuSession(dmCfg, showUserError);
                    return;
                }
            }
            if (showUserError) {
                message("当前片源暂未返回可用弹幕，可在「弹幕设置」配置自定义弹幕服务或导入本地 XML / JSON 文件。");
            }
            return;
        }
        String dmUrl = candidates.get(index);
        danmaku.enabled(true);
        danmaku.load(
                dmUrl,
                DanmakuView.sanitizeDanmakuHeaders(dmUrl, resolved.url, resolved.headers),
                new DanmakuView.Listener() {
                    public void loaded(int count) {
                        if (count > 0) {
                            danmakuLoaded = true;
                            a.toast("已加载 " + count + " 条弹幕");
                        } else {
                            loadDanmakuCandidateChain(candidates, index + 1, showUserError);
                        }
                    }

                    public void error(String message) {
                        loadDanmakuCandidateChain(candidates, index + 1, showUserError);
                    }
                });
    }

    private SubtitlePreferenceStore.Selection readSeriesSubtitlePreference() {
        if (site == null || "live".equals(site.key)) return null;
        String videoKey = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        if (videoKey.isEmpty()) return null;
        if (a.privateMode) {
            return SubtitlePreferenceStore.getPrivate(site.key, videoKey);
        }
        if (a.prefs == null) return null;
        return SubtitlePreferenceStore.read(
                a.prefs.getString(Prefs.VIDEO_SUBTITLE_RECORDS, "[]"), site.key, videoKey);
    }

    private void saveSeriesSubtitlePreference(int trackIndex, String rawLabel) {
        if (site == null || "live".equals(site.key)) return;
        String videoKey = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        if (videoKey.isEmpty()) return;
        SubtitlePreferenceStore.Selection sel =
                trackIndex == -2
                        ? new SubtitlePreferenceStore.Selection(true, -2, "")
                        : new SubtitlePreferenceStore.Selection(false, trackIndex, rawLabel);
        if (a.privateMode) {
            SubtitlePreferenceStore.setPrivate(site.key, videoKey, sel);
            return;
        }
        if (a.prefs == null) return;
        String updated =
                SubtitlePreferenceStore.write(
                        a.prefs.getString(Prefs.VIDEO_SUBTITLE_RECORDS, "[]"),
                        site.key,
                        videoKey,
                        sel);
        a.prefs.edit().putString(Prefs.VIDEO_SUBTITLE_RECORDS, updated).apply();
    }

    /**
     * Pure-JVM subtitle track-switch cancellation guard: cancels active AI translation whenever
     * subtitles are turned off or the chosen track is NOT an actual app-generated AI subtitle track
     * (even if a source-provided track shares the "AI " prefix or identical display name).
     */
    static boolean shouldCancelAiTranslationOnTrackSelect(
            int trackIndex, boolean isAppGeneratedAiTrack) {
        return trackIndex == -2 || !isAppGeneratedAiTrack;
    }

    private boolean isSelectingAppGeneratedAiTrack(int trackIndex) {
        return trackIndex >= 0
                && a.player != null
                && a.player.isAppGeneratedAiSubtitleTrack(trackIndex);
    }

    void selectAndRememberSubtitle(int trackIndex, String rawLabel) {
        boolean selectingAppAiTrack = isSelectingAppGeneratedAiTrack(trackIndex);
        if (shouldCancelAiTranslationOnTrackSelect(trackIndex, selectingAppAiTrack)) {
            AiSubtitleTranslator.cancelActiveTranslation();
            if (a.player != null) {
                a.player.cancelPendingSubtitleMount();
            }
        }
        clearLiveAiSubtitles();
        subtitlePrefAppliedForEpisode = true;
        if (a.player != null && a.prepared) {
            a.player.selectTrack(3, trackIndex);
        }
        saveSeriesSubtitlePreference(trackIndex, rawLabel);
    }

    private SubtitlePreferenceStore.Selection readSeriesAudioPreference() {
        if (site == null || "live".equals(site.key)) return null;
        String videoKey = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        if (videoKey.isEmpty()) return null;
        if (a.privateMode) {
            return SubtitlePreferenceStore.getPrivateAudio(site.key, videoKey);
        }
        if (a.prefs == null) return null;
        return SubtitlePreferenceStore.read(
                a.prefs.getString(Prefs.VIDEO_AUDIO_RECORDS, "[]"), site.key, videoKey);
    }

    private void saveSeriesAudioPreference(int trackIndex, String rawLabel) {
        if (site == null || "live".equals(site.key)) return;
        String videoKey = VideoSkipStore.videoKeyFrom(video, a.activeEpisode);
        if (videoKey.isEmpty()) return;
        if (trackIndex < 0) {
            if (a.privateMode) {
                SubtitlePreferenceStore.removePrivateAudio(site.key, videoKey);
            } else if (a.prefs != null) {
                String updated =
                        SubtitlePreferenceStore.remove(
                                a.prefs.getString(Prefs.VIDEO_AUDIO_RECORDS, "[]"),
                                site.key,
                                videoKey);
                a.prefs.edit().putString(Prefs.VIDEO_AUDIO_RECORDS, updated).apply();
            }
            return;
        }
        SubtitlePreferenceStore.Selection sel =
                new SubtitlePreferenceStore.Selection(false, trackIndex, rawLabel);
        if (a.privateMode) {
            SubtitlePreferenceStore.setPrivateAudio(site.key, videoKey, sel);
            return;
        }
        if (a.prefs == null) return;
        String updated =
                SubtitlePreferenceStore.write(
                        a.prefs.getString(Prefs.VIDEO_AUDIO_RECORDS, "[]"),
                        site.key,
                        videoKey,
                        sel);
        a.prefs.edit().putString(Prefs.VIDEO_AUDIO_RECORDS, updated).apply();
    }

    void selectAndRememberAudio(int trackIndex, String rawLabel) {
        audioPrefAppliedForEpisode = true;
        saveSeriesAudioPreference(trackIndex, rawLabel);
        if (a.player != null && a.prepared) {
            a.player.selectTrack(1, trackIndex);
            if (trackIndex < 0) {
                audioPrefAppliedForEpisode = false;
                applyPreferredAudioIfNeeded();
            }
        }
    }

    void onPlayerTextTracksChanged() {
        applyRememberedSubtitleIfNeeded();
    }

    void onPlayerAudioTracksChanged() {
        applyPreferredAudioIfNeeded();
    }

    private void applyRememberedSubtitleIfNeeded() {
        if (subtitlePrefAppliedForEpisode
                || a.player == null
                || !a.prepared
                || site == null
                || "live".equals(site.key)) return;
        SubtitlePreferenceStore.Selection saved = readSeriesSubtitlePreference();
        if (saved != null && saved.disabled) {
            subtitlePrefAppliedForEpisode = true;
            a.player.selectTrack(3, -2);
            return;
        }
        List<String> labels = a.player.trackLabels(3);
        if (labels == null || labels.isEmpty()) {
            // Tracks may arrive asynchronously after onPrepared (e.g. MKV parse / external SRT).
            return;
        }
        if (saved != null) {
            int matched = SubtitlePreferenceStore.matchTrackIndex(saved, labels);
            if (matched >= 0) {
                subtitlePrefAppliedForEpisode = true;
                String current = labels.get(matched);
                if (current == null || !current.trim().startsWith("✓")) {
                    a.player.selectTrack(3, matched);
                }
            }
            return;
        }
        // First open of a series without saved preference: automatically pick the best Chinese
        // subtitle so multi-language MKV / Web-DL releases do not require manual switching.
        subtitlePrefAppliedForEpisode = true;
        int autoSub = SubtitlePreferenceStore.pickBestSubtitleTrack(labels);
        if (autoSub >= 0) {
            a.player.selectTrack(3, autoSub);
        }
    }

    private void applyPreferredAudioIfNeeded() {
        if (audioPrefAppliedForEpisode
                || a.player == null
                || !a.prepared
                || site == null
                || "live".equals(site.key)) return;
        List<String> labels = a.player.trackLabels(1);
        if (labels == null || labels.isEmpty()) {
            return;
        }
        SubtitlePreferenceStore.Selection saved = readSeriesAudioPreference();
        if (saved != null && !saved.disabled) {
            int matched = SubtitlePreferenceStore.matchTrackIndex(saved, labels);
            if (matched >= 0) {
                audioPrefAppliedForEpisode = true;
                String current = labels.get(matched);
                if (current == null || !current.trim().startsWith("✓")) {
                    a.player.selectTrack(1, matched);
                }
                return;
            }
        }
        audioPrefAppliedForEpisode = true;
        int prefMode =
                a.prefs != null
                        ? a.prefs.getInt(
                                Prefs.AUDIO_TRACK_PREFERENCE,
                                SubtitlePreferenceStore.AUDIO_PREF_SMART)
                        : SubtitlePreferenceStore.AUDIO_PREF_SMART;
        int autoAudio = SubtitlePreferenceStore.pickBestAudioTrack(labels, prefMode);
        if (autoAudio >= 0) {
            a.player.selectTrack(1, autoAudio);
        }
    }

    void prepared() {
        prepared(false);
    }

    void prepared(boolean skipInitialSeek) {
        resetEpisodeTransientState();
        if (a.isTvDevice() && !a.isLive() && !a.isCast()) {
            markerObservedPlayer = a.player;
            final MoviePlayer owner = markerObservedPlayer;
            owner.setOnSeekPositionListener(
                    (player, actualPosition) -> {
                        if (a.playbackControls == this
                                && a.player == owner
                                && player == owner
                                && markerObservedPlayer == owner)
                            markerTail.observe(actualPosition);
                    });
        }
        if (a.player == null) return;
        updateLabels();
        if (resolved.media.optString("danmaku").isEmpty()) {
            String recentDm = CspEngine.consumeRecentPluginDanmaku(25000L);
            if (!recentDm.isEmpty()) {
                applyExternalDanmaku(recentDm);
            }
        }
        List<String> dmCandidates = collectResolvedDanmakuUrls();
        boolean defaultDanmuOn = a.prefs.getBoolean(Prefs.DANMAKU_DEFAULT, true);
        if (defaultDanmuOn && !danmakuLoaded && !dmCandidates.isEmpty()) {
            loadDanmakuCandidateChain(dmCandidates, 0, false);
        } else if (!danmakuLoaded && !a.isLive() && !a.isCast()) {
            DanmuSettingsPanel.DanmuConfig dmCfg = DanmuSettingsPanel.loadConfig(a, a.isTvDevice());
            if (!dmCfg.enabled
                    && defaultDanmuOn
                    && !a.isTvDevice()
                    && !dmCfg.serverUrls.isEmpty()
                    && !a.prefs.contains(DanmuSettingsPanel.KEY_ENABLED)) {
                DanmuSettingsPanel.DanmuConfig.Builder b = dmCfg.toBuilder();
                b.enabled = true;
                dmCfg = b.build();
                DanmuSettingsPanel.saveConfig(a, dmCfg);
            }
            danmaku.applyConfig(dmCfg);
            applyMobileDanmakuStyle();
            if (dmCfg.enabled && !dmCfg.serverUrls.isEmpty()) {
                startSegmentedDanmuSession(dmCfg, false);
            }
        }
        if (danmuMountHook != null) {
            danmuMountHook.run();
        }
        PlaybackEffects.picture(surface, a.prefs.getInt(Prefs.PICTURE_EFFECT, 0));
        try {
            effects.audio(a.player.getAudioSessionId(), a.prefs.getInt(Prefs.AUDIO_EFFECT, 0));
            int boost = a.prefs.getInt(Prefs.LOUDNESS_BOOST, 0);
            if (a.player instanceof MpvPlayer) {
                ((MpvPlayer) a.player).applyLoudnessBoost(boost);
            } else {
                effects.applyLoudness(a.player.getAudioSessionId(), boost);
            }
        } catch (Throwable ignored) {
        }
        int duration = a.player.getDuration();
        if (duration <= 0 && a.playingBookmark != null && a.playingBookmark.duration > 0) {
            duration = a.playingBookmark.duration;
        }
        timeline.setEnabled(duration > 0);
        timeline.setMax(duration > 0 ? duration : 100);
        if (duration <= 0) timeline.setProgress(0);
        timeline.setKeyProgressIncrement(15000);
        if (skipInitialSeek) {
            a.resumeAt = 0;
            pendingResumeMs = 0;
            int curPos = Math.max(0, a.player.getCurrentPosition());
            if (duration > 0) {
                timeline.setProgress(Math.min(curPos, duration));
            }
        } else {
            boolean explicitRestart = a.resumeAt < 0;
            boolean historyResume = a.resumeAt > 0;
            int seek =
                    ("live".equals(site.key) || explicitRestart)
                            ? 0
                            : historyResume ? a.resumeAt : introPosition(a.player.getDuration());
            a.resumeAt = 0;
            if (seek > 0) {
                if (duration > 0) {
                    if (seek < duration - 1000) {
                        pendingResumeMs = 0;
                        if (!historyResume
                                && !a.miniMode
                                && skipCountdownPill != null
                                && PlayerHudPrefs.isSkipCountdownEnabled(a)) {
                            pendingIntroSkipMs = seek;
                            boolean hasModalDialog =
                                    activeDialog != null && activeDialog.isShowing();
                            if (canRunSkipCountdown()) {
                                skipCountdownPill.start(
                                        true, seek, !a.controlsVisible, hasModalDialog);
                            }
                        } else {
                            recordUserSeek(seek);
                            a.player.seekTo(seek);
                        }
                    }
                } else {
                    pendingResumeMs = seek;
                }
            }
        }
        if ("live".equals(site.key)) {
            a.player.setSpeed(1.0f);
        } else {
            float speed = a.prefs.getFloat(Prefs.PLAY_SPEED, 1);
            a.player.setSpeed(speed);
            onDanmuPlaySpeedChanged(speed);
            a.player.setRepeatOne(
                    a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 1
                            && (a.isTvDevice()
                                    ? outroPosition(duration) == 0
                                    : getVideoOutro(a, site, video) == 0));
        }
        syncModernActionVisibility();
        refreshPlayPauseGlyph();
        syncMobileDanmakuCapsule();
        applyRememberedSubtitleIfNeeded();
        applyPreferredAudioIfNeeded();
        if ((!subtitlePrefAppliedForEpisode || !audioPrefAppliedForEpisode) && a.ui != null) {
            final MoviePlayer owner = a.player;
            a.ui.postDelayed(
                    () -> {
                        if (a.playbackControls == this && a.player == owner && a.prepared) {
                            applyRememberedSubtitleIfNeeded();
                            applyPreferredAudioIfNeeded();
                        }
                    },
                    750L);
        }
        maybeShowFirstPlayGestureHint();
    }

    private void tickSleepTimer() {
        if (!SESSION_SLEEP_TIMER.isActive()) {
            hideSleepWarning();
            return;
        }
        long now = android.os.SystemClock.uptimeMillis();
        if (SESSION_SLEEP_TIMER.tick(now)) {
            triggerSleepExpiry();
            return;
        }
        if (sleepWarningPill != null) {
            if (SESSION_SLEEP_TIMER.shouldShowPreExpiryWarning(now)) {
                boolean wasShowing = sleepWarningPill.isShowing();
                long secLeft = (SESSION_SLEEP_TIMER.remainingMs(now) + 999L) / 1000L;
                sleepWarningPill.showCountdownSeconds(secLeft);
                if (!wasShowing) {
                    syncSleepWarningTvFocusLinks(true);
                    if (a.isTvDevice()
                            && !dialogOpen
                            && (activeDialog == null || !activeDialog.isShowing())
                            && a.markerHost == null
                            && !a.seekGesture.active
                            && (skipCountdownPill == null || !skipCountdownPill.isActive())) {
                        if (!a.controlsVisible) {
                            a.showControls(true);
                        }
                        sleepWarningPill.requestInitialTvFocus();
                    }
                }
            } else {
                hideSleepWarning();
            }
        }
    }

    void tick() {
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.syncRuntimeState();
        }
        syncDanmuPlaybackState();
        syncSkipCountdownLifecycle();
        tickSleepTimer();
        if (a.isTvDevice() && (a.markerHost != null || a.seekGesture.active)) return;
        if ("live".equals(site.key)) return;
        if (a.player == null || !a.prepared || isUserSeeking()) return;
        int duration = a.player.getDuration();
        if (duration <= 0 && a.playingBookmark != null && a.playingBookmark.duration > 0) {
            duration = a.playingBookmark.duration;
        }
        if (pendingResumeMs > 0 && duration > 0) {
            int target = pendingResumeMs;
            pendingResumeMs = 0;
            if (target < duration - 1000
                    && a.player.getCurrentPosition() < Math.min(target - 2000, 5000)) {
                recordUserSeek(target);
                a.player.seekTo(target);
            }
        }
        int actualPosition = a.player.getCurrentPosition();
        renderLiveAiSubtitleAt(actualPosition);
        reconcileDetachedSegmentedDanmuSession();
        if (danmuSegmentCache != null && danmaku.enabled && danmaku.hasSegmentCache()) {
            danmuSegmentCache.onPlaybackTick(actualPosition, a.player.isPlaying());
        }
        int position = displayPosition(actualPosition);
        if (a.controlsVisible) {
            syncTimelineView(position, duration);
        }
        if (pendingIntroSkipMs > 0 && duration > 0) {
            if (actualPosition >= pendingIntroSkipMs - 1000
                    || pendingIntroSkipMs >= duration - 1000) {
                pendingIntroSkipMs = 0;
            } else if (skipCountdownPill != null
                    && !skipCountdownPill.isActive()
                    && PlayerHudPrefs.isSkipCountdownEnabled(a)
                    && canRunSkipCountdown()) {
                boolean hasModalDialog = activeDialog != null && activeDialog.isShowing();
                skipCountdownPill.start(
                        true, pendingIntroSkipMs, !a.controlsVisible, hasModalDialog);
            }
        }
        long tailNode = outroPosition(duration);
        markerTail.node(tailNode);
        markerTail.observe(actualPosition);
        if (!transitioning
                && !outroSkipCancelledForEpisode
                && canRunSkipCountdown()
                && duration > 0
                && tailNode > 0
                && tailNode < duration
                && (a.isTvDevice() ? markerTail.take(actualPosition) : position >= tailNode)) {
            if (!a.miniMode
                    && skipCountdownPill != null
                    && PlayerHudPrefs.isSkipCountdownEnabled(a)) {
                if (!skipCountdownPill.isActive()) {
                    boolean hasModalDialog = activeDialog != null && activeDialog.isShowing();
                    skipCountdownPill.start(
                            false, (int) tailNode, !a.controlsVisible, hasModalDialog);
                }
            } else {
                executeSkipAction(false, (int) tailNode);
            }
        }
    }

    void completed() {
        if (SESSION_SLEEP_TIMER.onEpisodeCompleted()) {
            triggerSleepExpiry();
            return;
        }
        if (!transitioning
                && (a.prefs.getBoolean(Prefs.AUTO_NEXT, true)
                        || a.prefs.getInt(Prefs.REPEAT_MODE, 0) == 2)
                && step(1)) return;
        a.showControls(true);
        a.playStatus.setText("播放结束 · 按确认重播");
    }

    void resize(int width, int height) {
        videoWidth = width;
        videoHeight = height;
        if (a.playerChrome != null) a.playerChrome.resolution(width, height);
        if (width <= 0 || height <= 0 || a.playbackLayer.getWidth() == 0) return;
        int w = a.playbackLayer.getWidth();
        int rawH = a.playbackLayer.getHeight();
        int h =
                !a.isTvDevice() && a.foldableTabletop != null
                        ? Math.max(1, a.foldableTabletop.effectiveVideoStageHeight(rawH))
                        : rawH;
        int mode = a.prefs.getInt(Prefs.ASPECT, 0);
        float ratio = mode == 2 ? 16f / 9 : mode == 3 ? 4f / 3 : (float) width / height;
        if (mode != 1) {
            if (mode == 4) {
                if ((float) w / h > ratio) h = Math.round(w / ratio);
                else w = Math.round(h * ratio);
            } else if ((float) w / h > ratio) w = Math.round(h * ratio);
            else h = Math.round(w / ratio);
        }
        surface.setLayoutParams(new FrameLayout.LayoutParams(w, h, Gravity.CENTER));
    }

    private void syncTimelineView(int position, int duration) {
        if (duration > 0) {
            if (!timeline.isEnabled()) timeline.setEnabled(true);
            int max = Math.max(duration, position);
            if (timeline.getMax() != max) timeline.setMax(max);
            int clamped = Math.max(0, Math.min(position, max));
            if (timeline.getProgress() != clamped) timeline.setProgress(clamped);
        } else {
            if (timeline.isEnabled()) timeline.setEnabled(false);
            if (timeline.getMax() != 100) timeline.setMax(100);
            if (timeline.getProgress() != 0) timeline.setProgress(0);
        }
    }

    void visible(boolean visible) {
        if (visible
                && a.player != null
                && a.prepared
                && !isUserSeeking()
                && !"live".equals(site.key)) {
            int dur = a.player.getDuration();
            if (dur <= 0 && a.playingBookmark != null && a.playingBookmark.duration > 0) {
                dur = a.playingBookmark.duration;
            }
            int pos = displayPosition(a.player.getCurrentPosition());
            syncTimelineView(pos, dur);
        }
        if (a.isTvDevice()
                && visible
                && !lastControlsVisibleForSkip
                && skipCountdownPill != null
                && skipCountdownPill.isActive()) {
            skipCountdownPill.onExternalControlsShown();
        }
        lastControlsVisibleForSkip = visible;
        int bottomDp = Prefs.clampSubtitleBottom(a.prefs.getInt(Prefs.SUBTITLE_BOTTOM, 24));
        int basePx = a.dp(bottomDp);
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) subtitle.getLayoutParams();
        if (lp.bottomMargin != basePx) {
            lp.bottomMargin = basePx;
            subtitle.setLayoutParams(lp);
        }
        boolean progressOnly = a.playerChrome != null && a.playerChrome.progressOnlyMode;
        if (a.isTvDevice()) {
            if (!visible || progressOnly || dialogOpen || a.miniMode) {
                hideButtonTooltip(true);
            } else {
                refreshTooltipForCurrentFocus();
            }
        }
        if (subtitle.isPreviewActive()) {
            subtitle.animate().cancel();
            subtitle.setTranslationY(0f);
            return;
        }
        if (!a.isTvDevice()) {
            alignMobileCaptions(visible);
            return;
        }
        int targetPx =
                visible
                        ? a.dp(
                                progressOnly
                                        ? Math.max(modernTv ? 104 : 82, bottomDp + 16)
                                        : Math.max(modernTv ? 176 : 168, bottomDp + 24))
                        : basePx;
        float targetTy = -(targetPx - basePx);
        subtitle.animate().cancel();
        if (MobileMotion.isReduced(a) || !UiCompat.isAttached(subtitle)) {
            subtitle.setTranslationY(targetTy);
        } else if (Math.abs(subtitle.getTranslationY() - targetTy) > 0.5f) {
            subtitle.animate()
                    .translationY(targetTy)
                    .setDuration(MotionTokens.DURATION_STANDARD_MS)
                    .setInterpolator(MotionTokens.createStandardInterpolator())
                    .start();
        }
    }

    private void alignMobileCaptions(boolean visible) {
        if (subtitle.isPreviewActive()) return;
        float shift = 0;
        if (visible
                && timeline != null
                && timeline.getHeight() > 0
                && timeline.isShown()
                && a.playbackLayer != null
                && subtitle.getHeight() > 0) {
            int[] bar = new int[2], layer = new int[2];
            timeline.getLocationInWindow(bar);
            a.playbackLayer.getLocationInWindow(layer);
            int trackY = bar[1] - layer[1] + timeline.getHeight() / 2;
            int textArea = subtitle.getHeight() - subtitle.delegate.getPaddingBottom();
            float naturalBottom =
                    subtitle.getTop()
                            + textArea
                            - textArea * (0.02f + subtitle.getSubtitleBottomDp() / 650f);
            shift = Math.min(0f, trackY - a.dp(8) - naturalBottom);
        }
        if (Math.abs(subtitle.getTranslationY() - shift) > 0.5f) subtitle.setTranslationY(shift);
    }
}
