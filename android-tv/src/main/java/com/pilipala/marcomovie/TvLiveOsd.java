package com.pilipala.marcomovie;

import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.os.SystemClock;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import java.util.Collections;
import java.util.List;
import java.util.regex.Pattern;

/** Persistent, non-focusable information layers for TV live playback. */
final class TvLiveOsd extends FrameLayout {
    private static final long BANNER_TIMEOUT_MS = 4000L;
    private static final long STATUS_TIMEOUT_MS = 3000L;
    private static final Pattern RESOLUTION = Pattern.compile("(?:[248]K|[0-9]{3,4}[PI]|UHD|FHD|HD|SD)",
            Pattern.CASE_INSENSITIVE);

    private final MainActivity a;
    private final LiveSession session;
    private final FrameLayout banner;
    private final TextView number;
    private final TextView name;
    private final TextView source;
    private final TextView monogram;
    private final ImageView logo;
    private final TvLiveEpgCard programme;
    private final TextView line;
    private final ProgressBar connectingIndicator;
    private final TvLiveNumberInput numberInput;
    private final TextView statusChip;
    private final Runnable hideBanner = this::hideBannerIfReady;
    private final Runnable hideStatus;
    private ChannelVm shown;
    private String shownLogo = "";
    private String resolution = "";
    private boolean connecting;
    private final TvLiveInputPolicy.Buffering buffering = new TvLiveInputPolicy.Buffering();
    private boolean errored;
    private boolean infoArmed;
    private LinearLayout terminalCard;

    TvLiveOsd(MainActivity a, LiveSession session) {
        super(a);
        this.a = a;
        this.session = session;
        setTag("live-osd");
        setClipChildren(false);
        setFocusable(false);

        banner = new FrameLayout(a);
        banner.setTag("live-banner");
        banner.setClipToOutline(true);
        banner.setBackground(TvLiveStyle.panel(a, TvLiveStyle.BANNER_RADIUS));
        FrameLayout.LayoutParams bannerParams = new FrameLayout.LayoutParams(
                -1, a.dp(140), Gravity.BOTTOM);
        int inset = a.dp(TvLiveStyle.PAGE_X);
        bannerParams.setMargins(inset, 0, inset, a.dp(TvLiveStyle.PAGE_TOP));
        addView(banner, bannerParams);

        View hairline = new View(a);
        hairline.setBackgroundColor(TvLiveStyle.PANEL_HAIRLINE);
        banner.addView(hairline, new FrameLayout.LayoutParams(-1, 1, Gravity.TOP));

        LinearLayout contents = a.row();
        contents.setGravity(Gravity.CENTER_VERTICAL);
        contents.setPadding(a.dp(18), a.dp(12), a.dp(18), a.dp(12));
        banner.addView(contents, new FrameLayout.LayoutParams(-1, -1));
        number = label(TvLiveStyle.T_TITLE, TvLiveStyle.MUTED);
        number.setTag("live-banner-number");
        number.setGravity(Gravity.CENTER);
        number.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        contents.addView(number, new LinearLayout.LayoutParams(a.dp(62), -1));

        FrameLayout logoBox = new FrameLayout(a);
        monogram = label(TvLiveStyle.T_H2, TvLiveStyle.TEXT);
        monogram.setGravity(Gravity.CENTER);
        monogram.setBackground(TvLiveStyle.badge(a, TvLiveStyle.RAIL));
        logoBox.addView(monogram, new FrameLayout.LayoutParams(-1, -1));
        logo = new ImageView(a);
        logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
        logo.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        logoBox.addView(logo, new FrameLayout.LayoutParams(-1, -1));
        LinearLayout.LayoutParams logoParams = new LinearLayout.LayoutParams(a.dp(80), a.dp(60));
        logoParams.rightMargin = a.dp(TvLiveStyle.GRID * 2);
        contents.addView(logoBox, logoParams);

        LinearLayout copy = a.vertical();
        copy.setGravity(Gravity.CENTER_VERTICAL);
        name = label(TvLiveStyle.T_H1, TvLiveStyle.TEXT);
        name.setTypeface(null, Typeface.BOLD);
        copy.addView(name);
        source = label(TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
        copy.addView(source);
        programme = new TvLiveEpgCard(a, TvLiveEpgCard.Mode.BANNER);
        copy.addView(programme, new LinearLayout.LayoutParams(-1, -2));
        contents.addView(copy, new LinearLayout.LayoutParams(0, -1, 1f));

        LinearLayout metadata = a.vertical();
        metadata.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams metadataParams = new LinearLayout.LayoutParams(a.dp(156), -1);
        metadataParams.leftMargin = a.dp(TvLiveStyle.GRID * 2);
        contents.addView(metadata, metadataParams);
        LinearLayout liveBadge = a.row();
        liveBadge.setGravity(Gravity.CENTER_VERTICAL);
        View liveDot = new View(a);
        liveDot.setBackground(TvLiveStyle.rounded(a, TvLiveStyle.LIVE, 4));
        LinearLayout.LayoutParams dot = new LinearLayout.LayoutParams(a.dp(8), a.dp(8));
        dot.rightMargin = a.dp(TvLiveStyle.GRID);
        liveBadge.addView(liveDot, dot);
        liveBadge.addView(label(TvLiveStyle.T_SUB, TvLiveStyle.TEXT, "直播"));
        metadata.addView(liveBadge);
        line = label(TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
        line.setGravity(Gravity.END);
        metadata.addView(line, new LinearLayout.LayoutParams(-1, -2));
        connectingIndicator = new ProgressBar(a, null, android.R.attr.progressBarStyleHorizontal);
        connectingIndicator.setIndeterminate(true);
        connectingIndicator.setIndeterminateTintList(ColorStateList.valueOf(TvLiveStyle.PROGRESS_FILL));
        metadata.addView(connectingIndicator, new LinearLayout.LayoutParams(-1, a.dp(4)));
        TextView clock = TvPageSurface.clock(a);
        clock.setTextColor(TvLiveStyle.MUTED);
        clock.setTextSize(TvLiveStyle.T_SUB);
        clock.setTypeface(Typeface.MONOSPACE);
        TvLiveStyle.videoShadow(a, clock);
        metadata.addView(clock);
        banner.setVisibility(GONE);

        numberInput = new TvLiveNumberInput(a, (owner, index) -> {
            if (TvLiveInputPolicy.acceptsNumber(owner == a.liveSession, LiveController.isTvLivePlayback(a),
                    a.playbackControls != null && a.playbackControls.dialogOpen,
                    TvLiveChannelDrawer.isShowing())) {
                LiveController.cancelLiveStep(a);
                LiveController.tuneLive(a, index, LiveController.AUTO_QUALITY);
            }
        });
        addView(numberInput, numberInput.overlayParams());
        statusChip = label(TvLiveStyle.T_BODY, TvLiveStyle.TEXT);
        hideStatus = () -> fadeOut(statusChip);
        statusChip.setTag("live-status-chip");
        statusChip.setPadding(a.dp(16), a.dp(8), a.dp(16), a.dp(8));
        statusChip.setBackground(TvLiveStyle.panel(a, TvLiveStyle.ROW_RADIUS));
        FrameLayout.LayoutParams statusParams =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.LEFT);
        statusParams.setMargins(inset, a.dp(40), inset, 0);
        addView(statusChip, statusParams);
        statusChip.setVisibility(GONE);
    }

    private TextView label(float size, int color) {
        return label(size, color, "");
    }

    private TextView label(float size, int color, String text) {
        TextView view = a.text(text, size, color);
        view.setSingleLine(true);
        view.setEllipsize(TextUtils.TruncateAt.END);
        TvLiveStyle.videoShadow(a, view);
        return view;
    }

    boolean owns(LiveSession owner) {
        return session == owner;
    }

    void attach(FrameLayout root) {
        if (getParent() == root) return;
        if (getParent() instanceof ViewGroup) ((ViewGroup) getParent()).removeView(this);
        root.addView(this, new FrameLayout.LayoutParams(-1, -1));
    }

    void onPlayerAttached(int index) {
        if (index < 0 || index >= session.channels.size()) return;
        if (shown == null || shown.channel != session.channels.get(index)) {
            starting(index);
        } else if (connecting) {
            updateLine();
        }
    }

    void guideUpdated() {
        if (shown == null || !bannerVisible()) return;
        shown = ChannelVm.of(shown.channel, "", shown.number, Collections.emptySet(),
                session.epgGuide, System.currentTimeMillis());
        programme.bind(shown);
    }

    void dispose() {
        clearNumber();
        a.ui.removeCallbacks(hideBanner);
        a.ui.removeCallbacks(hideStatus);
        banner.animate().cancel();
        statusChip.animate().cancel();
        ImageLoader.unbindBitmapTarget(a, logo);
        if (getParent() instanceof ViewGroup) ((ViewGroup) getParent()).removeView(this);
    }

    boolean handleNumber(KeyEvent event) {
        return numberInput.handle(session, event);
    }

    void clearNumber() {
        numberInput.clear();
    }

    boolean bannerVisible() {
        return banner.getVisibility() == VISIBLE;
    }

    boolean hidesBannerOnBack() {
        return TvLiveInputPolicy.hidesBannerOnBack(bannerVisible(), connecting, buffering.active());
    }

    boolean openInfo() {
        boolean open = infoArmed && bannerVisible();
        infoArmed = !open;
        return open;
    }

    void dismissBanner() {
        infoArmed = false;
        a.ui.removeCallbacks(hideBanner);
        fadeOut(banner);
    }

    void starting(int index) {
        clearTerminal();
        buffering.reset();
        errored = false;
        resolution = "";
        infoArmed = false;
        if (connecting && bannerVisible() && shown != null
                && index >= 0 && index < session.channels.size()
                && shown.channel == session.channels.get(index)) {
            updateLine();
        } else {
            showBanner(index, true);
        }
    }

    void showBanner(int index, boolean pending) {
        if (index < 0 || index >= session.channels.size()) return;
        LiveCatalog.Channel channel = session.channels.get(index);
        boolean updateContent = shown == null || shown.channel != channel;
        if (pending && updateContent) infoArmed = false;
        shown = ChannelVm.of(channel, "", index + 1, Collections.emptySet(),
                session.epgGuide, System.currentTimeMillis());
        connecting = pending;
        number.setText(shown.numberLabel);
        name.setText(shown.name);
        String sourceName = session.source == null ? "" : session.source.name;
        if (session.source != null && LiveQualityPolicy.MERGED_SOURCE_URL.equals(session.source.url)) {
            sourceName = "智能聚合";
        }
        String groupName = "";
        for (LiveCatalog.Group group : session.groups) {
            if (!LiveSession.FAVORITES_GROUP_NAME.equals(group.name) && group.channels.contains(channel)) {
                groupName = group.name;
                break;
            }
        }
        source.setText(groupName.isEmpty() ? sourceName
                : sourceName.isEmpty() ? groupName : groupName + " · " + sourceName);
        TvLiveStyle.bindMonogram(monogram, shown.name);
        if (!shown.logo.equals(shownLogo)) {
            shownLogo = shown.logo;
            TvLiveChannelDrawer.bindChannelLogo(a, logo, monogram, shownLogo);
        }
        programme.bind(shown);
        updateLine();
        boolean entering = !bannerVisible();
        banner.animate().cancel();
        banner.setVisibility(VISIBLE);
        if (FocusMotion.isReducedMotion(a) || !entering && !updateContent) {
            banner.setAlpha(1f);
            banner.setTranslationY(0f);
        } else {
            banner.setAlpha(entering ? 0f : .82f);
            banner.setTranslationY(entering ? a.dp(TvLiveStyle.GRID * 2) : 0f);
            banner.animate().alpha(1f).translationY(0f)
                    .setDuration(entering ? TvLiveStyle.BANNER_ENTER_MS : TvLiveStyle.BANNER_CROSSFADE_MS)
                    .setInterpolator(MotionTokens.createStandardInterpolator()).start();
        }
        scheduleBannerHide();
    }

    void prepared(List<String> badges, int width, int height) {
        if (shown == null || session.index < 0 || session.index >= session.channels.size()
                || shown.channel != session.channels.get(session.index)) return;
        for (String badge : PlayerChrome.buildHudBadgeLabels(badges, width, height, "", "", true)) {
            if (RESOLUTION.matcher(badge).matches()) {
                resolution = badge;
                break;
            }
        }
        boolean wasWaiting = connecting || errored;
        connecting = false;
        errored = false;
        updateLine();
        if (wasWaiting) scheduleBannerHide();
    }

    void onBuffering(boolean active) {
        boolean recovered = buffering.active() && !active;
        TvLiveInputPolicy.Buffering.Notice notice = buffering.update(active, connecting, SystemClock.elapsedRealtime());
        if (notice != TvLiveInputPolicy.Buffering.Notice.NONE) {
            if (notice == TvLiveInputPolicy.Buffering.Notice.BANNER) showBanner(session.index, false);
            status("正在缓冲…");
        } else if (recovered) scheduleBannerHide();
    }

    void onError() {
        errored = true;
        connecting = false;
        if (!bannerVisible()) showBanner(session.index, false);
        updateLine();
        scheduleBannerHide();
    }

    boolean terminalShowing() {
        return terminalCard != null && terminalCard.getVisibility() == VISIBLE;
    }

    void showTerminal(String reason) {
        clearTerminal();
        dismissBanner();
        clearNumber();
        errored = true;
        connecting = false;
        buffering.reset();
        terminalCard = a.vertical();
        terminalCard.setTag("live-terminal-card");
        terminalCard.setPadding(a.dp(24), a.dp(20), a.dp(24), a.dp(20));
        terminalCard.setBackground(TvLiveStyle.panel(a, TvLiveStyle.BANNER_RADIUS));
        TextView title = label(TvLiveStyle.T_H1, TvLiveStyle.TEXT, "直播暂时无法播放");
        title.setTypeface(null, Typeface.BOLD);
        terminalCard.addView(title, new LinearLayout.LayoutParams(-1, a.dp(40)));
        TextView detail = label(TvLiveStyle.T_BODY, TvLiveStyle.MUTED, reason);
        detail.setSingleLine(false);
        detail.setMaxLines(2);
        terminalCard.addView(detail, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout buttons = a.row();
        TvLivePill retry = new TvLivePill(a, "重试", TvLiveGlyphs.Icon.REFRESH, "live-terminal-retry",
                () -> LiveController.retryLiveChannel(a));
        TvLivePill next = new TvLivePill(a, "下一台", TvLiveGlyphs.Icon.CHEVRON_RIGHT, "live-terminal-next",
                () -> LiveController.tuneLive(a, session.step(1), LiveController.AUTO_QUALITY));
        TvLivePill drawer = new TvLivePill(a, "频道列表", TvLiveGlyphs.Icon.MORE, "live-terminal-drawer",
                () -> LiveController.chooseLiveChannel(a));
        TvLivePill[] actions = {retry, next, drawer};
        for (int i = 0; i < actions.length; i++) {
            TvLivePill button = actions[i];
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, a.dp(TvLiveStyle.PILL_HEIGHT), 1f);
            if (i > 0) params.leftMargin = a.dp(TvLiveStyle.GRID);
            buttons.addView(button, params);
            button.setNextFocusUpId(button.getId());
            button.setNextFocusDownId(button.getId());
            button.setNextFocusLeftId(actions[(i + actions.length - 1) % actions.length].getId());
            button.setNextFocusRightId(actions[(i + 1) % actions.length].getId());
        }
        LinearLayout.LayoutParams actionsParams = new LinearLayout.LayoutParams(-1, -2);
        actionsParams.topMargin = a.dp(20);
        terminalCard.addView(buttons, actionsParams);
        addView(terminalCard, new FrameLayout.LayoutParams(Math.min(a.dp(500),
                a.windowWidth() - a.dp(TvLiveStyle.PAGE_X * 2)), -2, Gravity.CENTER));
        retry.requestFocus();
    }

    private void clearTerminal() {
        if (terminalCard == null) return;
        removeView(terminalCard);
        terminalCard = null;
    }

    void status(String message) {
        statusChip.animate().cancel();
        statusChip.setAlpha(1f);
        statusChip.setText(message);
        statusChip.setVisibility(VISIBLE);
        a.ui.removeCallbacks(hideStatus);
        a.ui.postDelayed(hideStatus, STATUS_TIMEOUT_MS);
    }

    private void updateLine() {
        if (shown == null) return;
        Cms.Episode episode = a.playbackControls == null ? null : a.playbackControls.resolved;
        int selected = -1;
        int count = shown.lineCount;
        if (!connecting && episode != null && episode.media != null) {
            org.json.JSONArray choices = episode.media.optJSONArray("qualities");
            if (choices != null && choices.length() > 0) count = choices.length();
            selected = LiveQualityPolicy.checkedQualityIndex(episode.media, count);
        }
        String label = connecting ? "正在连接…"
                : "线路 " + LiveQualityPolicy.lineNumberLabel(selected) + "/" + Math.max(1, count);
        line.setText(!connecting && !resolution.isEmpty() ? label + " · " + resolution : label);
        connectingIndicator.setVisibility(connecting && !FocusMotion.isReducedMotion(a) ? VISIBLE : GONE);
    }

    private void scheduleBannerHide() {
        a.ui.removeCallbacks(hideBanner);
        if (!connecting && !buffering.active() && !errored) a.ui.postDelayed(hideBanner, BANNER_TIMEOUT_MS);
    }

    private void hideBannerIfReady() {
        if (!connecting && !buffering.active() && !errored) dismissBanner();
    }

    private void fadeOut(View view) {
        if (view.getVisibility() != VISIBLE) return;
        view.animate().cancel();
        if (FocusMotion.isReducedMotion(a)) view.setVisibility(GONE);
        else view.animate().alpha(0f).setDuration(TvLiveStyle.BANNER_EXIT_MS)
                .setInterpolator(MotionTokens.createAccelerateInterpolator())
                .withEndAction(() -> view.setVisibility(GONE)).start();
    }
}
