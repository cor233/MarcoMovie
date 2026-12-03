package com.pilipala.marcomovie;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;

/**
 * Stable ID-backed Home section visibility & ordering store matching iOS 0.7.7 {@code
 * _buildIosHomeSectionsSettingsBody} (Item 6: 原 1/6/10).
 *
 * <p>Guarantees:
 *
 * <ul>
 *   <li>All 9 Home sections are identified by stable IDs ({@code hero_billboard}, {@code
 *       watch_history}, {@code disc_widescreen_radar}, {@code disc_editorial_picks}, {@code
 *       disc_hot_stream}, {@code disc_mood_capsules}, {@code disc_studio_galleries}, {@code
 *       disc_poster_mosaics}, {@code source_updates}).
 *   <li>Changes take effect immediately upon returning to Home (via {@link #revision()}).
 *   <li>Even when ALL 9 sections are disabled, Home renders a clean recovery card and Settings
 *       remains reachable via both the navigation dock and the Home recovery button.
 * </ul>
 */
final class MobileHomeSections {
    static final String ID_HERO_BILLBOARD = "hero_billboard";
    static final String ID_WATCH_HISTORY = "watch_history";
    static final String ID_WIDESCREEN_RADAR = "disc_widescreen_radar";
    static final String ID_EDITORIAL_PICKS = "disc_editorial_picks";
    static final String ID_HOT_STREAM = "disc_hot_stream";
    static final String ID_MOOD_CAPSULES = "disc_mood_capsules";
    static final String ID_STUDIO_GALLERIES = "disc_studio_galleries";
    static final String ID_POSTER_MOSAICS = "disc_poster_mosaics";
    static final String ID_SOURCE_UPDATES = "source_updates";

    static final List<String> DEFAULT_ORDER =
            Collections.unmodifiableList(
                    Arrays.asList(
                            ID_HERO_BILLBOARD,
                            ID_WATCH_HISTORY,
                            ID_WIDESCREEN_RADAR,
                            ID_EDITORIAL_PICKS,
                            ID_HOT_STREAM,
                            ID_MOOD_CAPSULES,
                            ID_STUDIO_GALLERIES,
                            ID_POSTER_MOSAICS,
                            ID_SOURCE_UPDATES));

    static final List<String> CURATED_IDS =
            Collections.unmodifiableList(
                    Arrays.asList(
                            ID_WIDESCREEN_RADAR,
                            ID_EDITORIAL_PICKS,
                            ID_HOT_STREAM,
                            ID_MOOD_CAPSULES,
                            ID_STUDIO_GALLERIES,
                            ID_POSTER_MOSAICS));

    static final class SectionSpec {
        final String id;
        final String title;
        final String subtitle;

        SectionSpec(String id, String title, String subtitle) {
            this.id = id;
            this.title = title;
            this.subtitle = subtitle;
        }
    }

    static final List<SectionSpec> ALL_SPECS =
            Collections.unmodifiableList(
                    Arrays.asList(
                            new SectionSpec(ID_HERO_BILLBOARD, "精选大图横幅", "首页顶部沉浸式海报错落轮播"),
                            new SectionSpec(ID_WATCH_HISTORY, "继续观看", "最近观影记录一键续播条"),
                            new SectionSpec(ID_WIDESCREEN_RADAR, "光影风向标", "16:9 宽屏精选热榜推荐"),
                            new SectionSpec(ID_EDITORIAL_PICKS, "月度策划 · 藤蔓特辑", "季度与主题策划专题合集"),
                            new SectionSpec(ID_HOT_STREAM, "热播剧影榜", "热门剧集与电影排行片单"),
                            new SectionSpec(ID_MOOD_CAPSULES, "灵感片单", "按心情与场景快速挑片"),
                            new SectionSpec(ID_STUDIO_GALLERIES, "影业档案室", "经典制片厂与系列主题馆"),
                            new SectionSpec(ID_POSTER_MOSAICS, "口碑典藏馆", "高分影评与豆瓣典藏片单"),
                            new SectionSpec(ID_SOURCE_UPDATES, "片源片单", "当前已选片源的分类与最新海报墙")));

    private static final AtomicInteger REVISION = new AtomicInteger(1);

    private MobileHomeSections() {}

    static int revision() {
        return REVISION.get();
    }

    static void bumpRevision() {
        REVISION.incrementAndGet();
    }

    static String titleOf(String id) {
        for (SectionSpec s : ALL_SPECS) {
            if (s.id.equals(id)) return s.title;
        }
        return id == null ? "" : id;
    }

    static Set<String> parseHiddenIds(String raw) {
        Set<String> hidden = new LinkedHashSet<>();
        if (raw == null || raw.trim().isEmpty()) return hidden;
        String t = raw.trim();
        if (t.startsWith("[")) {
            try {
                JSONArray arr = new JSONArray(t);
                for (int i = 0; i < arr.length(); i++) {
                    String id = arr.optString(i, "").trim();
                    if (DEFAULT_ORDER.contains(id)) hidden.add(id);
                }
                return hidden;
            } catch (Exception ignored) {
            }
        }
        for (String part : t.split(",")) {
            String id = part.trim();
            if (DEFAULT_ORDER.contains(id)) hidden.add(id);
        }
        return hidden;
    }

    static String encodeHiddenIds(Set<String> hidden) {
        JSONArray arr = new JSONArray();
        if (hidden != null) {
            for (String id : DEFAULT_ORDER) {
                if (hidden.contains(id)) arr.put(id);
            }
        }
        return arr.toString();
    }

    static boolean isReorderable(String id) {
        return id != null && CURATED_IDS.contains(id);
    }

    static boolean canMoveUp(List<String> order, int idx) {
        if (order == null || idx <= 0 || idx >= order.size()) return false;
        return isReorderable(order.get(idx)) && isReorderable(order.get(idx - 1));
    }

    static boolean canMoveDown(List<String> order, int idx) {
        if (order == null || idx < 0 || idx + 1 >= order.size()) return false;
        return isReorderable(order.get(idx)) && isReorderable(order.get(idx + 1));
    }

    static List<String> parseOrder(String raw) {
        List<String> curatedOrder = new ArrayList<>();
        Set<String> seenCurated = new LinkedHashSet<>();
        if (raw != null && !raw.trim().isEmpty()) {
            for (String part : raw.split(",")) {
                String id = part.trim();
                if (CURATED_IDS.contains(id) && seenCurated.add(id)) {
                    curatedOrder.add(id);
                }
            }
        }
        for (String id : CURATED_IDS) {
            if (seenCurated.add(id)) curatedOrder.add(id);
        }
        // Keep structural fixed sections (hero, history, source_updates) in their real rendered
        // slots while honoring user ordering for every curated section that actually reorders on
        // MobileHomePage.
        List<String> out = new ArrayList<>(DEFAULT_ORDER.size());
        out.add(ID_HERO_BILLBOARD);
        out.add(ID_WATCH_HISTORY);
        out.addAll(curatedOrder);
        out.add(ID_SOURCE_UPDATES);
        return out;
    }

    static String encodeOrder(List<String> order) {
        List<String> norm = parseOrder(order == null ? "" : joinCsv(order));
        return joinCsv(norm);
    }

    private static String joinCsv(List<String> items) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < items.size(); i++) {
            if (i > 0) sb.append(',');
            sb.append(items.get(i));
        }
        return sb.toString();
    }

    static Set<String> loadHidden(Context context) {
        if (context == null) return new LinkedHashSet<>();
        SharedPreferences mobile =
                context.getSharedPreferences(Prefs.MOBILE_FILE, Context.MODE_PRIVATE);
        SharedPreferences main = context.getSharedPreferences(Prefs.FILE, Context.MODE_PRIVATE);
        return loadHiddenFromValues(
                mobile.getString(Prefs.MOBILE_HOME_SECTION_HIDDEN, ""),
                mobile.contains(Prefs.MOBILE_HOME_SECTION_HIDDEN),
                mobile.getBoolean(Prefs.HOME_CAROUSEL, true),
                main.getBoolean(Prefs.MOBILE_SHOW_HISTORY, true));
    }

    /** Pure-JVM helper bridging legacy hero/history booleans with stable section IDs. */
    static Set<String> loadHiddenFromValues(
            String rawHidden,
            boolean hasExplicitHidden,
            boolean legacyHeroOn,
            boolean legacyHistOn) {
        Set<String> hidden = parseHiddenIds(rawHidden);
        if (!hasExplicitHidden) {
            if (!legacyHeroOn) hidden.add(ID_HERO_BILLBOARD);
            if (!legacyHistOn) hidden.add(ID_WATCH_HISTORY);
        } else {
            // Keep legacy switches synchronized if changed directly
            if (!legacyHeroOn) hidden.add(ID_HERO_BILLBOARD);
            if (!legacyHistOn) hidden.add(ID_WATCH_HISTORY);
        }
        return hidden;
    }

    static List<String> loadOrder(Context context) {
        if (context == null) return new ArrayList<>(DEFAULT_ORDER);
        SharedPreferences mobile =
                context.getSharedPreferences(Prefs.MOBILE_FILE, Context.MODE_PRIVATE);
        return parseOrder(mobile.getString(Prefs.MOBILE_HOME_SECTION_ORDER, ""));
    }

    static boolean isVisible(Context context, String sectionId) {
        return !loadHidden(context).contains(sectionId);
    }

    static List<String> visibleCuratedIds(Context context) {
        Set<String> hidden = loadHidden(context);
        List<String> order = loadOrder(context);
        List<String> out = new ArrayList<>();
        for (String id : order) {
            if (CURATED_IDS.contains(id) && !hidden.contains(id)) {
                out.add(id);
            }
        }
        return out;
    }

    static boolean areAllHidden(Context context, boolean hasActiveSource) {
        Set<String> hidden = loadHidden(context);
        for (String id : DEFAULT_ORDER) {
            if (ID_SOURCE_UPDATES.equals(id) && !hasActiveSource) continue;
            if (!hidden.contains(id)) return false;
        }
        return true;
    }

    static int visibleCount(Context context) {
        return Math.max(0, DEFAULT_ORDER.size() - loadHidden(context).size());
    }

    static void setVisible(Context context, String sectionId, boolean visible) {
        if (context == null || !DEFAULT_ORDER.contains(sectionId)) return;
        Set<String> hidden = loadHidden(context);
        if (visible) hidden.remove(sectionId);
        else hidden.add(sectionId);
        saveHidden(context, hidden);
    }

    static void saveHidden(Context context, Set<String> hidden) {
        if (context == null) return;
        Set<String> clean =
                hidden == null ? new LinkedHashSet<String>() : new LinkedHashSet<>(hidden);
        SharedPreferences mobile =
                context.getSharedPreferences(Prefs.MOBILE_FILE, Context.MODE_PRIVATE);
        SharedPreferences main = context.getSharedPreferences(Prefs.FILE, Context.MODE_PRIVATE);
        mobile.edit()
                .putString(Prefs.MOBILE_HOME_SECTION_HIDDEN, encodeHiddenIds(clean))
                .putBoolean(Prefs.HOME_CAROUSEL, !clean.contains(ID_HERO_BILLBOARD))
                .apply();
        main.edit()
                .putBoolean(Prefs.MOBILE_SHOW_HISTORY, !clean.contains(ID_WATCH_HISTORY))
                .apply();
        bumpRevision();
    }

    static void saveOrder(Context context, List<String> order) {
        if (context == null) return;
        context.getSharedPreferences(Prefs.MOBILE_FILE, Context.MODE_PRIVATE)
                .edit()
                .putString(Prefs.MOBILE_HOME_SECTION_ORDER, encodeOrder(order))
                .apply();
        bumpRevision();
    }

    static void resetDefaults(Context context) {
        saveHidden(context, Collections.<String>emptySet());
        saveOrder(context, DEFAULT_ORDER);
    }

    static boolean reorderCuratedSlot(List<String> curatedIds, int fromIdx, int toIdx) {
        if (curatedIds == null
                || fromIdx < 0
                || toIdx < 0
                || fromIdx >= curatedIds.size()
                || toIdx >= curatedIds.size()
                || fromIdx == toIdx) {
            return false;
        }
        String moved = curatedIds.remove(fromIdx);
        curatedIds.add(toIdx, moved);
        return true;
    }

    static int hitTestCapsuleSlot(
            float x, float y, int[] lefts, int[] tops, int[] rights, int[] bottoms) {
        if (lefts == null
                || tops == null
                || rights == null
                || bottoms == null
                || lefts.length == 0) {
            return -1;
        }
        int n =
                Math.min(
                        Math.min(lefts.length, tops.length),
                        Math.min(rights.length, bottoms.length));
        for (int i = 0; i < n; i++) {
            if (x >= lefts[i] && x <= rights[i] && y >= tops[i] && y <= bottoms[i]) {
                return i;
            }
        }
        return -1;
    }

    /** Interactive capsule-style Home section manager (tap to toggle, press & drag to reorder). */
    static void showSettingsSheet(final MainActivity a, final Runnable onChanged) {
        if (a == null || a.isFinishing()) return;
        final MobileTheme.Palette p = MobileTheme.of(a);
        final Set<String> hidden = loadHidden(a);
        final List<String> order = loadOrder(a);
        final List<String> curatedOrder = new ArrayList<>();
        for (String id : order) {
            if (isReorderable(id) && !curatedOrder.contains(id)) curatedOrder.add(id);
        }
        for (String id : CURATED_IDS) {
            if (!curatedOrder.contains(id)) curatedOrder.add(id);
        }

        final LinearLayout box = a.vertical();
        box.setPadding(a.dp(2), a.dp(4), a.dp(2), a.dp(8));

        TextView intro = a.text("轻点胶囊即可开关首页专题；长按专题胶囊并拖动，可自由调整显示顺序。", 12f, p.textSecondary);
        intro.setLineSpacing(a.dp(2), 1f);
        box.addView(intro);
        a.gap(box, 10);

        TextView fixedLbl = a.text("基础模块", 12f, p.textSecondary);
        fixedLbl.setTypeface(null, Typeface.BOLD);
        box.addView(fixedLbl);
        a.gap(box, 6);

        final LinearLayout fixedWrap = a.row();
        box.addView(fixedWrap, new LinearLayout.LayoutParams(-1, -2));
        a.gap(box, 12);

        TextView curatedLbl = a.text("精选专题（按住拖动排序）", 12f, p.textSecondary);
        curatedLbl.setTypeface(null, Typeface.BOLD);
        box.addView(curatedLbl);
        a.gap(box, 6);

        final FrameLayout curatedStage = new FrameLayout(a);
        final LinearLayout curatedGrid = a.vertical();
        curatedStage.addView(curatedGrid, new FrameLayout.LayoutParams(-1, -2));
        box.addView(curatedStage, new LinearLayout.LayoutParams(-1, -2));

        final Runnable[] rebuild = new Runnable[1];
        rebuild[0] =
                () -> {
                    fixedWrap.removeAllViews();
                    String[] fixedIds = {ID_HERO_BILLBOARD, ID_WATCH_HISTORY, ID_SOURCE_UPDATES};
                    for (int i = 0; i < fixedIds.length; i++) {
                        final String fid = fixedIds[i];
                        SectionSpec spec = findSpec(fid);
                        final boolean on = !hidden.contains(fid);
                        LinearLayout cap = buildSectionCapsule(a, p, spec.title, on, false, false);
                        MobileMotion.bindPress(cap, 0.94f);
                        cap.setOnClickListener(
                                v -> {
                                    if (hidden.contains(fid)) hidden.remove(fid);
                                    else hidden.add(fid);
                                    saveHidden(a, hidden);
                                    rebuild[0].run();
                                    if (onChanged != null) onChanged.run();
                                });
                        LinearLayout.LayoutParams flp = new LinearLayout.LayoutParams(0, -2, 1f);
                        if (i + 1 < fixedIds.length) flp.rightMargin = a.dp(6);
                        fixedWrap.addView(cap, flp);
                    }

                    curatedGrid.removeAllViews();
                    final View[] slots = new View[curatedOrder.size()];
                    LinearLayout gridRow = null;
                    int cols = 2;
                    for (int i = 0; i < curatedOrder.size(); i++) {
                        final int slotIdx = i;
                        final String id = curatedOrder.get(i);
                        SectionSpec spec = findSpec(id);
                        final boolean on = !hidden.contains(id);
                        if (gridRow == null || (i % cols) == 0) {
                            gridRow = a.row();
                            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
                            rlp.bottomMargin = a.dp(8);
                            curatedGrid.addView(gridRow, rlp);
                        }
                        final LinearLayout capsule =
                                buildSectionCapsule(a, p, spec.title, on, true, false);
                        slots[slotIdx] = capsule;
                        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1f);
                        if ((i % cols) + 1 < cols) clp.rightMargin = a.dp(8);
                        gridRow.addView(capsule, clp);

                        final boolean[] dragging = {false};
                        final boolean[] movedOut = {false};
                        final float[] downPos = new float[2];
                        final int[] dragSlot = {slotIdx};
                        final int touchSlop = ViewConfiguration.get(a).getScaledTouchSlop();
                        final Runnable[] longPressArm = new Runnable[1];

                        capsule.setOnTouchListener(
                                (v, ev) -> {
                                    int action = ev.getActionMasked();
                                    ViewParent vp = v.getParent();
                                    if (action == MotionEvent.ACTION_DOWN) {
                                        dragging[0] = false;
                                        movedOut[0] = false;
                                        dragSlot[0] = slotIdx;
                                        downPos[0] = ev.getRawX();
                                        downPos[1] = ev.getRawY();
                                        longPressArm[0] =
                                                () -> {
                                                    dragging[0] = true;
                                                    if (vp != null) {
                                                        vp.requestDisallowInterceptTouchEvent(true);
                                                    }
                                                    curatedStage.requestDisallowInterceptTouchEvent(
                                                            true);
                                                    v.performHapticFeedback(
                                                            HapticFeedbackConstants.LONG_PRESS);
                                                    applyCapsuleActiveStyle(
                                                            a, capsule, p, on, true);
                                                    capsule.setScaleX(1.04f);
                                                    capsule.setScaleY(1.04f);
                                                    UiCompat.setElevation(capsule, a.dp(8));
                                                };
                                        v.postDelayed(longPressArm[0], 170L);
                                        return true;
                                    }
                                    if (action == MotionEvent.ACTION_MOVE) {
                                        float dx = ev.getRawX() - downPos[0];
                                        float dy = ev.getRawY() - downPos[1];
                                        if (!dragging[0]) {
                                            if (dx * dx + dy * dy > touchSlop * touchSlop) {
                                                movedOut[0] = true;
                                                if (longPressArm[0] != null) {
                                                    v.removeCallbacks(longPressArm[0]);
                                                }
                                            }
                                            return true;
                                        }
                                        int[] stageLoc = new int[2];
                                        curatedStage.getLocationOnScreen(stageLoc);
                                        float localX = ev.getRawX() - stageLoc[0];
                                        float localY = ev.getRawY() - stageLoc[1];
                                        int count = slots.length;
                                        int[] lefts = new int[count];
                                        int[] tops = new int[count];
                                        int[] rights = new int[count];
                                        int[] bottoms = new int[count];
                                        for (int k = 0; k < count; k++) {
                                            View sk = slots[k];
                                            if (sk == null) continue;
                                            int[] sl = new int[2];
                                            sk.getLocationOnScreen(sl);
                                            lefts[k] = sl[0] - stageLoc[0];
                                            tops[k] = sl[1] - stageLoc[1];
                                            rights[k] = lefts[k] + sk.getWidth();
                                            bottoms[k] = tops[k] + sk.getHeight();
                                        }
                                        int hit =
                                                hitTestCapsuleSlot(
                                                        localX, localY, lefts, tops, rights,
                                                        bottoms);
                                        if (hit >= 0 && hit != dragSlot[0]) {
                                            if (reorderCuratedSlot(
                                                    curatedOrder, dragSlot[0], hit)) {
                                                dragSlot[0] = hit;
                                                v.performHapticFeedback(
                                                        HapticFeedbackConstants.CLOCK_TICK);
                                                order.clear();
                                                order.add(ID_HERO_BILLBOARD);
                                                order.add(ID_WATCH_HISTORY);
                                                order.addAll(curatedOrder);
                                                order.add(ID_SOURCE_UPDATES);
                                                saveOrder(a, order);
                                                rebuild[0].run();
                                                if (onChanged != null) onChanged.run();
                                            }
                                        }
                                        return true;
                                    }
                                    if (action == MotionEvent.ACTION_UP
                                            || action == MotionEvent.ACTION_CANCEL) {
                                        if (longPressArm[0] != null) {
                                            v.removeCallbacks(longPressArm[0]);
                                        }
                                        curatedStage.requestDisallowInterceptTouchEvent(false);
                                        if (dragging[0]) {
                                            dragging[0] = false;
                                            capsule.setScaleX(1f);
                                            capsule.setScaleY(1f);
                                            UiCompat.setElevation(capsule, 0f);
                                            applyCapsuleActiveStyle(a, capsule, p, on, false);
                                            return true;
                                        }
                                        if (action == MotionEvent.ACTION_UP && !movedOut[0]) {
                                            if (hidden.contains(id)) hidden.remove(id);
                                            else hidden.add(id);
                                            saveHidden(a, hidden);
                                            rebuild[0].run();
                                            if (onChanged != null) onChanged.run();
                                        }
                                        return true;
                                    }
                                    return false;
                                });
                    }
                    if (gridRow != null && (curatedOrder.size() % cols) != 0) {
                        gridRow.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));
                    }
                };
        rebuild[0].run();

        a.gap(box, 6);
        LinearLayout quickRow = a.row();
        TextView allOn = buildFooterBtn(a, p, "全部开启", false);
        allOn.setOnClickListener(
                v -> {
                    hidden.clear();
                    saveHidden(a, hidden);
                    rebuild[0].run();
                    if (onChanged != null) onChanged.run();
                });
        LinearLayout.LayoutParams q1 = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        q1.rightMargin = a.dp(6);
        quickRow.addView(allOn, q1);

        TextView allOff = buildFooterBtn(a, p, "全部关闭", false);
        allOff.setOnClickListener(
                v -> {
                    hidden.clear();
                    hidden.addAll(DEFAULT_ORDER);
                    saveHidden(a, hidden);
                    rebuild[0].run();
                    if (onChanged != null) onChanged.run();
                });
        LinearLayout.LayoutParams q2 = new LinearLayout.LayoutParams(0, a.dp(38), 1f);
        q2.rightMargin = a.dp(6);
        quickRow.addView(allOff, q2);

        TextView resetBtn = buildFooterBtn(a, p, "恢复默认", true);
        resetBtn.setOnClickListener(
                v -> {
                    hidden.clear();
                    curatedOrder.clear();
                    curatedOrder.addAll(CURATED_IDS);
                    order.clear();
                    order.addAll(DEFAULT_ORDER);
                    resetDefaults(a);
                    rebuild[0].run();
                    if (onChanged != null) onChanged.run();
                });
        quickRow.addView(resetBtn, new LinearLayout.LayoutParams(0, a.dp(38), 1f));
        box.addView(quickRow, new LinearLayout.LayoutParams(-1, -2));

        MobileBottomSheet.showCustom(a, "首页专题显示与排序", box, null);
    }

    private static LinearLayout buildSectionCapsule(
            MainActivity a,
            MobileTheme.Palette p,
            String title,
            boolean enabled,
            boolean draggable,
            boolean dragging) {
        LinearLayout cap = a.row();
        cap.setGravity(Gravity.CENTER_VERTICAL);
        cap.setPadding(a.dp(12), a.dp(9), a.dp(11), a.dp(9));

        if (draggable) {
            MobileIcons.IconView grip =
                    MobileIcons.create(
                            a, MobileIcons.IC_MENU, 13f, enabled ? p.accent : p.textTertiary);
            LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(a.dp(13), a.dp(13));
            glp.rightMargin = a.dp(6);
            cap.addView(grip, glp);
        }

        TextView tv = a.text(title, 12.5f, enabled ? p.textPrimary : p.textSecondary);
        tv.setTypeface(null, enabled ? Typeface.BOLD : Typeface.NORMAL);
        tv.setSingleLine(true);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        cap.addView(tv, new LinearLayout.LayoutParams(0, -2, 1f));

        View dot = new View(a);
        dot.setBackground(
                a.bg(enabled ? p.accent : MobileTheme.withAlpha(p.textTertiary, 0x44), 999));
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(a.dp(7), a.dp(7));
        dlp.leftMargin = a.dp(6);
        cap.addView(dot, dlp);

        applyCapsuleActiveStyle(a, cap, p, enabled, dragging);
        return cap;
    }

    private static void applyCapsuleActiveStyle(
            MainActivity a,
            LinearLayout cap,
            MobileTheme.Palette p,
            boolean enabled,
            boolean dragging) {
        GradientDrawable bg =
                a.bg(
                        dragging
                                ? MobileTheme.withAlpha(p.accent, 0x38)
                                : (enabled
                                        ? MobileTheme.withAlpha(p.accent, p.isDark ? 0x26 : 0x16)
                                        : p.bgSubtle),
                        999);
        if (dragging || enabled) {
            bg.setStroke(a.dp(dragging ? 1.5f : 1.0f), p.accent);
        } else {
            bg.setStroke(MobileTheme.hairlinePx(a), p.hairline);
        }
        cap.setBackground(bg);
    }

    private static SectionSpec findSpec(String id) {
        for (SectionSpec s : ALL_SPECS) {
            if (s.id.equals(id)) return s;
        }
        return new SectionSpec(id, id, "");
    }

    private static TextView buildFooterBtn(
            MainActivity a, MobileTheme.Palette p, String text, boolean primary) {
        TextView tv = a.text(text, 12.5f, primary ? p.accentOnFill : p.textPrimary);
        tv.setTypeface(null, Typeface.BOLD);
        tv.setGravity(Gravity.CENTER);
        tv.setSingleLine(true);
        tv.setBackground(primary ? MobileTheme.accentPillBg(a, 999) : MobileTheme.subtleBg(a, 999));
        MobileMotion.bindPress(tv, 0.95f);
        return tv;
    }
}
