package com.pilipala.marcomovie;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/** Shared live channel and group actions for the guide and playback drawer. */
final class TvLiveChannelActions {
    private TvLiveChannelActions() {}

    static boolean canReorder(LiveCatalog.Group group) {
        return group != null
                && group.name != null
                && !group.name.trim().isEmpty()
                && !LivePreferences.SEARCH_GROUP_NAME.equals(group.name)
                && !group.channels.isEmpty();
    }

    static boolean canHide(LiveCatalog.Group group) {
        return canReorder(group) && !LivePreferences.FAVORITES_GROUP_NAME.equals(group.name);
    }

    static boolean toggleFavorite(MainActivity a, LiveCatalog.Channel channel) {
        boolean favorite = LivePreferences.toggleFavorite(a, channel);
        a.toast(favorite ? "已收藏：" + channel.name : "已取消收藏：" + channel.name);
        return favorite;
    }

    static int reorder(MainActivity a, LiveCatalog.Group group, int position, String operation) {
        if (!canReorder(group) || position < 0 || position >= group.channels.size()) return position;
        return LivePreferences.reorderChannel(a, group.name, group.channels, position, operation);
    }

    static void showQrOrder(
            MainActivity a, LiveCatalog.Catalog catalog, LiveCatalog.Group group,
            boolean playableOnly, Runnable onChanged) {
        if (!canReorder(group)) {
            a.toast("当前分组不支持扫码排台");
            return;
        }
        TvLiveChannelDrawer.showOrderQrDialog(
                a, group.name, group.channels,
                TvLiveChannelDrawer.defaultGroupChannels(a, catalog, group.name, playableOnly),
                onChanged);
    }

    static void showMenu(
            MainActivity a, LiveCatalog.Catalog catalog, LiveCatalog.Group group,
            ChannelVm row, int position, boolean reordering, boolean playableOnly,
            Runnable onChanged, Runnable toggleReorder, Runnable afterReset,
            Runnable chooseLines, Runnable hideGroup) {
        if (row == null) return;
        List<String> labels = new ArrayList<>();
        List<Runnable> actions = new ArrayList<>();
        labels.add(row.favorite ? "取消收藏此频道" : "收藏此频道");
        actions.add(() -> {
            toggleFavorite(a, row.channel);
            onChanged.run();
        });
        if (row.lineCount > 1 && chooseLines != null) {
            labels.add("选择播放线路（共 " + row.lineCount + " 条）");
            actions.add(chooseLines);
        }
        if (canReorder(group)) {
            labels.add(reordering ? "完成频道排台" : "调整频道顺序");
            actions.add(toggleReorder);
            labels.add("置顶此频道");
            actions.add(() -> {
                reorder(a, group, position, LivePreferences.ORDER_TOP);
                onChanged.run();
            });
            labels.add("置底此频道");
            actions.add(() -> {
                reorder(a, group, position, LivePreferences.ORDER_BOTTOM);
                onChanged.run();
            });
            labels.add("手机扫码排台");
            actions.add(() -> showQrOrder(a, catalog, group, playableOnly, onChanged));
            labels.add("恢复本组默认排序");
            actions.add(() -> {
                reorder(a, group, position, LivePreferences.ORDER_RESET);
                a.toast("已恢复「" + group.name + "」默认排序");
                afterReset.run();
            });
        }
        if (canHide(group) && hideGroup != null) {
            labels.add("隐藏分组「" + group.name + "」");
            actions.add(hideGroup);
        }
        new AppDialog.Builder(a)
                .setTitle(row.name)
                .setItems(labels.toArray(new String[0]), (dialog, which) -> {
                    if (which >= 0 && which < actions.size()) actions.get(which).run();
                })
                .setNegativeButton("取消", null)
                .show();
    }

    static void confirmHide(MainActivity a, LiveCatalog.Group group, Runnable onChanged) {
        if (!canHide(group)) return;
        new AppDialog.Builder(a)
                .setTitle("隐藏分组「" + group.name + "」？")
                .setMessage("可以在分组管理中恢复显示。")
                .setNegativeButton("取消", null)
                .setPositiveButton("隐藏分组", (dialog, which) -> {
                    LivePreferences.toggleBlockedGroup(a, group.name);
                    a.toast("已隐藏分组：" + group.name);
                    onChanged.run();
                })
                .show();
    }

    static void showGroupManager(MainActivity a, LiveCatalog.Catalog catalog, Runnable onChanged) {
        if (catalog == null || catalog.groups.isEmpty()) {
            a.toast("当前直播源暂无可管理的分组");
            return;
        }
        List<LiveCatalog.Group> groups = new ArrayList<>();
        for (LiveCatalog.Group group : catalog.groups) {
            if (canHide(group)) groups.add(group);
        }
        if (groups.isEmpty()) {
            a.toast("当前直播源暂无可管理的分组");
            return;
        }
        Set<String> hidden = LivePreferences.loadBlockedGroups(a);
        String[] labels = new String[groups.size()];
        for (int i = 0; i < groups.size(); i++) {
            LiveCatalog.Group group = groups.get(i);
            labels[i] = group.name + "（" + group.channels.size() + "） · "
                    + (hidden.contains(group.name) ? "已隐藏" : "显示");
        }
        AppDialog.Builder builder = new AppDialog.Builder(a)
                .setTitle("分组管理")
                .setItems(labels, (dialog, which) -> {
                    if (which < 0 || which >= groups.size()) return;
                    String group = groups.get(which).name;
                    boolean nowHidden = LivePreferences.toggleBlockedGroup(a, group);
                    a.toast((nowHidden ? "已隐藏分组：" : "已恢复显示：") + group);
                    onChanged.run();
                })
                .setNegativeButton("完成", null);
        if (!hidden.isEmpty()) {
            builder.setNeutralButton("全部恢复显示", (dialog, which) -> {
                LivePreferences.clearBlockedGroups(a);
                onChanged.run();
            });
        }
        builder.show();
    }
}
