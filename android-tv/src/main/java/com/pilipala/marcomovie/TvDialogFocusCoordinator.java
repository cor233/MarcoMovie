// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.app.Dialog;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import java.lang.ref.WeakReference;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.WeakHashMap;

/**
 * Centralized TV dialog focus-continuity coordinator.
 *
 * <p>Tracks active nested {@link Dialog} windows per {@link MainActivity} so that:
 *
 * <ol>
 *   <li>Opening any dialog (whether {@link AppDialog} or a custom {@link Dialog}) captures the
 *       exact triggering view — even when launched from inside a parent dialog window.
 *   <li>Every dialog gets deterministic initial focus on its primary actionable control.
 *   <li>Dismissing any dialog via BACK or Close cleanly restores focus to the exact origin view (or
 *       its semantic tag if the host screen re-rendered in place) once window focus returns,
 *       without ever stealing focus from a newly opened child dialog or navigated screen.
 * </ol>
 */
final class TvDialogFocusCoordinator {

    static final int RESTORE_NONE = 0;
    static final int RESTORE_ORIGIN_VIEW = 1;
    static final int RESTORE_ORIGIN_TAG = 2;

    static final class Token {
        final WeakReference<Dialog> dialogRef;
        final WeakReference<Dialog> parentDialogRef;
        final WeakReference<View> originViewRef;
        final String originTag;
        final int originGeneration;
        boolean dismissed;

        Token(
                Dialog dialog,
                Dialog parentDialog,
                View originView,
                String originTag,
                int originGeneration) {
            this.dialogRef = new WeakReference<>(dialog);
            this.parentDialogRef =
                    parentDialog == null ? null : new WeakReference<>(parentDialog);
            this.originViewRef = originView == null ? null : new WeakReference<>(originView);
            this.originTag = originTag == null ? "" : originTag;
            this.originGeneration = originGeneration;
        }
    }

    private static final WeakHashMap<MainActivity, ArrayDeque<WeakReference<Dialog>>> STACKS =
            new WeakHashMap<>();

    private TvDialogFocusCoordinator() {}

    /**
     * Pure JVM-testable decision matrix for post-dismiss focus restoration.
     */
    static int decideRestoreAction(
            boolean suppressRestore,
            boolean activityFinishing,
            boolean newerDialogOnTop,
            boolean hasParentDialog,
            boolean parentStillShowing,
            boolean sameGeneration,
            boolean originViewRestorable,
            boolean hasOriginTag) {
        if (suppressRestore || activityFinishing || newerDialogOnTop) {
            return RESTORE_NONE;
        }
        if (hasParentDialog) {
            if (!parentStillShowing) return RESTORE_NONE;
        } else if (!sameGeneration) {
            return RESTORE_NONE;
        }
        if (originViewRestorable) return RESTORE_ORIGIN_VIEW;
        if (hasOriginTag) return RESTORE_ORIGIN_TAG;
        return RESTORE_NONE;
    }

    private static ArrayDeque<WeakReference<Dialog>> stackFor(MainActivity a) {
        ArrayDeque<WeakReference<Dialog>> stack = STACKS.get(a);
        if (stack == null) {
            stack = new ArrayDeque<>();
            STACKS.put(a, stack);
        }
        return stack;
    }

    private static void pruneStack(ArrayDeque<WeakReference<Dialog>> stack) {
        Iterator<WeakReference<Dialog>> it = stack.iterator();
        while (it.hasNext()) {
            Dialog d = it.next().get();
            if (d == null) it.remove();
        }
    }

    static Dialog peekTopShowingDialog(MainActivity a, Dialog exclude) {
        if (a == null) return null;
        ArrayDeque<WeakReference<Dialog>> stack = STACKS.get(a);
        if (stack == null || stack.isEmpty()) return null;
        pruneStack(stack);
        for (WeakReference<Dialog> ref : stack) {
            Dialog d = ref.get();
            if (d != null && d != exclude && safeIsShowing(d)) {
                return d;
            }
        }
        return null;
    }

    private static boolean safeIsShowing(Dialog d) {
        if (d == null) return false;
        try {
            return d.isShowing();
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static View safeCurrentFocus(Dialog d) {
        if (d == null) return null;
        try {
            return d.getCurrentFocus();
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static View safeActivityFocus(MainActivity a) {
        if (a == null) return null;
        try {
            return a.getCurrentFocus();
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static String extractStringTag(View v) {
        if (v == null) return "";
        Object tag = v.getTag();
        if (tag instanceof String) {
            String s = ((String) tag).trim();
            if (!s.isEmpty()) return s;
        }
        return "";
    }

    /**
     * Captures the active origin focus (checking any currently showing parent dialog first, then
     * {@link MainActivity#getCurrentFocus()}) and pushes {@code dialog} onto the activity's dialog
     * stack.
     */
    static Token captureAndRegister(
            MainActivity a, Dialog dialog, View explicitOrigin, String fallbackTag) {
        if (a == null || dialog == null) {
            return new Token(dialog, null, explicitOrigin, fallbackTag, 0);
        }
        Dialog parent = peekTopShowingDialog(a, dialog);
        View origin = explicitOrigin;
        if (origin == null && parent != null) {
            origin = safeCurrentFocus(parent);
        }
        if (origin == null) {
            origin = safeActivityFocus(a);
            if (origin != null && parent != null) {
                // Origin actually lives in the Activity window, not parent dialog.
                Window pw = parent.getWindow();
                if (pw == null || origin.getRootView() != pw.getDecorView()) {
                    parent = null;
                }
            }
        }
        String tag = extractStringTag(origin);
        if (tag.isEmpty() && fallbackTag != null) {
            tag = fallbackTag.trim();
        }
        ArrayDeque<WeakReference<Dialog>> stack = stackFor(a);
        pruneStack(stack);
        // Remove stale duplicate entry for the same dialog if re-shown (e.g. cached PickerShell).
        Iterator<WeakReference<Dialog>> it = stack.iterator();
        while (it.hasNext()) {
            Dialog existing = it.next().get();
            if (existing == null || existing == dialog) it.remove();
        }
        stack.push(new WeakReference<>(dialog));
        return new Token(dialog, parent, origin, tag, a.generation);
    }

    private static boolean isViewVisible(View v) {
        if (v == null || v.getVisibility() != View.VISIBLE) return false;
        try {
            return v.isShown();
        } catch (Throwable ignored) {
            return true;
        }
    }

    private static boolean isViewAttached(View v) {
        if (v == null) return false;
        try {
            return v.isAttachedToWindow();
        } catch (Throwable ignored) {
            return true;
        }
    }

    private static boolean isViewEnabled(View v) {
        if (v == null) return false;
        try {
            return v.isEnabled();
        } catch (Throwable ignored) {
            return true;
        }
    }

    private static boolean safeIsFinishing(MainActivity a) {
        if (a == null) return true;
        try {
            if (a.isFinishing()) return true;
        } catch (Throwable ignored) {
        }
        try {
            return a.isDestroyed();
        } catch (Throwable ignored) {
            return false;
        }
    }

    /**
     * Guarantees deterministic TV initial focus inside {@code dialog} once laid out, falling back
     * to the first visible focusable descendant if {@code preferred} cannot take focus.
     */
    static void ensureDialogInitialFocus(final Dialog dialog, final View preferred) {
        if (dialog == null) return;
        Window w = dialog.getWindow();
        final View decor = w == null ? null : w.getDecorView();
        Runnable apply =
                () -> {
                    if (!safeIsShowing(dialog)) return;
                    if (preferred != null
                            && isViewAttached(preferred)
                            && isViewVisible(preferred)
                            && preferred.isFocusable()) {
                        if (!preferred.hasFocus()) {
                            preferred.requestFocus();
                        }
                        return;
                    }
                    if (safeCurrentFocus(dialog) != null) return;
                    View fallback = findFirstFocusable(decor);
                    if (fallback != null) {
                        fallback.requestFocus();
                    }
                };
        if (preferred != null && preferred.isFocusable()) {
            preferred.requestFocus();
        }
        if (decor != null) {
            decor.post(apply);
        }
    }

    static View findFirstFocusable(View root) {
        if (root == null) return null;
        ArrayList<View> focusables = new ArrayList<>();
        try {
            root.addFocusables(focusables, View.FOCUS_FORWARD);
        } catch (Throwable ignored) {
        }
        for (View v : focusables) {
            if (v != null && v != root && isViewVisible(v) && v.isFocusable() && isViewEnabled(v)) {
                return v;
            }
        }
        if (root instanceof ViewGroup) {
            ViewGroup vg = (ViewGroup) root;
            for (int i = 0; i < vg.getChildCount(); i++) {
                View found = findFirstFocusable(vg.getChildAt(i));
                if (found != null) return found;
            }
        }
        return null;
    }

    private static boolean isRestorable(View v) {
        return v != null
                && isViewAttached(v)
                && isViewVisible(v)
                && v.isFocusable()
                && isViewEnabled(v);
    }

    /**
     * Unregisters {@code dialog} and restores focus cleanly to the captured origin view (or its
     * semantic tag) once the underlying parent dialog or activity window regains focus.
     */
    static void onDismiss(
            final MainActivity a,
            final Dialog dialog,
            final Token token,
            final boolean suppressRestore) {
        if (a == null) return;
        ArrayDeque<WeakReference<Dialog>> stack = STACKS.get(a);
        if (stack != null) {
            Iterator<WeakReference<Dialog>> it = stack.iterator();
            while (it.hasNext()) {
                Dialog existing = it.next().get();
                if (existing == null || existing == dialog) it.remove();
            }
        }
        if (token == null || token.dismissed) return;
        token.dismissed = true;
        if (suppressRestore || safeIsFinishing(a)) return;

        final Dialog parentDialog =
                token.parentDialogRef == null ? null : token.parentDialogRef.get();
        final Runnable restorePass =
                () -> {
                    boolean finishing = safeIsFinishing(a);
                    Dialog topShowing = peekTopShowingDialog(a, dialog);
                    boolean newerDialogOnTop = topShowing != null && topShowing != parentDialog;
                    boolean hasParent = parentDialog != null;
                    boolean parentShowing = hasParent && safeIsShowing(parentDialog);
                    boolean sameGen = a.generation == token.originGeneration;
                    View originView =
                            token.originViewRef == null ? null : token.originViewRef.get();
                    int action =
                            decideRestoreAction(
                                    suppressRestore,
                                    finishing,
                                    newerDialogOnTop,
                                    hasParent,
                                    parentShowing,
                                    sameGen,
                                    isRestorable(originView),
                                    !token.originTag.isEmpty());
                    if (action == RESTORE_ORIGIN_VIEW && originView != null) {
                        if (!originView.hasFocus()) {
                            originView.requestFocus();
                        }
                    } else if (action == RESTORE_ORIGIN_TAG) {
                        View searchRoot =
                                hasParent && parentDialog.getWindow() != null
                                        ? parentDialog.getWindow().getDecorView()
                                        : a.root;
                        if (searchRoot != null) {
                            View tagged =
                                    MainActivity.findVisibleFocusableByTag(
                                            searchRoot, token.originTag);
                            if (tagged != null && !tagged.hasFocus()) {
                                tagged.requestFocus();
                            }
                        }
                    }
                };

        // Attempt an immediate restore AND a post-frame restore after WindowManager finishes
        // transferring window focus back from the dismissed Dialog window (Android 9 TV guard).
        restorePass.run();
        if (a.ui != null) {
            a.ui.post(restorePass);
            a.ui.postDelayed(
                    () -> {
                        if (safeIsFinishing(a)) return;
                        Dialog topShowing = peekTopShowingDialog(a, dialog);
                        if (topShowing != null && topShowing != parentDialog) return;
                        View cur =
                                parentDialog != null && safeIsShowing(parentDialog)
                                        ? safeCurrentFocus(parentDialog)
                                        : safeActivityFocus(a);
                        if (cur == null) {
                            restorePass.run();
                        }
                    },
                    48L);
        }
    }
}
