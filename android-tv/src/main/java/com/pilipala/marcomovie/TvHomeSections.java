package com.pilipala.marcomovie;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * Configurable visibility state for Android TV Home screen sections.
 *
 * <p>Stored in its own dedicated SharedPreferences file ({@code tv_home_sections_v1}) so {@link
 * Prefs#KEYS} stays strictly invariant at 46 keys.
 */
final class TvHomeSections {
    private static final String PREF_FILE = "tv_home_sections_v1";
    private static final String KEY_HIDDEN = "hidden_section_ids";

    static final String ID_HERO = "hero";
    static final String ID_CONTINUE_WATCHING = "continue_watching";
    static final String ID_HOT_DRAMAS = "hot_dramas";
    static final String ID_HOT_MOVIES = "hot_movies";
    static final String ID_HOT_ANIME = "hot_anime";
    static final String ID_HOT_VARIETY = "hot_variety";
    static final String ID_SOURCE_LIBRARY = "source_library";

    static final String SETTINGS_GROUP_TAG = "settings-tv-home-sections";
    static final String TOGGLE_TAG_PREFIX = "tv-home-section:";

    static final int COMPACT_CONTINUE_WATCHING_LIMIT = 2;
    static final int FULL_ROW_CONTINUE_WATCHING_LIMIT = 14;

    static String settingTag(String id) {
        return TOGGLE_TAG_PREFIX + (id == null ? "" : id);
    }

    static void reset(Context ctx) {
        if (ctx == null) return;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE);
            sp.edit().remove(KEY_HIDDEN).apply();
        } catch (Throwable ignored) {
        }
    }

    static final class SectionSpec {
        final String id;
        final String title;
        final String description;

        SectionSpec(String id, String title, String description) {
            this.id = id;
            this.title = title;
            this.description = description;
        }
    }

    static final List<SectionSpec> ALL_SPECS =
            Collections.unmodifiableList(
                    Arrays.asList(
                            new SectionSpec(ID_HERO, "顶部海报推荐", "近期全球热榜电影、剧集、动漫、综艺沉浸推荐"),
                            new SectionSpec(ID_CONTINUE_WATCHING, "未完待续", "直达上次观看进度；隐藏热剧时自动铺满整行"),
                            new SectionSpec(ID_HOT_DRAMAS, "近期热剧", "华语与海外近期热播剧集榜单"),
                            new SectionSpec(ID_HOT_MOVIES, "热门电影", "院线热映与近期全球高分新片"),
                            new SectionSpec(ID_HOT_ANIME, "热门动漫", "近期热播番剧与国创动画榜单"),
                            new SectionSpec(ID_HOT_VARIETY, "热门综艺", "近期热门华语与海外综艺榜单"),
                            new SectionSpec(ID_SOURCE_LIBRARY, "片源片库", "当前订阅源的分类标签与海报墙")));

    private TvHomeSections() {}

    static boolean isKnownId(String id) {
        if (id == null || id.isEmpty()) return false;
        for (int i = 0; i < ALL_SPECS.size(); i++) {
            if (ALL_SPECS.get(i).id.equals(id)) return true;
        }
        return false;
    }

    static Set<String> parseHiddenIds(String raw) {
        Set<String> out = new LinkedHashSet<>();
        if (raw == null || raw.trim().isEmpty()) return out;
        String[] parts = raw.split(",");
        for (String p : parts) {
            String trimmed = p == null ? "" : p.trim();
            if (isKnownId(trimmed)) out.add(trimmed);
        }
        // Safety floor: never allow all sections to be hidden simultaneously.
        if (out.size() >= ALL_SPECS.size()) {
            out.remove(ID_SOURCE_LIBRARY);
        }
        return out;
    }

    static String encodeHiddenIds(Set<String> hidden) {
        if (hidden == null || hidden.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < ALL_SPECS.size(); i++) {
            String id = ALL_SPECS.get(i).id;
            if (hidden.contains(id)) {
                if (sb.length() > 0) sb.append(',');
                sb.append(id);
            }
        }
        return sb.toString();
    }

    static Set<String> hiddenIds(Context ctx) {
        if (ctx == null) return Collections.emptySet();
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE);
            return parseHiddenIds(sp.getString(KEY_HIDDEN, ""));
        } catch (Throwable ignored) {
            return Collections.emptySet();
        }
    }

    static boolean isVisible(Context ctx, String sectionId) {
        if (!isKnownId(sectionId)) return true;
        return !hiddenIds(ctx).contains(sectionId);
    }

    static boolean canHide(Set<String> currentHidden, String sectionId) {
        if (!isKnownId(sectionId)) return false;
        int visibleCount = 0;
        for (int i = 0; i < ALL_SPECS.size(); i++) {
            String id = ALL_SPECS.get(i).id;
            if (currentHidden == null || !currentHidden.contains(id)) {
                visibleCount++;
            }
        }
        boolean currentlyVisible = currentHidden == null || !currentHidden.contains(sectionId);
        return !currentlyVisible || visibleCount > 1;
    }

    /**
     * Toggles or sets section visibility. Returns {@code true} when the change was applied, or
     * {@code false} if rejected because hiding would leave zero visible sections.
     */
    static boolean setVisible(Context ctx, String sectionId, boolean visible) {
        if (ctx == null || !isKnownId(sectionId)) return false;
        Set<String> hidden = new LinkedHashSet<>(hiddenIds(ctx));
        if (visible) {
            hidden.remove(sectionId);
        } else {
            if (!canHide(hidden, sectionId)) return false;
            hidden.add(sectionId);
        }
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE);
            sp.edit().putString(KEY_HIDDEN, encodeHiddenIds(hidden)).apply();
        } catch (Throwable ignored) {
        }
        return true;
    }

    static String signature(Context ctx) {
        return encodeHiddenIds(hiddenIds(ctx));
    }

    static int visibleCount(Context ctx) {
        Set<String> hidden = hiddenIds(ctx);
        int count = 0;
        for (int i = 0; i < ALL_SPECS.size(); i++) {
            if (!hidden.contains(ALL_SPECS.get(i).id)) count++;
        }
        return count;
    }

    static String summaryLabel(Context ctx) {
        return "已开启 " + visibleCount(ctx) + "/" + ALL_SPECS.size() + " 个板块";
    }

    /**
     * When "近期热剧" is hidden (or has no items) while "未完待续" remains enabled, "未完待续"
     * expands from a 2-card split block into a full-row horizontal shelf.
     */
    static boolean shouldExpandContinueWatchingFullRow(
            boolean continueWatchingVisible, boolean hotDramasVisible, boolean hasHotDramas) {
        return continueWatchingVisible && (!hotDramasVisible || !hasHotDramas);
    }

    static int maxContinueWatchingCards(boolean fullRow) {
        return fullRow ? FULL_ROW_CONTINUE_WATCHING_LIMIT : COMPACT_CONTINUE_WATCHING_LIMIT;
    }

    static List<String> visibleSectionIds(Set<String> hidden) {
        List<String> out = new ArrayList<>(ALL_SPECS.size());
        for (int i = 0; i < ALL_SPECS.size(); i++) {
            String id = ALL_SPECS.get(i).id;
            if (hidden == null || !hidden.contains(id)) out.add(id);
        }
        return out;
    }
}
