package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Shared regular and compact channel row; only bind() updates data or requests artwork. */
final class TvLiveChannelRowView extends FrameLayout {
    private final MainActivity a;
    private final LinearLayout content;
    private final View playingBar;
    private final TextView number;
    private final TvLiveGlyphs play;
    private final TextView monogram;
    private final ImageView logo;
    private final TextView title;
    private final TvLiveGlyphs star;
    private final TextView catchup;
    private final TextView lines;
    private final TextView program;
    private final TvLiveProgressView progress;
    private final GradientDrawable orderBorder;
    private String boundLogo;
    private boolean selectedGroup;
    private OnFocusChangeListener rowFocusListener;

    TvLiveChannelRowView(MainActivity a, boolean compact) {
        super(a);
        this.a = a;
        setId(View.generateViewId());
        setFocusable(true);
        setFocusableInTouchMode(true);
        setClickable(true);
        setDescendantFocusability(FOCUS_BLOCK_DESCENDANTS);
        UiCompat.setDefaultFocusHighlightEnabled(this, false);

        content = a.row();
        content.setGravity(Gravity.CENTER_VERTICAL);
        content.setPadding(a.dp(8), 0, a.dp(8), 0);
        FocusMotion.prepare(a, content);
        addView(content, new LayoutParams(-1, -1));
        playingBar = new View(a);
        playingBar.setBackground(TvLiveStyle.rounded(a, TvLiveStyle.PLAYING, 2));
        addView(playingBar, new LayoutParams(a.dp(3), a.dp(compact ? 36 : 44), Gravity.CENTER_VERTICAL));

        FrameLayout numberBox = new FrameLayout(a);
        number = label(a, TvLiveStyle.T_BODY, TvLiveStyle.MUTED, compact);
        number.setTypeface(Typeface.MONOSPACE);
        number.setGravity(Gravity.CENTER);
        numberBox.addView(number, new LayoutParams(-1, -1));
        play = new TvLiveGlyphs(a, TvLiveGlyphs.Icon.PLAY, TvLiveStyle.PLAYING);
        numberBox.addView(play, new LayoutParams(a.dp(16), a.dp(16), Gravity.CENTER));
        content.addView(numberBox, new LinearLayout.LayoutParams(a.dp(compact ? 36 : 44), -1));

        FrameLayout logoBox = new FrameLayout(a);
        monogram = label(a, TvLiveStyle.T_CAP, TvLiveStyle.TEXT, compact);
        monogram.setGravity(Gravity.CENTER);
        monogram.setTypeface(null, Typeface.BOLD);
        monogram.setBackground(TvLiveStyle.badge(a, TvLiveStyle.RAIL));
        logoBox.addView(monogram, new LayoutParams(-1, -1));
        logo = new ImageView(a);
        logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
        logo.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        logoBox.addView(logo, new LayoutParams(-1, -1));
        LinearLayout.LayoutParams logoParams =
                new LinearLayout.LayoutParams(a.dp(compact ? 40 : 56), a.dp(compact ? 30 : 42));
        logoParams.rightMargin = a.dp(TvLiveStyle.GRID);
        content.addView(logoBox, logoParams);

        LinearLayout copy = a.vertical();
        copy.setGravity(Gravity.CENTER_VERTICAL);
        content.addView(copy, new LinearLayout.LayoutParams(0, -1, 1f));
        LinearLayout headline = a.row();
        headline.setGravity(Gravity.CENTER_VERTICAL);
        copy.addView(headline, new LinearLayout.LayoutParams(-1, -2));
        title = label(a, TvLiveStyle.T_BODY, TvLiveStyle.TEXT, compact);
        title.setTypeface(null, Typeface.BOLD);
        headline.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));
        star = new TvLiveGlyphs(a, TvLiveGlyphs.Icon.STAR, TvLiveStyle.FAV);
        LinearLayout.LayoutParams starParams = new LinearLayout.LayoutParams(a.dp(16), a.dp(16));
        starParams.leftMargin = a.dp(4);
        headline.addView(star, starParams);
        catchup = label(a, TvLiveStyle.T_CAP, TvLiveStyle.CATCHUP, compact);
        lines = label(a, TvLiveStyle.T_CAP, TvLiveStyle.FAINT, compact);
        for (TextView tag : new TextView[] {catchup, lines}) {
            LinearLayout.LayoutParams tagParams = new LinearLayout.LayoutParams(-2, -2);
            tagParams.leftMargin = a.dp(4);
            headline.addView(tag, tagParams);
        }
        catchup.setText("回看");

        LinearLayout programme = a.row();
        programme.setGravity(Gravity.CENTER_VERTICAL);
        copy.addView(programme, new LinearLayout.LayoutParams(-1, -2));
        program = label(a, TvLiveStyle.T_SUB, TvLiveStyle.MUTED, compact);
        programme.addView(program, new LinearLayout.LayoutParams(0, -2, 1f));
        progress = new TvLiveProgressView(a);
        LinearLayout.LayoutParams progressParams =
                new LinearLayout.LayoutParams(a.dp(compact ? 36 : 64), a.dp(2));
        progressParams.leftMargin = a.dp(TvLiveStyle.GRID);
        programme.addView(progress, progressParams);

        orderBorder = TvLiveStyle.rounded(a, TvLiveStyle.ROW, TvLiveStyle.ROW_RADIUS);
        orderBorder.setStroke(a.dp(2), TvLiveStyle.PLAYING);
        FocusMotion.observeEmphasisMidpoint(content, this::paintContent);
        setOnFocusChangeListener((view, focused) -> {
            applyFocus(focused);
            if (rowFocusListener != null) rowFocusListener.onFocusChange(view, focused);
        });
        applyFocus(false);
    }

    private static TextView label(MainActivity a, float size, int color, boolean overVideo) {
        TextView label = a.text("", size, color);
        label.setSingleLine();
        label.setEllipsize(TextUtils.TruncateAt.END);
        label.setTextColor(TvLiveStyle.rowTextColors(color));
        if (overVideo) TvLiveStyle.videoShadow(a, label);
        return label;
    }

    void setRowFocusListener(OnFocusChangeListener listener) {
        rowFocusListener = listener;
    }

    void bind(ChannelVm vm, boolean playing, boolean focusedGroup) {
        selectedGroup = focusedGroup;
        bindNumber(vm);
        number.setVisibility(playing ? INVISIBLE : VISIBLE);
        play.setVisibility(playing ? VISIBLE : GONE);
        playingBar.setVisibility(playing ? VISIBLE : INVISIBLE);
        title.setText(vm.name);
        TvLiveStyle.bindMonogram(monogram, vm.name);
        star.setVisibility(vm.favorite ? VISIBLE : GONE);
        catchup.setVisibility(vm.catchup ? VISIBLE : GONE);
        lines.setText(vm.lineTag);
        lines.setVisibility(vm.lineTag.isEmpty() ? GONE : VISIBLE);
        bindProgramme(vm);
        if (!vm.logo.equals(boundLogo)) {
            boundLogo = vm.logo;
            TvLiveChannelDrawer.bindChannelLogo(a, logo, monogram, vm.logo);
        }
        applyFocus(isFocused());
    }

    void bindNumber(ChannelVm vm) {
        number.setText(vm.numberLabel);
    }

    void bindProgramme(ChannelVm vm) {
        program.setText(vm.rowProgram);
        progress.bind(vm.progress, vm.hasProgress);
    }

    void setReordering(boolean reordering) {
        setForeground(reordering ? orderBorder : null);
    }

    void recycle() {
        ImageLoader.unbindBitmapTarget(a, logo);
        logo.setImageDrawable(null);
        boundLogo = null;
    }

    private void applyFocus(boolean focused) {
        TvLiveStyle.styleRow(a, content, focused, selectedGroup);
        setTranslationZ(focused && !FocusMotion.isReducedMotion(a) ? a.dp(2) : 0);
    }

    private void paintContent(boolean focused) {
        number.setSelected(focused);
        title.setSelected(focused);
        catchup.setSelected(focused);
        lines.setSelected(focused);
        program.setSelected(focused);
        progress.setFocusedPalette(focused);
        play.setTone(focused ? TvLiveStyle.FOCUS_TEXT : TvLiveStyle.PLAYING);
        star.setTone(focused ? TvLiveStyle.FOCUS_TEXT : TvLiveStyle.FAV);
    }
}
