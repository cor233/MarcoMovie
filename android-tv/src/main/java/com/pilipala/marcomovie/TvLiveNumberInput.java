package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Numeric tuning chip shared by the guide and playback overlays. */
final class TvLiveNumberInput extends LinearLayout {
    interface Tune {
        void select(LiveSession session, int index);
    }

    interface VisibilityListener {
        void changed(boolean visible);
    }

    private static final long TIMEOUT_MS = 1500;
    private final MainActivity a;
    private final Tune tune;
    private final TextView digits;
    private final TextView resolved;
    private final TvLiveInputPolicy.Digits entry = new TvLiveInputPolicy.Digits();
    private final Runnable commit = this::commit;
    private final Runnable hide = this::clear;
    private LiveSession session;
    private VisibilityListener onVisibility;

    TvLiveNumberInput(MainActivity a, Tune tune) {
        super(a);
        this.a = a;
        this.tune = tune;
        setOrientation(VERTICAL);
        setGravity(Gravity.CENTER);
        setPadding(a.dp(16), a.dp(8), a.dp(16), a.dp(8));
        setBackground(TvLiveStyle.panel(a, TvLiveStyle.ROW_RADIUS));
        setTag("live-number");
        setVisibility(GONE);
        digits = a.text("", TvLiveStyle.T_DISPLAY, TvLiveStyle.TEXT);
        digits.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        digits.setGravity(Gravity.CENTER);
        addView(digits, new LayoutParams(-1, -2));
        resolved = a.text("", TvLiveStyle.T_SUB, TvLiveStyle.MUTED);
        resolved.setGravity(Gravity.CENTER);
        resolved.setMaxWidth(a.dp(252));
        addView(resolved, new LayoutParams(-1, -2));
    }

    FrameLayout.LayoutParams overlayParams() {
        FrameLayout.LayoutParams size =
                new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.RIGHT);
        size.setMargins(0, a.dp(40), a.dp(TvLiveStyle.PAGE_X), 0);
        return size;
    }

    void setOnInputVisibility(VisibilityListener callback) {
        onVisibility = callback;
    }

    private void setInputVisible(boolean visible) {
        int visibility = visible ? VISIBLE : GONE;
        if (getVisibility() == visibility) return;
        setVisibility(visibility);
        if (onVisibility != null) onVisibility.changed(visible);
    }

    static int digitForKey(int key) {
        if (key >= KeyEvent.KEYCODE_0 && key <= KeyEvent.KEYCODE_9) return key - KeyEvent.KEYCODE_0;
        if (key >= KeyEvent.KEYCODE_NUMPAD_0 && key <= KeyEvent.KEYCODE_NUMPAD_9) {
            return key - KeyEvent.KEYCODE_NUMPAD_0;
        }
        return -1;
    }

    boolean handle(LiveSession target, KeyEvent event) {
        if (session != null && session != target) clear();
        if (target == null || target.channels.isEmpty()) return false;
        int key = event.getKeyCode();
        if (key == KeyEvent.KEYCODE_MENU && event.getAction() == KeyEvent.ACTION_DOWN) {
            if (session != null) clear();
            return false;
        }
        int digit = digitForKey(key);
        if (digit >= 0) {
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                session = target;
                entry.append(digit, target.channels.size());
                int index = entry.index(target.channels.size());
                setInputVisible(true);
                digits.setText(entry.value());
                digits.setTextColor(TvLiveStyle.TEXT);
                resolved.setText(index < 0 ? "无此频道" : entry.value() + " · " + target.channels.get(index).name);
                resolved.setTextColor(TvLiveStyle.MUTED);
                a.ui.removeCallbacks(hide);
                a.ui.removeCallbacks(commit);
                a.ui.postDelayed(commit, TIMEOUT_MS);
            }
            return true;
        }
        boolean confirm = key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER;
        if (session == null || (!confirm && key != KeyEvent.KEYCODE_BACK)) return false;
        if (event.getAction() == KeyEvent.ACTION_UP && !event.isCanceled()) {
            if (confirm) commit();
            else clear();
        }
        return true;
    }

    private void commit() {
        if (session == null || entry.value().isEmpty()) return;
        LiveSession target = session;
        int index = entry.index(target.channels.size());
        if (index >= 0) {
            clear();
            tune.select(target, index);
            return;
        }
        a.ui.removeCallbacks(commit);
        entry.clear();
        session = null;
        digits.setTextColor(TvLiveStyle.LIVE);
        resolved.setTextColor(TvLiveStyle.LIVE);
        FocusMotion.nudgeBoundary(a, this, KeyEvent.KEYCODE_DPAD_RIGHT);
        a.ui.postDelayed(hide, 650L);
    }

    void clear() {
        a.ui.removeCallbacks(commit);
        a.ui.removeCallbacks(hide);
        entry.clear();
        session = null;
        setInputVisible(false);
        setTranslationX(0f);
    }

    @Override
    public void onWindowFocusChanged(boolean hasWindowFocus) {
        super.onWindowFocusChanged(hasWindowFocus);
        if (!hasWindowFocus) clear();
    }

    @Override
    protected void onDetachedFromWindow() {
        clear();
        super.onDetachedFromWindow();
    }
}
