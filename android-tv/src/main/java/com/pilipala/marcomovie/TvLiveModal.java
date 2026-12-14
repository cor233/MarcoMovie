package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.drawable.ColorDrawable;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;

/** Focus and owner lifecycle for the live settings and programme windows. */
final class TvLiveModal extends Dialog {
    private final MainActivity a;
    private final PlaybackControls owner;
    private final LiveSession session;
    private final boolean slideFromRight;
    private View content;
    private boolean closing;
    private long presentedAt;
    private Runnable continuation;

    TvLiveModal(MainActivity a, LiveSession session, boolean inPlayer, boolean slideFromRight) {
        super(a);
        this.a = a;
        this.session = session;
        this.slideFromRight = slideFromRight;
        owner = inPlayer ? a.playbackControls : null;
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        setCanceledOnTouchOutside(false);
    }

    void present(View content, int width, int height, View initialFocus) {
        presentedAt = SystemClock.uptimeMillis();
        LiveController.clearLiveNumber(a);
        this.content = content;
        setContentView(content);
        Window window = getWindow();
        if (window != null) {
            window.setBackgroundDrawable(new ColorDrawable(TvLiveStyle.ROW));
            window.setWindowAnimations(0);
            WindowManager.LayoutParams attributes = window.getAttributes();
            attributes.width = width;
            attributes.height = height;
            if (slideFromRight) {
                attributes.gravity = Gravity.TOP | Gravity.RIGHT;
                attributes.flags &= ~WindowManager.LayoutParams.FLAG_DIM_BEHIND;
                attributes.flags |= WindowManager.LayoutParams.FLAG_FULLSCREEN
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN;
            } else {
                attributes.gravity = Gravity.CENTER;
                attributes.flags |= WindowManager.LayoutParams.FLAG_DIM_BEHIND;
            }
            window.setAttributes(attributes);
        }

        TvDialogFocusCoordinator.Token token =
                TvDialogFocusCoordinator.captureAndRegister(a, this, null, null);
        if (owner != null) {
            owner.dialogOpen = true;
            owner.activeDialog = this;
            owner.hideButtonTooltip(true);
        }
        setOnDismissListener(dialog -> {
            content.animate().cancel();
            if (owner != null && owner.activeDialog == this) {
                owner.activeDialog = null;
                owner.dialogOpen = false;
            }
            Runnable next = continuation;
            continuation = null;
            TvDialogFocusCoordinator.onDismiss(a, this, token, next != null);
            if (next != null && !a.isFinishing() && a.liveSession == session
                    && (owner == null || a.playbackControls == owner)) next.run();
        });

        boolean animate = slideFromRight && !FocusMotion.isReducedMotion(a);
        if (animate) {
            content.setTranslationX(width);
            content.setAlpha(0f);
        }
        show();
        if (initialFocus != null) initialFocus.requestFocus();
        if (animate) {
            content.animate().translationX(0f).alpha(1f).setDuration(TvLiveStyle.DRAWER_ENTER_MS)
                    .setInterpolator(MotionTokens.createStandardInterpolator()).start();
        }
    }

    void finish(Runnable next) {
        if (closing || !isShowing()) return;
        closing = true;
        continuation = next;
        content.animate().cancel();
        if (!slideFromRight || FocusMotion.isReducedMotion(a)) {
            dismiss();
            return;
        }
        content.animate().translationX(content.getWidth()).alpha(0f).setDuration(TvLiveStyle.DRAWER_EXIT_MS)
                .setInterpolator(MotionTokens.createAccelerateInterpolator()).withEndAction(this::dismiss).start();
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        int key = event.getKeyCode();
        if (closing) return true;
        if (key == KeyEvent.KEYCODE_MENU || key == KeyEvent.KEYCODE_BACK) {
            if (!TvLiveInputPolicy.modalOwnsPress(presentedAt, event.getDownTime())) return true;
            boolean back = key == KeyEvent.KEYCODE_BACK && event.getAction() == KeyEvent.ACTION_UP
                    && !event.isCanceled();
            boolean menu = key == KeyEvent.KEYCODE_MENU
                    && MainActivity.isMenuShortPress(event.getAction(), event.isCanceled(), event.getFlags());
            if (back || menu) {
                finish(null);
            }
            return true;
        }
        return super.dispatchKeyEvent(event);
    }
}
