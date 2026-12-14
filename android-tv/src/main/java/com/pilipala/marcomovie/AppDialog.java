package com.pilipala.marcomovie;

import android.app.Dialog;
import android.content.DialogInterface;
import android.graphics.Canvas;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;
import java.util.*;

/** Shared app-owned dialog chrome for lists, confirmations, text and forms. */
final class AppDialog extends TvRemoteDialog {
    // Application-scoped View tag IDs (package byte 0x7f >= 0x02). Android's View.setTag(int,
    // Object) rejects framework android.R.id.* (0x01xxxxxx) with IllegalArgumentException on real
    // Android devices.
    static final int TAG_BUTTON_OPT_OUT = 0x7f0e9001;
    static final int TAG_COMPOUND_STYLED = 0x7f0e9002;
    static final int TAG_EDIT_STYLED = 0x7f0e9003;
    final MainActivity a;
    final Map<Integer, Button> actions = new HashMap<>();
    final View anchor;
    final Builder spec;
    TvDialogFocusCoordinator.Token focusToken;

    AppDialog(Builder b) {
        super(b.a);
        a = b.a;
        spec = b;
        anchor = a.getCurrentFocus();
        requestWindowFeature(Window.FEATURE_NO_TITLE);
    }

    Button getButton(int which) {
        return actions.get(which);
    }

    private boolean useLiquidGlassButtons() {
        return a.isTvDevice()
                && (a.prefs == null || !a.prefs.getBoolean(Prefs.REDUCED_TRANSPARENCY, false));
    }

    private GradientDrawable liquidButtonBg(boolean focused) {
        GradientDrawable d =
                new GradientDrawable(
                        GradientDrawable.Orientation.TOP_BOTTOM,
                        focused
                                ? new int[] {0xf8ffffff, 0xe8ebf2fc}
                                : new int[] {0x38ffffff, 0x1effffff});
        d.setCornerRadius(a.dp(18));
        d.setStroke(Math.max(1, a.dp(focused ? 1.2f : 1f)), focused ? 0xffffffff : 0x48ffffff);
        return d;
    }

    private void applyLiquidButtonState(Button button, boolean focused) {
        button.setBackground(liquidButtonBg(focused));
        button.setTextColor(focused ? MainActivity.DARK : MainActivity.WHITE);
        float targetScale = focused ? (a.reduced ? 1.0f : 1.025f) : 1.0f;
        button.animate().cancel();
        if (a.reduced || !button.isAttachedToWindow()) {
            button.setScaleX(targetScale);
            button.setScaleY(targetScale);
        } else {
            button.animate().scaleX(targetScale).scaleY(targetScale).setDuration(120).start();
        }
    }

    void style(Button button) {
        if (useLiquidGlassButtons()) {
            UiCompat.setDefaultFocusHighlightEnabled(button, false);
            applyLiquidButtonState(button, button.isFocused());
            button.setOnFocusChangeListener(
                    (v, focused) -> applyLiquidButtonState(button, focused));
            return;
        }
        button.setBackground(a.bg(0xff33333b, 18));
        button.setOnFocusChangeListener(
                (v, focused) -> {
                    FocusMotion.style(
                            a,
                            button,
                            focused,
                            0xff33333b,
                            MainActivity.WHITE,
                            18,
                            MainActivity.WHITE,
                            MainActivity.DARK,
                            false,
                            1.015f);
                });
    }

    private void styleCompoundButton(CompoundButton cb) {
        if (!a.isTvDevice()) return;
        UiCompat.setDefaultFocusHighlightEnabled(cb, false);
        cb.setFocusable(true);
        cb.setFocusableInTouchMode(false);
        if (Boolean.TRUE.equals(cb.getTag(TAG_COMPOUND_STYLED))) {
            return;
        }
        cb.setTag(TAG_COMPOUND_STYLED, Boolean.TRUE);
        final View.OnFocusChangeListener prev = cb.getOnFocusChangeListener();
        applyCompoundFocusBg(cb, cb.isFocused());
        cb.setOnFocusChangeListener(
                (v, focused) -> {
                    applyCompoundFocusBg(cb, focused);
                    if (prev != null) prev.onFocusChange(v, focused);
                });
    }

    private void applyCompoundFocusBg(CompoundButton cb, boolean focused) {
        cb.setBackground(
                TvV17Surface.rounded(
                        focused ? 0x2cffffff : 0x12ffffff,
                        a.dp(10),
                        focused ? 0xffffffff : 0x24ffffff,
                        Math.max(1, a.dp(focused ? 1.5f : 1f))));
    }

    private void styleEditTextForTv(EditText edit) {
        if (!a.isTvDevice()) return;
        if (Boolean.TRUE.equals(edit.getTag(TAG_EDIT_STYLED))) return;
        boolean alreadyWrapped =
                edit.getParent() instanceof View
                        && TvQrInputHelper.TAG_WRAPPED_INPUT.equals(
                                ((View) edit.getParent()).getTag());
        edit.setTag(TAG_EDIT_STYLED, Boolean.TRUE);
        if (!alreadyWrapped) {
            TvQrInputHelper.adaptEditTextForTv(a, edit);
        }
    }

    void styleContentSubtree(View view) {
        if (view == null) return;
        if (view instanceof CompoundButton) {
            styleCompoundButton((CompoundButton) view);
            return;
        }
        if (view instanceof EditText) {
            styleEditTextForTv((EditText) view);
            return;
        }
        if (view instanceof Button) {
            if (!Boolean.TRUE.equals(view.getTag(TAG_BUTTON_OPT_OUT))) {
                style((Button) view);
            }
            return;
        }
        if (view instanceof ViewGroup) {
            ViewGroup vg = (ViewGroup) view;
            if (a.isTvDevice()
                    && !(vg instanceof ScrollView)
                    && !(vg instanceof HorizontalScrollView)
                    && !(vg instanceof AdapterView)) {
                vg.setClipChildren(false);
                vg.setClipToPadding(false);
            }
            for (int i = 0; i < vg.getChildCount(); i++) {
                styleContentSubtree(vg.getChildAt(i));
            }
        }
    }

    static int resolveInitialFocusActionCode(
            int requestedButton,
            boolean hasSelectedChoice,
            boolean hasFocusableContent,
            boolean hasPositive,
            boolean hasNegative,
            boolean hasNeutral) {
        if (requestedButton == DialogInterface.BUTTON_POSITIVE && hasPositive)
            return DialogInterface.BUTTON_POSITIVE;
        if (requestedButton == DialogInterface.BUTTON_NEGATIVE && hasNegative)
            return DialogInterface.BUTTON_NEGATIVE;
        if (requestedButton == DialogInterface.BUTTON_NEUTRAL && hasNeutral)
            return DialogInterface.BUTTON_NEUTRAL;
        if (hasSelectedChoice || hasFocusableContent) return 0;
        if (hasPositive) return DialogInterface.BUTTON_POSITIVE;
        if (hasNegative) return DialogInterface.BUTTON_NEGATIVE;
        if (hasNeutral) return DialogInterface.BUTTON_NEUTRAL;
        return 0;
    }

    /**
     * Computes the maximum body height that fits strictly inside the visible window budget without
     * ever exceeding {@code winH - outerMarginY - chromeH}.
     */
    static int computeMaxContentHeight(int winH, int chromeH, int outerMarginY, int minH) {
        int budget = Math.max(0, winH - Math.max(0, outerMarginY));
        return Math.max(0, budget - Math.max(0, chromeH));
    }

    static final class DialogWindowBounds {
        final int width;
        final int maxHeight;
        final int innerWidth;
        final int padH;
        final int outerMarginY;

        DialogWindowBounds(int width, int maxHeight, int innerWidth, int padH, int outerMarginY) {
            this.width = width;
            this.maxHeight = maxHeight;
            this.innerWidth = innerWidth;
            this.padH = padH;
            this.outerMarginY = outerMarginY;
        }
    }

    /**
     * Strictly caps dialog dimensions to the real visible viewport so constrained windows (e.g.
     * 320x200px @ 2x) never request a larger window than available space.
     */
    static DialogWindowBounds computeDialogWindowBounds(
            int visibleW,
            int visibleH,
            int preferredMaxW,
            int defaultMarginH,
            int defaultOuterMarginY,
            int defaultPadH) {
        int safeVisW = Math.max(1, visibleW);
        int safeVisH = Math.max(1, visibleH);
        int marginH = Math.min(Math.max(0, defaultMarginH), Math.max(0, safeVisW / 12));
        int availW = Math.max(1, safeVisW - marginH);
        int width = Math.max(1, Math.min(Math.max(1, preferredMaxW), availW));
        int padH = Math.min(Math.max(0, defaultPadH), Math.max(0, width / 10));
        int innerW = Math.max(1, width - padH * 2);
        int outerMarginY = Math.min(Math.max(0, defaultOuterMarginY), Math.max(0, safeVisH / 10));
        int maxH = Math.max(1, safeVisH - outerMarginY);
        return new DialogWindowBounds(width, maxH, innerW, padH, outerMarginY);
    }

    /** Computes how many action buttons fit cleanly on one footer row without truncating labels. */
    static int computeFooterColumns(
            int innerWidthPx, int maxButtonNeededPx, int gapPx, int buttonCount) {
        int count = Math.max(1, buttonCount);
        int need = Math.max(1, maxButtonNeededPx);
        int gap = Math.max(0, gapPx);
        if (count <= 1) return 1;
        if (count * need + (count - 1) * gap <= innerWidthPx) return count;
        if (count >= 2 && (2 * need + gap) <= innerWidthPx) return 2;
        return 1;
    }

    @Override
    public void show() {
        LinearLayout panel = a.vertical();
        panel.setTag("app-dialog");
        panel.setMinimumWidth(0);
        int padH = a.dp(a.isTvDevice() ? 22 : 20);
        int padTop = a.dp(a.isTvDevice() ? 20 : 20);
        int padBottom = a.dp(16);
        panel.setPadding(padH, padTop, padH, padBottom);
        if (a.isTvDevice()) {
            int glassTier = TvGlassTier.currentTier(a);
            panel.setBackground(TvGlassTier.createLiquidPanel(a, a.dp(24), glassTier));
            if (glassTier == TvGlassTier.TIER_CINEMA
                    && !a.isLowRamTv()
                    && (a.current == null || !a.current.player)
                    && a.root != null) {
                com.pilipala.glass.GlassworkSurface.attach(
                        panel,
                        a.root,
                        a.dp(24),
                        () -> TvGlassTier.currentTier(a) == TvGlassTier.TIER_MINIMAL);
            }
        } else {
            a.glass(panel, 28);
        }
        TextView titleView = null;
        if (spec.title != null) {
            titleView = a.text(spec.title, a.isTvDevice() ? 22 : 20, MainActivity.WHITE);
            titleView.setTypeface(null, Typeface.BOLD);
            titleView.setPadding(a.dp(6), 0, a.dp(6), 0);
            panel.addView(titleView);
            a.gap(panel, 12);
        }
        LinearLayout content = a.vertical();
        content.setClipChildren(false);
        content.setClipToPadding(false);
        content.setPadding(a.dp(6), a.dp(4), a.dp(6), a.dp(4));
        TextView messageView = null;
        if (spec.message != null) {
            messageView = a.text(spec.message, 15, 0xffd0d0d5);
            messageView.setLineSpacing(a.dp(4), 1);
            messageView.setFocusable(false);
            content.addView(messageView);
            a.gap(content, 10);
        }
        if (spec.view != null) {
            ViewGroup.LayoutParams vlp = spec.view.getLayoutParams();
            if (vlp != null && vlp.width > 0) {
                vlp.width = ViewGroup.LayoutParams.MATCH_PARENT;
                spec.view.setLayoutParams(vlp);
            }
            content.addView(spec.view);
        }
        View selected = null;
        if (spec.labels != null)
            for (int i = 0; i < spec.labels.length; i++) {
                final int index = i;
                boolean checked = i == spec.selected;
                Button item =
                        a.button(
                                (checked ? "✓  " : "") + spec.labels[i],
                                "dialog-option:" + i,
                                () -> {
                                    dismiss();
                                    if (spec.pick != null) spec.pick.onClick(this, index);
                                });
                item.setTextSize(15);
                item.setSingleLine(!spec.wrapChoices);
                item.setEllipsize(spec.wrapChoices ? null : android.text.TextUtils.TruncateAt.END);
                if (spec.wrapChoices) item.setMaxLines(Integer.MAX_VALUE);
                LinearLayout.LayoutParams lp =
                        new LinearLayout.LayoutParams(-1, spec.wrapChoices ? -2 : a.dp(46));
                lp.bottomMargin = a.dp(6);
                content.addView(item, lp);
                if (checked || selected == null) selected = item;
            }
        android.graphics.Rect visibleRect = new android.graphics.Rect();
        if (a.getWindow() != null && a.getWindow().getDecorView() != null) {
            a.getWindow().getDecorView().getWindowVisibleDisplayFrame(visibleRect);
        }
        int visibleW =
                visibleRect.width() > 0
                        ? Math.min(a.windowWidth(), visibleRect.width())
                        : a.windowWidth();
        int visibleH =
                visibleRect.height() > 0
                        ? Math.min(a.windowHeight(), visibleRect.height())
                        : a.windowHeight();
        int marginH = a.isTvDevice() ? a.dp(Math.min(72, Math.max(24, visibleW / 14))) : a.dp(32);
        int defaultOuterMarginY = a.dp(a.isTvDevice() ? 48 : 80);
        int maxWidthPx =
                spec.maxWidthDp > 0
                        ? a.dp(spec.maxWidthDp)
                        : a.dp(spec.wide ? 840 : (spec.view == null ? 520 : 660));
        DialogWindowBounds bounds =
                computeDialogWindowBounds(
                        visibleW, visibleH, maxWidthPx, marginH, defaultOuterMarginY, padH);
        int width = bounds.width;
        int innerWidth = bounds.innerWidth;
        if (bounds.padH != padH) {
            padH = bounds.padH;
            panel.setPadding(padH, padTop, padH, padBottom);
        }

        List<Button> orderedActions = new ArrayList<>();
        int maxActionNeedPx = 0;
        for (int code : new int[] {-3, -2, -1})
            if (spec.buttons.containsKey(code)) {
                String lblText = spec.buttons.get(code);
                Button button =
                        a.button(
                                lblText,
                                "dialog-action:" + code,
                                () -> {
                                    dismiss();
                                    DialogInterface.OnClickListener action =
                                            spec.callbacks.get(code);
                                    if (action != null) action.onClick(this, code);
                                });
                if (button.getId() == View.NO_ID) button.setId(View.generateViewId());
                button.setMinWidth(0);
                button.setMinimumWidth(0);
                button.setTextSize(spec.buttons.size() >= 3 ? 13.5f : 14f);
                button.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
                int measuredNeed =
                        Math.round(button.getPaint().measureText(lblText == null ? "" : lblText))
                                + a.dp(28);
                if (measuredNeed > maxActionNeedPx) maxActionNeedPx = measuredNeed;
                actions.put(code, button);
                orderedActions.add(button);
            }
        final int footerInnerWidth = Math.max(1, innerWidth - a.dp(12));
        final int footerCols =
                orderedActions.isEmpty()
                        ? 1
                        : computeFooterColumns(
                                footerInnerWidth, maxActionNeedPx, a.dp(8), orderedActions.size());
        LinearLayout footer = a.vertical();
        footer.setPadding(a.dp(6), 0, a.dp(6), 0);
        footer.setClipChildren(false);
        footer.setClipToPadding(false);
        boolean wrapFooterLabels = footerCols == 1 && maxActionNeedPx > footerInnerWidth;
        if (!orderedActions.isEmpty()) {
            LinearLayout fRow = null;
            final boolean compactRightAligned =
                    footerCols >= orderedActions.size()
                            && orderedActions.size() <= 2
                            && a.isTvDevice()
                            && maxActionNeedPx * orderedActions.size() + a.dp(16)
                                    <= footerInnerWidth;
            for (int i = 0; i < orderedActions.size(); i++) {
                Button button = orderedActions.get(i);
                button.setSingleLine(!wrapFooterLabels);
                button.setMaxLines(wrapFooterLabels ? 2 : 1);
                button.setEllipsize(
                        wrapFooterLabels ? android.text.TextUtils.TruncateAt.END : null);
                int col = i % footerCols;
                boolean lastInRow = (col == footerCols - 1) || (i == orderedActions.size() - 1);
                if (col == 0) {
                    fRow = a.row();
                    fRow.setGravity(
                            footerCols >= orderedActions.size() && orderedActions.size() <= 2
                                    ? (Gravity.RIGHT | Gravity.CENTER_VERTICAL)
                                    : Gravity.CENTER_VERTICAL);
                    fRow.setClipChildren(false);
                    fRow.setClipToPadding(false);
                    footer.addView(fRow, new LinearLayout.LayoutParams(-1, -2));
                }
                if (compactRightAligned) {
                    int minBtnW = orderedActions.size() == 1 ? a.dp(120) : a.dp(92);
                    LinearLayout.LayoutParams lp =
                            new LinearLayout.LayoutParams(
                                    Math.max(minBtnW, maxActionNeedPx),
                                    wrapFooterLabels ? -2 : a.dp(42));
                    lp.setMargins(col == 0 ? 0 : a.dp(8), a.dp(4), 0, a.dp(4));
                    fRow.addView(button, lp);
                } else {
                    LinearLayout.LayoutParams lp =
                            new LinearLayout.LayoutParams(0, wrapFooterLabels ? -2 : a.dp(42), 1f);
                    lp.setMargins(
                            col == 0 ? 0 : a.dp(4), a.dp(4), lastInRow ? 0 : a.dp(4), a.dp(4));
                    fRow.addView(button, lp);
                }
            }
        }

        int chromeHeight = padTop + padBottom;
        if (titleView != null) {
            titleView.measure(
                    View.MeasureSpec.makeMeasureSpec(innerWidth, View.MeasureSpec.AT_MOST),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
            chromeHeight += titleView.getMeasuredHeight() + a.dp(12);
        }
        if (footer.getChildCount() > 0) {
            footer.measure(
                    View.MeasureSpec.makeMeasureSpec(innerWidth, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
            chromeHeight += footer.getMeasuredHeight() + a.dp(14);
        }
        int outerMarginY = bounds.outerMarginY;
        int dialogMaxH = bounds.maxHeight;
        final int maxHeight =
                computeMaxContentHeight(
                        visibleH, chromeHeight, outerMarginY, Math.min(a.dp(96), dialogMaxH / 2));
        boolean needOuterScroll =
                !spec.disableContentScroll
                        && maxHeight < Math.min(a.dp(80), Math.max(1, dialogMaxH / 2));
        final int bodyCapH =
                needOuterScroll
                        ? Math.max(1, Math.min(dialogMaxH, Math.max(a.dp(48), dialogMaxH / 2)))
                        : maxHeight;

        styleContentSubtree(content);

        content.measure(
                View.MeasureSpec.makeMeasureSpec(innerWidth, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        boolean contentScrollable = content.getMeasuredHeight() > bodyCapH;
        if (messageView != null && (contentScrollable || orderedActions.isEmpty())) {
            messageView.setFocusable(true);
            messageView.setFocusableInTouchMode(a.isTvDevice());
        }
        if (spec.disableContentScroll) {
            panel.setClipChildren(false);
            panel.setClipToPadding(false);
            panel.addView(
                    content,
                    new LinearLayout.LayoutParams(
                            -1,
                            Math.min(bodyCapH, Math.max(a.dp(24), content.getMeasuredHeight()))));
        } else {
            TvScrollView scroller = new TvScrollView(a);
            if (contentScrollable
                    && spec.labels == null
                    && (spec.view == null || spec.readingContent)) {
                scroller.readingMode = true;
                if (spec.readingContent && !orderedActions.isEmpty()) {
                    scroller.readingFooter = orderedActions.get(0);
                }
            }
            scroller.setVerticalScrollBarEnabled(false);
            scroller.addView(content, new ScrollView.LayoutParams(-1, -2));
            final FrameLayout clip =
                    new FrameLayout(a) {
                        protected void dispatchDraw(Canvas c) {
                            int save = c.save();
                            c.clipRect(0, 0, getWidth(), getHeight());
                            super.dispatchDraw(c);
                            c.restoreToCount(save);
                        }
                    };
            clip.setTag("scroll-viewport-clip");
            clip.setClipChildren(true);
            clip.setClipToPadding(true);
            clip.addView(scroller, new FrameLayout.LayoutParams(-1, -1));
            panel.addView(
                    clip,
                    new LinearLayout.LayoutParams(
                            -1,
                            Math.min(bodyCapH, Math.max(a.dp(24), content.getMeasuredHeight()))));
            content.addOnLayoutChangeListener(
                    (v, l, t, r, b, ol, ot, orr, ob) -> {
                        int desired = Math.min(bodyCapH, Math.max(a.dp(24), b - t));
                        ViewGroup.LayoutParams clp = clip.getLayoutParams();
                        if (clp != null && clp.height != desired) {
                            clp.height = desired;
                            clip.setLayoutParams(clp);
                        }
                    });
        }
        if (footer.getChildCount() > 0) {
            a.gap(panel, 12);
            panel.addView(footer, new LinearLayout.LayoutParams(-1, -2));
        }
        for (Button button : actions.values()) style(button);
        if (needOuterScroll) {
            ScrollView outer = new TvScrollView(a);
            outer.setVerticalScrollBarEnabled(false);
            outer.addView(panel, new ScrollView.LayoutParams(width, -2));
            setContentView(outer, new ViewGroup.LayoutParams(width, dialogMaxH));
        } else {
            setContentView(panel);
        }
        setOnCancelListener(spec.cancel);
        if (a.isTvDevice() && !NetdiskQrBubble.isBubblePopupShowing()) {
            AccountPanel.setTvOverlaySuspended(a, true);
        }
        focusToken = TvDialogFocusCoordinator.captureAndRegister(a, this, null, null);
        super.show();
        a.appDialog = this;
        Window w = getWindow();
        w.setBackgroundDrawableResource(android.R.color.transparent);
        w.getDecorView().setMinimumWidth(0);
        w.setLayout(width, needOuterScroll ? dialogMaxH : -2);
        w.setGravity(Gravity.CENTER);
        TvGlassTier.frostWindow(a, w);
        w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
        WindowManager.LayoutParams attrs = w.getAttributes();
        attrs.dimAmount = a.isTvDevice() ? .5f : .62f;
        w.setAttributes(attrs);
        if (a.isTvDevice()) {
            w.getDecorView().setSystemUiVisibility(5894);
            w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN);
            ArrayList<View> focusableContent = new ArrayList<>();
            content.addFocusables(focusableContent, View.FOCUS_FORWARD);
            boolean hasFocusableContent = !focusableContent.isEmpty();
            if (!orderedActions.isEmpty()) {
                for (int i = 0; i < orderedActions.size(); i++) {
                    Button cur = orderedActions.get(i);
                    int col = i % footerCols;
                    Button left = col > 0 ? orderedActions.get(i - 1) : cur;
                    Button right =
                            (col + 1 < footerCols && i + 1 < orderedActions.size())
                                    ? orderedActions.get(i + 1)
                                    : cur;
                    cur.setNextFocusLeftId(left.getId());
                    cur.setNextFocusRightId(right.getId());
                    if (i + footerCols < orderedActions.size()) {
                        cur.setNextFocusDownId(orderedActions.get(i + footerCols).getId());
                    } else {
                        cur.setNextFocusDownId(cur.getId());
                    }
                    if (i >= footerCols) {
                        cur.setNextFocusUpId(orderedActions.get(i - footerCols).getId());
                    } else if (!hasFocusableContent) {
                        cur.setNextFocusUpId(cur.getId());
                    }
                }
            }
            int actionCode =
                    resolveInitialFocusActionCode(
                            spec.defaultFocusButton,
                            selected != null,
                            hasFocusableContent,
                            actions.containsKey(DialogInterface.BUTTON_POSITIVE),
                            actions.containsKey(DialogInterface.BUTTON_NEGATIVE),
                            actions.containsKey(DialogInterface.BUTTON_NEUTRAL));
            View first = actionCode != 0 ? actions.get(actionCode) : null;
            if (first == null) first = selected;
            if (first == null && hasFocusableContent) first = focusableContent.get(0);
            if (first == null) first = actions.get(DialogInterface.BUTTON_POSITIVE);
            if (first == null && !orderedActions.isEmpty()) first = orderedActions.get(0);
            if (first != null) {
                first.requestFocus();
                if (first instanceof Button && useLiquidGlassButtons()) {
                    applyLiquidButtonState((Button) first, true);
                }
                final View initialTarget = first;
                TvDialogFocusCoordinator.ensureDialogInitialFocus(this, initialTarget);
                initialTarget.post(
                        () -> {
                            if (isShowing() && getCurrentFocus() == null) {
                                initialTarget.requestFocus();
                                if (initialTarget instanceof Button && useLiquidGlassButtons()) {
                                    applyLiquidButtonState((Button) initialTarget, true);
                                }
                            }
                        });
            } else {
                TvDialogFocusCoordinator.ensureDialogInitialFocus(this, null);
            }
        } else {
            w.setSoftInputMode(
                    WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                            | WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN);
        }
        if (!a.reduced) {
            panel.setAlpha(0.02f);
            panel.setScaleX(a.isTvDevice() ? .975f : .96f);
            panel.setScaleY(a.isTvDevice() ? .975f : .96f);
            panel.animate()
                    .alpha(1f)
                    .scaleX(1f)
                    .scaleY(1f)
                    .setDuration(a.isTvDevice() ? 145L : 160L)
                    .setInterpolator(
                            a.isTvDevice()
                                    ? FocusMotion.tvSpringCurve()
                                    : new android.view.animation.DecelerateInterpolator())
                    .withEndAction(() -> com.pilipala.glass.GlassworkSurface.forceRecapture(panel))
                    .start();
        } else {
            panel.post(() -> com.pilipala.glass.GlassworkSurface.forceRecapture(panel));
        }
    }

    @Override
    public void dismiss() {
        super.dismiss();
        if (a.appDialog == this) a.appDialog = null;
        if (a.isTvDevice()) {
            AccountPanel.setTvOverlaySuspended(a, false);
        }
        TvDialogFocusCoordinator.onDismiss(a, this, focusToken, false);
    }

    static final class Builder {
        final MainActivity a;
        boolean wrapChoices;
        boolean wide;
        int maxWidthDp;
        boolean disableContentScroll;
        boolean readingContent;
        String title, message;
        String[] labels;
        int selected = -1;
        int defaultFocusButton;
        View view;
        DialogInterface.OnClickListener pick;
        DialogInterface.OnCancelListener cancel;
        final Map<Integer, String> buttons = new HashMap<>();
        final Map<Integer, DialogInterface.OnClickListener> callbacks = new HashMap<>();

        Builder(MainActivity activity) {
            a = activity;
        }

        Builder setTitle(String value) {
            title = value;
            return this;
        }

        Builder setMessage(String value) {
            message = value;
            return this;
        }

        Builder setView(View value) {
            view = value;
            readingContent = false;
            return this;
        }

        Builder setReadingView(TextView value) {
            view = value;
            readingContent = true;
            return this;
        }

        Builder wrapChoices() {
            wrapChoices = true;
            return this;
        }

        Builder setWide(boolean value) {
            wide = value;
            return this;
        }

        Builder setMaxWidthDp(int dp) {
            maxWidthDp = Math.max(0, dp);
            return this;
        }

        Builder setDisableContentScroll(boolean value) {
            disableContentScroll = value;
            return this;
        }

        Builder setItems(String[] values, DialogInterface.OnClickListener action) {
            labels = values;
            pick = action;
            return this;
        }

        Builder setSingleChoiceItems(
                String[] values, int checked, DialogInterface.OnClickListener action) {
            selected = checked;
            return setItems(values, action);
        }

        Builder button(int code, String value, DialogInterface.OnClickListener action) {
            buttons.put(code, value);
            callbacks.put(code, action);
            return this;
        }

        Builder setPositiveButton(String value, DialogInterface.OnClickListener action) {
            return button(-1, value, action);
        }

        Builder setNegativeButton(String value, DialogInterface.OnClickListener action) {
            return button(-2, value, action);
        }

        Builder setNeutralButton(String value, DialogInterface.OnClickListener action) {
            return button(-3, value, action);
        }

        Builder setDefaultFocusButton(int which) {
            defaultFocusButton = which;
            return this;
        }

        Builder setOnCancelListener(DialogInterface.OnCancelListener action) {
            cancel = action;
            return this;
        }

        AppDialog create() {
            return new AppDialog(this);
        }

        AppDialog show() {
            AppDialog dialog = create();
            dialog.show();
            return dialog;
        }
    }
}
