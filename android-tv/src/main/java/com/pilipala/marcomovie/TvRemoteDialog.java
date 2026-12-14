package com.pilipala.marcomovie;

import android.app.Dialog;
import android.view.KeyEvent;

/** Includes modal windows in the TV remote's three-Back gesture. */
class TvRemoteDialog extends Dialog {
    private final MainActivity host;

    TvRemoteDialog(MainActivity host) {
        super(host);
        this.host = host;
    }

    @Override
    protected void onStart() {
        super.onStart();
        TvGlassTier.frostWindow(host, getWindow());
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        return host.handleQuickExit(event) || super.dispatchKeyEvent(event);
    }
}
