package com.pilipala.marcomovie;

import android.content.SharedPreferences;

/** Binds one TV playback session to its own space's preview setting. */
final class TvSeekPreviewPreference implements SharedPreferences.OnSharedPreferenceChangeListener {
    interface Change {
        void setEnabled(boolean enabled);
    }

    private final SharedPreferences prefs;
    private final Change change;
    private boolean enabled, closed;

    TvSeekPreviewPreference(SharedPreferences prefs, Change change) {
        this.prefs = prefs;
        this.change = change;
        prefs.registerOnSharedPreferenceChangeListener(this);
        refresh();
    }

    @Override
    public void onSharedPreferenceChanged(SharedPreferences source, String key) {
        if (!closed && (key == null || Prefs.TV_SEEK_PREVIEW.equals(key))) refresh();
    }

    private void refresh() {
        boolean next = prefs.getBoolean(Prefs.TV_SEEK_PREVIEW, true);
        if (enabled != next) {
            enabled = next;
            change.setEnabled(next);
        }
    }

    void close() {
        if (closed) return;
        closed = true;
        prefs.unregisterOnSharedPreferenceChangeListener(this);
        if (enabled) change.setEnabled(false);
    }
}
