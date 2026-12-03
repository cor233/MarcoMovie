// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.List;

/**
 * Zero-box transparent left quick live channel drawer backported from Marco Movie TV (API 14+).
 *
 * <p>Features a smooth 5-stop horizontal fade scrim with zero rectangular outer card frame,
 * directional aurora focus ribbons with a crisp 3dp glowing left bar, channel logo/monogram, and
 * current EPG program subline.
 */
public final class LiteLiveDrawer extends FrameLayout {
    public interface Listener {
        void onChannelPicked(int groupIndex, int channelIndex, LiteCatalog.LiveChannel channel);

        void onDismiss();
    }

    private final Listener listener;
    private final float density;
    private final LinearLayout drawerCol;
    private final TextView groupTitleView;
    private final TextView groupHintView;
    private final ScrollView scrollView;
    private final LinearLayout listContainer;

    private List<LiteCatalog.LiveGroup> groups;
    private LiteLiveEpg epg;
    private int currentGroupIdx;
    private int activeGroupIdx;
    private int activeChannelIdx;

    public LiteLiveDrawer(Context context, Listener listener) {
        super(context);
        this.listener = listener;
        this.density =
                context.getResources() != null
                        ? context.getResources().getDisplayMetrics().density
                        : 1f;
        setVisibility(GONE);
        setBackgroundColor(Color.TRANSPARENT);

        // Full-height left fade panel with zero border/box
        drawerCol = new LinearLayout(context);
        drawerCol.setOrientation(LinearLayout.VERTICAL);
        drawerCol.setPadding(dp(22), dp(24), dp(36), dp(24));
        setViewBg(drawerCol, createTransparentFadeScrim());

        LinearLayout headerRow = new LinearLayout(context);
        headerRow.setOrientation(LinearLayout.VERTICAL);
        headerRow.setPadding(dp(8), 0, 0, dp(12));

        groupTitleView = new TextView(context);
        groupTitleView.setTextColor(0xFFF8FAFC);
        groupTitleView.setTextSize(19f);
        groupTitleView.setTypeface(Typeface.DEFAULT_BOLD);
        groupTitleView.setSingleLine(true);
        groupTitleView.setEllipsize(TextUtils.TruncateAt.END);
        groupTitleView.setShadowLayer(dp(4), 0f, dp(1), 0xCC000000);
        headerRow.addView(groupTitleView);

        groupHintView = new TextView(context);
        groupHintView.setTextColor(0xB894A3B8);
        groupHintView.setTextSize(11.5f);
        groupHintView.setSingleLine(true);
        groupHintView.setPadding(0, dp(3), 0, 0);
        headerRow.addView(groupHintView);

        drawerCol.addView(headerRow);

        scrollView = new ScrollView(context);
        scrollView.setVerticalScrollBarEnabled(false);
        scrollView.setFadingEdgeLength(dp(20));
        scrollView.setVerticalFadingEdgeEnabled(true);

        listContainer = new LinearLayout(context);
        listContainer.setOrientation(LinearLayout.VERTICAL);
        scrollView.addView(
                listContainer,
                new FrameLayout.LayoutParams(
                        LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        drawerCol.addView(
                scrollView,
                new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        FrameLayout.LayoutParams lp =
                new FrameLayout.LayoutParams(dp(370), LayoutParams.MATCH_PARENT, Gravity.LEFT);
        addView(drawerCol, lp);
    }

    private int dp(int v) {
        return Math.round(v * density);
    }

    @SuppressWarnings("deprecation")
    private static void setViewBg(View v, Drawable d) {
        v.setBackgroundDrawable(d);
    }

    private static Drawable createTransparentFadeScrim() {
        GradientDrawable g =
                new GradientDrawable(
                        GradientDrawable.Orientation.LEFT_RIGHT,
                        new int[] {
                            0xCC060A12, 0xAD060A12, 0x7A060A12, 0x30060A12, 0x00060A12
                        });
        return g;
    }

    private Drawable createFocusedRowDrawable() {
        GradientDrawable ribbon =
                new GradientDrawable(
                        GradientDrawable.Orientation.LEFT_RIGHT,
                        new int[] {0x5238BDF8, 0x2238BDF8, 0x0038BDF8});
        GradientDrawable bar = new GradientDrawable();
        bar.setColor(0xFF38BDF8);
        bar.setCornerRadius(dp(2));
        LayerDrawable layer = new LayerDrawable(new Drawable[] {ribbon, bar});
        layer.setLayerInset(1, 0, dp(6), dp(308), dp(6));
        return layer;
    }

    private Drawable createMonogramBadge(String name, boolean playing) {
        GradientDrawable d = new GradientDrawable();
        d.setShape(GradientDrawable.OVAL);
        d.setColor(playing ? 0x5538BDF8 : 0x3364748B);
        return d;
    }

    public boolean isShowing() {
        return getVisibility() == VISIBLE;
    }

    public void show(
            List<LiteCatalog.LiveGroup> groups,
            LiteLiveEpg epg,
            int activeGroupIdx,
            int activeChannelIdx) {
        if (groups == null || groups.isEmpty()) return;
        this.groups = groups;
        this.epg = epg;
        this.activeGroupIdx = Math.max(0, Math.min(activeGroupIdx, groups.size() - 1));
        this.currentGroupIdx = this.activeGroupIdx;
        this.activeChannelIdx = Math.max(0, activeChannelIdx);
        setVisibility(VISIBLE);
        renderGroup(this.activeChannelIdx);
    }

    public void hide() {
        setVisibility(GONE);
    }

    public void switchGroupDelta(int delta) {
        if (groups == null || groups.size() <= 1) return;
        currentGroupIdx = (currentGroupIdx + delta + groups.size()) % groups.size();
        int focusTarget = currentGroupIdx == activeGroupIdx ? activeChannelIdx : 0;
        renderGroup(focusTarget);
    }

    private void renderGroup(final int focusIndex) {
        if (groups == null || groups.isEmpty()) return;
        LiteCatalog.LiveGroup grp = groups.get(currentGroupIdx);
        groupTitleView.setText(grp.name + "  (" + grp.channels.size() + ")");
        groupHintView.setText(
                groups.size() > 1
                        ? "◀ / ▶ 切换分组 (" + (currentGroupIdx + 1) + "/" + groups.size() + ") · OK 换台"
                        : "▲ / ▼ 选台 · OK 换台 · 返回关闭");

        listContainer.removeAllViews();
        final long nowMs = System.currentTimeMillis();
        View focusView = null;

        for (int i = 0; i < grp.channels.size(); i++) {
            final int chIdx = i;
            final LiteCatalog.LiveChannel ch = grp.channels.get(i);
            final boolean isPlaying =
                    currentGroupIdx == activeGroupIdx && chIdx == activeChannelIdx;

            LinearLayout row = new LinearLayout(getContext());
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setFocusable(true);
            row.setFocusableInTouchMode(true);
            row.setPadding(dp(12), dp(8), dp(14), dp(8));
            setViewBg(row, new ColorDrawable(Color.TRANSPARENT));

            // Channel logo or glowing monogram
            FrameLayout logoBox = new FrameLayout(getContext());
            LinearLayout.LayoutParams logoLp = new LinearLayout.LayoutParams(dp(34), dp(34));
            logoLp.rightMargin = dp(10);
            logoBox.setLayoutParams(logoLp);

            TextView mono = new TextView(getContext());
            mono.setGravity(Gravity.CENTER);
            mono.setTextColor(isPlaying ? 0xFF7DD3FC : 0xFFE2E8F0);
            mono.setTextSize(12f);
            mono.setTypeface(Typeface.DEFAULT_BOLD);
            mono.setText(monogramFor(ch.name));
            setViewBg(mono, createMonogramBadge(ch.name, isPlaying));
            logoBox.addView(
                    mono,
                    new FrameLayout.LayoutParams(
                            LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

            if (ch.logo != null && (ch.logo.startsWith("http://") || ch.logo.startsWith("https://"))) {
                ImageView logoImg = new ImageView(getContext());
                logoImg.setScaleType(ImageView.ScaleType.FIT_CENTER);
                logoBox.addView(
                        logoImg,
                        new FrameLayout.LayoutParams(
                                LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
                LiteImageLoader.load(getContext(), logoImg, ch.logo, null, dp(48), dp(48));
            }
            row.addView(logoBox);

            // Title + EPG subline
            LinearLayout textCol = new LinearLayout(getContext());
            textCol.setOrientation(LinearLayout.VERTICAL);

            final TextView titleTv = new TextView(getContext());
            titleTv.setText((isPlaying ? "● " : "") + ch.name);
            titleTv.setTextColor(isPlaying ? 0xFF7DD3FC : 0xFFF1F5F9);
            titleTv.setTextSize(15f);
            titleTv.setTypeface(isPlaying ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
            titleTv.setSingleLine(true);
            titleTv.setEllipsize(TextUtils.TruncateAt.END);
            titleTv.setShadowLayer(dp(3), 0f, dp(1), 0xCC000000);
            textCol.addView(titleTv);

            String epgText = epg != null ? epg.formatBrief(ch.name, ch.tvgId, nowMs) : "";
            if (epgText.length() == 0 && ch.urls.size() > 1) {
                epgText = ch.urls.size() + " 条备用线路";
            }
            if (epgText.length() > 0) {
                TextView subTv = new TextView(getContext());
                subTv.setText(epgText);
                subTv.setTextColor(0xB8CBD5E1);
                subTv.setTextSize(11f);
                subTv.setSingleLine(true);
                subTv.setEllipsize(TextUtils.TruncateAt.END);
                subTv.setShadowLayer(dp(2), 0f, dp(1), 0xBB000000);
                subTv.setPadding(0, dp(2), 0, 0);
                textCol.addView(subTv);
            }

            row.addView(
                    textCol,
                    new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

            row.setOnFocusChangeListener(
                    new OnFocusChangeListener() {
                        @Override
                        public void onFocusChange(View v, boolean hasFocus) {
                            if (hasFocus) {
                                setViewBg(v, createFocusedRowDrawable());
                                titleTv.setTextColor(0xFFFFFFFF);
                                titleTv.setTypeface(Typeface.DEFAULT_BOLD);
                            } else {
                                setViewBg(v, new ColorDrawable(Color.TRANSPARENT));
                                titleTv.setTextColor(isPlaying ? 0xFF7DD3FC : 0xFFF1F5F9);
                                titleTv.setTypeface(
                                        isPlaying ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
                            }
                        }
                    });

            row.setOnClickListener(
                    new OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            hide();
                            if (listener != null) {
                                listener.onChannelPicked(currentGroupIdx, chIdx, ch);
                            }
                        }
                    });

            row.setOnKeyListener(
                    new OnKeyListener() {
                        @Override
                        public boolean onKey(View v, int keyCode, KeyEvent event) {
                            if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) {
                                switchGroupDelta(-1);
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                                switchGroupDelta(1);
                                return true;
                            }
                            if (keyCode == KeyEvent.KEYCODE_BACK
                                    || keyCode == KeyEvent.KEYCODE_MENU) {
                                hide();
                                if (listener != null) listener.onDismiss();
                                return true;
                            }
                            return false;
                        }
                    });

            LinearLayout.LayoutParams rowLp =
                    new LinearLayout.LayoutParams(
                            LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT);
            rowLp.bottomMargin = dp(2);
            listContainer.addView(row, rowLp);

            if (chIdx == focusIndex) {
                focusView = row;
            }
        }

        final View targetFocus =
                focusView != null
                        ? focusView
                        : (listContainer.getChildCount() > 0 ? listContainer.getChildAt(0) : null);
        if (targetFocus != null) {
            targetFocus.post(
                    new Runnable() {
                        @Override
                        public void run() {
                            targetFocus.requestFocus();
                            int top = targetFocus.getTop();
                            scrollView.scrollTo(0, Math.max(0, top - dp(120)));
                        }
                    });
        }
    }

    private static String monogramFor(String name) {
        if (name == null || name.trim().length() == 0) return "TV";
        String n = name.trim();
        if (n.toUpperCase(java.util.Locale.ROOT).startsWith("CCTV")) {
            String rest = n.substring(4).replaceAll("[^0-9+]", "");
            return rest.length() > 0 ? ("C" + rest.substring(0, Math.min(2, rest.length()))) : "CC";
        }
        return n.length() <= 2 ? n : n.substring(0, 2);
    }
}
