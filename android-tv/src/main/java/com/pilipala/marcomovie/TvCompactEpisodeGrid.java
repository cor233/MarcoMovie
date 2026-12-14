package com.pilipala.marcomovie;

import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.widget.Button;
import java.util.List;

/** Original text-only TV selection controls, shared by the detail page and player picker. */
final class TvCompactEpisodeGrid {
    final int columns;
    final int gravity;
    final int minHeightDp;

    private TvCompactEpisodeGrid(int longest, boolean hasSpecs, boolean longTitle) {
        columns = longest >= 24 ? 3 : longest >= 13 ? 4 : longest >= 7 ? 5 : 6;
        gravity =
                columns <= 4 || hasSpecs || longTitle
                        ? Gravity.START | Gravity.CENTER_VERTICAL
                        : Gravity.CENTER;
        minHeightDp = hasSpecs ? 62 : 52;
    }

    static TvCompactEpisodeGrid forPage(
            MainActivity host,
            TvSeriesScraper.ScrapedLine line,
            List<Integer> order,
            int start,
            int end,
            boolean scrapedOrder) {
        if (host.prefs.getBoolean(Prefs.TV_EPISODE_CARDS, true)) return null;
        int longest = 0;
        boolean hasSpecs = false, longTitle = false;
        for (int i = start; i < end; i++) {
            TvSeriesScraper.ScrapedEpisode episode = line.atSourceIndex(order.get(i));
            String label = TvSeriesScraper.formatGridEpisodeLabel(episode, false, scrapedOrder);
            String[] parts =
                    TvSeriesScraper.formatGridEpisodeCardParts(episode, false, scrapedOrder);
            if (label != null) longest = Math.max(longest, label.length());
            hasSpecs |= !parts[1].isEmpty();
            longTitle |= parts[0].length() > 12;
        }
        return new TvCompactEpisodeGrid(longest, hasSpecs, longTitle);
    }

    Button button(
            MainActivity host,
            String tag,
            String name,
            String[] parts,
            boolean bookmarked,
            Runnable action) {
        Button button = host.button(parts[0], tag, action);
        button.setContentDescription(name);
        button.setSingleLine(false);
        button.setMaxLines(6);
        button.setEllipsize(null);
        button.setIncludeFontPadding(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, columns <= 3 ? 13.5f : 14f);
        button.setLineSpacing(host.dp(2.5f), 1.06f);
        button.setGravity(gravity);
        button.setMinHeight(host.dp(minHeightDp));
        button.setMinimumHeight(host.dp(minHeightDp));
        style(host, button, parts, false, bookmarked);
        return button;
    }

    static void style(
            MainActivity host, Button button, String[] parts, boolean focus, boolean bookmarked) {
        styleAppleEpisodeCard(host, button, focus, bookmarked);
        bindEpisodeCardText(button, parts[0], parts[1], focus);
    }

    static void bindEpisodeCardText(Button b, String titlePart, String specPart, boolean focused) {
        String safeTitle = titlePart == null ? "" : titlePart;
        String safeSpec = specPart == null ? "" : specPart.trim();
        if (safeSpec.isEmpty()) {
            b.setText(safeTitle);
            return;
        }
        android.text.SpannableStringBuilder ssb = new android.text.SpannableStringBuilder();
        ssb.append(safeTitle);
        int titleEnd = ssb.length();
        ssb.append('\n');
        int specStart = ssb.length();
        ssb.append(safeSpec);
        int specEnd = ssb.length();
        int titleColor = focused ? 0xff0b0e14 : 0xfff5f5f7;
        int specColor = focused ? 0xcc1e293b : 0xccbfd0e6;
        ssb.setSpan(
                new android.text.style.ForegroundColorSpan(titleColor),
                0,
                titleEnd,
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        ssb.setSpan(
                new android.text.style.ForegroundColorSpan(specColor),
                specStart,
                specEnd,
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        ssb.setSpan(
                new android.text.style.RelativeSizeSpan(0.84f),
                specStart,
                specEnd,
                android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setText(ssb);
    }

    static void styleAppleEpisodeCard(
            MainActivity a, Button b, boolean focused, boolean activeBookmark) {
        FocusMotion.unclipAncestors(b);
        GradientDrawable d = new GradientDrawable();
        d.setShape(GradientDrawable.RECTANGLE);
        d.setCornerRadius(a.dp(13));
        if (focused) {
            d.setColor(0xfff5f5f7);
            d.setStroke(Math.max(1, a.dp(1)), 0xffffffff);
            b.setTextColor(0xff0b0e14);
            b.setTypeface(null, Typeface.BOLD);
            float scale = a.reduced ? 1f : 1.03f;
            b.animate().scaleX(scale).scaleY(scale).setDuration(a.reduced ? 0 : 130).start();
        } else if (activeBookmark) {
            d.setColor(0x340a84ff);
            d.setStroke(Math.max(1, a.dp(1)), 0x883898ff);
            b.setTextColor(0xfff5f5f7);
            b.setTypeface(null, Typeface.BOLD);
            b.animate().scaleX(1f).scaleY(1f).setDuration(a.reduced ? 0 : 130).start();
        } else {
            d.setColor(0x1effffff);
            d.setStroke(Math.max(1, a.dp(1)), 0x20ffffff);
            b.setTextColor(0xedf5f5f7);
            b.setTypeface(null, Typeface.NORMAL);
            b.animate().scaleX(1f).scaleY(1f).setDuration(a.reduced ? 0 : 130).start();
        }
        b.setBackground(d);
        b.setPadding(a.dp(13), a.dp(10), a.dp(13), a.dp(10));
    }
}
