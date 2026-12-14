// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Outline;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.view.Window;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.recyclerview.widget.GridLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Compact, scaled-down Global Search popup dialog launched from every TV detail screen's
 * {@code ⌕ 全源搜索} action button.
 *
 * <p>Runs concurrent multi-source search via {@link SearchCoordinator} + {@link TvSearchMatcher}
 * across all enabled searchable sites, streaming live source filter capsules and a grid of landscape result cards directly in a floating TV modal without leaving the detail context.
 */
final class TvDetailAllSourceSearchDialog {

    interface OnResultSelected {
        void onSelected(Cms.Site site, Cms.Video video);
    }

    private static final int BG_DIALOG = 0xf2101520;
    private static final int BORDER_DIALOG = 0x38ffffff;
    private static final int BG_PILL = 0x24ffffff;
    private static final int BG_PILL_SELECTED = 0x523b82f6;
    private static final int BORDER_PILL_SELECTED = 0xaa60a5fa;
    private static final int BG_CARD = 0x1effffff;
    private static final int TEXT_PRIMARY = 0xfff5f5f7;
    private static final int TEXT_SECONDARY = 0xc8d7e0ec;
    private static final int TEXT_MUTED = 0x99aeb8c7;
    private static final int TEXT_ON_LIGHT = 0xff0b0e14;

    private TvDetailAllSourceSearchDialog() {}

    static String cleanPopupSearchQuery(String rawTitle) {
        if (rawTitle == null) return "";
        String trimmed = rawTitle.trim();
        if (trimmed.isEmpty()) return "";
        String cleaned =
                trimmed.replaceAll(
                                "(?i)\\s*[\\[【(（](?:4k|2160p|1080p|720p|hdr|dv|杜比|高清|国语|粤语|中字|完结|更新中)[^\\]】)）]*[\\]】)）]",
                                "")
                        .replaceAll("\\s{2,}", " ")
                        .trim();
        return cleaned.isEmpty() ? trimmed : cleaned;
    }

    static int computePopupColumns(float dialogWidthDp, float fontScale) {
        float effective = dialogWidthDp / Math.max(1f, fontScale);
        if (effective >= 1080f) return 6;
        if (effective >= 740f) return 5;
        return 4;
    }

    static int[] computeDialogBoundsPx(int screenW, int screenH) {
        int safeW = Math.max(640, screenW);
        int safeH = Math.max(360, screenH);
        int w = Math.max(580, Math.round(safeW * 0.93f));
        int h = Math.max(324, Math.round(safeH * 0.91f));
        return new int[] {w, h};
    }

    static final class ResultCardSize {
        final int width, height, posterWidth, posterHeight, gap, inset;
        final float focusScale;

        ResultCardSize(int gridWidth, int columns, float density, float fontScale) {
            inset = Math.max(1, Math.round(5f * density));
            gap = Math.max(2, Math.round(7f * density));
            width = Math.max(1, gridWidth / Math.max(1, columns) - gap);
            // At large text sizes reserve room for two title lines, a release line and a source.
            int textHeight = Math.round((58f * Math.max(1f, fontScale) + 4f) * density);
            height = Math.max(Math.round(width / 1.98f), textHeight + inset * 2);
            // Even while two focus animations overlap, keep at least 3dp between their edges.
            focusScale = 1f + Math.min(.025f, 4f * density / Math.max(width, height));
            int textSpace = Math.round(7f * density) + (int) Math.ceil(52f * fontScale * density);
            posterWidth =
                    Math.max(
                            1,
                            Math.min(
                                    width - inset * 2 - textSpace,
                                    Math.min(
                                            Math.round((height - inset * 2) * 2f / 3f),
                                            Math.round(width * 0.34f))));
            posterHeight = Math.min(height - inset * 2, Math.round(posterWidth * 1.5f));
        }
    }

    private static final java.util.regex.Pattern SOURCE_DECOR =
            java.util.regex.Pattern.compile(
                    "^[\\p{So}\\p{Sk}\\p{Cf}\\s\\uFE0F]+|[\\p{So}\\p{Sk}\\p{Cf}\\s\\uFE0F]+$");
    private static final java.util.regex.Pattern SOURCE_DIVIDER =
            java.util.regex.Pattern.compile("\\s*[┃│丨|]+\\s*");

    static String resultSourceLabel(Cms.Site site) {
        if (site == null) return "未知片源";
        String label = site.name == null ? "" : site.name.trim();
        if (label.isEmpty()) label = TvMultiSourceStore.extractRawKeyFromStable(site.key);
        if (label == null || label.trim().isEmpty()) return "未知片源";
        String trimmed =
                SOURCE_DIVIDER
                        .matcher(SOURCE_DECOR.matcher(label).replaceAll(""))
                        .replaceAll(" · ")
                        .trim();
        return trimmed.isEmpty() ? label : trimmed;
    }

    private static final java.util.regex.Pattern EPISODE_COUNT =
            java.util.regex.Pattern.compile(
                    "(?<!\\d)(?:更新至?|全|共|第)?\\s*\\d{1,4}(?:\\s*[-–~至]\\s*\\d{1,4})?\\s*[集期话話](?:全)?");
    private static final java.util.regex.Pattern DATE_NUMBER =
            java.util.regex.Pattern.compile("(?<!\\d)\\d{8}(?!\\d)");

    static String resultMeta(Cms.Video video) {
        String remarks = video.remarks == null ? "" : video.remarks.trim();
        int year = TvCuratedHome.extractYearInt(video.year);
        if (DATE_NUMBER.matcher(remarks).find()) return year > 0 ? Integer.toString(year) : "";
        java.util.regex.Matcher match = EPISODE_COUNT.matcher(remarks);
        String count = "";
        if (match.find()) count = match.group().trim();
        else {
            int size = 0;
            for (Cms.Line line : video.lines) {
                if (line != null && !Cms.pendingLine(line))
                    size = Math.max(size, line.episodes.size());
            }
            if (size > 1) count = size + "集";
            else if ("全集".equals(remarks) || "完结".equals(remarks) || "已完结".equals(remarks))
                count = remarks;
        }
        if (year <= 0) return count;
        return count.isEmpty() ? Integer.toString(year) : count + " · " + year;
    }

    static String formatPopupStatus(int finished, int total, int matchedSources, int totalHits) {
        if (total <= 0) {
            return "当前配置暂无可搜索来源，请先导入配置或切换仓库";
        }
        String progress = finished >= total ? "已完成" : "搜索中";
        return progress
                + " "
                + finished
                + "/"
                + total
                + " 来源 · "
                + matchedSources
                + " 个命中 · 共 "
                + totalHits
                + " 项";
    }

    static Dialog show(
            final MainActivity a, final String rawTitle, final OnResultSelected callback) {
        if (a == null || a.isFinishing()) return null;
        final String query = cleanPopupSearchQuery(rawTitle);
        if (query.isEmpty()) {
            a.toast("缺少片名，无法发起全源搜索");
            return null;
        }
        final PopupSession session = new PopupSession(a, query, callback);
        return session.show();
    }

    private static final class PopupSession {
        final MainActivity a;
        final String query;
        final OnResultSelected callback;
        final int pageTicket;
        final TvSearchContext searchContext;
        final int artworkScope;

        Dialog dialog;
        TvDialogFocusCoordinator.Token focusToken;
        String activeSearchGroup = "";
        String activeFilter = "";
        boolean closed = false;
        boolean navigatedToResult = false;
        boolean userMovedFocus = false;
        boolean initialCardFocused = false;
        int searchSerial = 0;
        int sourceCount = 0;
        int finished = 0;
        int matched = 0;
        int columns = 5;
        ResultCardSize cardSize;

        final List<Cms.Site> allAvailableSites = new ArrayList<>();
        final List<Cms.Site> searchSites = new ArrayList<>();
        final Map<String, GlobalSearchScreen.SourceResult> results = new LinkedHashMap<>();
        final Map<String, Button> filterButtons = new LinkedHashMap<>();
        final Map<String, List<TvSearchMatcher.Hit>> rankedBySite = new LinkedHashMap<>();
        List<TvSearchMatcher.Hit> rankedResults;
        String renderedFilter;

        SearchCoordinator coordinator;
        Runnable pendingRender;

        TextView headerMeta;
        TextView statusView;
        Button groupBtn;
        Button closeBtn;
        HorizontalScrollView filterScroll;
        LinearLayout filterRow;
        LinearLayout emptyBox;
        TextView emptyText;
        Button retryBtn;
        RecyclerView recycler;
        GridLayoutManager gridLayout;
        CompactResultAdapter adapter;

        PopupSession(MainActivity a, String query, OnResultSelected callback) {
            this.a = a;
            this.query = query;
            this.callback = callback;
            this.pageTicket = a.generation;
            this.searchContext = new TvSearchContext(a.config, a.privateMode, a.engineEpoch);
            this.artworkScope = ImageLoader.newScope();
        }

        boolean alive() {
            return !closed
                    && !a.isFinishing()
                    && pageTicket == a.generation
                    && searchContext.matches(a.config, a.privateMode, a.engineEpoch);
        }

        Dialog show() {
            float density = Math.max(1f, a.getResources().getDisplayMetrics().density);
            float fontScale = Math.max(1f, a.getResources().getConfiguration().fontScale);
            int[] bounds = computeDialogBoundsPx(a.windowWidth(), a.windowHeight());
            int dialogW = bounds[0];
            int dialogH = bounds[1];
            float dialogWDp = dialogW / density;
            columns = computePopupColumns(dialogWDp, fontScale);
            int innerPadPx = a.dp(18);
            int gridContentWidth = dialogW - innerPadPx * 2 - a.dp(4) * 2;
            cardSize = new ResultCardSize(gridContentWidth, columns, density, fontScale);

            dialog = new Dialog(a, android.R.style.Theme_Translucent_NoTitleBar_Fullscreen);
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
            dialog.setCancelable(true);
            dialog.setCanceledOnTouchOutside(true);
            if (dialog.getWindow() != null) {
                dialog.getWindow().getDecorView().setTag("app-dialog");
            }

            FrameLayout backdrop = new FrameLayout(a);
            backdrop.setTag("app-dialog");
            backdrop.setBackgroundColor(0xb804070d);
            backdrop.setClickable(true);
            backdrop.setOnClickListener(
                    v -> {
                        if (dialog != null) dialog.dismiss();
                    });

            LinearLayout root = a.vertical();
            root.setTag("detail-all-source-search-dialog");
            root.setClickable(true);
            root.setClipChildren(false);
            root.setClipToPadding(false);
            root.setPadding(innerPadPx, a.dp(12), innerPadPx, a.dp(10));
            GradientDrawable rootBg = new GradientDrawable();
            rootBg.setColor(BG_DIALOG);
            rootBg.setCornerRadius(a.dp(20));
            rootBg.setStroke(Math.max(1, a.dp(1)), BORDER_DIALOG);
            root.setBackground(rootBg);

            // Header with title, result count, source group and close action.
            LinearLayout header = a.row();
            header.setGravity(Gravity.CENTER_VERTICAL);
            header.setClipChildren(false);
            header.setClipToPadding(false);

            TextView titleTv = a.text("🔍 全源搜索 · " + query, 17f, TEXT_PRIMARY);
            titleTv.setTag("popup-search-title");
            titleTv.setTypeface(null, Typeface.BOLD);
            titleTv.setSingleLine(true);
            titleTv.setEllipsize(TextUtils.TruncateAt.END);
            titleTv.setIncludeFontPadding(false);
            header.addView(titleTv, new LinearLayout.LayoutParams(0, -2, 1f));

            headerMeta = a.text("搜索中…", 11.5f, TEXT_SECONDARY);
            headerMeta.setSingleLine(true);
            headerMeta.setIncludeFontPadding(false);
            headerMeta.setPadding(a.dp(10), a.dp(4), a.dp(10), a.dp(4));
            GradientDrawable metaBg = new GradientDrawable();
            metaBg.setColor(0x1effffff);
            metaBg.setCornerRadius(a.dp(12));
            headerMeta.setBackground(metaBg);
            LinearLayout.LayoutParams metaLp = new LinearLayout.LayoutParams(-2, -2);
            metaLp.leftMargin = a.dp(8);
            metaLp.rightMargin = a.dp(10);
            header.addView(headerMeta, metaLp);

            groupBtn = makeHeaderPill("全部分组 ▾", "popup-search-group", this::chooseGroup);
            LinearLayout.LayoutParams gpLp = new LinearLayout.LayoutParams(-2, a.dp(32));
            gpLp.rightMargin = a.dp(6);
            header.addView(groupBtn, gpLp);

            closeBtn =
                    makeHeaderPill(
                            "✕ 关闭",
                            "popup-search-close",
                            () -> {
                                if (dialog != null) dialog.dismiss();
                            });
            header.addView(closeBtn, new LinearLayout.LayoutParams(-2, a.dp(32)));

            root.addView(header, new LinearLayout.LayoutParams(-1, -2));

            // 2. Horizontal Source Filter Capsule Rail
            filterScroll = new HorizontalScrollView(a);
            filterScroll.setTag("popup-search-filters");
            filterScroll.setHorizontalScrollBarEnabled(false);
            filterScroll.setClipChildren(true);
            filterScroll.setClipToPadding(true);
            filterRow = a.row();
            filterRow.setGravity(Gravity.CENTER_VERTICAL);
            filterRow.setClipChildren(false);
            filterRow.setClipToPadding(false);
            filterRow.setPadding(a.dp(2), a.dp(6), a.dp(8), a.dp(6));
            filterScroll.addView(filterRow, new FrameLayout.LayoutParams(-2, -2));
            LinearLayout.LayoutParams fsLp = new LinearLayout.LayoutParams(-1, a.dp(38));
            fsLp.topMargin = a.dp(4);
            root.addView(filterScroll, fsLp);

            // 3. Status Line
            statusView = a.text("正在并发检索全部来源…", 11.5f, TEXT_MUTED);
            statusView.setSingleLine(true);
            statusView.setEllipsize(TextUtils.TruncateAt.END);
            statusView.setIncludeFontPadding(false);
            LinearLayout.LayoutParams stLp = new LinearLayout.LayoutParams(-1, -2);
            stLp.topMargin = a.dp(2);
            stLp.bottomMargin = a.dp(4);
            root.addView(statusView, stLp);

            // 4. Body (Empty / Searching State + Scaled-down Poster Grid)
            FrameLayout bodyWrap = new FrameLayout(a);
            bodyWrap.setClipChildren(false);
            bodyWrap.setClipToPadding(false);

            emptyBox = a.vertical();
            emptyBox.setGravity(Gravity.CENTER_VERTICAL);
            emptyBox.setPadding(a.dp(18), a.dp(18), a.dp(18), a.dp(18));
            GradientDrawable emptyBg = new GradientDrawable();
            emptyBg.setColor(0x16ffffff);
            emptyBg.setCornerRadius(a.dp(14));
            emptyBox.setBackground(emptyBg);
            emptyText = a.text("正在全源并发检索「" + query + "」…", 13.5f, TEXT_SECONDARY);
            emptyText.setLineSpacing(a.dp(3), 1.12f);
            emptyBox.addView(emptyText, new LinearLayout.LayoutParams(-1, -2));

            LinearLayout emptyActions = a.row();
            emptyActions.setGravity(Gravity.CENTER_VERTICAL);
            emptyActions.setClipChildren(false);
            emptyActions.setClipToPadding(false);
            LinearLayout.LayoutParams eaLp = new LinearLayout.LayoutParams(-1, -2);
            eaLp.topMargin = a.dp(12);
            emptyBox.addView(emptyActions, eaLp);

            retryBtn = makeHeaderPill("重新搜索", "popup-search-retry", this::startSearch);
            retryBtn.setVisibility(View.GONE);
            emptyActions.addView(retryBtn, new LinearLayout.LayoutParams(-2, a.dp(36)));

            bodyWrap.addView(emptyBox, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));

            recycler = new RecyclerView(a);
            recycler.setTag("popup-search-grid");
            recycler.setHasFixedSize(true);
            recycler.setItemViewCacheSize(8);
            recycler.setItemAnimator(null);
            recycler.setClipToPadding(false);
            recycler.setClipChildren(true);
            recycler.setOverScrollMode(View.OVER_SCROLL_NEVER);
            recycler.setPadding(a.dp(4), a.dp(6), a.dp(4), a.dp(10));
            gridLayout = new GridLayoutManager(a, columns);
            recycler.setLayoutManager(gridLayout);
            recycler.addItemDecoration(
                    new RecyclerView.ItemDecoration() {
                        @Override
                        public void getItemOffsets(
                                Rect out,
                                View view,
                                RecyclerView parent,
                                RecyclerView.State state) {
                            int half = cardSize.gap / 2;
                            out.set(half, half, cardSize.gap - half, cardSize.gap - half);
                        }
                    });
            adapter = new CompactResultAdapter();
            recycler.setAdapter(adapter);
            recycler.setVisibility(View.GONE);
            bodyWrap.addView(recycler, new FrameLayout.LayoutParams(-1, -1));

            root.addView(bodyWrap, new LinearLayout.LayoutParams(-1, 0, 1f));

            TextView footerHint = a.text("↑↓←→ 选择结果  ·  确认键直达该源详情  ·  返回键关闭弹窗", 11.5f, TEXT_MUTED);
            footerHint.setSingleLine(true);
            footerHint.setGravity(Gravity.CENTER_HORIZONTAL);
            LinearLayout.LayoutParams fhLp = new LinearLayout.LayoutParams(-1, -2);
            fhLp.topMargin = a.dp(6);
            root.addView(footerHint, fhLp);

            backdrop.addView(root, new FrameLayout.LayoutParams(dialogW, dialogH, Gravity.CENTER));
            dialog.setContentView(
                    backdrop,
                    new ViewGroup.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT));

            dialog.setOnDismissListener(d -> cleanup());

            allAvailableSites.clear();
            allAvailableSites.addAll(TvDetailHost.collectUserSearchableSites(a));
            refreshGroupButton();

            focusToken =
                    TvDialogFocusCoordinator.captureAndRegister(
                            a, dialog, null, "detail-all-source-search");
            dialog.show();
            Window win = dialog.getWindow();
            if (win != null) {
                win.getDecorView().setTag("app-dialog");
                win.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
                win.setLayout(
                        WindowManager.LayoutParams.MATCH_PARENT,
                        WindowManager.LayoutParams.MATCH_PARENT);
                if (a.isTvDevice()) {
                    win.getDecorView().setSystemUiVisibility(5894);
                }
            }
            startSearch();
            Button initialTab = filterButtons.get("");
            TvDialogFocusCoordinator.ensureDialogInitialFocus(
                    dialog, initialTab != null ? initialTab : closeBtn);
            return dialog;
        }

        private Button makeHeaderPill(String label, String tag, Runnable action) {
            final Button b = new Button(a);
            b.setText(label);
            b.setTag(tag);
            b.setAllCaps(false);
            b.setSingleLine(true);
            b.setGravity(Gravity.CENTER);
            b.setIncludeFontPadding(false);
            b.setStateListAnimator(null);
            b.setOutlineProvider(null);
            b.setMinWidth(a.dp(56));
            b.setMinimumWidth(a.dp(56));
            b.setMinHeight(0);
            b.setMinimumHeight(0);
            b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
            b.setTypeface(null, Typeface.BOLD);
            b.setPadding(a.dp(12), 0, a.dp(12), 0);
            final GradientDrawable bg = new GradientDrawable();
            bg.setCornerRadius(a.dp(16));
            bg.setColor(BG_PILL);
            b.setBackground(bg);
            b.setTextColor(TEXT_PRIMARY);
            UiCompat.setDefaultFocusHighlightEnabled(b, false);
            b.setFocusable(true);
            b.setFocusableInTouchMode(true);
            b.setClickable(true);
            b.setOnClickListener(
                    v -> {
                        if (alive() && action != null) action.run();
                    });
            b.setOnFocusChangeListener(
                    (v, focused) -> {
                        if (focused) userMovedFocus = true;
                        stylePill(b, focused, b.isSelected());
                    });
            b.setOnKeyListener(
                    (v, keyCode, event) -> {
                        if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                        if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                            if (b == groupBtn || b == closeBtn) {
                                return focusActiveFilterPill() || focusFirstGridCard();
                            }
                        }
                        if (keyCode == KeyEvent.KEYCODE_DPAD_UP && b == retryBtn) {
                            return focusActiveFilterPill();
                        }
                        return false;
                    });
            return b;
        }

        private void stylePill(Button b, boolean focused, boolean selected) {
            if (b == null || !(b.getBackground() instanceof GradientDrawable)) return;
            GradientDrawable bg = (GradientDrawable) b.getBackground();
            if (focused) {
                bg.setColor(TvV17Theme.FOCUS);
                bg.setStroke(0, Color.TRANSPARENT);
                b.setTextColor(TEXT_ON_LIGHT);
                float sc = a.reduced ? 1f : 1.025f;
                b.animate().scaleX(sc).scaleY(sc).setDuration(a.reduced ? 0 : 110).start();
            } else {
                bg.setColor(selected ? BG_PILL_SELECTED : BG_PILL);
                bg.setStroke(
                        selected ? Math.max(1, a.dp(1)) : 0,
                        selected ? BORDER_PILL_SELECTED : Color.TRANSPARENT);
                b.setTextColor(TEXT_PRIMARY);
                b.animate().scaleX(1f).scaleY(1f).setDuration(a.reduced ? 0 : 110).start();
            }
        }

        private void refreshGroupButton() {
            if (groupBtn == null) return;
            List<String> groups = GlobalSearchScreen.collectSearchableGroups(allAvailableSites);
            if (!activeSearchGroup.isEmpty() && !groups.contains(activeSearchGroup)) {
                activeSearchGroup = "";
            }
            if (groups.size() < 2) {
                activeSearchGroup = "";
                groupBtn.setVisibility(View.GONE);
                return;
            }
            groupBtn.setVisibility(View.VISIBLE);
            groupBtn.setText(activeSearchGroup.isEmpty() ? "全部分组 ▾" : (activeSearchGroup + " ▾"));
            groupBtn.setSelected(!activeSearchGroup.isEmpty());
            stylePill(groupBtn, groupBtn.hasFocus(), groupBtn.isSelected());
        }

        private void chooseGroup() {
            List<String> groups = GlobalSearchScreen.collectSearchableGroups(allAvailableSites);
            if (groups.size() < 2) return;
            String[] labels = new String[groups.size() + 1];
            labels[0] =
                    (activeSearchGroup.isEmpty() ? "● " : "")
                            + "全部分组（"
                            + allAvailableSites.size()
                            + "）";
            for (int i = 0; i < groups.size(); i++) {
                String g = groups.get(i);
                int cnt = 0;
                for (Cms.Site s : allAvailableSites) {
                    if (g.equals(SourcePicker.siteGroup(s))) cnt++;
                }
                labels[i + 1] = (g.equals(activeSearchGroup) ? "● " : "") + g + "（" + cnt + "）";
            }
            new AppDialog.Builder(a)
                    .setTitle("选择搜索分组")
                    .setItems(
                            labels,
                            (d, which) -> {
                                String next = which <= 0 ? "" : groups.get(which - 1);
                                if (!next.equals(activeSearchGroup)) {
                                    activeSearchGroup = next;
                                    refreshGroupButton();
                                    startSearch();
                                }
                            })
                    .setNegativeButton("取消", null)
                    .show();
        }

        private void startSearch() {
            if (!alive()) return;
            cancelInFlight();
            final int serial = ++searchSerial;
            results.clear();
            rankedResults = null;
            filterButtons.clear();
            if (filterRow != null) filterRow.removeAllViews();
            activeFilter = "";
            finished = 0;
            matched = 0;
            initialCardFocused = false;
            userMovedFocus = false;

            searchSites.clear();
            searchSites.addAll(
                    GlobalSearchScreen.filterSitesByGroup(allAvailableSites, activeSearchGroup));
            sourceCount = searchSites.size();
            renderSearch();

            if (sourceCount == 0) {
                statusView.setText(formatPopupStatus(0, 0, 0, 0));
                headerMeta.setText("0 项");
                emptyText.setText("当前仓库没有可搜索来源，请检查订阅配置。");
                emptyBox.setVisibility(View.VISIBLE);
                recycler.setVisibility(View.GONE);
                retryBtn.setVisibility(View.GONE);
                return;
            }

            int threads =
                    GlobalSearchScreen.computeEffectiveSearchThreads(
                            a.prefs.getInt(Prefs.SEARCH_THREADS, 8), true, false);
            SearchCoordinator.configureMaxPoolThreads(16);
            SearchCoordinator.configureThreads(threads);
            long rawTimeoutMs =
                    Prefs.clampSearchTimeoutSeconds(a.prefs.getInt(Prefs.SEARCH_TIMEOUT, 20))
                            * 1000L;
            long perSourceMs =
                    sourceCount >= 60
                            ? Math.min(7500L, rawTimeoutMs)
                            : Math.min(9500L, rawTimeoutMs);
            long sessionMs =
                    SearchCoordinator.computeSessionTimeoutMs(sourceCount, perSourceMs, threads);

            coordinator =
                    new SearchCoordinator(
                            (site, keyword) -> searchSingleSite(site, keyword),
                            (site, videos, outcome) ->
                                    a.ui.post(
                                            () -> {
                                                if (!alive() || serial != searchSerial) {
                                                    return;
                                                }
                                                List<Cms.Video> retained =
                                                        videos == null
                                                                ? Collections.emptyList()
                                                                : new ArrayList<>(videos);
                                                if (!retained.isEmpty()) {
                                                    rankedResults = null;
                                                }
                                                SearchCoordinator.Outcome eff =
                                                        outcome == SearchCoordinator.Outcome.RESULT
                                                                        && retained.isEmpty()
                                                                ? SearchCoordinator.Outcome.EMPTY
                                                                : outcome;
                                                results.put(
                                                        site.key,
                                                        new GlobalSearchScreen.SourceResult(
                                                                site, retained, eff, null));
                                                finished++;
                                                if (eff == SearchCoordinator.Outcome.RESULT
                                                        && !retained.isEmpty()) {
                                                    matched++;
                                                }
                                                scheduleRender(serial);
                                            }),
                            perSourceMs,
                            sessionMs,
                            24);
            coordinator.start(searchSites, query);
        }

        private List<Cms.Video> searchSingleSite(Cms.Site site, String keyword) throws Exception {
            if (Thread.currentThread().isInterrupted() || !alive()) return Collections.emptyList();
            Cms.Listing listing = TvNativeCheckClient.fetchPage(a, searchContext, site, keyword, 1);
            if (listing == null || listing.videos == null) return Collections.emptyList();
            List<Cms.Video> videos = new ArrayList<>();
            Set<String> seen = new HashSet<>();
            for (Cms.Video video : listing.videos) {
                if (TvSearchMatcher.isSourceVideo(video) && seen.add(video.id)) videos.add(video);
            }
            return videos;
        }

        private void scheduleRender(final int serial) {
            if (pendingRender != null) return;
            pendingRender =
                    () -> {
                        pendingRender = null;
                        if (!alive() || serial != searchSerial) return;
                        renderSearch();
                    };
            a.ui.postDelayed(pendingRender, 100L);
        }

        private void renderSearch() {
            boolean newResults = rankedResults == null;
            if (newResults) {
                rankedResults = TvSearchMatcher.sourceHits(results.values(), "");
                rankedBySite.clear();
                for (TvSearchMatcher.Hit hit : rankedResults) {
                    List<TvSearchMatcher.Hit> group = rankedBySite.get(hit.site.key);
                    if (group == null) {
                        group = new ArrayList<>();
                        rankedBySite.put(hit.site.key, group);
                    }
                    group.add(hit);
                }
            }
            if (newResults || !activeFilter.equals(renderedFilter)) renderFilters();
            renderedFilter = activeFilter;
            renderResults();
        }

        private void renderFilters() {
            if (filterRow == null) return;
            int allCount = rankedResults.size();
            Button allBtn = filterButtons.get("");
            if (allBtn == null) {
                allBtn = addFilterPill("", "全部 (" + allCount + ")");
            } else {
                allBtn.setText("全部 (" + allCount + ")");
            }
            allBtn.setSelected(activeFilter.isEmpty());
            stylePill(allBtn, allBtn.hasFocus(), allBtn.isSelected());

            for (GlobalSearchScreen.SourceResult source : results.values()) {
                Cms.Site site = source.site;
                List<TvSearchMatcher.Hit> group = rankedBySite.get(site.key);
                if (group == null) continue;
                int count = group.size();
                String baseName =
                        site.name == null || site.name.trim().isEmpty()
                                ? site.key
                                : site.name.trim();
                if (baseName.length() > 10) baseName = baseName.substring(0, 10);
                String label = baseName + " (" + count + ")";
                Button btn = filterButtons.get(site.key);
                if (btn == null) {
                    btn = addFilterPill(site.key, label);
                } else {
                    btn.setText(label);
                }
                btn.setSelected(site.key.equals(activeFilter));
                stylePill(btn, btn.hasFocus(), btn.isSelected());
            }
        }

        private Button addFilterPill(final String key, String label) {
            final Button b = new Button(a);
            b.setText(label);
            b.setTag("popup-filter:" + (key.isEmpty() ? "all" : key));
            b.setAllCaps(false);
            b.setSingleLine(true);
            b.setGravity(Gravity.CENTER);
            b.setIncludeFontPadding(false);
            b.setStateListAnimator(null);
            b.setOutlineProvider(null);
            b.setMinWidth(a.dp(54));
            b.setMinimumWidth(a.dp(54));
            b.setMinHeight(0);
            b.setMinimumHeight(0);
            b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
            b.setTypeface(null, Typeface.BOLD);
            b.setPadding(a.dp(12), 0, a.dp(12), 0);
            GradientDrawable bg = new GradientDrawable();
            bg.setCornerRadius(a.dp(15));
            bg.setColor(BG_PILL);
            b.setBackground(bg);
            b.setTextColor(TEXT_PRIMARY);
            UiCompat.setDefaultFocusHighlightEnabled(b, false);
            b.setFocusable(true);
            b.setFocusableInTouchMode(true);
            b.setOnClickListener(
                    v -> {
                        if (!alive()) return;
                        if (!key.equals(activeFilter)) {
                            activeFilter = key;
                            renderSearch();
                        }
                    });
            b.setOnFocusChangeListener(
                    (v, focused) -> {
                        if (focused) {
                            userMovedFocus = true;
                            ensureFilterVisible(b);
                        }
                        stylePill(b, focused, key.equals(activeFilter));
                    });
            b.setOnKeyListener(
                    (v, keyCode, event) -> {
                        if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                        if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
                            return groupBtn.requestFocus() || closeBtn.requestFocus();
                        } else if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                            if (focusFirstGridCard()) return true;
                            if (retryBtn != null && retryBtn.getVisibility() == View.VISIBLE) {
                                retryBtn.requestFocus();
                                return true;
                            }
                        }
                        return false;
                    });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, a.dp(30));
            lp.rightMargin = a.dp(7);
            filterRow.addView(b, lp);
            filterButtons.put(key, b);
            return b;
        }

        private void ensureFilterVisible(final View target) {
            if (filterScroll == null || target == null) return;
            filterScroll.post(
                    () -> {
                        if (filterScroll == null) return;
                        int tx =
                                Math.max(
                                        0,
                                        target.getLeft()
                                                - (filterScroll.getWidth() - target.getWidth())
                                                        / 2);
                        filterScroll.smoothScrollTo(tx, 0);
                    });
        }

        private boolean focusActiveFilterPill() {
            Button tab = filterButtons.get(activeFilter);
            if (tab == null) tab = filterButtons.get("");
            if (tab != null && tab.isShown()) {
                tab.requestFocus();
                return true;
            }
            return false;
        }

        private boolean focusFirstGridCard() {
            if (recycler == null
                    || recycler.getVisibility() != View.VISIBLE
                    || adapter == null
                    || adapter.getItemCount() == 0) {
                return false;
            }
            RecyclerView.ViewHolder vh = recycler.findViewHolderForAdapterPosition(0);
            if (vh != null && vh.itemView != null) {
                vh.itemView.requestFocus();
                return true;
            }
            recycler.scrollToPosition(0);
            recycler.post(
                    () -> {
                        if (!alive() || recycler == null) return;
                        RecyclerView.ViewHolder delayed =
                                recycler.findViewHolderForAdapterPosition(0);
                        if (delayed != null && delayed.itemView != null) {
                            delayed.itemView.requestFocus();
                        }
                    });
            return true;
        }

        private void renderResults() {
            List<TvSearchMatcher.Hit> hits =
                    activeFilter.isEmpty() ? rankedResults : rankedBySite.get(activeFilter);
            if (hits == null) hits = Collections.emptyList();
            int allHitsCount = rankedResults.size();
            statusView.setText(formatPopupStatus(finished, sourceCount, matched, allHitsCount));
            headerMeta.setText(
                    finished < sourceCount
                            ? (allHitsCount > 0 ? allHitsCount + " 项 · 搜索中" : "搜索中…")
                            : (allHitsCount + " 项"));

            if (hits.isEmpty()) {
                recycler.setVisibility(View.GONE);
                emptyBox.setVisibility(View.VISIBLE);
                if (finished < sourceCount) {
                    emptyText.setText(
                            "正在搜索"
                                    + "「"
                                    + query
                                    + "」（已完成 "
                                    + finished
                                    + "/"
                                    + sourceCount
                                    + " 个来源）…");
                    retryBtn.setVisibility(View.GONE);
                } else {
                    emptyText.setText("当前范围内没有片源返回「" + query + "」的结果。");
                    retryBtn.setVisibility(View.VISIBLE);
                }
                adapter.setItems(Collections.emptyList());
                return;
            }

            emptyBox.setVisibility(View.GONE);
            recycler.setVisibility(View.VISIBLE);
            adapter.setItems(hits);
            if (!initialCardFocused && !userMovedFocus) {
                initialCardFocused = true;
                recycler.post(
                        () -> {
                            if (alive() && !userMovedFocus) {
                                focusFirstGridCard();
                            }
                        });
            }
        }

        private void cancelInFlight() {
            if (pendingRender != null) {
                a.ui.removeCallbacks(pendingRender);
                pendingRender = null;
            }
            if (coordinator != null) {
                coordinator.close();
                coordinator = null;
            }
        }

        private void cleanup() {
            if (closed) return;
            closed = true;
            cancelInFlight();
            ImageLoader.cancelScope(a, artworkScope);
            if (recycler != null) {
                for (int i = 0; i < recycler.getChildCount(); i++) {
                    View child = recycler.getChildAt(i);
                    ImageLoader.unbindBitmapTarget(child);
                }
            }
            TvDialogFocusCoordinator.onDismiss(a, dialog, focusToken, navigatedToResult);
        }

        private final class CompactCardHolder extends RecyclerView.ViewHolder {
            final ImageView posterImg;
            final TextView sourceBadge;
            final TextView noPoster;
            final TextView titleView;
            final TextView metaView;
            final GradientDrawable cardBg;
            int bindSeq = 0;

            CompactCardHolder(
                    LinearLayout card,
                    GradientDrawable cardBg,
                    ImageView posterImg,
                    TextView sourceBadge,
                    TextView noPoster,
                    TextView titleView,
                    TextView metaView) {
                super(card);
                this.cardBg = cardBg;
                this.posterImg = posterImg;
                this.sourceBadge = sourceBadge;
                this.noPoster = noPoster;
                this.titleView = titleView;
                this.metaView = metaView;
            }

            void applyFocus(boolean focused) {
                if (focused) {
                    cardBg.setColor(0x36ffffff);
                    cardBg.setStroke(Math.max(2, a.dp(2)), TvV17Theme.FOCUS);
                    titleView.setTextColor(0xffffffff);
                    float sc = a.reduced ? 1f : cardSize.focusScale;
                    itemView.animate()
                            .scaleX(sc)
                            .scaleY(sc)
                            .setDuration(a.reduced ? 0 : 115)
                            .start();
                    if (Build.VERSION.SDK_INT >= 21) itemView.setZ(a.dp(6));
                } else {
                    cardBg.setColor(BG_CARD);
                    cardBg.setStroke(Math.max(1, a.dp(1)), 0x1effffff);
                    titleView.setTextColor(0xffe2e8f0);
                    itemView.animate()
                            .scaleX(1f)
                            .scaleY(1f)
                            .setDuration(a.reduced ? 0 : 115)
                            .start();
                    if (Build.VERSION.SDK_INT >= 21) itemView.setZ(0f);
                }
            }
        }

        private final class CompactResultAdapter extends RecyclerView.Adapter<CompactCardHolder> {
            List<TvSearchMatcher.Hit> items = Collections.emptyList();

            void setItems(List<TvSearchMatcher.Hit> next) {
                if (items == next) return;
                items = next;
                notifyDataSetChanged();
            }

            @Override
            public int getItemCount() {
                return items.size();
            }

            @Override
            public CompactCardHolder onCreateViewHolder(ViewGroup parent, int viewType) {
                LinearLayout card = a.row();
                card.setGravity(Gravity.CENTER_VERTICAL);
                card.setPadding(cardSize.inset, cardSize.inset, cardSize.inset, cardSize.inset);
                card.setFocusable(true);
                card.setFocusableInTouchMode(true);
                card.setClickable(true);
                UiCompat.setDefaultFocusHighlightEnabled(card, false);
                GradientDrawable cardBg = new GradientDrawable();
                cardBg.setColor(BG_CARD);
                cardBg.setCornerRadius(a.dp(11));
                cardBg.setStroke(Math.max(1, a.dp(1)), 0x1effffff);
                card.setBackground(cardBg);

                FrameLayout posterFrame = new FrameLayout(a);
                GradientDrawable placeholder = new GradientDrawable();
                placeholder.setColor(0xff1b2230);
                placeholder.setCornerRadius(a.dp(8));
                posterFrame.setBackground(placeholder);
                if (Build.VERSION.SDK_INT >= 21) {
                    posterFrame.setOutlineProvider(
                            new ViewOutlineProvider() {
                                @Override
                                public void getOutline(View v, Outline outline) {
                                    outline.setRoundRect(
                                            0, 0, v.getWidth(), v.getHeight(), a.dp(8));
                                }
                            });
                    posterFrame.setClipToOutline(true);
                }

                posterFrame.setTag("popup-result-art");
                TextView noPoster = a.text("暂无海报", 9.5f, TEXT_MUTED);
                noPoster.setTag("popup-result-art-fallback");
                noPoster.setGravity(Gravity.CENTER);
                posterFrame.addView(noPoster, new FrameLayout.LayoutParams(-1, -1));
                ImageView posterImg = new ImageView(a);
                posterImg.setScaleType(ImageView.ScaleType.FIT_CENTER);
                posterFrame.addView(posterImg, new FrameLayout.LayoutParams(-1, -1));
                card.addView(
                        posterFrame,
                        new LinearLayout.LayoutParams(cardSize.posterWidth, cardSize.posterHeight));

                LinearLayout copy = a.vertical();
                copy.setGravity(Gravity.CENTER_VERTICAL);
                LinearLayout.LayoutParams copyLp = new LinearLayout.LayoutParams(0, -1, 1f);
                copyLp.leftMargin = a.dp(7);
                card.addView(copy, copyLp);

                TextView titleTv = a.text("", 13f, TEXT_PRIMARY);
                titleTv.setTag("popup-result-title");
                titleTv.setTypeface(null, Typeface.BOLD);
                titleTv.setMaxLines(2);
                titleTv.setEllipsize(TextUtils.TruncateAt.END);
                titleTv.setIncludeFontPadding(false);
                copy.addView(titleTv, new LinearLayout.LayoutParams(-1, -2));

                TextView metaTv = a.text("", 10.5f, TEXT_SECONDARY);
                metaTv.setTag("popup-result-meta");
                metaTv.setSingleLine(true);
                metaTv.setEllipsize(TextUtils.TruncateAt.END);
                metaTv.setIncludeFontPadding(false);
                LinearLayout.LayoutParams metaLp = new LinearLayout.LayoutParams(-1, -2);
                metaLp.topMargin = a.dp(3);
                copy.addView(metaTv, metaLp);

                TextView sourceBadge = a.text("", 10.5f, 0xffa8d3e4);
                sourceBadge.setTag("popup-result-source");
                sourceBadge.setSingleLine(true);
                sourceBadge.setEllipsize(TextUtils.TruncateAt.END);
                sourceBadge.setIncludeFontPadding(false);
                LinearLayout.LayoutParams srcLp = new LinearLayout.LayoutParams(-1, -2);
                srcLp.topMargin = a.dp(2);
                copy.addView(sourceBadge, srcLp);

                card.setLayoutParams(
                        new RecyclerView.LayoutParams(
                                ViewGroup.LayoutParams.MATCH_PARENT, cardSize.height));
                return new CompactCardHolder(
                        card, cardBg, posterImg, sourceBadge, noPoster, titleTv, metaTv);
            }

            @Override
            public void onBindViewHolder(final CompactCardHolder holder, int position) {
                final TvSearchMatcher.Hit hit = items.get(position);
                final Cms.Site site = hit.site;
                final Cms.Video video = hit.video;
                final int seq = ++holder.bindSeq;

                holder.itemView.setTag("popup-result:" + hit.stableKey());
                holder.sourceBadge.setText(resultSourceLabel(site));
                holder.titleView.setText(video.title == null ? "" : video.title);
                String meta = resultMeta(video);
                holder.metaView.setText(meta);
                holder.metaView.setVisibility(meta.isEmpty() ? View.GONE : View.VISIBLE);
                ImageLoader.unbindBitmapTarget(holder.posterImg);
                Bitmap cached =
                        ImageLoader.cachedPosterBitmap(
                                a, video.poster, cardSize.posterWidth, cardSize.posterHeight);
                holder.noPoster.setVisibility(cached == null ? View.VISIBLE : View.GONE);
                holder.posterImg.setImageBitmap(cached);
                if (cached == null && video.poster != null && !video.poster.isEmpty()) {
                    ImageLoader.loadPosterBitmap(
                            a,
                            video.poster,
                            cardSize.posterWidth,
                            cardSize.posterHeight,
                            pageTicket,
                            artworkScope,
                            holder.posterImg,
                            bmp -> {
                                if (alive()
                                        && holder.bindSeq == seq
                                        && !ImageLoader.isScopeCancelled(artworkScope)) {
                                    holder.posterImg.setImageBitmap(bmp);
                                    holder.noPoster.setVisibility(
                                            bmp == null ? View.VISIBLE : View.GONE);
                                }
                            });
                }

                holder.applyFocus(holder.itemView.hasFocus());
                holder.itemView.setOnFocusChangeListener(
                        (v, focused) -> {
                            if (focused) userMovedFocus = true;
                            holder.applyFocus(focused);
                        });
                holder.itemView.setOnClickListener(
                        v -> {
                            if (!alive()) return;
                            navigatedToResult = true;
                            if (dialog != null) dialog.dismiss();
                            if (callback != null) {
                                callback.onSelected(site, video);
                            }
                        });
                holder.itemView.setOnKeyListener(
                        (v, keyCode, event) -> {
                            if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                            int pos = holder.getBindingAdapterPosition();
                            if (pos == RecyclerView.NO_POSITION) return false;
                            int col = pos % Math.max(1, columns);
                            if (keyCode == KeyEvent.KEYCODE_DPAD_UP && pos < columns) {
                                return focusActiveFilterPill();
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT && col == 0) {
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT
                                    && (col == columns - 1 || pos == items.size() - 1)) {
                                return true;
                            }
                            return false;
                        });
            }

            @Override
            public void onViewRecycled(CompactCardHolder holder) {
                super.onViewRecycled(holder);
                holder.bindSeq++;
                ImageLoader.unbindBitmapTarget(holder.posterImg);
                holder.posterImg.setImageBitmap(null);
            }
        }
    }
}
