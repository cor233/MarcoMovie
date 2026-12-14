package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewTreeObserver;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.lang.ref.WeakReference;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Future;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** One real episode per focusable tile, with still imagery independent of focus. */
final class TvEpisodeFocusCard extends LinearLayout {
    static final float SUMMARY_SP = 12.5f;
    private static final int IMAGE_WAIT_MS = 6000;
    private static final long FAILURE_COOLDOWN_MS = 60_000L;
    private static final ThreadPoolExecutor LOOKUPS = pool("tv-episode-metadata", 2, 12);
    private static final ThreadPoolExecutor FRAMES = pool("tv-episode-still", 1, 8);
    private static final WeakHashMap<View, Viewport> VIEWPORTS = new WeakHashMap<>();

    private static ThreadPoolExecutor pool(String name, int workers, int pending) {
        ThreadPoolExecutor pool =
                new ThreadPoolExecutor(
                        workers,
                        workers,
                        25,
                        TimeUnit.SECONDS,
                        new ArrayBlockingQueue<>(pending),
                        r -> {
                            Thread t = new Thread(r, name);
                            t.setDaemon(true);
                            return t;
                        },
                        new ThreadPoolExecutor.AbortPolicy());
        pool.allowCoreThreadTimeOut(true);
        return pool;
    }

    /**
     * A single viewport observer per window. Only the settled, visible tiles start image/metadata
     * work.
     */
    private static final class Viewport
            implements ViewTreeObserver.OnScrollChangedListener,
                    ViewTreeObserver.OnGlobalLayoutListener,
                    Runnable {
        final View root;
        final LinkedHashSet<TvEpisodeFocusCard> cards = new LinkedHashSet<>();
        boolean scheduled, firstLayout = true;

        Viewport(View root) {
            this.root = root;
            root.getViewTreeObserver().addOnScrollChangedListener(this);
            root.getViewTreeObserver().addOnGlobalLayoutListener(this);
        }

        void schedule() {
            // Coalesce frequent scroll and layout callbacks. Plain rendering never queues network
            // work.
            if (!scheduled) {
                scheduled = true;
                if (firstLayout) root.postOnAnimation(this);
                else root.postDelayed(this, 110);
            }
        }

        @Override
        public void onGlobalLayout() {
            schedule();
        }

        @Override
        public void onScrollChanged() {
            schedule();
        }

        @Override
        public void run() {
            scheduled = false;
            firstLayout = false;
            for (TvEpisodeFocusCard card : cards) card.updateVisibility();
        }

        void remove(TvEpisodeFocusCard card) {
            cards.remove(card);
            if (!cards.isEmpty()) return;
            root.removeCallbacks(this);
            ViewTreeObserver observer = root.getViewTreeObserver();
            if (observer.isAlive()) {
                observer.removeOnScrollChangedListener(this);
                observer.removeOnGlobalLayoutListener(this);
            }
            VIEWPORTS.remove(root);
        }
    }

    private final MainActivity host;
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final FrameLayout media;
    private final ImageView art;
    private final TextView placeholder, number, status, title, summary;
    private final Object stillOwner = new Object();
    private final Set<String> failedImages = new LinkedHashSet<>();
    private final Rect visibleBounds = new Rect();
    private final int[] screenPosition = new int[2];
    private final Cms.Site site;
    private final Cms.Video video;
    private final Cms.Line line;
    private Future<?> lookup, frameTask;
    private TvEpisodeStillFrame frameJob;
    private WeakReference<Bitmap> lastStill;
    private Runnable imageTimeout;
    private Viewport viewport;
    private Cms.Episode episode;
    private TvSeriesScraper.ScrapedEpisode scraped;
    private String label = "", statusLabel = "", requestedImage = "", lastImageUrl = "";
    private TvEpisodeMetadata info;
    private int epoch, ticket;
    private Bitmap still;
    private boolean loadingArtwork, warmFirstRow, lookedUp, frameUnavailable;
    private long retryFailuresAfter, retryMetadataAt;
    private int metadataAttempts;
    private boolean retryMetadataPosted, frameReadFailed;
    private long sourceFrameAfter;
    private final Runnable retryMetadata =
            () -> {
                retryMetadataPosted = false;
                if (current(epoch)) {
                    lookedUp = false;
                    startLookup();
                }
            };
    private boolean waitingForLookupSlot, waitingForFrameSlot;
    private final Runnable retryLookup =
            () -> {
                waitingForLookupSlot = false;
                startLookup();
            };
    private final Runnable retryFrame =
            () -> {
                waitingForFrameSlot = false;
                bindStill(epoch);
            };

    TvEpisodeFocusCard(MainActivity host, Cms.Site site, Cms.Video video, Cms.Line line) {
        super(host);
        this.host = host;
        this.site = site;
        this.video = video;
        this.line = line;
        setOrientation(VERTICAL);
        setFocusable(true);
        setFocusableInTouchMode(host.isTvDevice());
        UiCompat.setDefaultFocusHighlightEnabled(this, false);
        setClickable(true);
        setDescendantFocusability(FOCUS_BLOCK_DESCENDANTS);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setAccessibilityDelegate(
                new View.AccessibilityDelegate() {
                    @Override
                    public void onInitializeAccessibilityNodeInfo(
                            View source, android.view.accessibility.AccessibilityNodeInfo node) {
                        super.onInitializeAccessibilityNodeInfo(source, node);
                        node.setClassName(android.widget.Button.class.getName());
                    }
                });
        int pad = host.dp(4);
        setPadding(pad, pad, pad, host.dp(6));

        media =
                new FrameLayout(host) {
                    @Override
                    protected void onMeasure(int widthSpec, int heightSpec) {
                        int width = MeasureSpec.getSize(widthSpec);
                        super.onMeasure(
                                widthSpec,
                                MeasureSpec.makeMeasureSpec(
                                        Math.max(1, Math.round(width * 9f / 16f)),
                                        MeasureSpec.EXACTLY));
                    }
                };
        GradientDrawable matte = new GradientDrawable();
        matte.setColor(0xff111a23);
        matte.setCornerRadius(host.dp(5));
        media.setBackground(matte);
        media.setClipToOutline(true);
        addView(media, new LayoutParams(-1, -2));
        art = new ImageView(host);
        art.setTag("episode-preview-art");
        art.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        art.setScaleType(ImageView.ScaleType.FIT_CENTER);
        media.addView(art, new FrameLayout.LayoutParams(-1, -1));
        placeholder = host.text("暂无本集画面", 12, 0xffaab4c1);
        placeholder.setTag("episode-card-no-art");
        placeholder.setGravity(Gravity.CENTER);
        media.addView(placeholder, new FrameLayout.LayoutParams(-1, -1));

        LinearLayout body = host.vertical();
        body.setPadding(host.dp(4), host.dp(3), host.dp(4), 0);
        addView(body, new LayoutParams(-1, -2));
        LinearLayout labels = new LinearLayout(host);
        labels.setGravity(Gravity.CENTER_VERTICAL);
        body.addView(labels, new LayoutParams(-1, -2));
        number = field("episode-card-number", 14, 0xfff4f7fb, 1);
        number.setTypeface(null, Typeface.BOLD);
        labels.addView(number, new LayoutParams(0, -2, 1f));
        status = field("episode-card-status", 11, 0xff93dbbd, 1);
        status.setTypeface(null, Typeface.BOLD);
        labels.addView(status);
        title = field("episode-preview-title", 15, Color.WHITE, 1);
        title.setTypeface(null, Typeface.BOLD);
        body.addView(title, new LayoutParams(-1, -2));
        summary = field("episode-preview-summary", SUMMARY_SP, 0xffcdd5df, 2);
        summary.setMinLines(2);
        body.addView(summary, new LayoutParams(-1, -2));
        applyStyle(false);
    }

    @Override
    protected void onSizeChanged(int width, int height, int oldWidth, int oldHeight) {
        super.onSizeChanged(width, height, oldWidth, oldHeight);
        if (status != null && width != oldWidth) status.setMaxWidth(width / 3);
    }

    private TextView field(String tag, float sp, int color, int lines) {
        TextView view = host.text("", sp, color);
        view.setTag(tag);
        view.setIncludeFontPadding(false);
        view.setMaxLines(lines);
        view.setEllipsize(TextUtils.TruncateAt.END);
        view.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        return view;
    }

    void bindEpisode(
            Cms.Episode next,
            TvSeriesScraper.ScrapedEpisode nextScraped,
            String numberLabel,
            String watchStatus) {
        dropResources();
        episode = next;
        scraped = nextScraped;
        label =
                numberLabel == null || numberLabel.trim().isEmpty()
                        ? next == null || next.name == null ? "" : next.name.trim()
                        : numberLabel.trim();
        statusLabel = watchStatus == null ? "" : watchStatus.trim();
        info = TvEpisodeMetadata.fromSource(next);
        ticket = host.generation;
        lookedUp = false;
        failedImages.clear();
        lastStill = null;
        lastImageUrl = "";
        retryFailuresAfter = 0;
        retryMetadataAt = 0;
        sourceFrameAfter = 0;
        metadataAttempts = 0;
        frameReadFailed = false;
        frameUnavailable = false;
        status.setText(statusLabel);
        status.setVisibility(statusLabel.isEmpty() ? GONE : VISIBLE);
        applyMissingLayout(false);
        presentText();
        applyStyle(hasFocus());
        if (viewport != null) viewport.schedule();
    }

    Cms.Episode focusedEpisode() {
        return hasFocus() ? episode : null;
    }

    Cms.Episode boundEpisode() {
        return episode;
    }

    boolean hasEpisodeOverview() {
        return info != null && !info.overview.isEmpty();
    }

    private void applyStyle(boolean focus) {
        GradientDrawable panel = new GradientDrawable();
        panel.setCornerRadius(host.dp(8));
        panel.setColor(focus ? 0xff263e4b : 0xff1c2732);
        panel.setStroke(
                Math.max(1, host.dp(focus ? 3 : 1)),
                focus ? 0xff8fe7cf : !statusLabel.isEmpty() ? 0xff668f81 : 0xff43505d);
        setBackground(panel);
    }

    static boolean inWarmRow(int displayOffset, int columns) {
        return displayOffset >= 0 && displayOffset < Math.min(4, columns);
    }

    void warmFirstRowArtwork() {
        warmFirstRow = true;
    }

    private boolean onScreen() {
        return getLocalVisibleRect(visibleBounds) && !visibleBounds.isEmpty();
    }

    private boolean inArtworkRange() {
        if (!isAttachedToWindow()
                || getWindowVisibility() != VISIBLE
                || !hasWindowFocus()
                || !isShown()
                || getWidth() <= 0
                || getHeight() <= 0) return false;
        if (onScreen()) return true;
        if (!warmFirstRow || host.privateMode || host.switchingPrivacy) return false;
        // The hero is still visible above the row. A row that was scrolled past is released.
        getLocationOnScreen(screenPosition);
        getWindowVisibleDisplayFrame(visibleBounds);
        return !visibleBounds.isEmpty() && screenPosition[1] >= visibleBounds.bottom;
    }

    private void updateVisibility() {
        if (episode == null || ticket != host.generation || !inArtworkRange()) {
            if (loadingArtwork) dropResources();
            return;
        }
        if (!loadingArtwork
                && retryFailuresAfter != 0
                && SystemClock.uptimeMillis() >= retryFailuresAfter) {
            failedImages.clear();
            frameReadFailed = false;
            frameUnavailable = false;
            retryFailuresAfter = 0;
        }
        loadingArtwork = true;
        if (frameJob != null && !onScreen()) cancelFrame();
        bindStill(epoch);
        startLookup();
        scheduleMetadataRetry();
        updateArtHint();
    }

    private void scheduleMetadataRetry() {
        if (!lookedUp
                || info == null
                || !info.temporarilyUnavailable
                || metadataAttempts != 1
                || retryMetadataPosted) return;
        retryMetadataPosted = true;
        clock.postAtTime(retryMetadata, retryMetadataAt);
    }

    private boolean current(int id) {
        return id == epoch
                && loadingArtwork
                && episode != null
                && ticket == host.generation
                && inArtworkRange();
    }

    private void startLookup() {
        if (!current(epoch) || lookedUp || lookup != null || waitingForLookupSlot) return;
        if (!info.overview.isEmpty()) {
            if (!info.stillUrl.isEmpty()) {
                lookedUp = true;
                return;
            }
            // Source frames plus source text are already sufficient. Enrich if those images fail.
            if (still != null || !requestedImage.isEmpty()) return;
        }
        final int id = epoch;
        final Cms.Episode selected = episode;
        final TvSeriesScraper.ScrapedEpisode identity = scraped;
        try {
            lookup =
                    LOOKUPS.submit(
                            () -> {
                                TvEpisodeMetadata resolved =
                                        TvEpisodeMetadata.resolve(
                                                host, site, video, selected, identity);
                                clock.post(
                                        () -> {
                                            if (id != epoch) return;
                                            lookup = null;
                                            if (!current(id)) return;
                                            lookedUp = true;
                                            boolean publicAllowed =
                                                    TvEpisodeMetadata.externalAllowed(
                                                            host.privateMode,
                                                            host.switchingPrivacy,
                                                            host.prefs.getBoolean(
                                                                    Prefs.TV_EPISODE_METADATA,
                                                                    true),
                                                            site);
                                            if (publicAllowed) info = resolved.withFallback(info);
                                            else if (site != null
                                                    && site.api != null
                                                    && site.api.startsWith(
                                                            com.pilipala.emby.EmbyLibrary.PREFIX))
                                                info = resolved;
                                            else info = TvEpisodeMetadata.fromSource(selected);
                                            if (frameJob != null
                                                    && !nextStillUrl(info, failedImages).isEmpty())
                                                cancelFrame();
                                            if (!host.privateMode
                                                    && !host.switchingPrivacy
                                                    && android.util.Log.isLoggable(
                                                            "MarcoDetailPerf",
                                                            android.util.Log.DEBUG))
                                                android.util.Log.d(
                                                        "MarcoDetailPerf",
                                                        "episode_meta kind="
                                                                + mediaKind(selected)
                                                                + " facts="
                                                                + !info.broadcastFacts.isEmpty()
                                                                + " overview="
                                                                + !info.overview.isEmpty()
                                                                + " still="
                                                                + !info.stillUrl.isEmpty()
                                                                + " temporary="
                                                                + info.temporarilyUnavailable);
                                            if (resolved.temporarilyUnavailable)
                                                retryMetadataAt =
                                                        SystemClock.uptimeMillis() + 50000L;
                                            scheduleMetadataRetry();
                                            presentText();
                                            bindStill(id);
                                            updateArtHint();
                                        });
                            });
            metadataAttempts++;
            presentText();
        } catch (RejectedExecutionException full) {
            waitingForLookupSlot = true;
            clock.postDelayed(retryLookup, 350);
        }
    }

    static String mediaKind(Cms.Episode item) {
        if (item == null || item.url == null) return "none";
        try {
            java.net.URI uri = java.net.URI.create(item.url);
            String scheme = uri.getScheme();
            if (!"http".equalsIgnoreCase(scheme) && !"https".equalsIgnoreCase(scheme))
                return "indirect";
            String path = uri.getPath().toLowerCase(java.util.Locale.ROOT);
            if (path.endsWith(".m3u8")) return "hls";
            if (path.endsWith(".mp4") || path.endsWith(".m4v")) return "file";
            return "web";
        } catch (RuntimeException invalid) {
            return "indirect";
        }
    }

    private void presentText() {
        String displayNumber = numberLabel(label, episode, scraped);
        String official = info.title;
        if (official.isEmpty() && scraped != null) official = scraped.episodeTitle;
        if (official.isEmpty() && !label.equals(displayNumber)) official = label;
        official = distinctTitle(displayNumber, official);
        boolean distinct = !official.isEmpty();
        number.setText(displayNumber);
        title.setText(distinct ? official : "");
        title.setVisibility(distinct ? VISIBLE : GONE);
        String plot = synopsisText(info, !lookedUp, metadataAttempts);
        if (!TextUtils.equals(summary.getText(), plot)) summary.setText(plot);
        setContentDescription(
                episodeHeading(displayNumber, official)
                        + (statusLabel.isEmpty() ? "" : "，" + statusLabel)
                        + "，"
                        + summary.getText());
    }

    static String synopsisText(TvEpisodeMetadata info, boolean loading, int attempts) {
        if (!info.overview.isEmpty()) return info.overview;
        if (!loading && !info.broadcastFacts.isEmpty()) {
            String facts = info.broadcastFacts.replace(" · ", "\n");
            return facts
                    + (facts.contains("\n") ? " · " : "\n")
                    + (info.temporarilyUnavailable ? "简介暂不可用" : "暂无小结");
        }
        if (loading) return attempts > 1 ? "正在重试分集资料…" : "正在加载分集资料…";
        if (info.temporarilyUnavailable) return attempts < 2 ? "分集资料暂未加载，稍后重试" : "分集资料暂不可用，可重新进入重试";
        return "暂无本集小结";
    }

    private void updateArtHint() {
        if (still != null || episode == null) return;
        // Offscreen warm-up may establish that no supported frame source exists without any
        // request.
        if (lookedUp
                && !frameUnavailable
                && !onScreen()
                && info.overview.isEmpty()
                && nextStillUrl(info, failedImages).isEmpty()
                && TvEpisodeStillFrame.sourceFor(site, episode, info.clipUrl, host.privateMode)
                        == null) frameUnavailable = true;
        boolean compact =
                collapseMissingArt(
                        lookedUp,
                        info,
                        frameUnavailable,
                        frameJob != null || !requestedImage.isEmpty());
        // A retry can replace a failed picture in this cell. Keep the settled compact layout
        // until real artwork or an overview is available, so focus and scroll do not jump twice.
        applyMissingLayout(compact || media.getVisibility() == GONE && info.overview.isEmpty());
        String text;
        if (!requestedImage.isEmpty() || frameJob != null || !lookedUp) text = "正在加载本集画面…";
        else if (frameReadFailed || !failedImages.isEmpty()) text = "本集画面加载失败";
        else text = "暂无本集画面";
        if (!TextUtils.equals(placeholder.getText(), text)) placeholder.setText(text);
    }

    static boolean collapseMissingArt(
            boolean resolved,
            TvEpisodeMetadata metadata,
            boolean frameSourcesFinished,
            boolean imageRequestInFlight) {
        return resolved
                && metadata != null
                && metadata.overview.isEmpty()
                && frameSourcesFinished
                && !imageRequestInFlight;
    }

    private void applyMissingLayout(boolean compact) {
        int visibility = compact ? GONE : VISIBLE;
        if (media.getVisibility() != visibility) media.setVisibility(visibility);
        boolean noText =
                compact
                        && lookedUp
                        && !info.temporarilyUnavailable
                        && info.broadcastFacts.isEmpty();
        summary.setVisibility(noText ? GONE : VISIBLE);
        int minHeight = compact ? host.dp(42) : 0;
        if (getMinimumHeight() != minHeight) setMinimumHeight(minHeight);
    }

    static String numberLabel(
            String label, Cms.Episode ep, TvSeriesScraper.ScrapedEpisode scraped) {
        if (scraped != null
                && !scraped.episodeTitle.isEmpty()
                && label.equals(scraped.cleanDisplayLabel + " · " + scraped.episodeTitle)) {
            return scraped.cleanDisplayLabel;
        }
        // Some structured sources put the episode title in the visible name and carry its number
        // separately.
        if (ep != null && ep.details != null && (scraped == null || scraped.episodeNumber <= 0)) {
            int episode = ep.details.optInt("episode_number", -1);
            int season = ep.details.optInt("season_number", -1);
            if (episode > 0 && episode <= 9999 && season >= -1 && season <= 999) {
                if (season == 0) return "特别篇 " + episode;
                return (season > 1 ? "第" + season + "季 · " : "") + "第" + episode + "集";
            }
        }
        return label;
    }

    private static final String ORDINAL = "([0-9]{1,4}|[零〇一二两三四五六七八九十百千]{1,7})";
    private static final java.util.regex.Pattern NUMBER_ONLY =
            java.util.regex.Pattern.compile(
                    "(?i)^(?:(?:第"
                            + ORDINAL
                            + "季|s([0-9]{1,3}))[·:：.-]?)?"
                            + "(?:第"
                            + ORDINAL
                            + "[集话話]|(?:episode|ep|e)?([0-9]{1,4}))$");

    private static int ordinal(String raw) {
        if (raw == null) return -1;
        if (raw.charAt(0) >= '0' && raw.charAt(0) <= '9') return Integer.parseInt(raw);
        return TvSeriesScraper.parseChineseNumeral(raw);
    }

    /** Match only a whole ordinal. A real title containing an episode number is retained. */
    private static int[] bareNumber(String text) {
        java.util.regex.Matcher found = NUMBER_ONLY.matcher(text.replaceAll("[\\s　]+", ""));
        if (!found.matches()) return null;
        int season = ordinal(found.group(1) != null ? found.group(1) : found.group(2));
        int episode = ordinal(found.group(3) != null ? found.group(3) : found.group(4));
        return episode > 0 ? new int[] {season, episode} : null;
    }

    static String distinctTitle(String label, String official) {
        String extra = official == null ? "" : official.trim();
        if (extra.isEmpty() || label.equals(extra)) return "";
        int[] number = bareNumber(label), other = bareNumber(extra);
        if (number != null && other != null) {
            boolean same = number[1] == other[1] && (other[0] == -1 || number[0] == other[0]);
            return same ? "" : extra;
        }
        return label.contains(extra) ? "" : extra;
    }

    static String episodeHeading(String label, String officialTitle) {
        String name = label == null ? "" : label.trim();
        String extra = distinctTitle(name, officialTitle);
        return name.isEmpty() ? extra : extra.isEmpty() ? name : name + " · " + extra;
    }

    /** Select a single picture. Extra URLs are fallback candidates only when a request fails. */
    static String nextStillUrl(TvEpisodeMetadata info, Set<String> failed) {
        String primary = info.stillUrl;
        if (!primary.isEmpty() && !failed.contains(primary)) return primary;
        Set<String> alternatives = new LinkedHashSet<>();
        for (String frame : info.frameUrls) {
            if (frame == null
                    || frame.isEmpty()
                    || frame.equals(primary)
                    || !alternatives.add(frame)) continue;
            if (!failed.contains(frame)) return frame;
            if (alternatives.size() == 2) break;
        }
        return "";
    }

    private void bindStill(int id) {
        if (!current(id) || still != null || !requestedImage.isEmpty() || frameJob != null) return;
        // Frames supplied with the episode can paint immediately, alongside the optional metadata
        // lookup.
        Bitmap cached = lastStill == null ? null : lastStill.get();
        if (cached == null) cached = TvWatchedEpisodeStill.get(host, site, video, line, episode);
        if (cached != null && !cached.isRecycled()) {
            showBitmap(cached);
            return;
        }
        String request =
                !lastImageUrl.isEmpty() && !failedImages.contains(lastImageUrl)
                        ? lastImageUrl
                        : nextStillUrl(info, failedImages);
        if (!request.isEmpty()) {
            requestedImage = request;
            imageTimeout = () -> imageResult(id, request, null);
            clock.postDelayed(imageTimeout, IMAGE_WAIT_MS);
            TvEpisodeFirstPaint.requested(this);
            ImageLoader.loadPosterBitmap(
                    host,
                    request,
                    320,
                    180,
                    ticket,
                    0,
                    stillOwner,
                    new ImageLoader.BitmapFallbackCallback() {
                        @Override
                        public void onBitmap(Bitmap bitmap) {
                            imageResult(id, request, bitmap);
                        }

                        @Override
                        public void onUnavailable() {
                            imageResult(id, request, null);
                        }
                    });
        } else if (!frameUnavailable && !waitingForFrameSlot && onScreen()) {
            long now = SystemClock.uptimeMillis();
            if (sourceFrameAfter == 0) sourceFrameAfter = now + 1200;
            if (!lookedUp && now < sourceFrameAfter) {
                waitingForFrameSlot = true;
                clock.postAtTime(retryFrame, sourceFrameAfter);
            } else requestFrame(id);
        }
    }

    private void imageResult(int id, String request, Bitmap bitmap) {
        if (id != epoch || !request.equals(requestedImage)) return;
        clock.removeCallbacks(imageTimeout);
        imageTimeout = null;
        requestedImage = "";
        if (!current(id)) return;
        if (bitmap != null && !bitmap.isRecycled()) {
            lastImageUrl = request;
            showBitmap(bitmap);
        } else {
            failedImages.add(request);
            retryFailuresAfter = SystemClock.uptimeMillis() + FAILURE_COOLDOWN_MS;
            ImageLoader.unbindBitmapTarget(host, stillOwner);
            bindStill(id);
            startLookup();
            updateArtHint();
        }
    }

    private void requestFrame(int id) {
        final TvEpisodeStillFrame job =
                TvEpisodeStillFrame.forEpisode(host, site, episode, info.clipUrl);
        if (job == null) {
            frameUnavailable = true;
            updateArtHint();
            return;
        }
        frameJob = job;
        try {
            frameTask =
                    FRAMES.submit(
                            () -> {
                                final Bitmap frame = job.read();
                                clock.post(
                                        () -> {
                                            if (id != epoch || job != frameJob) return;
                                            frameTask = null;
                                            frameJob = null;
                                            if (!current(id) || !onScreen()) return;
                                            if (frame == null || frame.isRecycled()) {
                                                frameUnavailable = true;
                                                frameReadFailed = true;
                                                updateArtHint();
                                                retryFailuresAfter =
                                                        SystemClock.uptimeMillis()
                                                                + FAILURE_COOLDOWN_MS;
                                            } else {
                                                lastImageUrl = "";
                                                showBitmap(frame);
                                            }
                                        });
                            });
            TvEpisodeFirstPaint.requested(this);
        } catch (RejectedExecutionException full) {
            job.cancel();
            frameJob = null;
            waitingForFrameSlot = true;
            clock.postDelayed(retryFrame, 350);
        }
    }

    private void showBitmap(Bitmap image) {
        still = image;
        if (image == null) art.setImageDrawable(null);
        else {
            applyMissingLayout(false);
            lastStill = new WeakReference<>(image);
            art.setImageBitmap(image);
        }
        placeholder.setVisibility(image == null ? VISIBLE : GONE);
    }

    private void dropResources() {
        ++epoch;
        loadingArtwork = false;
        clock.removeCallbacksAndMessages(null);
        retryMetadataPosted = false;
        waitingForLookupSlot = false;
        waitingForFrameSlot = false;
        imageTimeout = null;
        requestedImage = "";
        if (lookup != null) {
            metadataAttempts = Math.max(0, metadataAttempts - 1);
            lookup.cancel(true);
            if (lookup instanceof Runnable) LOOKUPS.remove((Runnable) lookup);
            lookup = null;
        }
        cancelFrame();
        ImageLoader.unbindBitmapTarget(host, stillOwner);
        showBitmap(null);
    }

    private void cancelFrame() {
        if (frameJob != null) {
            frameJob.cancel();
            frameJob = null;
        }
        if (frameTask != null) {
            frameTask.cancel(true);
            if (frameTask instanceof Runnable) FRAMES.remove((Runnable) frameTask);
            frameTask = null;
        }
    }

    @Override
    protected void onFocusChanged(boolean focus, int direction, Rect previous) {
        super.onFocusChanged(focus, direction, previous);
        if (host != null && art != null) applyStyle(focus);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        View root = getRootView();
        viewport = VIEWPORTS.get(root);
        if (viewport == null) {
            viewport = new Viewport(root);
            VIEWPORTS.put(root, viewport);
        }
        viewport.cards.add(this);
        viewport.schedule();
    }

    @Override
    protected void onDetachedFromWindow() {
        if (viewport != null) {
            viewport.remove(this);
            viewport = null;
        }
        dropResources();
        super.onDetachedFromWindow();
    }

    @Override
    public void onWindowFocusChanged(boolean focus) {
        super.onWindowFocusChanged(focus);
        if (viewport == null) return;
        if (focus) viewport.schedule();
        else if (loadingArtwork) dropResources();
    }

    @Override
    protected void onWindowVisibilityChanged(int visibility) {
        super.onWindowVisibilityChanged(visibility);
        if (viewport == null) return;
        if (visibility == VISIBLE) viewport.schedule();
        else if (loadingArtwork) dropResources();
    }
}
