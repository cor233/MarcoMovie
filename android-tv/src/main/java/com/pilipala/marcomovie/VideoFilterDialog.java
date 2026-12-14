package com.pilipala.marcomovie;

import android.graphics.Color;
import android.graphics.Typeface;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Shared touch/remote filter chooser using the source's own values. */
final class VideoFilterDialog {
    static void show(
            final MainActivity a,
            final List<VideoFilters.Definition> definitions,
            final Map<String, String> selections,
            final Runnable changed) {
        if (a == null || definitions == null || definitions.isEmpty()) return;
        final Map<String, String> activeSelections =
                selections != null ? selections : new LinkedHashMap<>();
        String[] labels = new String[definitions.size() + 1];
        for (int i = 0; i < definitions.size(); i++) {
            VideoFilters.Definition def = definitions.get(i);
            labels[i] = def.label + "：" + def.labelFor(activeSelections.get(def.dimension));
        }
        labels[definitions.size()] = "清除全部筛选";
        if (!a.isTvDevice()) {
            MobileShell.showDrawerPicker(
                    a,
                    "影视筛选",
                    "选择筛选维度，或一键重置当前筛选条件",
                    labels,
                    -1,
                    index -> {
                        if (index < 0 || index > definitions.size()) return;
                        if (index == definitions.size()) {
                            activeSelections.clear();
                            if (changed != null) changed.run();
                            return;
                        }
                        VideoFilters.Definition def = definitions.get(index);
                        String[] options = new String[def.choices.size()];
                        int checked = 0;
                        for (int n = 0; n < options.length; n++) {
                            options[n] = def.choices.get(n).label;
                            if (def.choices
                                    .get(n)
                                    .value
                                    .equals(activeSelections.get(def.dimension))) checked = n;
                        }
                        MobileShell.showDrawerPicker(
                                a,
                                def.label,
                                def.remote ? "" : "按已加载影片资料筛选",
                                options,
                                checked,
                                n -> {
                                    if (n < 0 || n >= def.choices.size()) return;
                                    String value = def.choices.get(n).value;
                                    if (value.isEmpty()) activeSelections.remove(def.dimension);
                                    else activeSelections.put(def.dimension, value);
                                    if (changed != null) changed.run();
                                });
                    });
            return;
        }

        // TV single-window multi-dimension linked filter panel
        LinearLayout panel = a.vertical();
        panel.setClipChildren(false);
        panel.setClipToPadding(false);
        panel.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

        LinearLayout headerRow = a.row();
        headerRow.setClipChildren(false);
        headerRow.setClipToPadding(false);
        headerRow.setGravity(Gravity.CENTER_VERTICAL);
        final TextView summaryTv = a.text("", 12.5f, 0xffd0d6e2);
        summaryTv.setSingleLine(true);
        summaryTv.setEllipsize(TextUtils.TruncateAt.END);
        headerRow.addView(summaryTv, new LinearLayout.LayoutParams(0, -2, 1f));

        final TextView clearAllBtn = new TextView(a);
        clearAllBtn.setId(View.generateViewId());
        clearAllBtn.setTag("video-filter-clear-all");
        clearAllBtn.setText("清除全部");
        clearAllBtn.setTextSize(12.5f);
        clearAllBtn.setTypeface(null, Typeface.BOLD);
        clearAllBtn.setGravity(Gravity.CENTER);
        clearAllBtn.setPadding(a.dp(14), a.dp(7), a.dp(14), a.dp(7));
        clearAllBtn.setFocusable(true);
        clearAllBtn.setFocusableInTouchMode(false);
        clearAllBtn.setClickable(true);
        UiCompat.setDefaultFocusHighlightEnabled(clearAllBtn, false);
        LinearLayout.LayoutParams clrLp = new LinearLayout.LayoutParams(-2, -2);
        clrLp.leftMargin = a.dp(10);
        headerRow.addView(clearAllBtn, clrLp);
        panel.addView(headerRow, new LinearLayout.LayoutParams(-1, -2));
        a.gap(panel, 10);

        final int rowCount = definitions.size();
        final List<List<TextView>> pillGrid = new ArrayList<>(rowCount);
        final List<HorizontalScrollView> rowScrolls = new ArrayList<>(rowCount);
        final int[] selectedCols = new int[rowCount];
        final int[] lastFocusedRow = {-1};
        final boolean[] readyForLiveFocus = {false};
        final boolean[] dirtyPending = {false};
        final Runnable[] pendingApply = {null};
        final Runnable[] refreshUiRef = {null};
        final AppDialog[] dialogHolder = {null};

        final Runnable scheduleDebouncedApply =
                () -> {
                    if (changed == null) return;
                    dirtyPending[0] = true;
                    if (pendingApply[0] != null) a.ui.removeCallbacks(pendingApply[0]);
                    Runnable task =
                            () -> {
                                pendingApply[0] = null;
                                dirtyPending[0] = false;
                                changed.run();
                            };
                    pendingApply[0] = task;
                    a.ui.postDelayed(task, 260L);
                };

        final Runnable applyImmediate =
                () -> {
                    if (changed == null) return;
                    if (pendingApply[0] != null) {
                        a.ui.removeCallbacks(pendingApply[0]);
                        pendingApply[0] = null;
                    }
                    dirtyPending[0] = false;
                    changed.run();
                };

        final Runnable updateSummary =
                () -> {
                    StringBuilder sb = new StringBuilder("当前筛选：");
                    int activeCount = 0;
                    for (VideoFilters.Definition def : definitions) {
                        String val = activeSelections.get(def.dimension);
                        if (val != null && !val.isEmpty()) {
                            if (activeCount > 0) sb.append(" · ");
                            sb.append(def.label).append("=").append(def.labelFor(val));
                            activeCount++;
                        }
                    }
                    if (activeCount == 0) {
                        sb.append("全部（上下键切换维度，左右键实时筛选）");
                    }
                    summaryTv.setText(sb.toString());
                };

        refreshUiRef[0] =
                () -> {
                    updateSummary.run();
                    styleClearPill(
                            a, clearAllBtn, clearAllBtn.hasFocus(), !activeSelections.isEmpty());
                    for (int r = 0; r < rowCount; r++) {
                        VideoFilters.Definition def = definitions.get(r);
                        String curVal = activeSelections.get(def.dimension);
                        if (curVal == null) curVal = "";
                        List<TextView> rowPills = pillGrid.get(r);
                        int matched = 0;
                        for (int c = 0; c < def.choices.size(); c++) {
                            if (def.choices.get(c).value.equals(curVal)) {
                                matched = c;
                                break;
                            }
                        }
                        selectedCols[r] = matched;
                        for (int c = 0; c < rowPills.size(); c++) {
                            TextView pill = rowPills.get(c);
                            styleOptionPill(a, pill, pill.hasFocus(), c == matched);
                        }
                    }
                    if (rowCount > 0) {
                        List<TextView> firstPills = pillGrid.get(0);
                        if (!firstPills.isEmpty()) {
                            int sel0 =
                                    Math.max(0, Math.min(selectedCols[0], firstPills.size() - 1));
                            clearAllBtn.setNextFocusDownId(firstPills.get(sel0).getId());
                        }
                        Button done =
                                dialogHolder[0] != null ? dialogHolder[0].getButton(-2) : null;
                        if (done != null) {
                            List<TextView> lastPills = pillGrid.get(rowCount - 1);
                            if (!lastPills.isEmpty()) {
                                int selLast =
                                        Math.max(
                                                0,
                                                Math.min(
                                                        selectedCols[rowCount - 1],
                                                        lastPills.size() - 1));
                                done.setNextFocusUpId(lastPills.get(selLast).getId());
                            }
                        }
                    }
                };

        styleClearPill(a, clearAllBtn, false, !activeSelections.isEmpty());
        clearAllBtn.setOnFocusChangeListener(
                (v, f) -> {
                    if (f) lastFocusedRow[0] = -1;
                    styleClearPill(a, clearAllBtn, f, !activeSelections.isEmpty());
                });
        clearAllBtn.setOnClickListener(
                v -> {
                    activeSelections.clear();
                    if (refreshUiRef[0] != null) refreshUiRef[0].run();
                    applyImmediate.run();
                });

        for (int r = 0; r < rowCount; r++) {
            final int rowIdx = r;
            final VideoFilters.Definition def = definitions.get(r);
            LinearLayout row = a.row();
            row.setClipChildren(false);
            row.setClipToPadding(false);
            row.setGravity(Gravity.CENTER_VERTICAL);

            TextView dimLabel = a.text(def.label, 13f, 0xffe5ebf5);
            dimLabel.setTypeface(null, Typeface.BOLD);
            dimLabel.setSingleLine(true);
            dimLabel.setEllipsize(TextUtils.TruncateAt.END);
            row.addView(dimLabel, new LinearLayout.LayoutParams(a.dp(108), -2));

            final HorizontalScrollView hsv = new HorizontalScrollView(a);
            hsv.setHorizontalScrollBarEnabled(false);
            hsv.setClipChildren(false);
            hsv.setClipToPadding(false);
            hsv.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

            LinearLayout track = a.row();
            track.setClipChildren(false);
            track.setClipToPadding(false);

            List<TextView> rowPills = new ArrayList<>(def.choices.size());
            String curVal = activeSelections.get(def.dimension);
            if (curVal == null) curVal = "";
            int initialCol = 0;
            for (int c = 0; c < def.choices.size(); c++) {
                if (def.choices.get(c).value.equals(curVal)) {
                    initialCol = c;
                    break;
                }
            }
            selectedCols[rowIdx] = initialCol;

            for (int c = 0; c < def.choices.size(); c++) {
                final int colIdx = c;
                final VideoFilters.Choice choice = def.choices.get(c);
                final TextView pill = new TextView(a);
                pill.setId(View.generateViewId());
                pill.setTag("video-filter-opt:" + def.dimension + ":" + c);
                pill.setText(choice.label);
                pill.setTextSize(12.5f);
                pill.setSingleLine(true);
                pill.setGravity(Gravity.CENTER);
                pill.setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(6));
                pill.setFocusable(true);
                pill.setFocusableInTouchMode(false);
                pill.setClickable(true);
                UiCompat.setDefaultFocusHighlightEnabled(pill, false);

                pill.setOnFocusChangeListener(
                        (v, focused) -> {
                            if (focused) {
                                boolean fromSameRow = lastFocusedRow[0] == rowIdx;
                                lastFocusedRow[0] = rowIdx;
                                scrollPillIntoView(hsv, pill, a.dp(16));
                                if (readyForLiveFocus[0]
                                        && fromSameRow
                                        && selectedCols[rowIdx] != colIdx) {
                                    String val = choice.value;
                                    if (val == null || val.isEmpty()) {
                                        activeSelections.remove(def.dimension);
                                    } else {
                                        activeSelections.put(def.dimension, val);
                                    }
                                    if (refreshUiRef[0] != null) refreshUiRef[0].run();
                                    scheduleDebouncedApply.run();
                                    return;
                                }
                            }
                            styleOptionPill(a, pill, focused, colIdx == selectedCols[rowIdx]);
                        });

                pill.setOnClickListener(
                        v -> {
                            String val = choice.value;
                            if (val == null || val.isEmpty()) {
                                activeSelections.remove(def.dimension);
                            } else {
                                activeSelections.put(def.dimension, val);
                            }
                            if (refreshUiRef[0] != null) refreshUiRef[0].run();
                            applyImmediate.run();
                        });

                pill.setOnKeyListener(
                        (v, keyCode, event) -> {
                            if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                            if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
                                if (rowIdx > 0) {
                                    focusSelectedInRow(
                                            pillGrid, rowScrolls, selectedCols, rowIdx - 1, a);
                                } else {
                                    lastFocusedRow[0] = -1;
                                    clearAllBtn.requestFocus();
                                }
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                                if (rowIdx + 1 < rowCount) {
                                    focusSelectedInRow(
                                            pillGrid, rowScrolls, selectedCols, rowIdx + 1, a);
                                    return true;
                                }
                                if (dialogHolder[0] != null
                                        && dialogHolder[0].getButton(-2) != null) {
                                    lastFocusedRow[0] = -1;
                                    dialogHolder[0].getButton(-2).requestFocus();
                                    return true;
                                }
                            }
                            return false;
                        });

                LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, -2);
                if (c + 1 < def.choices.size()) plp.rightMargin = a.dp(6);
                track.addView(pill, plp);
                rowPills.add(pill);
            }

            hsv.addView(track, new FrameLayout.LayoutParams(-2, -2));
            row.addView(hsv, new LinearLayout.LayoutParams(0, -2, 1f));
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
            rlp.bottomMargin = a.dp(8);
            panel.addView(row, rlp);
            pillGrid.add(rowPills);
            rowScrolls.add(hsv);
        }

        clearAllBtn.setOnKeyListener(
                (v, keyCode, event) -> {
                    if (event.getAction() == KeyEvent.ACTION_DOWN
                            && keyCode == KeyEvent.KEYCODE_DPAD_DOWN
                            && rowCount > 0) {
                        focusSelectedInRow(pillGrid, rowScrolls, selectedCols, 0, a);
                        return true;
                    }
                    return false;
                });

        refreshUiRef[0].run();

        AppDialog dlg =
                new AppDialog.Builder(a)
                        .setTitle("影视筛选")
                        .setWide(true)
                        .setView(panel)
                        .setNegativeButton("完成", null)
                        .create();
        dialogHolder[0] = dlg;
        dlg.setOnDismissListener(
                d -> {
                    if (pendingApply[0] != null) {
                        a.ui.removeCallbacks(pendingApply[0]);
                        pendingApply[0] = null;
                    }
                    if (dirtyPending[0] && changed != null) {
                        dirtyPending[0] = false;
                        changed.run();
                    }
                });
        dlg.show();

        final Button doneBtn = dlg.getButton(-2);
        if (doneBtn != null) {
            final View.OnFocusChangeListener origDoneFocus = doneBtn.getOnFocusChangeListener();
            doneBtn.setOnFocusChangeListener(
                    (v, f) -> {
                        if (origDoneFocus != null) origDoneFocus.onFocusChange(v, f);
                        if (f) lastFocusedRow[0] = -1;
                    });
            doneBtn.setOnKeyListener(
                    (v, keyCode, event) -> {
                        if (event.getAction() == KeyEvent.ACTION_DOWN
                                && keyCode == KeyEvent.KEYCODE_DPAD_UP
                                && rowCount > 0) {
                            focusSelectedInRow(pillGrid, rowScrolls, selectedCols, rowCount - 1, a);
                            return true;
                        }
                        return false;
                    });
            refreshUiRef[0].run();
        }

        a.ui.post(
                () -> {
                    focusSelectedInRow(pillGrid, rowScrolls, selectedCols, 0, a);
                    readyForLiveFocus[0] = true;
                });
    }

    private static void focusSelectedInRow(
            List<List<TextView>> pillGrid,
            List<HorizontalScrollView> rowScrolls,
            int[] selectedCols,
            int rowIdx,
            MainActivity a) {
        if (rowIdx < 0 || rowIdx >= pillGrid.size()) return;
        List<TextView> pills = pillGrid.get(rowIdx);
        if (pills.isEmpty()) return;
        int col = Math.max(0, Math.min(selectedCols[rowIdx], pills.size() - 1));
        TextView target = pills.get(col);
        target.requestFocus();
        if (rowIdx < rowScrolls.size()) {
            scrollPillIntoView(rowScrolls.get(rowIdx), target, a.dp(16));
        }
    }

    private static void scrollPillIntoView(HorizontalScrollView hsv, View pill, int marginPx) {
        if (hsv == null || pill == null) return;
        hsv.post(
                () -> {
                    int viewW = hsv.getWidth();
                    if (viewW <= 0) return;
                    int left = pill.getLeft();
                    int right = pill.getRight();
                    int sx = hsv.getScrollX();
                    if (left - marginPx < sx) {
                        hsv.smoothScrollTo(Math.max(0, left - marginPx), 0);
                    } else if (right + marginPx > sx + viewW) {
                        hsv.smoothScrollTo(Math.max(0, right + marginPx - viewW), 0);
                    }
                });
    }

    private static void styleClearPill(
            MainActivity a, TextView tv, boolean focused, boolean hasActive) {
        if (focused) {
            tv.setBackground(
                    TvV17Surface.rounded(
                            MainActivity.WHITE, a.dp(999), 0xffffffff, Math.max(1, a.dp(1.5f))));
            tv.setTextColor(MainActivity.DARK);
        } else if (hasActive) {
            tv.setBackground(
                    TvV17Surface.rounded(0x38ff453a, a.dp(999), 0x70ff453a, Math.max(1, a.dp(1))));
            tv.setTextColor(0xffff9b95);
        } else {
            tv.setBackground(
                    TvV17Surface.rounded(0x18ffffff, a.dp(999), 0x28ffffff, Math.max(1, a.dp(1))));
            tv.setTextColor(0xffb8c2d0);
        }
        tv.setScaleX(focused && !a.reduced ? 1.03f : 1f);
        tv.setScaleY(focused && !a.reduced ? 1.03f : 1f);
    }

    private static void styleOptionPill(
            MainActivity a, TextView pill, boolean focused, boolean selected) {
        if (focused) {
            pill.setBackground(
                    TvV17Surface.rounded(
                            MainActivity.WHITE, a.dp(999), 0xffffffff, Math.max(1, a.dp(1.5f))));
            pill.setTextColor(MainActivity.DARK);
            pill.setTypeface(null, Typeface.BOLD);
        } else if (selected) {
            pill.setBackground(
                    TvV17Surface.rounded(0xdf0a84ff, a.dp(999), 0x66ffffff, Math.max(1, a.dp(1))));
            pill.setTextColor(Color.WHITE);
            pill.setTypeface(null, Typeface.BOLD);
        } else {
            pill.setBackground(
                    TvV17Surface.rounded(0x18ffffff, a.dp(999), 0x24ffffff, Math.max(1, a.dp(1))));
            pill.setTextColor(0xffdce3ed);
            pill.setTypeface(null, Typeface.NORMAL);
        }
        pill.setScaleX(focused && !a.reduced ? 1.03f : 1f);
        pill.setScaleY(focused && !a.reduced ? 1.03f : 1f);
    }
}
