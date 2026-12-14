package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import android.graphics.Rect;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.os.SystemClock;
import android.util.Log;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.view.ViewTreeObserver;
import android.widget.ImageView;
import android.widget.TextView;

import java.lang.ref.WeakReference;
import java.util.WeakHashMap;

/** Opt-in, main-thread timings for a normal TV detail visit. Outputs only timings and counts. */
final class TvEpisodeFirstPaint
        implements ViewTreeObserver.OnDrawListener,
                ViewTreeObserver.OnGlobalFocusChangeListener,
                View.OnAttachStateChangeListener {
    private static final String TAG = "MarcoDetailPerf";
    private static int nextVisit;
    private static TvEpisodeFirstPaint active;
    private static long clickTime;
    private final int visit = ++nextVisit;
    private final View root;
    private final ViewGroup grid, sources;
    private final long started;
    private final Rect visible = new Rect();
    private final WeakHashMap<View, Integer> starts = new WeakHashMap<>();
    private final Slot[] slots = new Slot[4];
    private ViewGroup row;
    private int goal, textPeak, artPeak, summaryPeak;
    private long gridVisible;
    private boolean drawn, sourceReady, linesReady;
    private Runnable focusCheck;

    /** Scope the timestamp to synchronous navigation from this main-thread click. */
    static void fromClick(Runnable action) {
        if (clickTime != 0 || !Log.isLoggable(TAG, Log.DEBUG)) {
            action.run();
            return;
        }
        clickTime = SystemClock.uptimeMillis();
        try {
            action.run();
        } finally {
            clickTime = 0;
        }
    }

    static long start() {
        if (clickTime != 0) {
            long started = clickTime;
            clickTime = 0;
            return started;
        }
        return Log.isLoggable(TAG, Log.DEBUG) ? SystemClock.uptimeMillis() : 0;
    }

    static void attach(View root, long started, boolean playable) {
        if (started == 0) return;
        if (active != null) active.close();
        active = new TvEpisodeFirstPaint(root, started);
        active.log("open", "lines_ready=" + (playable ? 1 : 0));
    }

    private TvEpisodeFirstPaint(View root, long started) {
        this.root = root;
        this.started = started;
        grid = root.findViewWithTag("detail-tier3-grid");
        sources = root.findViewWithTag("detail-tier1-rail");
        root.addOnAttachStateChangeListener(this);
        root.getViewTreeObserver().addOnDrawListener(this);
        root.getViewTreeObserver().addOnGlobalFocusChangeListener(this);
    }

    /** A static-image or frame-extraction task actually started; cache hits can also count. */
    static void requested(View card) {
        TvEpisodeFirstPaint page = active;
        if (page != null && page.owns(card)) page.starts.put(card, page.count(card) + 1);
    }

    private boolean owns(View card) {
        for (ViewParent p = card.getParent(); p != null; p = p.getParent())
            if (p == root) return true;
        return false;
    }

    private int count(View card) {
        Integer n = starts.get(card);
        return n == null ? 0 : n;
    }

    private static final class Slot {
        final View card;
        final ImageView art;
        final TextView number, summary;
        WeakReference<Bitmap> lastImage;
        int lastStarts;

        Slot(View card) {
            this.card = card;
            art = card.findViewWithTag("episode-preview-art");
            number = card.findViewWithTag("episode-card-number");
            summary = card.findViewWithTag("episode-preview-summary");
        }
    }

    private static Bitmap image(ImageView art) {
        Drawable drawable = art.getDrawable();
        if (!(drawable instanceof BitmapDrawable)) return null;
        Bitmap bitmap = ((BitmapDrawable) drawable).getBitmap();
        return bitmap == null || bitmap.isRecycled() ? null : bitmap;
    }

    private boolean fullyVisible(View v) {
        return v.getWidth() > 0
                && v.getHeight() > 0
                && v.isShown()
                && v.getLocalVisibleRect(visible)
                && visible.width() >= v.getWidth() - 1
                && visible.height() >= v.getHeight() - 1;
    }

    @Override
    public void onDraw() {
        if (!drawn) {
            drawn = true;
            log("detail_draw", "");
        }
        // The first source-rail child always switches warehouses. Actual site buttons follow it.
        if (!sourceReady && sources != null && sources.getChildCount() > 1) {
            sourceReady = true;
            log("ready_source", "");
        }
        if (grid == null || grid.getChildCount() == 0) return;
        ViewGroup first = (ViewGroup) grid.getChildAt(0);
        if (!linesReady && first.getChildAt(0) instanceof TvEpisodeFocusCard) {
            linesReady = true;
            log("lines_ready", "");
        }
        if (!grid.isShown() || !root.hasWindowFocus()) return;
        if (!first.getLocalVisibleRect(visible) || visible.isEmpty()) return;
        if (gridVisible == 0) {
            gridVisible = SystemClock.uptimeMillis();
            log("grid_visible", "");
        }
        if (row != first) {
            row = first;
            goal = 0;
            for (int i = 0; i < Math.min(first.getChildCount(), slots.length); i++) {
                View card = first.getChildAt(i);
                if (card instanceof TvEpisodeFocusCard) slots[goal++] = new Slot(card);
            }
            for (int i = goal; i < slots.length; i++) slots[i] = null;
        }
        int texts = 0, images = 0, summaries = 0;
        for (int i = 0; i < goal; i++) {
            Slot s = slots[i];
            Bitmap b = image(s.art);
            if (s.lastImage == null ? b != null : s.lastImage.get() != b)
                s.lastImage = b == null ? null : new WeakReference<>(b);
            s.lastStarts = count(s.card);
            if (b != null && fullyVisible(s.art)) images++;
            if (s.number.length() == 0 || !fullyVisible(s.number)) continue;
            if (s.summary.length() == 0 || !fullyVisible(s.summary)) continue;
            texts++;
            if (s.card instanceof TvEpisodeFocusCard
                    && ((TvEpisodeFocusCard) s.card).hasEpisodeOverview()) summaries++;
        }
        if (texts > textPeak || images > artPeak || summaries > summaryPeak) {
            textPeak = Math.max(textPeak, texts);
            artPeak = Math.max(artPeak, images);
            summaryPeak = Math.max(summaryPeak, summaries);
            log(
                    "row_draw",
                    "row="
                            + goal
                            + " texts="
                            + texts
                            + " images="
                            + images
                            + " summaries="
                            + summaries);
        }
    }

    @Override
    public void onGlobalFocusChanged(View old, View target) {
        if (!(old instanceof TvEpisodeFocusCard)
                || !(target instanceof TvEpisodeFocusCard)
                || !owns(old)
                || !owns(target)) return;
        if (focusCheck != null) focusCheck.run();
        ImageView art = target.findViewWithTag("episode-preview-art");
        Bitmap prior = image(art);
        int before = count(target);
        for (Slot s : slots) {
            if (s == null || s.card != target) continue;
            prior = s.lastImage == null ? null : s.lastImage.get();
            before = s.lastStarts;
            break;
        }
        final int baseline = before;
        final boolean hadImage = prior != null;
        final WeakReference<Bitmap> priorPixels = new WeakReference<>(prior);
        final long changed = SystemClock.uptimeMillis();
        focusCheck =
                () -> {
                    root.removeCallbacks(focusCheck);
                    focusCheck = null;
                    Bitmap current = image(art);
                    log(
                            "focus",
                            "had_image="
                                    + (hadImage ? 1 : 0)
                                    + " same_image="
                                    + (current != null && current == priorPixels.get() ? 1 : 0)
                                    + " image_starts="
                                    + (count(target) - baseline)
                                    + " observed_ms="
                                    + (SystemClock.uptimeMillis() - changed));
                };
        root.postDelayed(focusCheck, 750);
    }

    private void log(String event, String counts) {
        long now = SystemClock.uptimeMillis();
        Log.i(
                TAG,
                "visit="
                        + visit
                        + " event="
                        + event
                        + " page_ms="
                        + (now - started)
                        + " grid_ms="
                        + (gridVisible == 0 ? -1 : now - gridVisible)
                        + " "
                        + counts);
    }

    @Override
    public void onViewAttachedToWindow(View v) {}

    @Override
    public void onViewDetachedFromWindow(View v) {
        close();
    }

    private void close() {
        if (active != this) return;
        if (focusCheck != null) focusCheck.run();
        active = null;
        root.removeOnAttachStateChangeListener(this);
        ViewTreeObserver obs = root.getViewTreeObserver();
        if (obs.isAlive()) {
            obs.removeOnDrawListener(this);
            obs.removeOnGlobalFocusChangeListener(this);
        }
        log(
                "close",
                "peak_texts="
                        + textPeak
                        + " peak_images="
                        + artPeak
                        + " peak_summaries="
                        + summaryPeak);
    }
}
