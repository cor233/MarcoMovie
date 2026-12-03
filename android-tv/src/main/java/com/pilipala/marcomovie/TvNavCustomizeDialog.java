// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.InputFilter;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/**
 * TV Navigation Bar customizer dialog: compact two-column layout with live top-bar preview, D-pad
 * reordering, iOS capsule visibility switches, vector edit-name icon buttons, and LAN phone QR
 * drag-and-drop editing via {@link NavCustomizeServer}.
 */
final class TvNavCustomizeDialog {
    static final int DIALOG_MAX_WIDTH_DP = 610;

    private static final int COL_MOVE = 0;
    private static final int COL_VIS = 1;
    private static final int COL_EDIT = 2;

    private TvNavCustomizeDialog() {}

    static void show(MainActivity a, Runnable onDone) {
        if (a == null || a.isFinishing()) return;
        final List<TvNavConfig.Module>[] state = new List[] {TvNavConfig.load(a)};
        final int[] grabbed = new int[] {-1};

        LinearLayout root = a.vertical();
        root.setTag("tv-nav-customize-root");
        root.setClipChildren(false);
        root.setClipToPadding(false);

        // 1. Compact inline live preview bar of the TV top navigation strip
        LinearLayout previewBar = a.row();
        previewBar.setGravity(Gravity.CENTER_VERTICAL);
        previewBar.setPadding(a.dp(10), a.dp(6), a.dp(10), a.dp(6));
        previewBar.setBackground(
                TvV17Surface.rounded(0x3a161c26, a.dp(12), Math.max(1, a.dp(1)), 0x1cffffff));

        TextView previewLabel = a.text("实时预览", 11f, 0xff94a3b8);
        previewLabel.setTypeface(null, Typeface.BOLD);
        previewLabel.setSingleLine(true);
        LinearLayout.LayoutParams plLp = new LinearLayout.LayoutParams(-2, -2);
        plLp.rightMargin = a.dp(10);
        previewBar.addView(previewLabel, plLp);

        HorizontalScrollView previewScroll = new HorizontalScrollView(a);
        previewScroll.setFocusable(false);
        previewScroll.setHorizontalScrollBarEnabled(false);
        previewScroll.setHorizontalFadingEdgeEnabled(true);
        previewScroll.setFadingEdgeLength(a.dp(16));
        previewScroll.setClipToPadding(false);
        previewScroll.setFillViewport(true);

        LinearLayout previewStrip = a.row();
        previewStrip.setTag("tv-nav-preview-strip");
        previewStrip.setGravity(Gravity.CENTER_VERTICAL);
        previewScroll.addView(previewStrip, new HorizontalScrollView.LayoutParams(-2, -2));
        previewBar.addView(previewScroll, new LinearLayout.LayoutParams(0, -2, 1f));
        root.addView(previewBar, new LinearLayout.LayoutParams(-1, -2));

        a.gap(root, 6);

        // 2. Balanced compact two-column body: Left = module list; Right = height-matched QR card
        LinearLayout columns = a.row();
        columns.setGravity(Gravity.FILL_VERTICAL);
        columns.setClipChildren(false);
        columns.setClipToPadding(false);

        LinearLayout listCol = a.vertical();
        listCol.setClipChildren(false);
        listCol.setClipToPadding(false);

        TextView hintTv = a.text("确认抓取后 ↑↓ 排序 · 胶囊开关显隐 · 图标按钮改名", 10.5f, 0xff9fb0c8);
        hintTv.setSingleLine(true);
        hintTv.setEllipsize(TextUtils.TruncateAt.END);
        hintTv.setPadding(a.dp(2), 0, 0, a.dp(4));
        listCol.addView(hintTv);

        LinearLayout rowsHost = a.vertical();
        rowsHost.setTag("tv-nav-rows");
        rowsHost.setClipChildren(false);
        rowsHost.setClipToPadding(false);
        listCol.addView(rowsHost, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(0, -2, 1.24f);
        leftLp.rightMargin = a.dp(12);
        columns.addView(listCol, leftLp);

        // Right column: vertically centered Phone QR card matching the module list height
        LinearLayout qrCol = a.vertical();
        qrCol.setTag("tv-nav-qr-card");
        qrCol.setGravity(Gravity.CENTER);
        qrCol.setPadding(a.dp(12), a.dp(12), a.dp(12), a.dp(12));
        qrCol.setBackground(
                TvV17Surface.rounded(0x52161c26, a.dp(14), Math.max(1, a.dp(1)), 0x1effffff));

        TextView qrTitle = a.text("手机扫码编辑", 13.5f, MainActivity.WHITE);
        qrTitle.setTypeface(null, Typeface.BOLD);
        qrTitle.setGravity(Gravity.CENTER);
        qrCol.addView(qrTitle, new LinearLayout.LayoutParams(-1, -2));

        TextView qrSub = a.text("同 Wi-Fi 下扫码拖动排序\n一键切换显隐与改名", 10.5f, MainActivity.MUTED);
        qrSub.setGravity(Gravity.CENTER);
        qrSub.setLineSpacing(a.dp(2), 1f);
        qrSub.setPadding(0, a.dp(4), 0, a.dp(9));
        qrCol.addView(qrSub, new LinearLayout.LayoutParams(-1, -2));

        ImageView qrImg = new ImageView(a);
        qrImg.setScaleType(ImageView.ScaleType.FIT_CENTER);
        int qrPx = a.dp(136);
        GradientDrawable qrFrame = new GradientDrawable();
        qrFrame.setColor(0xffffffff);
        qrFrame.setCornerRadius(a.dp(10));
        qrImg.setBackground(qrFrame);
        qrImg.setPadding(a.dp(6), a.dp(6), a.dp(6), a.dp(6));
        qrCol.addView(qrImg, new LinearLayout.LayoutParams(qrPx, qrPx));

        TextView qrUrlTv = a.text("", 10f, 0xff93c5fd);
        qrUrlTv.setGravity(Gravity.CENTER);
        qrUrlTv.setSingleLine(true);
        qrUrlTv.setEllipsize(TextUtils.TruncateAt.MIDDLE);
        qrUrlTv.setPadding(0, a.dp(8), 0, a.dp(5));
        qrCol.addView(qrUrlTv, new LinearLayout.LayoutParams(-1, -2));

        TextView qrStatusTv = a.text("等待手机连接…", 10.5f, 0xff34d399);
        qrStatusTv.setGravity(Gravity.CENTER);
        qrStatusTv.setPadding(a.dp(10), a.dp(3), a.dp(10), a.dp(3));
        qrStatusTv.setBackground(TvV17Surface.rounded(0x2234d399, a.dp(99), 0, 0));
        qrCol.addView(qrStatusTv, new LinearLayout.LayoutParams(-2, -2));

        columns.addView(
                qrCol, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 0.94f));
        root.addView(columns, new LinearLayout.LayoutParams(-1, -2));

        final Runnable renderPreview =
                () -> {
                    List<TvNavConfig.Module> mods = state[0];
                    previewStrip.removeAllViews();
                    int chipIdx = 0;
                    for (int i = 0; i < mods.size(); i++) {
                        TvNavConfig.Module m = mods.get(i);
                        if (!m.visible) continue;
                        TextView chip =
                                a.text(
                                        m.label,
                                        11f,
                                        chipIdx == 0 ? 0xff0d121a : MainActivity.WHITE);
                        chip.setSingleLine(true);
                        chip.setTypeface(null, Typeface.BOLD);
                        chip.setPadding(a.dp(8), a.dp(3), a.dp(8), a.dp(3));
                        GradientDrawable cb = new GradientDrawable();
                        cb.setColor(chipIdx == 0 ? 0xfff5f7fb : 0x22ffffff);
                        cb.setCornerRadius(a.dp(99));
                        chip.setBackground(cb);
                        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-2, -2);
                        if (chipIdx > 0) clp.leftMargin = a.dp(5);
                        previewStrip.addView(chip, clp);
                        chipIdx++;
                    }
                };

        final Runnable[] renderAllRef = new Runnable[1];
        final int[] pendingFocusRow = new int[] {-1};
        final int[] pendingFocusCol = new int[] {COL_MOVE};

        renderAllRef[0] =
                () -> {
                    List<TvNavConfig.Module> mods = state[0];
                    renderPreview.run();

                    rowsHost.removeAllViews();
                    int rowHeightPx = a.dp(29);
                    int switchColW = a.dp(48);
                    int editBtnSize = a.dp(29);

                    List<View> moveFocusViews = new ArrayList<>(mods.size());
                    List<View> visFocusViews = new ArrayList<>(mods.size());
                    List<View> editFocusViews = new ArrayList<>(mods.size());

                    for (int i = 0; i < mods.size(); i++) {
                        final int idx = i;
                        final TvNavConfig.Module m = mods.get(i);
                        boolean isGrabbed = grabbed[0] == idx;

                        LinearLayout row = a.row();
                        row.setGravity(Gravity.CENTER_VERTICAL);
                        row.setClipChildren(false);
                        row.setClipToPadding(false);
                        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                        if (i > 0) rlp.topMargin = a.dp(3);

                        final Button moveBtn = new Button(a);
                        moveBtn.setAllCaps(false);
                        moveBtn.setId(View.generateViewId());
                        moveBtn.setTag("nav-custom-row:" + m.key);
                        moveBtn.setText(formatRowTitle(idx, m, isGrabbed));
                        moveBtn.setAlpha(m.visible ? 1f : 0.52f);
                        moveBtn.setTextSize(12f);
                        moveBtn.setSingleLine(true);
                        moveBtn.setEllipsize(TextUtils.TruncateAt.END);
                        moveBtn.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
                        moveBtn.setPadding(a.dp(11), 0, a.dp(10), 0);
                        moveBtn.setMinHeight(rowHeightPx);
                        moveBtn.setMinimumHeight(rowHeightPx);
                        moveBtn.setFocusable(true);
                        moveBtn.setFocusableInTouchMode(true);
                        styleRowBtn(a, moveBtn, false, isGrabbed);
                        moveBtn.setOnFocusChangeListener(
                                (v, focused) ->
                                        styleRowBtn(a, moveBtn, focused, grabbed[0] == idx));
                        moveBtn.setOnClickListener(
                                v -> {
                                    grabbed[0] = (grabbed[0] == idx) ? -1 : idx;
                                    pendingFocusRow[0] = idx;
                                    pendingFocusCol[0] = COL_MOVE;
                                    renderAllRef[0].run();
                                });
                        moveBtn.setOnKeyListener(
                                (v, keyCode, event) -> {
                                    if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                                    if (grabbed[0] == idx) {
                                        if ((keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                                                        || keyCode == KeyEvent.KEYCODE_DPAD_UP)
                                                && idx > 0) {
                                            state[0] = TvNavConfig.move(state[0], idx, idx - 1);
                                            TvNavConfig.save(a, state[0]);
                                            grabbed[0] = idx - 1;
                                            pendingFocusRow[0] = idx - 1;
                                            pendingFocusCol[0] = COL_MOVE;
                                            renderAllRef[0].run();
                                            return true;
                                        }
                                        if ((keyCode == KeyEvent.KEYCODE_DPAD_RIGHT
                                                        || keyCode == KeyEvent.KEYCODE_DPAD_DOWN)
                                                && idx < state[0].size() - 1) {
                                            state[0] = TvNavConfig.move(state[0], idx, idx + 1);
                                            TvNavConfig.save(a, state[0]);
                                            grabbed[0] = idx + 1;
                                            pendingFocusRow[0] = idx + 1;
                                            pendingFocusCol[0] = COL_MOVE;
                                            renderAllRef[0].run();
                                            return true;
                                        }
                                        if (keyCode == KeyEvent.KEYCODE_BACK) {
                                            grabbed[0] = -1;
                                            pendingFocusRow[0] = idx;
                                            pendingFocusCol[0] = COL_MOVE;
                                            renderAllRef[0].run();
                                            return true;
                                        }
                                    }
                                    return false;
                                });
                        LinearLayout.LayoutParams mbLp =
                                new LinearLayout.LayoutParams(0, rowHeightPx, 1f);
                        mbLp.rightMargin = a.dp(6);
                        row.addView(moveBtn, mbLp);
                        moveFocusViews.add(moveBtn);

                        // Column 2: iOS capsule toggle switch (or aligned "常驻" badge for locked items)
                        final boolean locked = TvNavConfig.isAlwaysVisible(m.key);
                        FrameLayout visWrap = null;
                        if (!locked) {
                            visWrap = new FrameLayout(a);
                            visWrap.setId(View.generateViewId());
                            visWrap.setTag("nav-custom-vis:" + m.key);
                            visWrap.setContentDescription(m.label + (m.visible ? " 显示" : " 隐藏"));
                            visWrap.setFocusable(true);
                            visWrap.setFocusableInTouchMode(true);
                            visWrap.setClickable(true);
                            UiCompat.setDefaultFocusHighlightEnabled(visWrap, false);

                            final MobileShell.IosSwitchView iosSwitch =
                                    new MobileShell.IosSwitchView(a, m.visible);
                            visWrap.addView(
                                    iosSwitch,
                                    new FrameLayout.LayoutParams(
                                            a.dp(40), a.dp(23), Gravity.CENTER));
                            final FrameLayout finalVisWrap = visWrap;
                            styleSwitchCapsule(a, finalVisWrap, false);
                            finalVisWrap.setOnFocusChangeListener(
                                    (v, focused) -> styleSwitchCapsule(a, finalVisWrap, focused));
                            finalVisWrap.setOnClickListener(
                                    v -> {
                                        boolean nextVisible = !iosSwitch.isChecked();
                                        iosSwitch.setChecked(nextVisible, !a.reduced);
                                        state[0] =
                                                TvNavConfig.setVisible(
                                                        state[0], m.key, nextVisible);
                                        TvNavConfig.save(a, state[0]);
                                        TvNavConfig.Module updatedMod =
                                                findModuleByKey(state[0], m.key);
                                        if (updatedMod != null) {
                                            moveBtn.setText(
                                                    formatRowTitle(
                                                            idx, updatedMod, grabbed[0] == idx));
                                            moveBtn.setAlpha(updatedMod.visible ? 1f : 0.52f);
                                            finalVisWrap.setContentDescription(
                                                    updatedMod.label
                                                            + (updatedMod.visible ? " 显示" : " 隐藏"));
                                        }
                                        renderPreview.run();
                                    });
                            LinearLayout.LayoutParams vlp =
                                    new LinearLayout.LayoutParams(switchColW, rowHeightPx);
                            vlp.rightMargin = a.dp(6);
                            row.addView(visWrap, vlp);
                            visFocusViews.add(visWrap);
                        } else {
                            FrameLayout lockSlot = new FrameLayout(a);
                            lockSlot.setFocusable(false);
                            lockSlot.setClickable(false);
                            TextView lockBadge = a.text("常驻", 10.5f, 0x99cbd5e1);
                            lockBadge.setGravity(Gravity.CENTER);
                            lockBadge.setSingleLine(true);
                            lockBadge.setPadding(a.dp(8), a.dp(2), a.dp(8), a.dp(2));
                            lockBadge.setBackground(TvV17Surface.rounded(0x1cffffff, a.dp(99), 0, 0));
                            lockSlot.addView(
                                    lockBadge,
                                    new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
                            LinearLayout.LayoutParams lockLp =
                                    new LinearLayout.LayoutParams(switchColW, rowHeightPx);
                            lockLp.rightMargin = a.dp(6);
                            row.addView(lockSlot, lockLp);
                            visFocusViews.add(null);
                        }

                        // Column 3: Crisp vector pencil edit icon button
                        final EditIconButton editBtn = new EditIconButton(a);
                        editBtn.setId(View.generateViewId());
                        editBtn.setTag("nav-custom-edit:" + m.key);
                        editBtn.setContentDescription("编辑「" + m.label + "」名称");
                        editBtn.setOnClickListener(
                                v -> {
                                    TvNavConfig.Module currentMod =
                                            findModuleByKey(state[0], m.key);
                                    showRenameDialog(
                                            a,
                                            currentMod != null ? currentMod : m,
                                            newName -> {
                                                state[0] =
                                                        TvNavConfig.rename(
                                                                state[0], m.key, newName);
                                                TvNavConfig.save(a, state[0]);
                                                pendingFocusRow[0] = idx;
                                                pendingFocusCol[0] = COL_EDIT;
                                                renderAllRef[0].run();
                                            });
                                });
                        row.addView(editBtn, new LinearLayout.LayoutParams(editBtnSize, rowHeightPx));
                        editFocusViews.add(editBtn);

                        if (visWrap != null) {
                            moveBtn.setNextFocusRightId(visWrap.getId());
                            visWrap.setNextFocusLeftId(moveBtn.getId());
                            visWrap.setNextFocusRightId(editBtn.getId());
                            editBtn.setNextFocusLeftId(visWrap.getId());
                        } else {
                            moveBtn.setNextFocusRightId(editBtn.getId());
                            editBtn.setNextFocusLeftId(moveBtn.getId());
                        }
                        rowsHost.addView(row, rlp);
                    }

                    // Wire vertical 2D D-pad continuity along each column (skipping locked badges in switch rail)
                    for (int i = 0; i < mods.size(); i++) {
                        View mv = moveFocusViews.get(i);
                        View ed = editFocusViews.get(i);
                        if (i > 0) {
                            mv.setNextFocusUpId(moveFocusViews.get(i - 1).getId());
                            ed.setNextFocusUpId(editFocusViews.get(i - 1).getId());
                        }
                        if (i + 1 < mods.size()) {
                            mv.setNextFocusDownId(moveFocusViews.get(i + 1).getId());
                            ed.setNextFocusDownId(editFocusViews.get(i + 1).getId());
                        }
                        View sw = visFocusViews.get(i);
                        if (sw != null) {
                            for (int up = i - 1; up >= 0; up--) {
                                if (visFocusViews.get(up) != null) {
                                    sw.setNextFocusUpId(visFocusViews.get(up).getId());
                                    break;
                                }
                            }
                            for (int dn = i + 1; dn < mods.size(); dn++) {
                                if (visFocusViews.get(dn) != null) {
                                    sw.setNextFocusDownId(visFocusViews.get(dn).getId());
                                    break;
                                }
                            }
                        }
                    }

                    if (pendingFocusRow[0] >= 0 && pendingFocusRow[0] < moveFocusViews.size()) {
                        int r = pendingFocusRow[0];
                        int c = pendingFocusCol[0];
                        View target = moveFocusViews.get(r);
                        if (c == COL_VIS && visFocusViews.get(r) != null) {
                            target = visFocusViews.get(r);
                        } else if (c == COL_EDIT && editFocusViews.get(r) != null) {
                            target = editFocusViews.get(r);
                        }
                        pendingFocusRow[0] = -1;
                        pendingFocusCol[0] = COL_MOVE;
                        final View focusTarget = target;
                        focusTarget.post(focusTarget::requestFocus);
                    }
                };

        // Start LAN QR Server
        final NavCustomizeServer[] serverRef = new NavCustomizeServer[1];
        try {
            String ip = PhoneConfigDialog.lanAddress();
            if (ip != null && !ip.isEmpty()) {
                serverRef[0] =
                        new NavCustomizeServer(
                                ip,
                                new NavCustomizeServer.Listener() {
                                    @Override
                                    public List<TvNavConfig.Module> currentModules() {
                                        return state[0];
                                    }

                                    @Override
                                    public void onModulesSaved(List<TvNavConfig.Module> updated) {
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()) return;
                                                    state[0] = updated;
                                                    TvNavConfig.save(a, updated);
                                                    qrStatusTv.setText("已同步手机修改 ✓");
                                                    renderAllRef[0].run();
                                                });
                                    }

                                    @Override
                                    public void onModulesReset(List<TvNavConfig.Module> defaults) {
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()) return;
                                                    state[0] = defaults;
                                                    TvNavConfig.reset(a);
                                                    qrStatusTv.setText("已同步恢复默认 ✓");
                                                    renderAllRef[0].run();
                                                });
                                    }
                                });
                String url = serverRef[0].url();
                Bitmap qr = TvQrInputHelper.renderQrBitmap(url, qrPx);
                if (qr != null) qrImg.setImageBitmap(qr);
                qrUrlTv.setText(url);
            } else {
                qrImg.setVisibility(View.GONE);
                qrUrlTv.setText("未检测到局域网连接");
                qrStatusTv.setText("请连接 Wi-Fi 或网线");
                qrStatusTv.setTextColor(MainActivity.MUTED);
            }
        } catch (Exception err) {
            qrImg.setVisibility(View.GONE);
            qrUrlTv.setText("手机服务暂不可用");
            qrStatusTv.setText("仍可用遥控器调整");
            qrStatusTv.setTextColor(MainActivity.MUTED);
        }

        renderAllRef[0].run();

        Dialog dlg =
                new AppDialog.Builder(a)
                        .setTitle("自定义导航栏顺序与名称")
                        .setWide(true)
                        .setMaxWidthDp(DIALOG_MAX_WIDTH_DP)
                        .setView(root)
                        .setNeutralButton(
                                "恢复默认",
                                (d, w) -> {
                                    TvNavConfig.reset(a);
                                    a.toast("已恢复默认导航栏");
                                })
                        .setPositiveButton("完成", null)
                        .create();
        dlg.setOnDismissListener(
                d -> {
                    if (serverRef[0] != null) {
                        serverRef[0].close();
                        serverRef[0] = null;
                    }
                    if (onDone != null) onDone.run();
                });
        dlg.show();
    }

    private static TvNavConfig.Module findModuleByKey(List<TvNavConfig.Module> mods, String key) {
        if (mods == null || key == null) return null;
        for (TvNavConfig.Module m : mods) {
            if (m != null && key.equals(m.key)) return m;
        }
        return null;
    }

    private static String formatRowTitle(int idx, TvNavConfig.Module m, boolean isGrabbed) {
        return (idx + 1)
                + "  "
                + m.label
                + (m.isCustomizedName() ? "（" + m.defaultLabel + "）" : "")
                + (isGrabbed ? "  · 排序中 ↑↓" : "");
    }

    private static void showRenameDialog(
            MainActivity a, TvNavConfig.Module module, MainActivity.Done<String> onConfirm) {
        LinearLayout box = a.vertical();
        EditText input = new EditText(a);
        input.setText(module.label);
        input.setHint("默认：" + module.defaultLabel + "（最多 " + TvNavConfig.MAX_LABEL_LEN + " 字）");
        input.setTextColor(MainActivity.WHITE);
        input.setHintTextColor(0x88cbd5e1);
        input.setSingleLine(true);
        input.setFilters(
                new InputFilter[] {new InputFilter.LengthFilter(TvNavConfig.MAX_LABEL_LEN)});
        input.setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(0x28ffffff);
        bg.setCornerRadius(a.dp(12));
        bg.setStroke(Math.max(1, a.dp(1)), 0x44ffffff);
        input.setBackground(bg);
        View wrapped = TvQrInputHelper.wrap(a, input, "修改「" + module.defaultLabel + "」显示名称");
        box.addView(wrapped, new LinearLayout.LayoutParams(-1, -2));

        new AppDialog.Builder(a)
                .setTitle("修改「" + module.defaultLabel + "」名称")
                .setMessage("留空将自动恢复为默认名称「" + module.defaultLabel + "」。")
                .setView(box)
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "保存",
                        (d, w) -> {
                            String val = input.getText() != null ? input.getText().toString() : "";
                            if (onConfirm != null) {
                                try {
                                    onConfirm.accept(val);
                                } catch (Exception ignored) {
                                }
                            }
                        })
                .show();
    }

    private static void styleRowBtn(MainActivity a, Button btn, boolean focused, boolean grabbed) {
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(a.dp(10));
        if (focused) {
            bg.setColor(grabbed ? 0xff34d399 : TvV17Theme.FOCUS);
            btn.setTextColor(TvV17Theme.FOCUS_TEXT);
        } else if (grabbed) {
            bg.setColor(0x4034d399);
            bg.setStroke(Math.max(1, a.dp(1.2f)), 0xaa34d399);
            btn.setTextColor(0xffa7f3d0);
        } else {
            bg.setColor(0x4a1b222e);
            btn.setTextColor(TvV17Theme.TEXT);
        }
        btn.setBackground(bg);
    }

    private static void styleSwitchCapsule(MainActivity a, View wrap, boolean focused) {
        if (focused) {
            GradientDrawable ring = new GradientDrawable();
            ring.setColor(0x28ffffff);
            ring.setCornerRadius(a.dp(999));
            ring.setStroke(Math.max(2, a.dp(1.6f)), 0xfff5f5f7);
            wrap.setBackground(ring);
            wrap.setScaleX(1.06f);
            wrap.setScaleY(1.06f);
        } else {
            wrap.setBackground(null);
            wrap.setScaleX(1f);
            wrap.setScaleY(1f);
        }
    }

    /** Compact rounded vector pencil icon button for editing a navigation module's label. */
    static final class EditIconButton extends View {
        private final MainActivity a;
        private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint iconPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF bounds = new RectF();
        private final Path pencilPath = new Path();
        private boolean focused;

        EditIconButton(MainActivity activity) {
            super(activity);
            this.a = activity;
            setFocusable(true);
            setFocusableInTouchMode(true);
            setClickable(true);
            UiCompat.setDefaultFocusHighlightEnabled(this, false);
            strokePaint.setStyle(Paint.Style.STROKE);
            iconPaint.setStyle(Paint.Style.STROKE);
            iconPaint.setStrokeCap(Paint.Cap.ROUND);
            iconPaint.setStrokeJoin(Paint.Join.ROUND);
            setOnFocusChangeListener(
                    (v, hasFocus) -> {
                        focused = hasFocus;
                        setScaleX(hasFocus ? 1.07f : 1f);
                        setScaleY(hasFocus ? 1.07f : 1f);
                        invalidate();
                    });
        }

        @Override
        protected void onDraw(Canvas c) {
            float w = getWidth(), h = getHeight();
            if (w <= 0 || h <= 0) return;
            float r = a.dp(10);
            bounds.set(0, 0, w, h);

            bgPaint.setStyle(Paint.Style.FILL);
            bgPaint.setColor(focused ? TvV17Theme.FOCUS : 0x4a1b222e);
            c.drawRoundRect(bounds, r, r, bgPaint);

            if (!focused) {
                strokePaint.setStrokeWidth(Math.max(1f, a.dp(0.9f)));
                strokePaint.setColor(0x20ffffff);
                float inset = strokePaint.getStrokeWidth() * 0.5f;
                bounds.set(inset, inset, w - inset, h - inset);
                c.drawRoundRect(bounds, r, r, strokePaint);
            }

            float side = Math.min(w, h);
            float cx = w * 0.5f;
            float cy = h * 0.5f;
            float u = side * 0.25f;

            iconPaint.setStrokeWidth(Math.max(1.8f, side * 0.062f));
            iconPaint.setColor(focused ? TvV17Theme.FOCUS_TEXT : 0xdce2ebf7);

            // Clean tilted pencil silhouette + writing baseline
            pencilPath.reset();
            pencilPath.moveTo(cx - u * 0.85f, cy + u * 0.82f);
            pencilPath.lineTo(cx - u * 0.62f, cy + u * 0.16f);
            pencilPath.lineTo(cx + u * 0.44f, cy - u * 0.90f);
            pencilPath.lineTo(cx + u * 0.90f, cy - u * 0.44f);
            pencilPath.lineTo(cx - u * 0.16f, cy + u * 0.62f);
            pencilPath.close();
            c.drawPath(pencilPath, iconPaint);

            // Pencil collar detail line
            c.drawLine(
                    cx + u * 0.18f,
                    cy - u * 0.64f,
                    cx + u * 0.64f,
                    cy - u * 0.18f,
                    iconPaint);

            // Subtle edit baseline under the nib
            c.drawLine(
                    cx + u * 0.12f,
                    cy + u * 0.86f,
                    cx + u * 0.92f,
                    cy + u * 0.86f,
                    iconPaint);
        }
    }
}
