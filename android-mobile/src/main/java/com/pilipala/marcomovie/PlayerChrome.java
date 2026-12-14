package com.pilipala.marcomovie;

import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.SystemClock;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.*;
import android.widget.*;
import com.pilipala.marcomovie.hud.EpisodeHoldSwitchOverlay;
import com.pilipala.marcomovie.hud.FastForwardScrubCapsule;
import com.pilipala.marcomovie.hud.PlayerHudPrefs;
import com.pilipala.marcomovie.hud.SlimProgressBar;
import com.pilipala.marcomovie.hud.StartSpecBanner;

/** Three independent floating regions with one visibility/focus owner. */
final class PlayerChrome {
    static final boolean TV_TOP_RIGHT_HUD_FRAMELESS = true;
    static final String HUD_PROGRESS_FONT_FAMILY = "sans-serif-light";
    static final String HUD_CLOCK_FONT_FAMILY = "sans-serif-condensed";
    static final float HUD_PROGRESS_SIZE_U = 12.2f;
    static final float HUD_CLOCK_SIZE_U = 16.5f;

    final MainActivity a;
    final boolean modernTv;
    final boolean isLiveStream;
    final FrameLayout overlay;
    final View topShade, bottomShade;
    final LinearLayout dock, progress, heading;
    final LinearLayout actionHost, badgeRow;
    final LinearLayout mobileSpecBadgeRow;
    final TextView shortDramaBadge;
    final LinearLayout loadingPill;
    final LinearLayout centerRow;
    final LinearLayout portraitSideRail;
    final FrameLayout portraitPrevBtn;
    final FrameLayout portraitNextBtn;
    final LinearLayout topActions;
    final LinearLayout tvTopRightHud;
    final StartSpecBanner startSpecBanner;
    final SlimProgressBar slimProgressBar;
    final FastForwardScrubCapsule tvScrubCapsule;
    final EpisodeHoldSwitchOverlay episodeHoldOverlay;

    /** Reserved empty mount slots for Wave 2 (FirstPlayGestureHint & BrandLogoLoader). */
    final FrameLayout firstPlayGestureHintSlot;

    final FrameLayout loadingIndicatorSlot;
    final BrandLogoLoaderView brandLoader;
    final TextView hudProgressView;
    final View hudDivider;
    final Button backBtn;
    final FrameLayout mobileBackBtn;
    final LinearLayout mobileTopStatusRow;
    final TextView mobileNetSpeedView;
    final TextView mobileStatusSep1;
    final MobileIcons.IconView mobileBatteryIcon;
    final TextView mobileBatteryText;
    final TextView mobileStatusSep2;
    final TextView mobileTopClockView;
    final FrameLayout mobilePipBtn;
    final FrameLayout mobileCastBtn;
    final FrameLayout mobileMoreBtn;
    final FrameLayout mobileLiveRotateBtn;
    final MobileIcons.IconView mobileLiveRotateIcon;
    final FrameLayout mobileSeekSlot;
    final TextView mobileElapsedTime;
    final TextView mobileTotalTime;
    final FrameLayout mobileRotateBtn;
    final MobileIcons.IconView mobileRotateIcon;
    final FrameLayout lockBtn;
    final LinearLayout unlockPill;
    final View rewindBtn, forwardBtn;
    final TextView loadingText,
            loadingSubText,
            episodeLabel,
            titleView,
            seekHint,
            wallClock,
            persistentClock,
            cardTitleView;
    final Button fsBtn;
    final StateGlyph state;
    final TextView resolution;
    final Cms.Video chromeVideo;
    boolean loading = true;
    boolean progressOnlyMode = false;
    boolean hdrSurfaceActive = false;
    boolean unlockPillShown = false;
    private boolean loadingPillShown = true;
    private int mobileHudAnimGen = 0;
    private boolean portraitRailShown = false;
    final Rect windowInsets = new Rect();
    boolean layoutPending;
    String lastBadgeSignature = "";
    String lastMobileSpecSignature = "";
    String lastWallClock = "";
    String lastPersistentClockText = "";
    String lastWallClockText = "";
    String lastHudProgressKey = "";
    java.util.List<StartSpecBanner.Badge> latestMobileSpecBadges =
            java.util.Collections.emptyList();

    static float modernUnit(MainActivity a) {
        int w = Math.max(1, a.windowWidth());
        int h = Math.max(1, a.windowHeight());
        return Math.min(Math.max(w, h) / 960f, Math.min(w, h) / 540f);
    }

    static int vp(MainActivity a, float v) {
        return Math.max(1, Math.round(v * modernUnit(a)));
    }

    private GradientDrawable chromeSurface(int color, float radiusDp, int strokeColor) {
        GradientDrawable d = a.bg(color, radiusDp);
        if (strokeColor != 0) {
            d.setStroke(Math.max(1, a.dp(1)), strokeColor);
        }
        return d;
    }

    private GradientDrawable modernSurface(int color, float radiusU, int strokeColor) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(modernUnit(a) * radiusU);
        if (strokeColor != 0) {
            d.setStroke(Math.max(1, Math.round(modernUnit(a) * .75f)), strokeColor);
        }
        return d;
    }

    private String formatWallTime() {
        return String.valueOf(
                android.text.format.DateFormat.format("HH:mm", System.currentTimeMillis()));
    }

    private CharSequence styledWallTime(String raw) {
        if (raw == null) return "";
        int colon = raw.indexOf(':');
        if (colon < 0) return raw;
        android.text.SpannableString sp = new android.text.SpannableString(raw);
        sp.setSpan(
                new android.text.style.ReplacementSpan() {
                    @Override
                    public int getSize(
                            Paint paint,
                            CharSequence text,
                            int start,
                            int end,
                            Paint.FontMetricsInt fm) {
                        return Math.round(paint.measureText(":") * 1.15f);
                    }

                    @Override
                    public void draw(
                            Canvas canvas,
                            CharSequence text,
                            int start,
                            int end,
                            float x,
                            int top,
                            int y,
                            int bottom,
                            Paint paint) {
                        float w = Math.round(paint.measureText(":") * 1.15f);
                        float cx = x + w * .5f;
                        float capH = -paint.ascent() * .74f;
                        float cy = y - capH * .5f;
                        float gap = capH * .24f;
                        float r = Math.max(1.2f, paint.getTextSize() * .058f);
                        Paint.Style prevStyle = paint.getStyle();
                        paint.setStyle(Paint.Style.FILL);
                        canvas.drawCircle(cx, cy - gap, r, paint);
                        canvas.drawCircle(cx, cy + gap, r, paint);
                        paint.setStyle(prevStyle);
                    }
                },
                colon,
                colon + 1,
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        return sp;
    }

    static CharSequence formatTvHudProgress(String elapsed, String total) {
        if (elapsed == null || elapsed.isEmpty()) return "";
        if (total == null || total.isEmpty()) return elapsed;
        String raw = elapsed + "/" + total;
        final int slash = elapsed.length();
        android.text.SpannableString sp = new android.text.SpannableString(raw);
        sp.setSpan(
                new android.text.style.ForegroundColorSpan(0xe2eaf6ff),
                0,
                slash,
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        sp.setSpan(
                new android.text.style.ReplacementSpan() {
                    @Override
                    public int getSize(
                            Paint paint,
                            CharSequence text,
                            int start,
                            int end,
                            Paint.FontMetricsInt fm) {
                        return Math.round(paint.measureText("/") + paint.measureText("0") * 0.62f);
                    }

                    @Override
                    public void draw(
                            Canvas canvas,
                            CharSequence text,
                            int start,
                            int end,
                            float x,
                            int top,
                            int y,
                            int bottom,
                            Paint paint) {
                        int prevColor = paint.getColor();
                        paint.setColor(0x68c4d0e2);
                        float totalW =
                                Math.round(paint.measureText("/") + paint.measureText("0") * 0.62f);
                        float sw = paint.measureText("/");
                        canvas.drawText("/", x + (totalW - sw) * 0.5f, y, paint);
                        paint.setColor(prevColor);
                    }
                },
                slash,
                slash + 1,
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        sp.setSpan(
                new android.text.style.ForegroundColorSpan(0xa0c8d4e6),
                slash + 1,
                raw.length(),
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        return sp;
    }

    private String formatCardTitle(Cms.Video video, Cms.Episode episode) {
        String base = video != null && video.title != null ? video.title.trim() : "";
        String ep = episode != null && episode.name != null ? episode.name.trim() : "";
        boolean multi =
                a.activeLine != null
                        && a.activeLine.episodes != null
                        && a.activeLine.episodes.size() > 1;
        if (!ep.isEmpty() && !ep.equalsIgnoreCase(base)) {
            if (multi
                    || (!"正片".equals(ep)
                            && !"HD".equalsIgnoreCase(ep)
                            && !"4K".equalsIgnoreCase(ep)
                            && !"1080P".equalsIgnoreCase(ep)
                            && !"超清".equals(ep))) {
                return base.isEmpty() ? ep : base + " · " + ep;
            }
        }
        return base.isEmpty() ? ep : base;
    }

    private void renderBadgePills(java.util.List<String> badges) {
        if (badgeRow == null) return;
        float u = modernUnit(a);
        StringBuilder sig = new StringBuilder();
        sig.append(Math.round(u * 100)).append(':');
        for (int i = 0; i < badges.size(); i++) {
            if (i > 0) sig.append('|');
            sig.append(badges.get(i));
        }
        String nextSig = sig.toString();
        if (nextSig.equals(lastBadgeSignature)) return;
        lastBadgeSignature = nextSig;
        badgeRow.removeAllViews();
        for (int i = 0; i < badges.size(); i++) {
            String label = badges.get(i);
            if (label == null || label.isEmpty()) continue;
            TextView pill = a.text(label, 9f, 0xffcfd6e2);
            pill.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 8.8f);
            pill.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            if (android.os.Build.VERSION.SDK_INT >= 21) {
                pill.setLetterSpacing(0.03f);
            }
            pill.setSingleLine(true);
            pill.setIncludeFontPadding(false);
            pill.setGravity(Gravity.CENTER);
            pill.setPadding(
                    Math.round(u * 6.5f),
                    Math.round(u * 2.2f),
                    Math.round(u * 6.5f),
                    Math.round(u * 2.2f));
            String upper = label.toUpperCase(java.util.Locale.ROOT);
            int fillArgb = 0x1cffffff;
            int strokeArgb = 0x22ffffff;
            int textArgb = 0xffcfd6e2;
            if (upper.contains("DOLBY VISION")
                    || upper.startsWith("DOLBY P")
                    || upper.contains("DV ·")) {
                fillArgb = 0x385e5ce6;
                strokeArgb = 0x80bf5af2;
                textArgb = 0xffebd6ff;
            } else if (upper.contains("HDR10")
                    || upper.contains("HLG")
                    || "4K".equals(upper)
                    || "8K".equals(upper)) {
                fillArgb = 0x30ff9f0a;
                strokeArgb = 0x70ff9f0a;
                textArgb = 0xffffc766;
            } else if (upper.contains("ATMOS")
                    || upper.contains("TRUEHD")
                    || upper.contains("DTS")
                    || upper.contains("DD+")
                    || upper.contains("DOLBY AUDIO")) {
                fillArgb = 0x2e0a84ff;
                strokeArgb = 0x665ac8fa;
                textArgb = 0xff93e2ff;
            }
            pill.setTextColor(textArgb);
            pill.setBackground(modernSurface(fillArgb, 4.2f, strokeArgb));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
            if (i > 0) lp.leftMargin = Math.round(u * 5f);
            badgeRow.addView(pill, lp);
        }
    }

    /** Pure-JVM mobile header title formatter combining title and cleaned episode name. */
    static String formatMobileHeaderTitle(
            String videoTitle, String episodeName, boolean multiEpisode) {
        String base = videoTitle == null ? "" : videoTitle.trim();
        String rawEp = episodeName == null ? "" : episodeName.trim();
        if (rawEp.isEmpty() || rawEp.equalsIgnoreCase(base)) {
            return base;
        }
        if (!multiEpisode && isGenericEpisodeLabel(rawEp)) {
            return base.isEmpty() ? rawEp : base;
        }
        EpisodeNameCleaner.CleanedEpisode cleaned = EpisodeNameCleaner.clean(rawEp, base, 1);
        String epPart =
                cleaned != null && cleaned.shortLabel != null && !cleaned.shortLabel.isEmpty()
                        ? cleaned.shortLabel
                        : rawEp;
        if (epPart.equalsIgnoreCase(base)) return base;
        return base.isEmpty() ? epPart : base + " · " + epPart;
    }

    /** Mobile always uses a horizontal bottom control deck (never a right-edge vertical strip). */
    static boolean shouldUseHorizontalMobileDock(boolean isTvDevice) {
        return !isTvDevice;
    }

    /** Mobile renders soft cinema top/bottom gradient scrims over bright video frames. */
    static boolean shouldRenderMobileGradientScrims(boolean isTvDevice) {
        return !isTvDevice;
    }

    private FrameLayout buildMobileTopIconButton(
            int icon, float iconSizeDp, String tag, String desc, Runnable action) {
        FrameLayout btn = new FrameLayout(a);
        btn.setTag(tag);
        btn.setContentDescription(desc);
        btn.setClickable(true);
        btn.setFocusable(false);
        btn.setBackground(a.bg(0x28000000, 999));
        MobileIcons.IconView iv = MobileIcons.create(a, icon, iconSizeDp, MainActivity.WHITE);
        iv.setStrokeWidthUnits(2.0f);
        int px = a.dp(iconSizeDp);
        btn.addView(iv, new FrameLayout.LayoutParams(px, px, Gravity.CENTER));
        MobileMotion.bindPress(btn, 0.92f);
        btn.setOnClickListener(
                v -> {
                    cancelActiveTouchGesture();
                    if (action != null) action.run();
                });
        return btn;
    }

    private void syncMobileTimePair(CharSequence rawClock) {
        if (mobileElapsedTime == null || mobileTotalTime == null) return;
        String text = rawClock == null ? "" : rawClock.toString().trim();
        int sep = text.indexOf('/');
        if (sep >= 0) {
            String left = text.substring(0, sep).trim();
            String right = text.substring(sep + 1).trim();
            if (!left.contentEquals(mobileElapsedTime.getText())) {
                mobileElapsedTime.setText(left.isEmpty() ? "--:--" : left);
            }
            if (!right.contentEquals(mobileTotalTime.getText())) {
                mobileTotalTime.setText(right.isEmpty() ? "--:--" : right);
            }
        } else if (!text.isEmpty()) {
            if (!text.contentEquals(mobileElapsedTime.getText())) {
                mobileElapsedTime.setText(text);
            }
        }
    }

    PlayerChrome(MainActivity host, Cms.Video video, Cms.Episode episode, boolean live) {
        a = host;
        chromeVideo = video;
        isLiveStream = live;
        modernTv = a.isTvDevice() && a.prefs.getInt(Prefs.TV_PLAYER_STYLE, 0) == 0;
        overlay = new FrameLayout(a);
        overlay.setTag("player-chrome");
        overlay.setMotionEventSplittingEnabled(false);
        overlay.setClipChildren(true);
        overlay.setClipToPadding(a.isTvDevice());
        overlay.addOnLayoutChangeListener(
                (view, l, t, r, b, ol, ot, or, ob) -> {
                    if (l != ol || t != ot || r != or || b != ob) scheduleLayout();
                });
        topShade = new View(a);
        if (a.isTvDevice()) {
            topShade.setBackground(
                    new GradientDrawable(
                            GradientDrawable.Orientation.TOP_BOTTOM,
                            new int[] {modernTv ? 0x8c000000 : 0xc4000000, 0x00000000}));
        } else {
            topShade.setBackground(
                    new GradientDrawable(
                            GradientDrawable.Orientation.TOP_BOTTOM,
                            new int[] {0xB8000000, 0x44000000, 0x00000000}));
        }
        float u = modernUnit(a);
        overlay.addView(
                topShade,
                new FrameLayout.LayoutParams(
                        -1,
                        modernTv ? vp(a, 110) : (a.isTvDevice() ? a.dp(160) : a.dp(128)),
                        Gravity.TOP));
        bottomShade = new View(a);
        if (a.isTvDevice()) {
            bottomShade.setBackground(
                    new GradientDrawable(
                            GradientDrawable.Orientation.BOTTOM_TOP,
                            new int[] {modernTv ? 0x84000000 : 0xb8000000, 0x00000000}));
        } else {
            bottomShade.setBackground(
                    new GradientDrawable(
                            GradientDrawable.Orientation.BOTTOM_TOP,
                            new int[] {0xCC000000, 0x52000000, 0x00000000}));
        }
        overlay.addView(
                bottomShade,
                new FrameLayout.LayoutParams(
                        -1,
                        modernTv ? vp(a, 176) : (a.isTvDevice() ? a.dp(210) : a.dp(176)),
                        Gravity.BOTTOM));
        heading = a.vertical();
        heading.setTag("player-heading");
        heading.setMotionEventSplittingEnabled(false);
        String line = a.activeLine == null ? "" : a.activeLine.name;
        boolean multiEp =
                a.activeLine != null
                        && a.activeLine.episodes != null
                        && a.activeLine.episodes.size() > 1;
        if (!a.isTvDevice()) {
            backBtn = null;
            wallClock = null;
            topActions = a.row();
            topActions.setMotionEventSplittingEnabled(false);
            topActions.setGravity(Gravity.CENTER_VERTICAL);

            mobileBackBtn =
                    buildMobileTopIconButton(
                            MobileIcons.IC_BACK,
                            20f,
                            "player-back",
                            "返回",
                            () -> {
                                if (!PlaybackController.returnToPortraitInline(a)) {
                                    PlaybackControls.clearSleepTimerOnLeave();
                                    a.leavePlayback();
                                }
                            });
            topActions.addView(mobileBackBtn, new LinearLayout.LayoutParams(a.dp(36), a.dp(36)));

            LinearLayout titleCol = a.vertical();
            titleCol.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout.LayoutParams colLp = new LinearLayout.LayoutParams(0, -2, 1f);
            colLp.leftMargin = a.dp(10);
            colLp.rightMargin = a.dp(8);

            titleView =
                    a.text(
                            formatMobileHeaderTitle(
                                    video != null ? video.title : "",
                                    episode != null ? episode.name : "",
                                    multiEp),
                            15.5f,
                            MainActivity.WHITE);
            titleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            titleView.setIncludeFontPadding(false);
            titleView.setSingleLine(true);
            titleView.setEllipsize(android.text.TextUtils.TruncateAt.END);
            titleView.setShadowLayer(a.dp(3), 0, a.dp(1), 0xB8000000);
            titleCol.addView(titleView, new LinearLayout.LayoutParams(-1, -2));

            LinearLayout metaSubRow = a.row();
            metaSubRow.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout.LayoutParams subRowLp = new LinearLayout.LayoutParams(-1, -2);
            subRowLp.topMargin = a.dp(3);

            mobileSpecBadgeRow = a.row();
            mobileSpecBadgeRow.setTag("player-inline-spec-badges");
            mobileSpecBadgeRow.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout.LayoutParams specLp = new LinearLayout.LayoutParams(-2, -2);
            specLp.rightMargin = a.dp(6);
            metaSubRow.addView(mobileSpecBadgeRow, specLp);

            shortDramaBadge = a.text("短剧", 9.5f, 0xFFF3F5F9);
            shortDramaBadge.setTag("player-short-drama-badge");
            shortDramaBadge.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            shortDramaBadge.setSingleLine(true);
            shortDramaBadge.setIncludeFontPadding(false);
            shortDramaBadge.setGravity(Gravity.CENTER);
            shortDramaBadge.setPadding(a.dp(5.5f), a.dp(1.5f), a.dp(5.5f), a.dp(1.5f));
            int accent = MobileTheme.of(a).accent;
            GradientDrawable sdBadgeBg = a.bg(MobileTheme.withAlpha(accent, 0x55), 4.5f);
            sdBadgeBg.setStroke(MobileTheme.hairlinePx(a), MobileTheme.withAlpha(accent, 0xB8));
            shortDramaBadge.setBackground(sdBadgeBg);
            shortDramaBadge.setVisibility(
                    PlaybackController.isShortDramaMode(a) ? View.VISIBLE : View.GONE);
            LinearLayout.LayoutParams sdLp = new LinearLayout.LayoutParams(-2, -2);
            sdLp.rightMargin = a.dp(5);
            metaSubRow.addView(shortDramaBadge, sdLp);

            episodeLabel = a.text(line.isEmpty() ? "" : line, 11.5f, 0xCCD8E0EC);
            episodeLabel.setTag("player-episode");
            episodeLabel.setIncludeFontPadding(false);
            episodeLabel.setSingleLine(true);
            episodeLabel.setEllipsize(android.text.TextUtils.TruncateAt.END);
            episodeLabel.setShadowLayer(a.dp(2), 0, a.dp(1), 0x99000000);
            episodeLabel.setVisibility(line.isEmpty() ? View.GONE : View.VISIBLE);
            metaSubRow.addView(episodeLabel, new LinearLayout.LayoutParams(0, -2, 1f));

            resolution = a.text("分辨率读取中", 10.5f, 0xffeeeef2);
            resolution.setTag("player-resolution");
            resolution.setVisibility(View.GONE);
            metaSubRow.addView(resolution, new LinearLayout.LayoutParams(-2, -2));

            titleCol.addView(metaSubRow, subRowLp);
            topActions.addView(titleCol, colLp);

            // Integrated real telemetry strip (real net speed + vector battery + real clock)
            mobileTopStatusRow = a.row();
            mobileTopStatusRow.setTag("player-mobile-top-status");
            mobileTopStatusRow.setGravity(Gravity.CENTER_VERTICAL);
            mobileTopStatusRow.setPadding(a.dp(8), a.dp(3.5f), a.dp(8), a.dp(3.5f));
            GradientDrawable statusPillBg = a.bg(0x40000000, 999);
            statusPillBg.setStroke(MobileTheme.hairlinePx(a), 0x22FFFFFF);
            mobileTopStatusRow.setBackground(statusPillBg);

            mobileNetSpeedView = a.text("", 10.5f, 0xCCE2E8F0);
            mobileNetSpeedView.setSingleLine(true);
            mobileNetSpeedView.setIncludeFontPadding(false);
            mobileNetSpeedView.setFontFeatureSettings("tnum");
            mobileNetSpeedView.setVisibility(View.GONE);
            mobileTopStatusRow.addView(mobileNetSpeedView, new LinearLayout.LayoutParams(-2, -2));

            mobileStatusSep1 = a.text("·", 10.5f, 0x66FFFFFF);
            mobileStatusSep1.setIncludeFontPadding(false);
            mobileStatusSep1.setPadding(a.dp(4), 0, a.dp(4), 0);
            mobileStatusSep1.setVisibility(View.GONE);
            mobileTopStatusRow.addView(mobileStatusSep1, new LinearLayout.LayoutParams(-2, -2));

            mobileBatteryIcon = MobileIcons.create(a, MobileIcons.IC_BATTERY, 14f, 0xE6FFFFFF);
            mobileBatteryIcon.setStrokeWidthUnits(1.7f);
            mobileBatteryIcon.setVisibility(View.GONE);
            LinearLayout.LayoutParams batLp = new LinearLayout.LayoutParams(a.dp(14), a.dp(14));
            batLp.rightMargin = a.dp(3);
            mobileTopStatusRow.addView(mobileBatteryIcon, batLp);

            mobileBatteryText = a.text("", 10.5f, 0xEBF3F5F9);
            mobileBatteryText.setSingleLine(true);
            mobileBatteryText.setIncludeFontPadding(false);
            mobileBatteryText.setFontFeatureSettings("tnum");
            mobileBatteryText.setVisibility(View.GONE);
            mobileTopStatusRow.addView(mobileBatteryText, new LinearLayout.LayoutParams(-2, -2));

            mobileStatusSep2 = a.text("·", 10.5f, 0x66FFFFFF);
            mobileStatusSep2.setIncludeFontPadding(false);
            mobileStatusSep2.setPadding(a.dp(4), 0, a.dp(4), 0);
            mobileStatusSep2.setVisibility(View.GONE);
            mobileTopStatusRow.addView(mobileStatusSep2, new LinearLayout.LayoutParams(-2, -2));

            lastWallClock = formatWallTime();
            mobileTopClockView = a.text(lastWallClock, 11f, 0xFFF3F5F9);
            mobileTopClockView.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            mobileTopClockView.setSingleLine(true);
            mobileTopClockView.setIncludeFontPadding(false);
            mobileTopClockView.setFontFeatureSettings("tnum");
            mobileTopStatusRow.addView(mobileTopClockView, new LinearLayout.LayoutParams(-2, -2));

            LinearLayout.LayoutParams statusRowLp = new LinearLayout.LayoutParams(-2, -2);
            statusRowLp.rightMargin = a.dp(8);
            topActions.addView(mobileTopStatusRow, statusRowLp);

            mobilePipBtn =
                    buildMobileTopIconButton(
                            MobileIcons.IC_PIP,
                            18f,
                            "player-pip",
                            "画中画小窗",
                            () -> {
                                if (!a.enterAppPip()) {
                                    a.toast("当前设备或安卓版本不支持画中画小窗");
                                }
                            });
            LinearLayout.LayoutParams pipLp = new LinearLayout.LayoutParams(a.dp(34), a.dp(34));
            pipLp.rightMargin = a.dp(6);
            topActions.addView(mobilePipBtn, pipLp);

            mobileCastBtn =
                    buildMobileTopIconButton(
                            MobileIcons.IC_CAST,
                            18f,
                            "player-cast",
                            "投屏",
                            () -> {
                                if (a.playbackControls != null) {
                                    a.playbackControls.chooseCastDevice();
                                }
                            });
            LinearLayout.LayoutParams castLp = new LinearLayout.LayoutParams(a.dp(34), a.dp(34));
            castLp.rightMargin = a.dp(6);
            if (a.privateMode || a.isCast()) {
                mobileCastBtn.setVisibility(View.GONE);
            }
            topActions.addView(mobileCastBtn, castLp);

            if (live) {
                mobileLiveRotateIcon =
                        MobileIcons.create(
                                a,
                                a.isPortrait()
                                        ? MobileIcons.IC_FULLSCREEN
                                        : MobileIcons.IC_EXIT_FULLSCREEN,
                                18f,
                                MainActivity.WHITE);
                mobileLiveRotateIcon.setStrokeWidthUnits(2.0f);
                mobileLiveRotateBtn = new FrameLayout(a);
                mobileLiveRotateBtn.setTag("player-live-rotate");
                mobileLiveRotateBtn.setContentDescription("切换横竖屏");
                mobileLiveRotateBtn.setClickable(true);
                mobileLiveRotateBtn.setFocusable(false);
                mobileLiveRotateBtn.setBackground(a.bg(0x28000000, 999));
                mobileLiveRotateBtn.addView(
                        mobileLiveRotateIcon,
                        new FrameLayout.LayoutParams(a.dp(18), a.dp(18), Gravity.CENTER));
                MobileMotion.bindPress(mobileLiveRotateBtn, 0.92f);
                mobileLiveRotateBtn.setOnClickListener(
                        v -> {
                            cancelActiveTouchGesture();
                            a.togglePlayerOrientation();
                        });
                LinearLayout.LayoutParams liveRotLp =
                        new LinearLayout.LayoutParams(a.dp(34), a.dp(34));
                liveRotLp.rightMargin = a.dp(6);
                topActions.addView(mobileLiveRotateBtn, liveRotLp);
            } else {
                mobileLiveRotateBtn = null;
                mobileLiveRotateIcon = null;
            }

            mobileMoreBtn =
                    buildMobileTopIconButton(
                            MobileIcons.IC_MORE,
                            19f,
                            "player-more",
                            "更多",
                            () -> {
                                if (a.playbackControls != null) {
                                    a.playbackControls.more();
                                }
                            });
            topActions.addView(mobileMoreBtn, new LinearLayout.LayoutParams(a.dp(34), a.dp(34)));

            heading.addView(topActions, new LinearLayout.LayoutParams(-1, -2));

            a.playStatus = a.text("正在加载所选剧集…", 11.5f, 0xFFD8E0EC);
            a.playStatus.setPadding(a.dp(46), a.dp(3), 0, 0);
            a.playStatus.setSingleLine(true);
            a.playStatus.setEllipsize(android.text.TextUtils.TruncateAt.END);
            heading.addView(a.playStatus, new LinearLayout.LayoutParams(-1, -2));
        } else {
            topActions = null;
            backBtn = null;
            mobileBackBtn = null;
            mobileSpecBadgeRow = null;
            shortDramaBadge = null;
            mobileTopStatusRow = null;
            mobileNetSpeedView = null;
            mobileStatusSep1 = null;
            mobileBatteryIcon = null;
            mobileBatteryText = null;
            mobileStatusSep2 = null;
            mobileTopClockView = null;
            mobilePipBtn = null;
            mobileCastBtn = null;
            mobileMoreBtn = null;
            mobileLiveRotateBtn = null;
            mobileLiveRotateIcon = null;

            LinearLayout titleRow = a.row();
            titleRow.setGravity(Gravity.CENTER_VERTICAL);
            titleView = a.text(video.title, a.isPortrait() ? 20 : 26, MainActivity.WHITE);
            if (modernTv) {
                titleView.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 20.5f);
                titleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
                titleView.setIncludeFontPadding(false);
                titleView.setShadowLayer(u * 3f, 0, u * 1.2f, 0xaa000000);
            } else {
                titleView.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
                titleView.getPaint().setFakeBoldText(true);
                titleView.setShadowLayer(a.dp(4), 0, a.dp(2), 0xdd000000);
            }
            titleView.setSingleLine();
            titleView.setEllipsize(android.text.TextUtils.TruncateAt.END);
            LinearLayout.LayoutParams titleLp =
                    modernTv
                            ? new LinearLayout.LayoutParams(0, -2, 1)
                            : new LinearLayout.LayoutParams(-2, -2);
            titleLp.rightMargin = modernTv ? vp(a, 14) : a.dp(10);
            titleRow.addView(titleView, titleLp);
            resolution = a.text("分辨率读取中", 11, 0xffeeeef2);
            resolution.setTag("player-resolution");
            resolution.setSingleLine();
            resolution.setEllipsize(android.text.TextUtils.TruncateAt.END);
            resolution.setPadding(a.dp(9), a.dp(3), a.dp(9), a.dp(3));
            resolution.setBackground(chromeSurface(0xb824242c, 10, 0x28ffffff));
            if (modernTv) resolution.setVisibility(View.GONE);
            titleRow.addView(resolution, new LinearLayout.LayoutParams(-2, -2));
            if (modernTv) {
                lastWallClock = formatWallTime();
                wallClock = a.text("", 15f, 0xcaf0f4fb);
                wallClock.setTag("player-wall-clock");
                wallClock.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 15.0f);
                wallClock.setTypeface(Typeface.create("sans-serif-light", Typeface.NORMAL));
                wallClock.setFontFeatureSettings("tnum");
                if (android.os.Build.VERSION.SDK_INT >= 21) {
                    wallClock.setLetterSpacing(0.055f);
                }
                wallClock.setIncludeFontPadding(false);
                wallClock.setSingleLine();
                wallClock.setShadowLayer(u * 2.2f, 0, u * .8f, 0x66000000);
                wallClock.setText(styledWallTime(lastWallClock));
                titleRow.addView(wallClock, new LinearLayout.LayoutParams(-2, -2));
            } else {
                wallClock = null;
            }
            heading.addView(titleRow, new LinearLayout.LayoutParams(-1, -2));
            episodeLabel =
                    a.text(episode.name + (line.isEmpty() ? "" : "  ·  " + line), 14, 0xffdddddf);
            episodeLabel.setTag("player-episode");
            episodeLabel.setSingleLine();
            episodeLabel.setEllipsize(android.text.TextUtils.TruncateAt.END);
            episodeLabel.setPadding(0, a.dp(6), 0, 0);
            if (modernTv) episodeLabel.setVisibility(View.GONE);
            heading.addView(episodeLabel);
            a.playStatus = a.text("正在加载所选剧集…", 12, MainActivity.MUTED);
            if (modernTv) {
                a.playStatus.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 11f);
                a.playStatus.setPadding(0, vp(a, 3), 0, 0);
            } else {
                a.playStatus.setPadding(0, a.dp(6), 0, 0);
            }
            heading.addView(a.playStatus);
        }
        FrameLayout.LayoutParams top = new FrameLayout.LayoutParams(-1, -2, Gravity.TOP);
        int width = a.windowWidth();
        int initialCardW = Math.max(vp(a, 260), Math.min(vp(a, 824), Math.round(width * 0.855f)));
        int sideMargin =
                !a.isTvDevice()
                        ? a.dp(14)
                        : (a.isPortrait()
                                ? a.dp(20)
                                : (modernTv
                                        ? Math.max(vp(a, 24), (width - initialCardW) / 2)
                                        : a.dp(44)));
        top.setMargins(
                sideMargin,
                modernTv ? vp(a, 22) : (a.isTvDevice() ? a.dp(24) : a.dp(10)),
                sideMargin,
                0);
        overlay.addView(heading, top);

        if (modernTv) {
            fsBtn = null;
            mobileSeekSlot = null;
            mobileElapsedTime = null;
            mobileTotalTime = null;
            mobileRotateBtn = null;
            mobileRotateIcon = null;
            dock = a.vertical();
            dock.setTag("player-dock");
            dock.setMotionEventSplittingEnabled(false);
            dock.setPadding(vp(a, 20), vp(a, 12.5f), vp(a, 20), vp(a, 11.5f));
            dock.setClipChildren(false);
            dock.setClipToPadding(false);
            dock.setClipToOutline(true);
            int cardColor =
                    a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false) ? 0xf2191b22 : 0xdc181a21;
            dock.setBackground(modernSurface(cardColor, 19f, 0x24ffffff));
            UiCompat.setElevation(dock, vp(a, 10));

            LinearLayout headerRow = a.row();
            headerRow.setGravity(Gravity.CENTER_VERTICAL);
            headerRow.setClipChildren(false);
            headerRow.setClipToPadding(false);
            cardTitleView = a.text(formatCardTitle(video, episode), 14.5f, 0xfff5f7fb);
            cardTitleView.setTag("player-card-title");
            cardTitleView.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 14.5f);
            cardTitleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            cardTitleView.setIncludeFontPadding(false);
            cardTitleView.setSingleLine(true);
            cardTitleView.setEllipsize(android.text.TextUtils.TruncateAt.END);
            LinearLayout.LayoutParams ctLp = new LinearLayout.LayoutParams(0, -2, 1);
            ctLp.rightMargin = vp(a, 14);
            headerRow.addView(cardTitleView, ctLp);

            actionHost = a.row();
            actionHost.setTag("player-action-host");
            actionHost.setGravity(Gravity.CENTER_VERTICAL | Gravity.RIGHT);
            actionHost.setClipChildren(false);
            actionHost.setClipToPadding(false);
            headerRow.addView(actionHost, new LinearLayout.LayoutParams(-2, -2));
            dock.addView(headerRow, new LinearLayout.LayoutParams(-1, -2));

            progress = a.vertical();
            progress.setTag("player-progress");
            progress.setMotionEventSplittingEnabled(false);
            progress.setClipChildren(false);
            progress.setClipToPadding(false);
            progress.setVisibility(live ? View.GONE : View.VISIBLE);
            LinearLayout.LayoutParams progLp = new LinearLayout.LayoutParams(-1, -2);
            progLp.topMargin = vp(a, 6);
            progLp.bottomMargin = vp(a, 5);
            dock.addView(progress, progLp);

            LinearLayout metaRow = a.row();
            metaRow.setGravity(Gravity.CENTER_VERTICAL);
            badgeRow = a.row();
            badgeRow.setTag("player-badges");
            badgeRow.setGravity(Gravity.CENTER_VERTICAL);
            metaRow.addView(badgeRow, new LinearLayout.LayoutParams(0, -2, 1));
            renderBadgePills(java.util.Collections.singletonList(live ? "直播频道" : "准备播放"));

            seekHint = a.text("", 11f, 0xffdce2ec);
            seekHint.setTag("player-seek-hint");
            seekHint.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 10.5f);
            seekHint.setIncludeFontPadding(false);
            seekHint.setGravity(Gravity.RIGHT | Gravity.CENTER_VERTICAL);
            seekHint.setPadding(0, 0, vp(a, 10), 0);
            seekHint.setVisibility(View.GONE);
            metaRow.addView(seekHint, new LinearLayout.LayoutParams(-2, -2));

            a.playClock = a.text(live ? "直播" : "--:-- / --:--", 11f, 0xffe4e9f2);
            a.playClock.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 11.0f);
            a.playClock.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
            a.playClock.setFontFeatureSettings("tnum");
            a.playClock.setIncludeFontPadding(false);
            a.playClock.setGravity(Gravity.RIGHT | Gravity.CENTER_VERTICAL);
            metaRow.addView(a.playClock, new LinearLayout.LayoutParams(-2, -2));
            LinearLayout.LayoutParams metaLp = new LinearLayout.LayoutParams(-1, -2);
            if (live) metaLp.topMargin = vp(a, 8);
            dock.addView(metaRow, metaLp);

            FrameLayout.LayoutParams dockLp =
                    new FrameLayout.LayoutParams(
                            initialCardW, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            dockLp.bottomMargin = vp(a, 22);
            overlay.addView(dock, dockLp);
        } else if (a.isTvDevice()) {
            actionHost = null;
            badgeRow = null;
            cardTitleView = null;
            fsBtn = null;
            mobileSeekSlot = null;
            mobileElapsedTime = null;
            mobileTotalTime = null;
            mobileRotateBtn = null;
            mobileRotateIcon = null;
            progress = a.vertical();
            progress.setTag("player-progress");
            progress.setMotionEventSplittingEnabled(false);
            LinearLayout clockRow = a.row();
            a.playClock = a.text("--:-- / --:--", 12, MainActivity.WHITE);
            a.playClock.setGravity(Gravity.LEFT | Gravity.CENTER_VERTICAL);
            a.playClock.setPadding(a.dp(8), 0, a.dp(12), 0);
            clockRow.addView(a.playClock, new LinearLayout.LayoutParams(0, -2, 1));
            seekHint = a.text("", 12, 0xffe5e7eb);
            seekHint.setTag("player-seek-hint");
            seekHint.setGravity(Gravity.RIGHT | Gravity.CENTER_VERTICAL);
            seekHint.setPadding(a.dp(8), 0, a.dp(8), 0);
            seekHint.setVisibility(View.GONE);
            clockRow.addView(seekHint, new LinearLayout.LayoutParams(-2, -2));
            progress.addView(clockRow, new LinearLayout.LayoutParams(-1, -2));
            FrameLayout.LayoutParams track =
                    new FrameLayout.LayoutParams(
                            Math.min(a.dp(760), Math.max(a.dp(220), width - a.dp(48))),
                            -2,
                            Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            track.bottomMargin = a.dp(94);
            // Browsing live channels leaves a live session available for returning.
            // Only the currently playing source decides whether seeking is hidden.
            progress.setVisibility(live ? View.GONE : View.VISIBLE);
            overlay.addView(progress, track);

            dock = a.vertical();
            dock.setTag("player-dock");
            dock.setMotionEventSplittingEnabled(false);
            dock.setPadding(a.dp(6), a.dp(5), a.dp(6), a.dp(5));
            dock.setClipChildren(true);
            dock.setClipToPadding(true);
            dock.setClipToOutline(true);
            dock.setBackground(chromeSurface(0xd81c1c22, 26, 0x2affffff));
            UiCompat.setElevation(dock, a.dp(10));
            FrameLayout.LayoutParams dockLp =
                    new FrameLayout.LayoutParams(
                            Math.min(a.dp(612), Math.max(a.dp(240), width - a.dp(32))),
                            -2,
                            Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            dockLp.bottomMargin = a.dp(16);
            overlay.addView(dock, dockLp);
        } else {
            // Mobile Layer 3 — Dual-Row Bottom Cinema Control Deck:
            // Row 1 (`progress`): [elapsed] [==== SeekBar ====] [total] [IC_FULLSCREEN/EXIT]
            // Row 2 (`dock`): horizontal high-frequency control bar (ZERO right-edge strip!)
            actionHost = null;
            badgeRow = null;
            cardTitleView = null;
            fsBtn = null;

            progress = a.vertical();
            progress.setTag("player-progress");
            progress.setMotionEventSplittingEnabled(false);
            progress.setClipChildren(false);
            progress.setClipToPadding(false);

            seekHint = a.text("", 11.5f, 0xFFF3F5F9);
            seekHint.setTag("player-seek-hint");
            seekHint.setGravity(Gravity.CENTER);
            seekHint.setPadding(a.dp(10), a.dp(3), a.dp(10), a.dp(3));
            GradientDrawable hintBg = a.bg(0xAA141720, 999);
            hintBg.setStroke(MobileTheme.hairlinePx(a), 0x28FFFFFF);
            seekHint.setBackground(hintBg);
            seekHint.setVisibility(View.GONE);
            LinearLayout.LayoutParams hintLp = new LinearLayout.LayoutParams(-2, -2);
            hintLp.gravity = Gravity.CENTER_HORIZONTAL;
            hintLp.bottomMargin = a.dp(4);
            progress.addView(seekHint, hintLp);

            LinearLayout progressRow = a.row();
            progressRow.setMotionEventSplittingEnabled(false);
            progressRow.setGravity(Gravity.CENTER_VERTICAL);

            mobileElapsedTime = a.text("00:00", 11.5f, 0xFFF3F5F9);
            mobileElapsedTime.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            mobileElapsedTime.setFontFeatureSettings("tnum");
            mobileElapsedTime.setIncludeFontPadding(false);
            mobileElapsedTime.setSingleLine(true);
            mobileElapsedTime.setGravity(Gravity.LEFT | Gravity.CENTER_VERTICAL);
            progressRow.addView(mobileElapsedTime, new LinearLayout.LayoutParams(-2, -2));

            mobileSeekSlot = new FrameLayout(a);
            mobileSeekSlot.setTag("player-mobile-seek-slot");
            mobileSeekSlot.setMotionEventSplittingEnabled(false);
            LinearLayout.LayoutParams slotLp = new LinearLayout.LayoutParams(0, a.dp(30), 1f);
            slotLp.leftMargin = a.dp(8);
            slotLp.rightMargin = a.dp(8);
            progressRow.addView(mobileSeekSlot, slotLp);

            mobileTotalTime = a.text("--:--", 11.5f, 0xB8F3F5F9);
            mobileTotalTime.setFontFeatureSettings("tnum");
            mobileTotalTime.setIncludeFontPadding(false);
            mobileTotalTime.setSingleLine(true);
            mobileTotalTime.setGravity(Gravity.RIGHT | Gravity.CENTER_VERTICAL);
            progressRow.addView(mobileTotalTime, new LinearLayout.LayoutParams(-2, -2));

            mobileRotateIcon =
                    MobileIcons.create(
                            a,
                            a.isPortrait()
                                    ? MobileIcons.IC_FULLSCREEN
                                    : MobileIcons.IC_EXIT_FULLSCREEN,
                            18f,
                            MainActivity.WHITE);
            mobileRotateIcon.setStrokeWidthUnits(2.0f);
            mobileRotateBtn = new FrameLayout(a);
            mobileRotateBtn.setTag("player-fullscreen");
            mobileRotateBtn.setContentDescription(a.isPortrait() ? "全屏横屏" : "退出全屏");
            mobileRotateBtn.setClickable(true);
            mobileRotateBtn.setFocusable(false);
            mobileRotateBtn.addView(
                    mobileRotateIcon,
                    new FrameLayout.LayoutParams(a.dp(18), a.dp(18), Gravity.CENTER));
            MobileMotion.bindPress(mobileRotateBtn, 0.92f);
            mobileRotateBtn.setOnClickListener(
                    v -> {
                        cancelActiveTouchGesture();
                        a.togglePlayerOrientation();
                    });
            LinearLayout.LayoutParams rotLp = new LinearLayout.LayoutParams(a.dp(34), a.dp(34));
            rotLp.leftMargin = a.dp(6);
            progressRow.addView(mobileRotateBtn, rotLp);

            progress.addView(progressRow, new LinearLayout.LayoutParams(-1, -2));

            // Keep a.playClock synchronized with external writers (PlaybackController /
            // TouchPlayerGesture)
            a.playClock = a.text("--:-- / --:--", 11.5f, MainActivity.WHITE);
            a.playClock.setVisibility(View.GONE);
            a.playClock.addTextChangedListener(
                    new TextWatcher() {
                        @Override
                        public void beforeTextChanged(
                                CharSequence s, int start, int count, int after) {}

                        @Override
                        public void onTextChanged(
                                CharSequence s, int start, int before, int count) {}

                        @Override
                        public void afterTextChanged(Editable s) {
                            syncMobileTimePair(s);
                        }
                    });
            progress.addView(a.playClock, new LinearLayout.LayoutParams(0, 0));

            int trackSideMargin = a.dp(14);
            FrameLayout.LayoutParams track =
                    new FrameLayout.LayoutParams(
                            Math.max(a.dp(160), width - trackSideMargin * 2),
                            -2,
                            Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            track.bottomMargin = a.dp(56);
            // Browsing live channels leaves a live session available for returning.
            // Only the currently playing source decides whether seeking is hidden.
            progress.setVisibility(live ? View.GONE : View.VISIBLE);
            overlay.addView(progress, track);

            dock = a.vertical();
            dock.setTag("player-dock");
            dock.setMotionEventSplittingEnabled(false);
            dock.setPadding(0, 0, 0, 0);
            dock.setClipChildren(false);
            dock.setClipToPadding(false);
            dock.setBackground(null);
            FrameLayout.LayoutParams dockLp =
                    new FrameLayout.LayoutParams(
                            Math.max(a.dp(160), width - trackSideMargin * 2),
                            -2,
                            Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            dockLp.bottomMargin = a.dp(10);
            overlay.addView(dock, dockLp);
        }

        state = new StateGlyph();
        state.setTag("player-state");
        state.setFocusable(false);
        state.setVisibility(View.GONE);
        if (!a.isTvDevice()) {
            MobileMotion.bindPress(state, 0.92f);
        }
        state.setOnClickListener(
                v -> {
                    cancelActiveTouchGesture();
                    if (!a.isTvDevice()) {
                        MobileMotion.popBounce(state);
                    }
                    a.togglePlayback();
                    a.showControls(true);
                });
        if (!a.isTvDevice()) {
            centerRow = a.row();
            centerRow.setMotionEventSplittingEnabled(false);
            centerRow.setGravity(Gravity.CENTER);
            rewindBtn = buildMobileSeekCircle(MobileIcons.IC_REWIND_15, "快退 15 秒", -15000);
            forwardBtn = buildMobileSeekCircle(MobileIcons.IC_FORWARD_15, "快进 15 秒", 15000);
            LinearLayout.LayoutParams sideLp = new LinearLayout.LayoutParams(a.dp(50), a.dp(50));
            LinearLayout.LayoutParams centerLp = new LinearLayout.LayoutParams(a.dp(64), a.dp(64));
            centerLp.leftMargin = a.dp(28);
            centerLp.rightMargin = a.dp(28);
            boolean liveStream = episode != null && episode.media.optBoolean("live");
            if (liveStream) {
                rewindBtn.setVisibility(View.GONE);
                forwardBtn.setVisibility(View.GONE);
            }
            centerRow.addView(rewindBtn, sideLp);
            centerRow.addView(state, centerLp);
            centerRow.addView(forwardBtn, sideLp);
            overlay.addView(centerRow, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

            lockBtn = new FrameLayout(a);
            lockBtn.setTag("player-lock");
            lockBtn.setContentDescription("锁定屏幕");
            lockBtn.setClickable(true);
            lockBtn.setFocusable(false);
            GradientDrawable lockBg =
                    a.bg(a.isReducedTransparency() ? 0xE0141720 : 0x99141720, 999);
            lockBg.setStroke(MobileTheme.hairlinePx(a), 0x2EFFFFFF);
            lockBtn.setBackground(lockBg);
            MobileIcons.IconView lockIv =
                    MobileIcons.create(a, MobileIcons.IC_UNLOCK, 19f, MainActivity.WHITE);
            lockIv.setStrokeWidthUnits(2.0f);
            lockBtn.addView(
                    lockIv, new FrameLayout.LayoutParams(a.dp(19), a.dp(19), Gravity.CENTER));
            MobileMotion.bindPress(lockBtn, 0.92f);
            lockBtn.setOnClickListener(
                    v -> {
                        cancelActiveTouchGesture();
                        if (a.touchPlayerGesture != null) {
                            a.touchPlayerGesture.onScreenLockRequested();
                        }
                        if (a.playbackControls != null) {
                            a.playbackControls.onScreenLockRequested();
                        }
                        PlaybackController.setPlayerLocked(a, true);
                    });
            FrameLayout.LayoutParams lockLp =
                    new FrameLayout.LayoutParams(
                            a.dp(42), a.dp(42), Gravity.LEFT | Gravity.CENTER_VERTICAL);
            lockLp.leftMargin = a.dp(14);
            overlay.addView(lockBtn, lockLp);

            portraitSideRail = a.vertical();
            portraitSideRail.setTag("mobile-portrait-rail");
            portraitSideRail.setGravity(Gravity.CENTER_HORIZONTAL);
            portraitSideRail.setMotionEventSplittingEnabled(false);
            portraitPrevBtn =
                    buildPortraitRailButton(
                            MobileIcons.IC_PREV_EP,
                            "上集",
                            "portrait-rail-prev",
                            () -> {
                                if (a.playbackControls != null && !a.playbackControls.step(-1)) {
                                    a.toast("已经是第一集");
                                }
                            });
            portraitNextBtn =
                    buildPortraitRailButton(
                            MobileIcons.IC_NEXT_EP,
                            "下集",
                            "portrait-rail-next",
                            () -> {
                                if (a.playbackControls != null && !a.playbackControls.step(1)) {
                                    a.toast("已经是最后一集");
                                }
                            });
            FrameLayout portraitEpBtn =
                    buildPortraitRailButton(
                            MobileIcons.IC_EPISODES,
                            "选集",
                            "portrait-rail-episodes",
                            () -> {
                                if (a.playbackControls != null) {
                                    a.playbackControls.chooseEpisodes();
                                }
                            });
            FrameLayout portraitAspectBtn =
                    buildPortraitRailButton(
                            MobileIcons.IC_ASPECT,
                            "比例",
                            "portrait-rail-aspect",
                            () -> {
                                if (a.playbackControls != null) {
                                    a.playbackControls.aspect();
                                }
                            });
            LinearLayout.LayoutParams railBtnLp = new LinearLayout.LayoutParams(a.dp(46), a.dp(44));
            railBtnLp.bottomMargin = a.dp(8);
            portraitSideRail.addView(portraitPrevBtn, railBtnLp);
            portraitSideRail.addView(
                    portraitNextBtn, new LinearLayout.LayoutParams(a.dp(46), a.dp(44)));
            LinearLayout.LayoutParams railEpLp = new LinearLayout.LayoutParams(a.dp(46), a.dp(44));
            railEpLp.topMargin = a.dp(8);
            portraitSideRail.addView(portraitEpBtn, railEpLp);
            LinearLayout.LayoutParams railAspLp = new LinearLayout.LayoutParams(a.dp(46), a.dp(44));
            railAspLp.topMargin = a.dp(8);
            portraitSideRail.addView(portraitAspectBtn, railAspLp);
            portraitSideRail.setVisibility(View.GONE);
            FrameLayout.LayoutParams railLp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.RIGHT);
            railLp.rightMargin = a.dp(14);
            railLp.bottomMargin = a.dp(106);
            overlay.addView(portraitSideRail, railLp);
        } else {
            centerRow = null;
            rewindBtn = null;
            forwardBtn = null;
            lockBtn = null;
            portraitSideRail = null;
            portraitPrevBtn = null;
            portraitNextBtn = null;
            overlay.addView(
                    state, new FrameLayout.LayoutParams(a.dp(72), a.dp(72), Gravity.CENTER));
        }
        a.playbackLayer.addView(overlay, new FrameLayout.LayoutParams(-1, -1));

        if (!a.isTvDevice()) {
            unlockPill = a.row();
            unlockPill.setTag("player-unlock");
            unlockPill.setContentDescription("点击解锁屏幕");
            unlockPill.setClickable(true);
            unlockPill.setFocusable(false);
            unlockPill.setGravity(Gravity.CENTER_VERTICAL);
            unlockPill.setPadding(a.dp(14), a.dp(9), a.dp(16), a.dp(9));
            GradientDrawable unlockBg =
                    a.bg(a.isReducedTransparency() ? 0xF0141720 : 0xDC141720, 999);
            unlockBg.setStroke(MobileTheme.hairlinePx(a), 0x36FFFFFF);
            unlockPill.setBackground(unlockBg);
            UiCompat.setElevation(unlockPill, a.dp(12));
            MobileIcons.IconView unlockIv =
                    MobileIcons.create(a, MobileIcons.IC_LOCK, 17f, MobileTheme.of(a).accent);
            unlockIv.setStrokeWidthUnits(2.1f);
            LinearLayout.LayoutParams iconLp = new LinearLayout.LayoutParams(a.dp(17), a.dp(17));
            iconLp.rightMargin = a.dp(7);
            unlockPill.addView(unlockIv, iconLp);
            TextView unlockLabel = a.text("点击解锁", 13f, MainActivity.WHITE);
            unlockLabel.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            unlockLabel.setIncludeFontPadding(false);
            unlockLabel.setSingleLine(true);
            unlockPill.addView(unlockLabel, new LinearLayout.LayoutParams(-2, -2));
            unlockPill.setVisibility(View.GONE);
            MobileMotion.bindPress(unlockPill, 0.92f);
            unlockPill.setOnClickListener(
                    v -> {
                        cancelActiveTouchGesture();
                        PlaybackController.setPlayerLocked(a, false);
                    });
            FrameLayout.LayoutParams uLp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.LEFT | Gravity.CENTER_VERTICAL);
            uLp.leftMargin = a.dp(16);
            a.playbackLayer.addView(unlockPill, uLp);
        } else {
            unlockPill = null;
        }

        loadingPill = a.row();
        loadingPill.setTag("player-loading");
        if (!a.isTvDevice()) loadingPill.setVisibility(View.GONE);
        loadingPill.setGravity(Gravity.CENTER_VERTICAL);
        loadingPill.setPadding(a.dp(18), a.dp(13), a.dp(20), a.dp(13));
        loadingPill.setBackground(chromeSurface(0xea141822, 18, 0x38ffffff));
        UiCompat.setElevation(loadingPill, a.dp(12));
        loadingIndicatorSlot = new FrameLayout(a);
        loadingIndicatorSlot.setTag("player-loading-indicator-slot");
        brandLoader = new BrandLogoLoaderView(a);
        brandLoader.setReducedMotion(a.reduced);
        brandLoader.setActive(true);
        loadingIndicatorSlot.addView(
                brandLoader, new FrameLayout.LayoutParams(a.dp(28), a.dp(28), Gravity.CENTER));
        loadingPill.addView(
                loadingIndicatorSlot, new LinearLayout.LayoutParams(a.dp(28), a.dp(28)));
        LinearLayout loadingCopy = new LinearLayout(a);
        loadingCopy.setOrientation(LinearLayout.VERTICAL);
        loadingCopy.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams copyLp = new LinearLayout.LayoutParams(-2, -2);
        copyLp.leftMargin = a.dp(13);
        loadingText = a.text(resolveInitialLoadingHeadline(episode), 14.5f, MainActivity.WHITE);
        loadingText.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        loadingText.setIncludeFontPadding(false);
        loadingText.setSingleLine(true);
        loadingText.setEllipsize(android.text.TextUtils.TruncateAt.END);
        loadingCopy.addView(loadingText, new LinearLayout.LayoutParams(-2, -2));

        String loadingSub =
                formatLoadingSubtitle(
                        video != null ? video.title : "", episode != null ? episode.name : "");
        loadingSubText = a.text(loadingSub, 12f, 0xffb4c0d0);
        loadingSubText.setIncludeFontPadding(false);
        loadingSubText.setSingleLine(true);
        loadingSubText.setEllipsize(android.text.TextUtils.TruncateAt.END);
        loadingSubText.setVisibility(loadingSub.isEmpty() ? View.GONE : View.VISIBLE);
        LinearLayout.LayoutParams subLp = new LinearLayout.LayoutParams(-2, -2);
        subLp.topMargin = a.dp(3);
        loadingCopy.addView(loadingSubText, subLp);
        loadingPill.addView(loadingCopy, copyLp);
        applyLoadingCardBounds(a.windowWidth());
        a.playbackLayer.addView(loadingPill, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

        String initialPersistentTime = formatWallTime();
        if (a.isTvDevice()) {
            tvTopRightHud = a.row();
            tvTopRightHud.setTag("player-tv-top-right-hud");
            tvTopRightHud.setGravity(Gravity.CENTER_VERTICAL);
            tvTopRightHud.setFocusable(false);
            tvTopRightHud.setClickable(false);
            tvTopRightHud.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            // Frameless cinematic floating typography — no outer box or pill border.
            tvTopRightHud.setBackground(null);
            tvTopRightHud.setPadding(0, 0, 0, 0);

            hudProgressView = a.text("", HUD_PROGRESS_SIZE_U, 0xd6dce6f4);
            hudProgressView.setTag("player-hud-progress");
            hudProgressView.setFocusable(false);
            hudProgressView.setClickable(false);
            hudProgressView.setTextSize(
                    android.util.TypedValue.COMPLEX_UNIT_PX, u * HUD_PROGRESS_SIZE_U);
            hudProgressView.setTypeface(Typeface.create(HUD_PROGRESS_FONT_FAMILY, Typeface.NORMAL));
            hudProgressView.setFontFeatureSettings("tnum");
            if (android.os.Build.VERSION.SDK_INT >= 21) {
                hudProgressView.setLetterSpacing(0.025f);
            }
            hudProgressView.setIncludeFontPadding(false);
            hudProgressView.setSingleLine();
            hudProgressView.setShadowLayer(u * 3.2f, 0, u * 1.0f, 0xc0000000);
            String initElapsed =
                    live
                            ? "直播"
                            : PlaybackController.formatTime(
                                    a.playingBookmark != null ? a.playingBookmark.position : 0);
            String initTotal =
                    live
                            ? ""
                            : (a.playingBookmark != null && a.playingBookmark.duration > 0
                                    ? PlaybackController.formatTime(a.playingBookmark.duration)
                                    : "--:--");
            lastHudProgressKey = initElapsed + "/" + initTotal;
            hudProgressView.setText(formatTvHudProgress(initElapsed, initTotal));
            tvTopRightHud.addView(hudProgressView, new LinearLayout.LayoutParams(-2, -2));

            hudDivider = new View(a);
            GradientDrawable divBg = new GradientDrawable();
            divBg.setColor(0x52ffffff);
            divBg.setCornerRadius(u * 1f);
            hudDivider.setBackground(divBg);
            LinearLayout.LayoutParams divLp =
                    new LinearLayout.LayoutParams(Math.max(1, Math.round(u * 1f)), vp(a, 12.5f));
            divLp.leftMargin = vp(a, 10);
            divLp.rightMargin = vp(a, 10);
            tvTopRightHud.addView(hudDivider, divLp);

            persistentClock = a.text("", HUD_CLOCK_SIZE_U, 0xfaffffff);
            persistentClock.setTag("player-persistent-clock");
            persistentClock.setFocusable(false);
            persistentClock.setClickable(false);
            persistentClock.setTextSize(
                    android.util.TypedValue.COMPLEX_UNIT_PX, u * HUD_CLOCK_SIZE_U);
            persistentClock.setTypeface(Typeface.create(HUD_CLOCK_FONT_FAMILY, Typeface.BOLD));
            persistentClock.setFontFeatureSettings("tnum");
            if (android.os.Build.VERSION.SDK_INT >= 21) {
                persistentClock.setLetterSpacing(0.04f);
            }
            persistentClock.setIncludeFontPadding(false);
            persistentClock.setSingleLine();
            persistentClock.setShadowLayer(u * 3.8f, 0, u * 1.2f, 0xd4000000);
            persistentClock.setText(styledWallTime(initialPersistentTime));
            tvTopRightHud.addView(persistentClock, new LinearLayout.LayoutParams(-2, -2));

            // Starts hidden because controlsVisible == true on entry; reveals automatically in
            // full-screen playback once the toolbar hides.
            tvTopRightHud.setVisibility(View.GONE);
            FrameLayout.LayoutParams hudLp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.END);
            hudLp.topMargin = vp(a, 18);
            hudLp.rightMargin = vp(a, 26);
            a.playbackLayer.addView(tvTopRightHud, hudLp);
        } else {
            tvTopRightHud = null;
            hudProgressView = null;
            hudDivider = null;
            persistentClock = a.text("", 12.5f, 0xeef3f6fc);
            persistentClock.setTag("player-persistent-clock");
            persistentClock.setFocusable(false);
            persistentClock.setClickable(false);
            persistentClock.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            persistentClock.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            persistentClock.setFontFeatureSettings("tnum");
            if (android.os.Build.VERSION.SDK_INT >= 21) {
                persistentClock.setLetterSpacing(0.05f);
            }
            persistentClock.setIncludeFontPadding(false);
            persistentClock.setSingleLine();
            persistentClock.setPadding(a.dp(10), a.dp(4), a.dp(10), a.dp(4));
            persistentClock.setBackground(chromeSurface(0x7a10141a, 999, 0x24ffffff));
            persistentClock.setText(styledWallTime(initialPersistentTime));
            persistentClock.setVisibility(View.GONE);
            FrameLayout.LayoutParams pClockLp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.END);
            pClockLp.topMargin = a.dp(14);
            pClockLp.rightMargin = a.dp(18);
            a.playbackLayer.addView(persistentClock, pClockLp);
        }
        final Runnable persistentClockTicker =
                new Runnable() {
                    @Override
                    public void run() {
                        if (!persistentClock.isAttachedToWindow()
                                || a.playerChrome != PlayerChrome.this) return;
                        syncClockViews();
                        persistentClock.postDelayed(this, 15000);
                    }
                };
        persistentClock.addOnAttachStateChangeListener(
                new View.OnAttachStateChangeListener() {
                    @Override
                    public void onViewAttachedToWindow(View v) {
                        v.removeCallbacks(persistentClockTicker);
                        v.postDelayed(persistentClockTicker, 15000);
                    }

                    @Override
                    public void onViewDetachedFromWindow(View v) {
                        v.removeCallbacks(persistentClockTicker);
                    }
                });

        a.playerOverlay = overlay;
        a.controlsVisible = true;

        boolean reducedTransparency =
                a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        boolean reducedMotion = MobileMotion.isReduced(a);
        startSpecBanner = new StartSpecBanner(a, a.isTvDevice());
        startSpecBanner.setAccessibilityFlags(reducedMotion, reducedTransparency);
        FrameLayout.LayoutParams specLp =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.LEFT);
        specLp.leftMargin = a.dp(16);
        specLp.topMargin = a.dp(16);
        a.playbackLayer.addView(startSpecBanner, specLp);

        slimProgressBar = new SlimProgressBar(a, a.isTvDevice());
        slimProgressBar.setReducedMotion(reducedMotion);
        if (!a.isTvDevice()) {
            slimProgressBar.setAccentColor(MobileTheme.of(a).accent);
        }
        a.playbackLayer.addView(
                slimProgressBar,
                new FrameLayout.LayoutParams(
                        -1, SlimProgressBar.preferredHeightPx(a, a.isTvDevice()), Gravity.BOTTOM));

        if (a.isTvDevice()) {
            tvScrubCapsule = new FastForwardScrubCapsule(a);
            tvScrubCapsule.setReducedTransparency(reducedTransparency);
            FrameLayout.LayoutParams scrubLp =
                    new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
            scrubLp.topMargin = vp(a, 54);
            a.playbackLayer.addView(tvScrubCapsule, scrubLp);
            bindTvSeekHintObserver();

            episodeHoldOverlay =
                    new EpisodeHoldSwitchOverlay(
                            a,
                            direction -> {
                                if (a.isFinishing()
                                        || a.playerChrome != this
                                        || a.playbackControls == null) return;
                                if (a.playbackControls.step(direction)) {
                                    a.toast(direction < 0 ? "正在切换上一集" : "正在切换下一集");
                                } else {
                                    a.toast(direction < 0 ? "已经是第一集" : "已经是最后一集");
                                }
                            });
            episodeHoldOverlay.setReducedMotion(a.reduced);
            a.playbackLayer.addView(
                    episodeHoldOverlay,
                    new FrameLayout.LayoutParams(
                            EpisodeHoldSwitchOverlay.preferredWidthPx(a),
                            EpisodeHoldSwitchOverlay.preferredHeightPx(a),
                            Gravity.CENTER));
        } else {
            tvScrubCapsule = null;
            episodeHoldOverlay = null;
        }

        firstPlayGestureHintSlot = new FrameLayout(a);
        firstPlayGestureHintSlot.setTag("player-first-play-gesture-hint-slot");
        firstPlayGestureHintSlot.setFocusable(false);
        firstPlayGestureHintSlot.setClickable(false);
        firstPlayGestureHintSlot.setVisibility(View.GONE);
        a.playbackLayer.addView(firstPlayGestureHintSlot, new FrameLayout.LayoutParams(-1, -1));

        dock.addOnLayoutChangeListener(
                (view, l, t, r, b, ol, ot, or, ob) -> {
                    if (b - t != ob - ot) scheduleLayout();
                });
        progress.addOnLayoutChangeListener(
                (view, l, t, r, b, ol, ot, or, ob) -> {
                    if (b - t != ob - ot) scheduleLayout();
                });
        scheduleLayout();
        syncMobileHudButtonVisibility();
    }

    boolean isPortraitRailShown() {
        return portraitRailShown;
    }

    private FrameLayout buildPortraitRailButton(
            int icon, String label, String tag, Runnable action) {
        FrameLayout btn = new FrameLayout(a);
        btn.setTag(tag);
        btn.setContentDescription(label);
        btn.setClickable(true);
        btn.setFocusable(false);
        GradientDrawable bg = a.bg(a.isReducedTransparency() ? 0xDC141720 : 0x8C141720, 14);
        bg.setStroke(MobileTheme.hairlinePx(a), 0x2EFFFFFF);
        btn.setBackground(bg);
        LinearLayout col = a.vertical();
        col.setGravity(Gravity.CENTER);
        MobileIcons.IconView iv = MobileIcons.create(a, icon, 16.5f, MainActivity.WHITE);
        iv.setStrokeWidthUnits(1.9f);
        col.addView(iv, new LinearLayout.LayoutParams(a.dp(17), a.dp(17)));
        TextView tv = a.text(label, 9.5f, 0xEBF3F5F9);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        tv.setIncludeFontPadding(false);
        tv.setSingleLine(true);
        LinearLayout.LayoutParams tvLp = new LinearLayout.LayoutParams(-2, -2);
        tvLp.topMargin = a.dp(2);
        col.addView(tv, tvLp);
        btn.addView(col, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        MobileMotion.bindPress(btn, 0.92f);
        btn.setOnClickListener(
                v -> {
                    cancelActiveTouchGesture();
                    if (action != null) action.run();
                });
        return btn;
    }

    void syncMobileHudButtonVisibility() {
        if (a.isTvDevice()) return;
        int toggles =
                MobilePlayerHudButtons.clampToggles(
                        a.mobilePrefs()
                                .getInt(
                                        Prefs.MOBILE_HUD_TOGGLES,
                                        MobilePlayerHudButtons.TOGGLE_ALL));
        boolean narrowPortrait =
                overlay != null
                        && overlay.getWidth() > 0
                        && overlay.getWidth() < overlay.getHeight()
                        && overlay.getWidth() < a.dp(440);
        if (mobilePipBtn != null) {
            mobilePipBtn.setVisibility(
                    !narrowPortrait
                                    && MobilePlayerHudButtons.isToggleEnabled(
                                            toggles, MobilePlayerHudButtons.TOGGLE_TOP_PIP)
                            ? View.VISIBLE
                            : View.GONE);
        }
        if (mobileCastBtn != null) {
            boolean showCast =
                    !a.privateMode
                            && !a.isCast()
                            && MobilePlayerHudButtons.isToggleEnabled(
                                    toggles, MobilePlayerHudButtons.TOGGLE_TOP_CAST);
            mobileCastBtn.setVisibility(showCast ? View.VISIBLE : View.GONE);
        }
        if (lockBtn != null) {
            boolean showLock =
                    !progressOnlyMode
                            && MobilePlayerHudButtons.isToggleEnabled(
                                    toggles, MobilePlayerHudButtons.TOGGLE_LEFT_LOCK);
            lockBtn.setVisibility(showLock ? View.VISIBLE : View.GONE);
        }
        if (portraitSideRail != null) {
            if (!portraitRailShown) {
                portraitSideRail.setVisibility(View.GONE);
            } else {
                portraitSideRail.setVisibility(progressOnlyMode ? View.INVISIBLE : View.VISIBLE);
                int epCount =
                        a.activeLine != null && a.activeLine.episodes != null
                                ? a.activeLine.episodes.size()
                                : 0;
                boolean showStep =
                        PlaybackControls.shouldShowEpisodeSteppers(isLiveStream, epCount)
                                && MobilePlayerHudButtons.isToggleEnabled(
                                        toggles, MobilePlayerHudButtons.TOGGLE_LEFT_STEPPERS);
                int stepVis = showStep ? View.VISIBLE : View.GONE;
                if (portraitPrevBtn != null) portraitPrevBtn.setVisibility(stepVis);
                if (portraitNextBtn != null) portraitNextBtn.setVisibility(stepVis);
            }
        }
        if (shortDramaBadge != null) {
            shortDramaBadge.setVisibility(
                    PlaybackController.isShortDramaMode(a) ? View.VISIBLE : View.GONE);
        }
    }

    private void cancelActiveTouchGesture() {
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.cancelActiveGesture();
        }
    }

    FrameLayout buildMobileSeekCircle(int icon, String desc, int deltaMs) {
        FrameLayout btn = new FrameLayout(a);
        btn.setContentDescription(desc);
        btn.setClickable(true);
        btn.setFocusable(false);
        GradientDrawable bg = a.bg(a.isReducedTransparency() ? 0xD8141720 : 0x8A141720, 999);
        bg.setStroke(MobileTheme.hairlinePx(a), 0x2AFFFFFF);
        btn.setBackground(bg);
        MobileIcons.IconView iv = MobileIcons.create(a, icon, 24f, MainActivity.WHITE);
        iv.setStrokeWidthUnits(1.9f);
        btn.addView(iv, new FrameLayout.LayoutParams(a.dp(24), a.dp(24), Gravity.CENTER));
        MobileMotion.bindPress(btn, 0.92f);
        btn.setOnClickListener(
                v -> {
                    cancelActiveTouchGesture();
                    if (a.player != null && a.prepared) {
                        int dur = Math.max(1, a.player.getDuration());
                        int cur =
                                a.playbackControls != null
                                        ? a.playbackControls.displayPosition(
                                                a.player.getCurrentPosition())
                                        : a.player.getCurrentPosition();
                        int next = Math.max(0, Math.min(dur, cur + deltaMs));
                        if (a.playbackControls != null) a.playbackControls.recordUserSeek(next);
                        a.player.seekTo(next);
                        if (a.playClock != null && dur > 1) {
                            a.playClock.setText(
                                    PlaybackController.formatTime(next)
                                            + " / "
                                            + PlaybackController.formatTime(dur));
                        }
                    }
                    a.showControls(true);
                });
        return btn;
    }

    void updateMobileTopStatus(
            String clockText, int batteryPercent, boolean charging, String netSpeed) {
        if (mobileTopStatusRow == null) return;
        boolean customPos =
                MobilePlayerOverlay.hasCustomCornerHudPosition(
                        a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_ANCHOR, 0),
                        a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_X, 0),
                        a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_Y, 0));
        if (customPos) {
            mobileTopStatusRow.setVisibility(View.GONE);
            return;
        }
        int mask = a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD, 7);
        boolean netPrefOn = (mask & Prefs.HUD_NET_SPEED) != 0;
        String cleanNet = netSpeed == null ? "" : netSpeed.trim();
        boolean hadNetVisible =
                mobileNetSpeedView != null && mobileNetSpeedView.getVisibility() == View.VISIBLE;
        boolean hasNet = netPrefOn && (!cleanNet.isEmpty() || hadNetVisible);
        String displayNet = cleanNet.isEmpty() ? "0 KB/s" : cleanNet;
        boolean hasBat = (mask & Prefs.HUD_BATTERY) != 0 && batteryPercent >= 0;
        boolean hasClock =
                (mask & Prefs.HUD_CLOCK) != 0 && clockText != null && !clockText.trim().isEmpty();

        if (mobileNetSpeedView != null) {
            int targetVis = hasNet ? View.VISIBLE : View.GONE;
            if (mobileNetSpeedView.getVisibility() != targetVis) {
                mobileNetSpeedView.setVisibility(targetVis);
            }
            if (hasNet && !displayNet.contentEquals(mobileNetSpeedView.getText())) {
                mobileNetSpeedView.setText(displayNet);
            }
        }
        if (mobileStatusSep1 != null) {
            int sep1Vis = hasNet && hasBat ? View.VISIBLE : View.GONE;
            if (mobileStatusSep1.getVisibility() != sep1Vis) {
                mobileStatusSep1.setVisibility(sep1Vis);
            }
        }
        if (mobileBatteryIcon != null && mobileBatteryText != null) {
            int batVis = hasBat ? View.VISIBLE : View.GONE;
            if (mobileBatteryIcon.getVisibility() != batVis) {
                mobileBatteryIcon.setVisibility(batVis);
            }
            if (mobileBatteryText.getVisibility() != batVis) {
                mobileBatteryText.setVisibility(batVis);
            }
            if (hasBat) {
                int clamped = Math.min(100, batteryPercent);
                mobileBatteryIcon.setLevel(clamped, charging);
                String batLabel = clamped + "%";
                if (!batLabel.contentEquals(mobileBatteryText.getText())) {
                    mobileBatteryText.setText(batLabel);
                }
            }
        }
        if (mobileStatusSep2 != null) {
            int sep2Vis = (hasNet || hasBat) && hasClock ? View.VISIBLE : View.GONE;
            if (mobileStatusSep2.getVisibility() != sep2Vis) {
                mobileStatusSep2.setVisibility(sep2Vis);
            }
        }
        if (mobileTopClockView != null) {
            int clockVis = hasClock ? View.VISIBLE : View.GONE;
            if (mobileTopClockView.getVisibility() != clockVis) {
                mobileTopClockView.setVisibility(clockVis);
            }
            if (hasClock && !clockText.contentEquals(mobileTopClockView.getText())) {
                mobileTopClockView.setText(clockText);
            }
        }
        boolean wideEnough =
                overlay == null || overlay.getWidth() <= 0 || overlay.getWidth() >= a.dp(460);
        int rowVis = wideEnough && (hasNet || hasBat || hasClock) ? View.VISIBLE : View.GONE;
        if (mobileTopStatusRow.getVisibility() != rowVis) {
            mobileTopStatusRow.setVisibility(rowVis);
        }
    }

    void scheduleLayout() {
        if (layoutPending) return;
        layoutPending = true;
        overlay.post(
                () -> {
                    layoutPending = false;
                    if (a.playerChrome == this) relayout();
                });
    }

    void safeInsets(int left, int top, int right, int bottom) {
        windowInsets.set(left, top, right, bottom);
        relayout();
    }

    void relayout() {
        // A rotation request is not a measurement. OEM bars, multi-window and
        // embedded playback can all leave this layer smaller than the display.
        int measuredWidth = overlay.getWidth(), measuredHeight = overlay.getHeight();
        if (measuredWidth <= 0 || measuredHeight <= 0) return;
        boolean portrait = measuredWidth < measuredHeight;
        Rect safe = new Rect(0, 0, measuredWidth, measuredHeight);
        Rect visible = new Rect();
        if (overlay.getLocalVisibleRect(visible)) safe.intersect(visible);
        if (!a.isTvDevice()) {
            int[] location = new int[2];
            overlay.getLocationInWindow(location);
            View decor = a.getWindow().getDecorView();
            if (portrait) {
                safe.left = Math.max(safe.left, windowInsets.left - location[0]);
                safe.top =
                        Math.max(
                                safe.top,
                                Math.min(a.dp(48), Math.max(0, windowInsets.top - location[1])));
                safe.right =
                        Math.min(safe.right, decor.getWidth() - windowInsets.right - location[0]);
                safe.bottom =
                        Math.min(
                                safe.bottom,
                                decor.getHeight()
                                        - Math.min(a.dp(48), windowInsets.bottom)
                                        - location[1]);
            } else {
                int leftCutout = Math.min(a.dp(24), Math.max(0, windowInsets.left - location[0]));
                int rightCutout =
                        Math.min(
                                a.dp(24),
                                Math.max(
                                        0,
                                        windowInsets.right
                                                - Math.max(
                                                        0,
                                                        decor.getWidth()
                                                                - location[0]
                                                                - measuredWidth)));
                safe.left = Math.max(safe.left, leftCutout);
                safe.right = Math.min(safe.right, measuredWidth - rightCutout);
            }
        }
        safe.left = Math.max(0, Math.min(measuredWidth, safe.left));
        safe.top = Math.max(0, Math.min(measuredHeight, safe.top));
        safe.right = Math.max(safe.left, Math.min(measuredWidth, safe.right));
        safe.bottom = Math.max(safe.top, Math.min(measuredHeight, safe.bottom));
        int nextPadR = measuredWidth - safe.right;
        int nextPadB = measuredHeight - safe.bottom;
        if (overlay.getPaddingLeft() != safe.left
                || overlay.getPaddingTop() != safe.top
                || overlay.getPaddingRight() != nextPadR
                || overlay.getPaddingBottom() != nextPadB) {
            overlay.setPadding(safe.left, safe.top, nextPadR, nextPadB);
        }
        if (persistentClock != null
                && persistentClock.getLayoutParams() instanceof FrameLayout.LayoutParams) {
            FrameLayout.LayoutParams pLp =
                    (FrameLayout.LayoutParams) persistentClock.getLayoutParams();
            int nextTop = a.isTvDevice() ? vp(a, 22) : Math.max(a.dp(12), safe.top + a.dp(10));
            int nextRight =
                    a.isTvDevice()
                            ? vp(a, 32)
                            : Math.max(a.dp(16), (measuredWidth - safe.right) + a.dp(14));
            if (pLp.topMargin != nextTop || pLp.rightMargin != nextRight) {
                pLp.topMargin = nextTop;
                pLp.rightMargin = nextRight;
                persistentClock.setLayoutParams(pLp);
            }
        }
        if (unlockPill != null
                && unlockPill.getLayoutParams() instanceof FrameLayout.LayoutParams) {
            FrameLayout.LayoutParams uLp = (FrameLayout.LayoutParams) unlockPill.getLayoutParams();
            int nextLeft = Math.max(a.dp(16), safe.left + a.dp(12));
            if (uLp.leftMargin != nextLeft) {
                uLp.leftMargin = nextLeft;
                unlockPill.setLayoutParams(uLp);
            }
        }
        if (startSpecBanner != null) {
            int headingBottom = heading != null ? safe.top + heading.getBottom() : safe.top;
            startSpecBanner.updateSafeLayout(safe.left, safe.top, headingBottom);
        }
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.updateSafeTop(safe.top);
        }
        if (a.playbackControls != null) {
            a.playbackControls.updateSafeTop(safe.top);
        }
        int width = safe.width(), height = safe.height();
        boolean mobileLandscape = !a.isTvDevice() && !portrait;
        boolean compact = !a.isTvDevice() && (mobileLandscape || height < a.dp(440));
        if (!a.isTvDevice()) {
            int padRight = measuredWidth - safe.right;
            int padBottom = measuredHeight - safe.bottom;
            place(
                    topShade,
                    -1,
                    safe.top + a.dp(compact ? 104 : 132),
                    Gravity.TOP,
                    -safe.left,
                    -safe.top,
                    -padRight,
                    0);
            place(
                    bottomShade,
                    -1,
                    padBottom + a.dp(compact ? 148 : 186),
                    Gravity.BOTTOM,
                    -safe.left,
                    0,
                    -padRight,
                    -padBottom);
        }
        if (titleView != null) {
            if (modernTv) {
                setTextSizePxIfChanged(titleView, modernUnit(a) * 20.5f);
            } else if (a.isTvDevice()) {
                setTextSizeSpIfChanged(titleView, portrait ? 20f : 26f);
            } else {
                setTextSizeSpIfChanged(titleView, compact ? 14.5f : 15.5f);
            }
        }
        boolean ultraShort = !a.isTvDevice() && height < a.dp(325);
        if (a.isTvDevice()) {
            setTextSizeSpIfChanged(episodeLabel, 13.5f);
            int epVis = modernTv ? View.GONE : View.VISIBLE;
            if (episodeLabel.getVisibility() != epVis) episodeLabel.setVisibility(epVis);
        } else {
            setTextSizeSpIfChanged(episodeLabel, compact ? 11f : 11.5f);
            boolean hasLineText =
                    episodeLabel.getText() != null && episodeLabel.getText().length() > 0;
            int epVis = !ultraShort && hasLineText ? View.VISIBLE : View.GONE;
            if (episodeLabel.getVisibility() != epVis) episodeLabel.setVisibility(epVis);
        }
        if (mobileTopStatusRow != null) {
            boolean customPos =
                    MobilePlayerOverlay.hasCustomCornerHudPosition(
                            a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_ANCHOR, 0),
                            a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_X, 0),
                            a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD_OFFSET_Y, 0));
            mobileTopStatusRow.setVisibility(
                    !customPos && width >= a.dp(460) ? View.VISIBLE : View.GONE);
        }
        if (mobileRotateIcon != null && mobileRotateBtn != null) {
            mobileRotateIcon.setIcon(
                    portrait ? MobileIcons.IC_FULLSCREEN : MobileIcons.IC_EXIT_FULLSCREEN);
            mobileRotateBtn.setContentDescription(portrait ? "全屏横屏" : "退出全屏");
        }
        if (mobileLiveRotateIcon != null) {
            mobileLiveRotateIcon.setIcon(
                    portrait ? MobileIcons.IC_FULLSCREEN : MobileIcons.IC_EXIT_FULLSCREEN);
        }
        if (a.playStatus != null) {
            if (a.isTvDevice()) {
                a.playStatus.setVisibility(
                        modernTv && a.prepared && a.playing && !loading ? View.GONE : View.VISIBLE);
            } else {
                boolean showStatus = !a.prepared && !loading;
                a.playStatus.setVisibility(showStatus ? View.VISIBLE : View.GONE);
            }
        }
        if (centerRow != null && rewindBtn != null && forwardBtn != null) {
            int sideSz = a.dp((compact || portrait) ? 44 : 50);
            int centerSz = a.dp(portrait ? 56 : (compact ? 58 : 64));
            int gap = a.dp((compact || portrait) ? 24 : 30);
            LinearLayout.LayoutParams rLp = (LinearLayout.LayoutParams) rewindBtn.getLayoutParams();
            LinearLayout.LayoutParams fLp =
                    (LinearLayout.LayoutParams) forwardBtn.getLayoutParams();
            LinearLayout.LayoutParams cLp = (LinearLayout.LayoutParams) state.getLayoutParams();
            if (rLp.width != sideSz || cLp.width != centerSz || cLp.leftMargin != gap) {
                rLp.width = rLp.height = sideSz;
                fLp.width = fLp.height = sideSz;
                cLp.width = cLp.height = centerSz;
                cLp.leftMargin = cLp.rightMargin = gap;
                rewindBtn.setLayoutParams(rLp);
                forwardBtn.setLayoutParams(fLp);
                state.setLayoutParams(cLp);
            }
        }
        if (modernTv) {
            float u = modernUnit(a);
            if (wallClock != null) {
                wallClock.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 15.0f);
            }
            if (cardTitleView != null) {
                cardTitleView.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 14.5f);
            }
            if (a.playClock != null) {
                a.playClock.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 11.0f);
            }
            if (seekHint != null) {
                seekHint.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, u * 10.5f);
            }
            dock.setPadding(vp(a, 20), vp(a, 12.5f), vp(a, 20), vp(a, 11.5f));
            int cardWidth = Math.max(vp(a, 260), Math.min(vp(a, 824), Math.round(width * 0.855f)));
            place(
                    dock,
                    cardWidth,
                    -2,
                    Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL,
                    0,
                    0,
                    0,
                    vp(a, 22));
            int side = Math.max(vp(a, 24), (width - cardWidth) / 2);
            place(heading, -1, -2, Gravity.TOP, side, Math.min(vp(a, 22), height / 8), side, 0);
        } else if (a.isTvDevice()) {
            dock.setPadding(a.dp(6), a.dp(5), a.dp(6), a.dp(5));
            int edge = Math.min(a.dp(16), width / 8);
            int maxDock = a.dp(612);
            int dockWidth = Math.max(0, Math.min(maxDock, width - edge * 2));
            int dockBottom = a.dp(16);
            place(
                    dock,
                    dockWidth,
                    -2,
                    Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL,
                    0,
                    0,
                    0,
                    dockBottom);
            int left = Math.min(a.dp(24), width / 8);
            int right = left;
            int trackWidth = Math.max(0, Math.min(a.dp(760), width - left - right));
            left += Math.max(0, (width - left - right - trackWidth) / 2);
            int progressHeight = Math.max(progress.getMeasuredHeight(), a.dp(62));
            int bottom = Math.max(a.dp(94), dock.getMeasuredHeight() + a.dp(28));
            bottom = Math.max(0, Math.min(bottom, height - progressHeight));
            place(progress, trackWidth, -2, Gravity.BOTTOM | Gravity.LEFT, left, 0, right, bottom);
            int side = Math.min(a.dp(44), width / 8);
            place(heading, -1, -2, Gravity.TOP, side, Math.min(a.dp(24), height / 8), side, 0);
        } else {
            // Mobile 4-layer Cinema Touch HUD:
            // Full-width Top Bar, unobstructed right half, horizontal bottom Deck (progress above
            // dock)
            int sideMargin = Math.min(a.dp(compact ? 16 : 14), Math.max(a.dp(10), width / 24));
            int deckWidth = Math.max(a.dp(140), width - sideMargin * 2);
            dock.setPadding(0, 0, 0, 0);
            int dockBottom = a.dp(compact ? 6 : 12);
            place(
                    dock,
                    deckWidth,
                    -2,
                    Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL,
                    sideMargin,
                    0,
                    sideMargin,
                    dockBottom);

            int measuredDockH = Math.max(dock.getMeasuredHeight(), a.dp(38));
            int progressHeight = Math.max(progress.getMeasuredHeight(), a.dp(34));
            int progressBottom =
                    Math.min(
                            Math.max(0, height - progressHeight),
                            dockBottom + measuredDockH + a.dp(compact ? 2 : 4));
            place(
                    progress,
                    deckWidth,
                    -2,
                    Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL,
                    sideMargin,
                    0,
                    sideMargin,
                    progressBottom);

            place(
                    heading,
                    -1,
                    -2,
                    Gravity.TOP,
                    sideMargin,
                    Math.min(a.dp(compact ? 6 : 10), height / 10),
                    sideMargin,
                    0);
            if (lockBtn != null) {
                int lockSz = a.dp(compact ? 40 : 42);
                if (portrait) {
                    int railBottom = progressBottom + progressHeight + a.dp(14);
                    place(
                            lockBtn,
                            lockSz,
                            lockSz,
                            Gravity.BOTTOM | Gravity.LEFT,
                            sideMargin,
                            0,
                            0,
                            railBottom);
                } else {
                    int lockBottomOffset = width < a.dp(420) ? a.dp(44) : 0;
                    place(
                            lockBtn,
                            lockSz,
                            lockSz,
                            Gravity.LEFT | Gravity.CENTER_VERTICAL,
                            sideMargin,
                            0,
                            0,
                            lockBottomOffset);
                }
            }
            portraitRailShown =
                    !isLiveStream && portrait && width >= a.dp(320) && height >= a.dp(540);
            if (portraitSideRail != null) {
                int railBottom = progressBottom + progressHeight + a.dp(14);
                place(
                        portraitSideRail,
                        -2,
                        -2,
                        Gravity.BOTTOM | Gravity.RIGHT,
                        0,
                        0,
                        sideMargin,
                        railBottom);
            }
            syncMobileHudButtonVisibility();
        }
        if (a.playbackControls != null) {
            a.playbackControls.relayout(mobileLandscape);
        }
        applyLoadingCardBounds(width);
    }

    private void applyLoadingCardBounds(int containerWidth) {
        if (loadingText == null || loadingSubText == null) return;
        int cardMax =
                resolveLoadingCardMaxWidthPx(
                        containerWidth, a.dp(40), a.dp(180), a.dp(a.isTvDevice() ? 360 : 288));
        int textMax = Math.max(a.dp(110), cardMax - a.dp(82));
        loadingText.setMaxWidth(textMax);
        loadingSubText.setMaxWidth(textMax);
    }

    static int resolveLoadingCardMaxWidthPx(
            int containerWidth, int sideMarginPx, int minWidthPx, int maxCapPx) {
        int safeCap = Math.max(1, maxCapPx);
        int safeMin = Math.max(1, Math.min(minWidthPx, safeCap));
        if (containerWidth <= 0) return safeCap;
        int available = Math.max(1, containerWidth - Math.max(0, sideMarginPx) * 2);
        return Math.max(Math.min(safeMin, available), Math.min(safeCap, available));
    }

    private static final java.util.regex.Pattern LOADING_SIZE_TAG_PATTERN =
            java.util.regex.Pattern.compile(
                    "(?i)[\\[\\(【（]\\s*(\\d+(?:\\.\\d+)?\\s*(?:TB|GB|MB|GiB|MiB))\\s*[\\]\\)】）]");
    private static final java.util.regex.Pattern LOADING_EPISODE_MARKER_PATTERN =
            java.util.regex.Pattern.compile(
                    "(?i)(第\\s*\\d+\\s*[集话期]|(?:^|[^a-z0-9])(S\\d{1,2}E\\d{1,3}|EP?\\d{1,3})(?:$|[^a-z0-9]))");
    private static final java.util.regex.Pattern LOADING_RAW_RELEASE_PATTERN =
            java.util.regex.Pattern.compile(
                    "(?i)(?:\\.(?:mkv|mp4|m4v|avi|ts|m2ts|mov|webm|flv)(?:$|[^a-z0-9])|"
                            + "(?:^|[^a-z0-9])(?:web[-.]?dl|webrip|bluray|remux|2160p|1080p|720p|"
                            + "h\\.?265|h\\.?264|x265|x264|hevc|ddp\\d|atmos|hdr10)(?:$|[^a-z0-9]))");

    static String formatLoadingSubtitle(String videoTitle, String episodeName) {
        String title = videoTitle == null ? "" : videoTitle.trim();
        String ep = episodeName == null ? "" : episodeName.trim();
        String out;
        if (ep.isEmpty() || ep.equalsIgnoreCase(title) || isGenericEpisodeLabel(ep)) {
            out = title;
        } else {
            boolean rawFilename =
                    ep.length() > 26 || LOADING_RAW_RELEASE_PATTERN.matcher(ep).find();
            if (rawFilename) {
                String epMarker = extractEpisodeMarker(ep);
                String sizeTag = extractSizeTag(ep);
                if (!title.isEmpty()) {
                    if (!epMarker.isEmpty()) {
                        out = title + " · " + epMarker;
                    } else if (!sizeTag.isEmpty()) {
                        out = title + " · " + sizeTag;
                    } else {
                        out = title;
                    }
                } else if (!epMarker.isEmpty()) {
                    out = sizeTag.isEmpty() ? epMarker : epMarker + " · " + sizeTag;
                } else {
                    String cleaned =
                            LOADING_SIZE_TAG_PATTERN
                                    .matcher(ep)
                                    .replaceAll(" ")
                                    .replaceAll(
                                            "(?i)\\.(?:mkv|mp4|m4v|avi|ts|m2ts|mov|webm|flv)$", "")
                                    .replaceAll("\\s+", " ")
                                    .trim();
                    out = cleaned.isEmpty() ? ep : cleaned;
                }
            } else {
                out = title.isEmpty() ? ep : title + " · " + ep;
            }
        }
        return clampLoadingText(out, 34);
    }

    private static boolean isGenericEpisodeLabel(String ep) {
        return "正片".equals(ep)
                || "HD".equalsIgnoreCase(ep)
                || "4K".equalsIgnoreCase(ep)
                || "1080P".equalsIgnoreCase(ep)
                || "超清".equals(ep);
    }

    private static String extractEpisodeMarker(String raw) {
        java.util.regex.Matcher m = LOADING_EPISODE_MARKER_PATTERN.matcher(raw);
        if (!m.find()) return "";
        String g2 = m.group(2);
        String token = (g2 != null && !g2.isEmpty()) ? g2 : m.group(1);
        return token == null ? "" : token.replaceAll("\\s+", "").toUpperCase(java.util.Locale.ROOT);
    }

    private static String extractSizeTag(String raw) {
        java.util.regex.Matcher m = LOADING_SIZE_TAG_PATTERN.matcher(raw);
        if (!m.find()) return "";
        String g1 = m.group(1);
        return g1 == null ? "" : g1.replaceAll("\\s+", "").toUpperCase(java.util.Locale.ROOT);
    }

    private static String clampLoadingText(String text, int maxChars) {
        if (text == null) return "";
        String trimmed = text.trim();
        if (trimmed.length() <= maxChars) return trimmed;
        return trimmed.substring(0, Math.max(1, maxChars - 1)).trim() + "…";
    }

    private static String resolveInitialLoadingHeadline(Cms.Episode episode) {
        if (episode != null && episode.media != null) {
            int qIdx = episode.media.optInt("_qualityIdx", 0);
            org.json.JSONArray qualities = episode.media.optJSONArray("qualities");
            if (qIdx > 0 && qualities != null && qIdx < qualities.length()) {
                org.json.JSONObject q = qualities.optJSONObject(qIdx);
                String qName = q != null ? q.optString("name", "").trim() : "";
                if (!qName.isEmpty()) {
                    return "正在切换至 " + clampLoadingText(qName, 14) + "…";
                }
            }
        }
        return "正在加载播放…";
    }

    void setLoadingStatus(String headline, String subtitle) {
        if (loadingText != null && headline != null && !headline.trim().isEmpty()) {
            loadingText.setText(clampLoadingText(headline, 22));
        }
        if (loadingSubText != null && subtitle != null) {
            String sub = clampLoadingText(subtitle, 34);
            loadingSubText.setText(sub);
            loadingSubText.setVisibility(sub.isEmpty() ? View.GONE : View.VISIBLE);
        }
    }

    private static void setTextSizeSpIfChanged(TextView tv, float sp) {
        if (tv == null) return;
        float targetPx =
                android.util.TypedValue.applyDimension(
                        android.util.TypedValue.COMPLEX_UNIT_SP,
                        sp,
                        tv.getResources().getDisplayMetrics());
        if (Math.abs(tv.getTextSize() - targetPx) > 0.5f) {
            tv.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, sp);
        }
    }

    private static void setTextSizePxIfChanged(TextView tv, float px) {
        if (tv == null) return;
        if (Math.abs(tv.getTextSize() - px) > 0.5f) {
            tv.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, px);
        }
    }

    private void place(
            View view,
            int width,
            int height,
            int gravity,
            int left,
            int top,
            int right,
            int bottom) {
        FrameLayout.LayoutParams p = (FrameLayout.LayoutParams) view.getLayoutParams();
        if (p.width == width
                && p.height == height
                && p.gravity == gravity
                && p.leftMargin == left
                && p.topMargin == top
                && p.rightMargin == right
                && p.bottomMargin == bottom) return;
        p.width = width;
        p.height = height;
        p.gravity = gravity;
        p.setMargins(left, top, right, bottom);
        view.setLayoutParams(p);
    }

    private void bindTvSeekHintObserver() {
        if (tvScrubCapsule == null || seekHint == null) return;
        seekHint.addTextChangedListener(
                new TextWatcher() {
                    @Override
                    public void beforeTextChanged(
                            CharSequence s, int start, int count, int after) {}

                    @Override
                    public void onTextChanged(CharSequence s, int start, int before, int count) {}

                    @Override
                    public void afterTextChanged(Editable s) {
                        syncTvScrubCapsule();
                    }
                });
    }

    void syncTvScrubCapsule() {
        if (tvScrubCapsule == null) return;
        if (a.seekGesture.active && a.seekGesture.duration > 0) {
            long now = SystemClock.uptimeMillis();
            int curPos =
                    a.player != null && a.prepared
                            ? a.player.getCurrentPosition()
                            : a.seekGesture.initialTarget;
            tvScrubCapsule.updatePreview(
                    a.seekGesture.target,
                    a.seekGesture.duration,
                    a.seekGesture.target - curPos,
                    a.seekGesture.direction,
                    a.seekGesture.speed(now),
                    a.seekGesture.accelerated(now));
        } else {
            tvScrubCapsule.hide();
        }
    }

    private void renderMobileInlineSpecBadges(java.util.List<StartSpecBanner.Badge> badges) {
        if (mobileSpecBadgeRow == null) return;
        latestMobileSpecBadges =
                badges == null
                        ? java.util.Collections.emptyList()
                        : new java.util.ArrayList<>(badges);
        refreshMobileHeaderBadges();
    }

    void refreshMobileHeaderBadges() {
        if (mobileSpecBadgeRow == null || a.isTvDevice()) return;
        String kernelLabel = "";
        if (a.player != null) {
            kernelLabel = a.player.activeEngineShortLabel();
        } else if (a.prefs != null) {
            int eng = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
            kernelLabel = eng == 3 ? "MPV" : (eng == 2 ? "IJK" : (eng == 1 ? "系统" : "Media3"));
        }
        StringBuilder sig = new StringBuilder();
        int limit = Math.min(2, latestMobileSpecBadges.size());
        for (int i = 0; i < limit; i++) {
            sig.append(latestMobileSpecBadges.get(i).label).append('|');
        }
        sig.append("k:").append(kernelLabel);
        String nextSig = sig.toString();
        if (nextSig.equals(lastMobileSpecSignature)) return;
        lastMobileSpecSignature = nextSig;

        mobileSpecBadgeRow.removeAllViews();
        boolean solid = a.prefs != null && a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false);
        int added = 0;
        for (int i = 0; i < limit; i++) {
            StartSpecBanner.Badge b = latestMobileSpecBadges.get(i);
            TextView pill = a.text(b.label, 9.5f, b.textArgb);
            pill.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            pill.setSingleLine(true);
            pill.setIncludeFontPadding(false);
            pill.setGravity(Gravity.CENTER);
            pill.setPadding(a.dp(5.5f), a.dp(1.5f), a.dp(5.5f), a.dp(1.5f));
            GradientDrawable bg = a.bg(solid ? b.solidFillArgb : b.fillArgb, 4.5f);
            bg.setStroke(MobileTheme.hairlinePx(a), b.strokeArgb);
            pill.setBackground(bg);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
            if (added > 0) lp.leftMargin = a.dp(4);
            mobileSpecBadgeRow.addView(pill, lp);
            added++;
        }
        if (kernelLabel != null && !kernelLabel.isEmpty()) {
            int accent = MobileTheme.of(a).accent;
            TextView kPill = a.text(kernelLabel, 9.5f, 0xFFF3F5F9);
            kPill.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
            kPill.setSingleLine(true);
            kPill.setIncludeFontPadding(false);
            kPill.setGravity(Gravity.CENTER);
            kPill.setPadding(a.dp(5.5f), a.dp(1.5f), a.dp(5.5f), a.dp(1.5f));
            GradientDrawable kBg = a.bg(MobileTheme.withAlpha(accent, solid ? 0x99 : 0x45), 4.5f);
            kBg.setStroke(MobileTheme.hairlinePx(a), MobileTheme.withAlpha(accent, 0x99));
            kPill.setBackground(kBg);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
            if (added > 0) lp.leftMargin = a.dp(4);
            mobileSpecBadgeRow.addView(kPill, lp);
            added++;
        }
        mobileSpecBadgeRow.setVisibility(added > 0 ? View.VISIBLE : View.GONE);
    }

    void resolution(int width, int height) {
        if (a.player != null && a.prepared) {
            resolution.setText(a.player.videoResolution());
        } else {
            resolution.setText(width > 0 && height > 0 ? width + " × " + height : "分辨率未知");
        }
        if (width > 0 && height > 0 && startSpecBanner != null) {
            java.util.List<String> trackBadges =
                    a.player != null && a.prepared
                            ? a.player.mediaBadges()
                            : java.util.Collections.emptyList();
            String lineName =
                    a.activeLine != null && a.activeLine.name != null ? a.activeLine.name : "";
            String epName =
                    a.activeEpisode != null && a.activeEpisode.name != null
                            ? a.activeEpisode.name
                            : "";
            boolean specEnabled = PlayerHudPrefs.isStartSpecHudEnabled(a);
            startSpecBanner.scheduleIfReady(
                    trackBadges,
                    width,
                    height,
                    lineName,
                    epName,
                    specEnabled,
                    isLiveStream,
                    a.miniMode,
                    a.controlsVisible);
            renderMobileInlineSpecBadges(startSpecBanner.getLatestBadges());
        }
    }

    void setLoading(boolean value) {
        loading = value;
        update();
    }

    void setHdrSurfaceActive(boolean active) {
        if (this.hdrSurfaceActive == active) return;
        this.hdrSurfaceActive = active;
        update();
    }

    void cancelEpisodeHoldSwitch() {
        if (episodeHoldOverlay != null) {
            episodeHoldOverlay.cancel();
        }
    }

    /**
     * Suppresses background 1Hz RGBA HUD redraws on Android TV HDR SurfaceView playback while
     * main controls are hidden so Amlogic/MediaTek HWC2 compositors remain locked in hardware HDR
     * VPP overlay instead of periodically dropping into GPU mixed composition (which flashes HDR
     * video toward SDR for ~200–300ms per HUD tick).
     */
    static boolean shouldSuppressLiveHudRedraws(
            boolean tvDevice, boolean hdrSurfaceActive, boolean controlsVisible) {
        return tvDevice && hdrSurfaceActive && !controlsVisible;
    }

    void switchEpisode(Cms.Episode episode, Cms.Line line) {
        cancelEpisodeHoldSwitch();
        hdrSurfaceActive = false;
        PlaybackControls.markSleepTimerInPlaceSwitch();
        if (startSpecBanner != null) startSpecBanner.resetEpisode();
        latestMobileSpecBadges = java.util.Collections.emptyList();
        lastMobileSpecSignature = "";
        if (mobileSpecBadgeRow != null) {
            mobileSpecBadgeRow.removeAllViews();
            mobileSpecBadgeRow.setVisibility(View.GONE);
        }
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.onEpisodeSwitch();
        }
        if (a.playbackControls != null) {
            a.playbackControls.resetEpisodeTransientState();
        }
        String lineName = line == null || line.name == null ? "" : line.name;
        String epName = episode == null || episode.name == null ? "" : episode.name;
        if (a.isTvDevice()) {
            episodeLabel.setText(epName + (lineName.isEmpty() ? "" : "  ·  " + lineName));
        } else {
            boolean multiEp = line != null && line.episodes != null && line.episodes.size() > 1;
            if (titleView != null) {
                String nextHeaderTitle =
                        formatMobileHeaderTitle(
                                chromeVideo != null ? chromeVideo.title : "", epName, multiEp);
                if (!nextHeaderTitle.contentEquals(titleView.getText())) {
                    titleView.setText(nextHeaderTitle);
                }
            }
            if (!lineName.contentEquals(episodeLabel.getText())) {
                episodeLabel.setText(lineName);
            }
            int nextEpVis = lineName.isEmpty() ? View.GONE : View.VISIBLE;
            if (episodeLabel.getVisibility() != nextEpVis) {
                episodeLabel.setVisibility(nextEpVis);
            }
        }
        if (cardTitleView != null) {
            cardTitleView.setText(formatCardTitle(chromeVideo, episode));
        }
        resolution.setText("分辨率读取中");
        String loadingSub =
                formatLoadingSubtitle(chromeVideo != null ? chromeVideo.title : "", epName);
        if (a.playStatus != null) a.playStatus.setText("正在加载播放…");
        setLoadingStatus("正在切换剧集…", loadingSub);
        loading = true;
        update();
    }

    /**
     * Resolves progress-only seek preview mode independently from {@code player_slim_progress},
     * which only governs the persistent 2dp {@link SlimProgressBar} while HUD controls are hidden.
     */
    static boolean resolveProgressOnlyMode(
            boolean requestedProgressOnly, boolean slimProgressEnabled) {
        return requestedProgressOnly;
    }

    static boolean shouldShowSlimProgressBar(
            boolean controlsVisible,
            boolean miniMode,
            boolean live,
            boolean prepared,
            int durationMs,
            boolean slimProgressEnabled) {
        return !controlsVisible
                && !miniMode
                && !live
                && prepared
                && durationMs > 0
                && slimProgressEnabled;
    }

    void setProgressOnlyMode(boolean progressOnly) {
        boolean slimOn =
                a.isTvDevice()
                        ? PlayerHudPrefs.isSlimProgressEnabled(a)
                        : PlayerHudPrefs.isUnifiedSlimProgressEnabled(a, a.mobilePrefs());
        boolean resolved = resolveProgressOnlyMode(progressOnly, slimOn);
        if (this.progressOnlyMode == resolved) return;
        this.progressOnlyMode = resolved;
        int otherVis = resolved ? View.INVISIBLE : View.VISIBLE;
        topShade.setVisibility(otherVis);
        heading.setVisibility(otherVis);
        if (modernTv) {
            dock.setVisibility(View.VISIBLE);
            if (actionHost != null) actionHost.setVisibility(otherVis);
        } else {
            dock.setVisibility(otherVis);
            if (lockBtn != null || portraitSideRail != null) {
                if (resolved) {
                    if (lockBtn != null) lockBtn.setVisibility(View.INVISIBLE);
                    if (portraitSideRail != null && portraitRailShown) {
                        portraitSideRail.setVisibility(View.INVISIBLE);
                    }
                } else {
                    syncMobileHudButtonVisibility();
                }
            }
        }
        seekHint.setVisibility(resolved ? View.VISIBLE : View.GONE);
        update();
        if (a.playbackControls != null) {
            a.playbackControls.visible(a.controlsVisible);
        }
    }

    void updatePlaybackHud(int displayPosMs, int durationMs, boolean live) {
        boolean suppressLiveHud =
                shouldSuppressLiveHudRedraws(a.isTvDevice(), hdrSurfaceActive, a.controlsVisible);
        if (slimProgressBar != null) {
            if (suppressLiveHud) {
                slimProgressBar.setActiveVisible(false);
            } else {
                slimProgressBar.setProgress(displayPosMs, durationMs);
                syncSlimProgressVisibility(durationMs, live);
            }
        }
        if (tvTopRightHud == null || hudProgressView == null || suppressLiveHud) return;
        String elapsed;
        String total;
        if (live && durationMs <= 0) {
            elapsed = "直播";
            total = "";
        } else {
            elapsed = PlaybackController.formatTime(Math.max(0, displayPosMs));
            total = durationMs > 0 ? PlaybackController.formatTime(durationMs) : "--:--";
        }
        String key = elapsed + "/" + total;
        if (!key.equals(lastHudProgressKey)) {
            lastHudProgressKey = key;
            hudProgressView.setText(formatTvHudProgress(elapsed, total));
        }
    }

    private void syncSlimProgressVisibility(int durationMs, boolean live) {
        if (slimProgressBar == null) return;
        slimProgressBar.setReducedMotion(MobileMotion.isReduced(a));
        if (!a.isTvDevice()) {
            slimProgressBar.setAccentColor(MobileTheme.of(a).accent);
        }
        boolean suppressLiveHud =
                shouldSuppressLiveHudRedraws(a.isTvDevice(), hdrSurfaceActive, a.controlsVisible);
        boolean slimPrefOn =
                a.isTvDevice()
                        ? PlayerHudPrefs.isSlimProgressEnabled(a)
                        : PlayerHudPrefs.isUnifiedSlimProgressEnabled(a, a.mobilePrefs());
        // On mobile, MobilePlayerOverlay already owns the unified bottom slim bar; avoid drawing a
        // second overlapping bar when the overlay is attached.
        boolean delegatedToOverlay = !a.isTvDevice() && a.mobilePlayerOverlay != null;
        boolean showSlim =
                !suppressLiveHud
                        && !delegatedToOverlay
                        && shouldShowSlimProgressBar(
                                a.controlsVisible,
                                a.miniMode,
                                live,
                                a.prepared,
                                durationMs,
                                slimPrefOn);
        slimProgressBar.setActiveVisible(showSlim);
    }

    /**
     * Interruptible, coordinated 3-region Cinema HUD show/hide animation for mobile/tablet: top
     * bar glides from {@code -8dp}, bottom deck glides from {@code +10dp}, center cluster pops from
     * {@code 0.94x} using {@link MotionTokens#DURATION_STANDARD_MS} / {@link
     * MotionTokens#DURATION_FAST_MS}. Honors {@link MobileMotion#isReduced} with {@code 120ms}
     * opacity-only crossfade and zero translation/scale.
     */
    void animateMobileControlsVisibility(boolean visible, boolean progressOnly, boolean changed) {
        animateMobileControlsVisibility(visible, progressOnly, changed, false);
    }

    void animateMobileControlsVisibility(
            boolean visible, boolean progressOnly, boolean changed, boolean wasProgressOnly) {
        if (a.isTvDevice() || overlay == null) return;
        final int gen = ++mobileHudAnimGen;
        boolean wasVisible = overlay.getVisibility() == View.VISIBLE;
        cancelMobileChromeAnimations();

        boolean reduced = MobileMotion.isReduced(a);
        boolean attached = UiCompat.isAttached(overlay);

        if (visible) {
            boolean expandingFromProgressOnly = wasProgressOnly && !progressOnly;
            boolean headingSteady =
                    wasVisible
                            && !changed
                            && !expandingFromProgressOnly
                            && overlay.getAlpha() >= 0.99f
                            && (heading == null || heading.getAlpha() >= 0.99f);
            boolean hasInFlight =
                    wasVisible && (overlay.getAlpha() < 0.99f || bottomShade.getAlpha() < 0.99f);
            boolean shouldAnimate =
                    attached
                            && !headingSteady
                            && (changed || !wasVisible || hasInFlight || expandingFromProgressOnly);
            if (!shouldAnimate) {
                overlay.setVisibility(View.VISIBLE);
                overlay.setAlpha(1f);
                overlay.setTranslationY(0f);
                resetMobileChromeTransforms();
                return;
            }
            if (reduced) {
                float startAlpha = wasVisible ? overlay.getAlpha() : 0f;
                resetMobileChromeTransforms();
                overlay.setTranslationY(0f);
                overlay.setAlpha(startAlpha);
                overlay.setVisibility(View.VISIBLE);
                overlay.animate()
                        .alpha(1f)
                        .setDuration(MotionTokens.DURATION_REDUCED_HUD_FADE_MS)
                        .setInterpolator(MotionTokens.createLinearInterpolator())
                        .withEndAction(null)
                        .start();
                return;
            }
            overlay.setAlpha(1f);
            overlay.setTranslationY(0f);
            overlay.setVisibility(View.VISIBLE);
            float topSlide = -a.dp(8);
            float bottomSlide = a.dp(10);
            android.view.animation.Interpolator enterInterp =
                    MotionTokens.createDecelerateInterpolator();
            boolean revealAuxiliaryFromHidden = !wasVisible || expandingFromProgressOnly;
            animateSlideLayerIn(
                    topShade, !progressOnly, revealAuxiliaryFromHidden, topSlide, enterInterp);
            animateSlideLayerIn(
                    heading, !progressOnly, revealAuxiliaryFromHidden, topSlide, enterInterp);
            animateSlideLayerIn(bottomShade, true, !wasVisible, bottomSlide, enterInterp);
            animateSlideLayerIn(
                    progress,
                    progress.getVisibility() == View.VISIBLE,
                    !wasVisible,
                    bottomSlide,
                    enterInterp);
            animateSlideLayerIn(
                    dock, !progressOnly, revealAuxiliaryFromHidden, bottomSlide, enterInterp);
            animateScaleLayerIn(
                    centerRow,
                    !progressOnly && centerRow != null && centerRow.getVisibility() == View.VISIBLE,
                    revealAuxiliaryFromHidden,
                    enterInterp);
            animateScaleLayerIn(
                    lockBtn,
                    !progressOnly && lockBtn != null && lockBtn.getVisibility() == View.VISIBLE,
                    revealAuxiliaryFromHidden,
                    enterInterp);
            animateScaleLayerIn(
                    portraitSideRail,
                    !progressOnly
                            && portraitSideRail != null
                            && portraitSideRail.getVisibility() == View.VISIBLE,
                    revealAuxiliaryFromHidden,
                    enterInterp);
            return;
        }

        if (!attached || !wasVisible) {
            overlay.setVisibility(View.GONE);
            overlay.setAlpha(1f);
            overlay.setTranslationY(0f);
            resetMobileChromeTransforms();
            clearProgressOnlyModeWhileHidden();
            return;
        }
        Runnable finishHide =
                () -> {
                    if (gen == mobileHudAnimGen && !a.controlsVisible) {
                        overlay.setVisibility(View.GONE);
                        overlay.setAlpha(1f);
                        resetMobileChromeTransforms();
                        clearProgressOnlyModeWhileHidden();
                    }
                };
        if (reduced) {
            overlay.animate()
                    .alpha(0f)
                    .setDuration(MotionTokens.DURATION_REDUCED_HUD_FADE_MS)
                    .setInterpolator(MotionTokens.createLinearInterpolator())
                    .withEndAction(finishHide)
                    .start();
            return;
        }
        float topSlide = -a.dp(8);
        float bottomSlide = a.dp(10);
        android.view.animation.Interpolator exitInterp =
                MotionTokens.createAccelerateInterpolator();
        animateSlideLayerOut(topShade, topSlide, exitInterp, null);
        animateSlideLayerOut(heading, topSlide, exitInterp, null);
        animateSlideLayerOut(progress, bottomSlide, exitInterp, null);
        animateSlideLayerOut(dock, bottomSlide, exitInterp, null);
        animateScaleLayerOut(centerRow, exitInterp);
        animateScaleLayerOut(lockBtn, exitInterp);
        animateScaleLayerOut(portraitSideRail, exitInterp);
        if (bottomShade != null && bottomShade.getVisibility() == View.VISIBLE) {
            animateSlideLayerOut(bottomShade, bottomSlide, exitInterp, finishHide);
        } else {
            overlay.animate()
                    .alpha(0f)
                    .setDuration(MotionTokens.DURATION_FAST_MS)
                    .setInterpolator(exitInterp)
                    .withEndAction(finishHide)
                    .start();
        }
    }

    /**
     * Clears {@link #progressOnlyMode} and restores auxiliary chrome visibilities once {@link
     * #overlay} is already {@link View#GONE}, preventing a full-HUD flash when ending headless
     * horizontal seek previews.
     */
    private void clearProgressOnlyModeWhileHidden() {
        if (!progressOnlyMode) return;
        progressOnlyMode = false;
        topShade.setVisibility(View.VISIBLE);
        heading.setVisibility(View.VISIBLE);
        dock.setVisibility(View.VISIBLE);
        if (lockBtn != null || portraitSideRail != null) syncMobileHudButtonVisibility();
        if (seekHint != null) seekHint.setVisibility(View.GONE);
    }

    private void cancelMobileChromeAnimations() {
        cancelAnim(overlay);
        cancelAnim(topShade);
        cancelAnim(heading);
        cancelAnim(bottomShade);
        cancelAnim(progress);
        cancelAnim(dock);
        cancelAnim(centerRow);
        cancelAnim(lockBtn);
        cancelAnim(portraitSideRail);
    }

    private void resetMobileChromeTransforms() {
        resetTransform(topShade);
        resetTransform(heading);
        resetTransform(bottomShade);
        resetTransform(progress);
        resetTransform(dock);
        resetTransform(centerRow);
        resetTransform(lockBtn);
        resetTransform(portraitSideRail);
    }

    private static void cancelAnim(View v) {
        if (v != null) {
            v.animate().withEndAction(null).cancel();
        }
    }

    private static void resetTransform(View v) {
        if (v == null) return;
        v.setAlpha(1f);
        v.setTranslationY(0f);
        v.setScaleX(1f);
        v.setScaleY(1f);
    }

    private static void animateSlideLayerIn(
            View v,
            boolean active,
            boolean fromHidden,
            float startTranslationY,
            android.view.animation.Interpolator interpolator) {
        if (v == null) return;
        if (!active) {
            resetTransform(v);
            return;
        }
        if (fromHidden) {
            v.setAlpha(0f);
            v.setTranslationY(startTranslationY);
        }
        v.setScaleX(1f);
        v.setScaleY(1f);
        v.animate()
                .alpha(1f)
                .translationY(0f)
                .setDuration(MotionTokens.DURATION_STANDARD_MS)
                .setInterpolator(interpolator)
                .withEndAction(null)
                .start();
    }

    private static void animateScaleLayerIn(
            View v,
            boolean active,
            boolean fromHidden,
            android.view.animation.Interpolator interpolator) {
        if (v == null) return;
        if (!active) {
            resetTransform(v);
            return;
        }
        if (fromHidden) {
            v.setAlpha(0f);
            v.setScaleX(0.94f);
            v.setScaleY(0.94f);
        }
        v.setTranslationY(0f);
        v.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(MotionTokens.DURATION_STANDARD_MS)
                .setInterpolator(interpolator)
                .withEndAction(null)
                .start();
    }

    private static void animateSlideLayerOut(
            View v,
            float endTranslationY,
            android.view.animation.Interpolator interpolator,
            Runnable endAction) {
        if (v == null || v.getVisibility() != View.VISIBLE) return;
        v.animate()
                .alpha(0f)
                .translationY(endTranslationY)
                .setDuration(MotionTokens.DURATION_FAST_MS)
                .setInterpolator(interpolator)
                .withEndAction(endAction)
                .start();
    }

    private static void animateScaleLayerOut(
            View v, android.view.animation.Interpolator interpolator) {
        if (v == null || v.getVisibility() != View.VISIBLE) return;
        v.animate()
                .alpha(0f)
                .scaleX(0.94f)
                .scaleY(0.94f)
                .setDuration(MotionTokens.DURATION_FAST_MS)
                .setInterpolator(interpolator)
                .withEndAction(null)
                .start();
    }

    void syncClockViews() {
        if (a.touchPlayerGesture != null) {
            a.touchPlayerGesture.syncRuntimeState();
        }
        String now = formatWallTime();
        boolean timeChanged = !now.equals(lastWallClock);
        if (timeChanged) {
            lastWallClock = now;
        }
        if (a.isTvDevice()) {
            boolean hudEnabled = a.prefs.getBoolean(Prefs.TV_PLAYER_TOP_RIGHT_HUD, true);
            boolean suppressLiveHud =
                    shouldSuppressLiveHudRedraws(true, hdrSurfaceActive, a.controlsVisible);
            boolean showHud = hudEnabled && !a.miniMode && !a.controlsVisible && !suppressLiveHud;
            if (tvTopRightHud != null) {
                int targetVis = showHud ? View.VISIBLE : View.GONE;
                if (tvTopRightHud.getVisibility() != targetVis) {
                    tvTopRightHud.setVisibility(targetVis);
                }
            }
            if (showHud
                    && persistentClock != null
                    && (!now.equals(lastPersistentClockText)
                            || persistentClock.getText().length() == 0)) {
                lastPersistentClockText = now;
                persistentClock.setText(styledWallTime(now));
            }
            if (a.controlsVisible && wallClock != null) {
                if (!now.equals(lastWallClockText) || wallClock.getText().length() == 0) {
                    lastWallClockText = now;
                    wallClock.setText(styledWallTime(now));
                }
                if (wallClock.getVisibility() != View.VISIBLE) {
                    wallClock.setVisibility(View.VISIBLE);
                }
            }
            return;
        }
        if (mobileTopClockView != null
                && (timeChanged || mobileTopClockView.getText().length() == 0)) {
            mobileTopClockView.setText(now);
        }
        boolean alwaysShow =
                !a.miniMode
                        && !a.controlsVisible
                        && !a.playerLocked
                        && a.prefs.getBoolean(Prefs.PLAYER_ALWAYS_SHOW_CLOCK, false);
        int cornerMask = a.mobilePrefs().getInt(Prefs.PLAYER_CORNER_HUD, 7);
        boolean overlayShowsClock =
                a.mobilePlayerOverlay != null
                        && MobilePlayerOverlay.shouldShowIdleCornerHud(
                                a.controlsVisible, cornerMask, a.playerLocked)
                        && (cornerMask & Prefs.HUD_CLOCK) != 0;
        if (persistentClock != null) {
            if (timeChanged || persistentClock.getText().length() == 0) {
                persistentClock.setText(styledWallTime(now));
            }
            persistentClock.setVisibility(
                    alwaysShow && !overlayShowsClock ? View.VISIBLE : View.GONE);
        }
        if (wallClock != null) {
            if (timeChanged) {
                wallClock.setText(styledWallTime(now));
            }
            wallClock.setVisibility(alwaysShow ? View.GONE : View.VISIBLE);
        }
    }

    void update() {
        if (a.prepared) loading = false;
        syncClockViews();
        syncMobileHudButtonVisibility();
        if (a.mobilePlayerOverlay != null) {
            a.mobilePlayerOverlay.syncControlsVisibility();
        }
        if (a.playbackControls != null) {
            a.playbackControls.syncSkipCountdownLifecycle();
            a.playbackControls.syncDanmuPlaybackState();
        }
        if (startSpecBanner != null) {
            startSpecBanner.onControlsVisibilityChanged(a.controlsVisible);
        }
        int dur = a.player != null && a.prepared ? a.player.getDuration() : 0;
        syncSlimProgressVisibility(dur, isLiveStream);
        syncTvScrubCapsule();
        boolean showSpinner =
                a.isTvDevice()
                        && loading
                        && !a.prepared
                        && a.playbackLoading == null
                        && !a.miniMode;
        if (!a.isTvDevice() && UiCompat.isAttached(loadingPill)) {
            if (loadingPillShown != showSpinner) {
                loadingPillShown = showSpinner;
                MobileMotion.crossfadeVisibility(
                        loadingPill, showSpinner, 0f, 0.96f, MotionTokens.DURATION_FAST_MS, true);
            }
        } else {
            loadingPillShown = showSpinner;
            if (loadingPill.getVisibility() != (showSpinner ? View.VISIBLE : View.GONE)) {
                loadingPill.setVisibility(showSpinner ? View.VISIBLE : View.GONE);
            }
        }
        if (brandLoader != null) {
            brandLoader.setReducedMotion(MobileMotion.isReduced(a));
            brandLoader.setActive(showSpinner);
        }
        if (!a.controlsVisible && !loading && a.prepared) {
            return;
        }
        if (a.player != null && a.prepared) {
            String res = a.player.videoResolution();
            if (!res.contentEquals(resolution.getText())) {
                resolution.setText(res);
            }
            if (modernTv) {
                java.util.List<String> badges = a.player.mediaBadges();
                if (badges != null && !badges.isEmpty()) renderBadgePills(badges);
            }
        }
        if (!a.isTvDevice()) {
            refreshMobileHeaderBadges();
        }
        if (a.playStatus != null) {
            if (modernTv) {
                a.playStatus.setVisibility(
                        loading || !a.prepared || !a.playing ? View.VISIBLE : View.GONE);
            } else if (!a.isTvDevice()) {
                boolean showStatus = !a.prepared && !loading;
                a.playStatus.setVisibility(showStatus ? View.VISIBLE : View.GONE);
            }
        }
        if (modernTv && cardTitleView != null && a.activeEpisode != null) {
            String expected = formatCardTitle(chromeVideo, a.activeEpisode);
            if (!expected.contentEquals(cardTitleView.getText())) {
                cardTitleView.setText(expected);
            }
        }
        if (a.playbackControls != null) {
            a.playbackControls.refreshPlayPauseGlyph();
        }
        int stateVis =
                showSpinner
                        ? View.GONE
                        : (progressOnlyMode
                                ? View.INVISIBLE
                                : (modernTv && a.prepared && a.playing ? View.GONE : View.VISIBLE));
        state.setVisibility(stateVis);
        if (centerRow != null) centerRow.setVisibility(stateVis);
        state.setContentDescription(!a.prepared ? "正在准备" : a.playing ? "正在播放，确认暂停" : "已暂停，确认继续");
        state.invalidate();
    }

    final class StateGlyph extends View {
        final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

        StateGlyph() {
            super(a);
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeCap(Paint.Cap.ROUND);
            strokePaint.setStrokeJoin(Paint.Join.ROUND);
            fillPaint.setStyle(Paint.Style.FILL);
            fillPaint.setStrokeCap(Paint.Cap.ROUND);
            fillPaint.setStrokeJoin(Paint.Join.ROUND);
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            float cx = w / 2f, cy = h / 2f;
            float radius = Math.min(w, h) / 2f;
            if (!a.isTvDevice()) {
                paint.setStyle(Paint.Style.FILL);
                paint.setColor(a.isReducedTransparency() ? 0xDC141720 : 0x99141720);
                canvas.drawCircle(cx, cy, radius - a.dp(0.5f), paint);
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(MobileTheme.hairlinePx(a));
                paint.setColor(0x36FFFFFF);
                canvas.drawCircle(cx, cy, radius - a.dp(0.5f), paint);
                paint.setStyle(Paint.Style.FILL);
                if (!a.prepared) {
                    strokePaint.setColor(MainActivity.WHITE);
                    strokePaint.setStrokeWidth(a.dp(2.5f));
                    canvas.drawCircle(cx, cy, a.dp(11), strokePaint);
                    return;
                }
                float glyphSize = Math.min(w, h) * 0.48f;
                int icon = a.playing ? MobileIcons.IC_PAUSE : MobileIcons.IC_PLAY;
                float nudgeX = a.playing ? 0f : a.dp(1.2f);
                MobileIcons.drawIcon(
                        canvas,
                        cx - glyphSize * 0.5f + nudgeX,
                        cy - glyphSize * 0.5f,
                        glyphSize,
                        icon,
                        MainActivity.WHITE,
                        true,
                        -1,
                        false,
                        2.1f,
                        strokePaint,
                        fillPaint);
                return;
            }
            paint.setColor(0x99303034);
            canvas.drawCircle(cx, cy, radius, paint);
            paint.setColor(MainActivity.WHITE);
            if (!a.prepared) {
                paint.setStrokeWidth(a.dp(3));
                paint.setStyle(Paint.Style.STROKE);
                canvas.drawCircle(cx, cy, a.dp(12), paint);
                paint.setStyle(Paint.Style.FILL);
                return;
            }
            if (a.playing) {
                canvas.drawRoundRect(
                        new RectF(cx - a.dp(10), cy - a.dp(13), cx - a.dp(3), cy + a.dp(13)),
                        a.dp(2),
                        a.dp(2),
                        paint);
                canvas.drawRoundRect(
                        new RectF(cx + a.dp(3), cy - a.dp(13), cx + a.dp(10), cy + a.dp(13)),
                        a.dp(2),
                        a.dp(2),
                        paint);
            } else {
                Path p = new Path();
                p.moveTo(cx - a.dp(8), cy - a.dp(14));
                p.lineTo(cx + a.dp(15), cy);
                p.lineTo(cx - a.dp(8), cy + a.dp(14));
                p.close();
                paint.setStrokeJoin(Paint.Join.ROUND);
                paint.setStrokeWidth(a.dp(3));
                paint.setStyle(Paint.Style.FILL_AND_STROKE);
                canvas.drawPath(p, paint);
                paint.setStyle(Paint.Style.FILL);
            }
        }
    }

    final class PadlockGlyph extends View {
        final boolean closed;
        final int color;
        final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        final RectF rect = new RectF();

        PadlockGlyph(boolean closed, int color) {
            super(a);
            this.closed = closed;
            this.color = color;
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            float cx = w * 0.5f;
            float stroke = Math.max(a.dp(1.6f), w * 0.105f);
            paint.reset();
            paint.setAntiAlias(true);
            paint.setColor(color);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);

            float bodyW = w * 0.68f;
            float bodyH = h * 0.48f;
            float bodyLeft = cx - bodyW * 0.5f;
            float bodyTop = h * 0.44f;
            rect.set(bodyLeft, bodyTop, bodyLeft + bodyW, bodyTop + bodyH);
            paint.setStyle(Paint.Style.FILL);
            canvas.drawRoundRect(rect, w * 0.14f, w * 0.14f, paint);

            float shackleW = bodyW * 0.62f;
            float shackleLeft = cx - shackleW * 0.5f;
            float shackleTop = closed ? h * 0.13f : h * 0.08f;
            rect.set(shackleLeft, shackleTop, shackleLeft + shackleW, shackleTop + shackleW);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(stroke);
            if (closed) {
                canvas.drawArc(rect, 180f, 180f, false, paint);
                canvas.drawLine(
                        shackleLeft, shackleTop + shackleW * 0.5f, shackleLeft, bodyTop, paint);
                canvas.drawLine(
                        shackleLeft + shackleW,
                        shackleTop + shackleW * 0.5f,
                        shackleLeft + shackleW,
                        bodyTop,
                        paint);
            } else {
                canvas.drawArc(rect, 195f, 165f, false, paint);
                canvas.drawLine(
                        shackleLeft + shackleW,
                        shackleTop + shackleW * 0.5f,
                        shackleLeft + shackleW,
                        bodyTop,
                        paint);
            }

            paint.setStyle(Paint.Style.FILL);
            paint.setColor(0xff181a22);
            canvas.drawCircle(cx, bodyTop + bodyH * 0.48f, Math.max(1.2f, w * 0.075f), paint);
        }
    }
}
