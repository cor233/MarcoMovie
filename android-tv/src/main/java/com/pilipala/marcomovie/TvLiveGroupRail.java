package com.pilipala.marcomovie;

import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Recycled group rail. A stable focus triggers selection only after the configured settle time. */
final class TvLiveGroupRail extends FrameLayout {
    interface Listener {
        void onGroup(int index, boolean enter);
        void onManage();
        boolean onKey(View row, int index, int keyCode, KeyEvent event);
    }

    private final MainActivity a;
    private final Listener listener;
    private final boolean showManage;
    private final long settleMs;
    private final RecyclerView list;
    private final LinearLayoutManager layout;
    private final GroupAdapter adapter = new GroupAdapter();
    private final Runnable settle = this::commitFocusedGroup;
    private final Runnable finishFocus = this::finishPendingFocus;
    private List<LiveCatalog.Group> groups = Collections.emptyList();
    private int active = RecyclerView.NO_POSITION;
    private int pending = RecyclerView.NO_POSITION;
    private int pendingFocus = RecyclerView.NO_POSITION;

    TvLiveGroupRail(MainActivity a, boolean showManage, long settleMs, Listener listener) {
        super(a);
        this.a = a;
        this.showManage = showManage;
        this.settleMs = settleMs;
        this.listener = listener;
        setBackground(TvLiveStyle.rounded(a, TvLiveStyle.RAIL, TvLiveStyle.ROW_RADIUS));
        setDescendantFocusability(FOCUS_AFTER_DESCENDANTS);
        list = new RecyclerView(a);
        list.setItemAnimator(null);
        list.setClipChildren(false);
        list.setClipToPadding(false);
        list.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));
        layout = new LinearLayoutManager(a) {
            @Override
            public void onLayoutCompleted(RecyclerView.State state) {
                super.onLayoutCompleted(state);
                if (pendingFocus != RecyclerView.NO_POSITION) {
                    finishPendingFocus();
                    list.removeCallbacks(finishFocus);
                    if (pendingFocus != RecyclerView.NO_POSITION) list.post(finishFocus);
                }
            }
        };
        list.setLayoutManager(layout);
        list.setAdapter(adapter);
        addView(list, new LayoutParams(-1, -1));
    }

    void submitGroups(List<LiveCatalog.Group> groups, int activeIndex) {
        cancelPending();
        pendingFocus = RecyclerView.NO_POSITION;
        this.groups = new ArrayList<>(groups);
        active = activeIndex;
        adapter.notifyDataSetChanged();
    }

    void setActive(int index) {
        if (index == active) return;
        int previous = active;
        active = index;
        updateCell(previous);
        updateCell(active);
    }

    int getActive() {
        return active;
    }

    void focusActive() {
        focusGroup(active < 0 ? 0 : active);
    }

    void focusGroup(int index) {
        if (index < 0 || index >= adapter.getItemCount()) return;
        pendingFocus = index;
        if (focusAttached(index)) pendingFocus = RecyclerView.NO_POSITION;
        else layout.scrollToPosition(index);
    }

    boolean hasGroupFocus() {
        return list.hasFocus();
    }

    int focusedGroupIndex() {
        if (pendingFocus != RecyclerView.NO_POSITION) return pendingFocus;
        View focused = list.findFocus();
        RecyclerView.ViewHolder holder = focused == null ? null : list.findContainingViewHolder(focused);
        if (holder == null || holder.getBindingAdapterPosition() == RecyclerView.NO_POSITION) return active;
        return holder.getBindingAdapterPosition();
    }

    private void finishPendingFocus() {
        if (pendingFocus != RecyclerView.NO_POSITION && focusAttached(pendingFocus)) {
            pendingFocus = RecyclerView.NO_POSITION;
        }
    }

    private boolean focusAttached(int index) {
        RecyclerView.ViewHolder holder = list.findViewHolderForAdapterPosition(index);
        return holder != null && holder.itemView.requestFocus();
    }

    private void updateCell(int index) {
        if (index < 0) return;
        GroupHolder holder = (GroupHolder) list.findViewHolderForAdapterPosition(index);
        if (holder != null) holder.style();
    }

    private void onGroupFocus(int position, boolean focused) {
        if (!focused) {
            if (pending == position) cancelPending();
            return;
        }
        cancelPending();
        if (position < 0 || position >= groups.size() || position == active) return;
        pending = position;
        if (settleMs == 0L) commitFocusedGroup();
        else postDelayed(settle, settleMs);
    }

    private void commitFocusedGroup() {
        int index = pending;
        pending = RecyclerView.NO_POSITION;
        if (index != RecyclerView.NO_POSITION) listener.onGroup(index, false);
    }

    private boolean rowKey(View row, int position, int key, KeyEvent event) {
        int current = pendingFocus != RecyclerView.NO_POSITION ? pendingFocus : position;
        if (current == RecyclerView.NO_POSITION) return false;
        if (listener.onKey(row, current, key, event)) return true;
        if (key != KeyEvent.KEYCODE_DPAD_UP && key != KeyEvent.KEYCODE_DPAD_DOWN) return false;
        if (event.getAction() == KeyEvent.ACTION_DOWN) {
            int target = current + (key == KeyEvent.KEYCODE_DPAD_UP ? -1 : 1);
            if (target >= 0 && target < adapter.getItemCount()) focusGroup(target);
            else if (event.getRepeatCount() == 0) FocusMotion.nudgeBoundary(a, row, key);
        }
        return true;
    }

    void cancelPending() {
        pending = RecyclerView.NO_POSITION;
        removeCallbacks(settle);
    }

    @Override
    protected void onDetachedFromWindow() {
        cancelPending();
        pendingFocus = RecyclerView.NO_POSITION;
        list.removeCallbacks(finishFocus);
        super.onDetachedFromWindow();
    }

    private final class GroupAdapter extends RecyclerView.Adapter<GroupHolder> {
        GroupAdapter() {
            setHasStableIds(true);
        }

        @Override
        public long getItemId(int position) {
            return position == groups.size() ? LiveOrderPolicy.MANAGE_ID
                    : LiveOrderPolicy.groupId(groups.get(position).name);
        }

        @Override
        public int getItemCount() {
            return groups.size() + (showManage ? 1 : 0);
        }

        @Override
        public GroupHolder onCreateViewHolder(ViewGroup parent, int viewType) {
            return new GroupHolder(a.row());
        }

        @Override
        public void onBindViewHolder(GroupHolder holder, int position) {
            if (position == groups.size()) {
                holder.label.setText("分组管理");
                holder.count.setText("");
                holder.star.setVisibility(GONE);
            } else {
                LiveCatalog.Group group = groups.get(position);
                boolean favorite = LivePreferences.FAVORITES_GROUP_NAME.equals(group.name);
                holder.label.setText(favorite ? "收藏" : group.name);
                holder.count.setText(Integer.toString(group.channels.size()));
                holder.star.setVisibility(favorite ? VISIBLE : GONE);
            }
            holder.style();
        }
    }

    private final class GroupHolder extends RecyclerView.ViewHolder {
        final LinearLayout row;
        final TextView label;
        final TextView count;
        final View marker;
        final TvLiveGlyphs star;

        GroupHolder(LinearLayout row) {
            super(row);
            this.row = row;
            row.setLayoutParams(new RecyclerView.LayoutParams(-1, a.dp(TvLiveStyle.GROUP_HEIGHT)));
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(a.dp(4), 0, a.dp(8), 0);
            row.setId(View.generateViewId());
            row.setFocusable(true);
            row.setFocusableInTouchMode(true);
            row.setClickable(true);
            row.setDescendantFocusability(FOCUS_BLOCK_DESCENDANTS);
            UiCompat.setDefaultFocusHighlightEnabled(row, false);
            FocusMotion.prepare(a, row);
            marker = new View(a);
            marker.setBackground(TvLiveStyle.rounded(a, TvLiveStyle.FOCUS, 2));
            LinearLayout.LayoutParams markerParams = new LinearLayout.LayoutParams(a.dp(3), a.dp(22));
            markerParams.rightMargin = a.dp(5);
            row.addView(marker, markerParams);
            star = new TvLiveGlyphs(a, TvLiveGlyphs.Icon.STAR, TvLiveStyle.FAV);
            LinearLayout.LayoutParams starParams = new LinearLayout.LayoutParams(a.dp(16), a.dp(16));
            starParams.rightMargin = a.dp(4);
            row.addView(star, starParams);
            label = a.text("", TvLiveStyle.T_SUB, TvLiveStyle.TEXT);
            label.setSingleLine();
            label.setEllipsize(TextUtils.TruncateAt.END);
            label.setTextColor(TvLiveStyle.rowTextColors(TvLiveStyle.TEXT));
            row.addView(label, new LinearLayout.LayoutParams(0, -2, 1f));
            count = a.text("", TvLiveStyle.T_CAP, TvLiveStyle.FAINT);
            count.setTextColor(TvLiveStyle.rowTextColors(TvLiveStyle.FAINT));
            LinearLayout.LayoutParams countParams = new LinearLayout.LayoutParams(-2, -2);
            countParams.leftMargin = a.dp(4);
            row.addView(count, countParams);

            FocusMotion.observeEmphasisMidpoint(row, this::paintContent);
            row.setOnFocusChangeListener((view, focused) -> {
                style();
                onGroupFocus(getBindingAdapterPosition(), focused);
            });
            row.setOnClickListener(view -> {
                cancelPending();
                int index = getBindingAdapterPosition();
                if (index == RecyclerView.NO_POSITION) return;
                if (index == groups.size()) listener.onManage();
                else listener.onGroup(index, true);
            });
            row.setOnKeyListener((view, keyCode, event) ->
                    rowKey(view, getBindingAdapterPosition(), keyCode, event));
            style();
        }

        void style() {
            boolean selected = getBindingAdapterPosition() == active && active >= 0;
            boolean focused = row.isFocused();
            marker.setVisibility(selected && !focused ? VISIBLE : INVISIBLE);
            TvLiveStyle.styleControl(a, row, focused, TvLiveStyle.rowBackground(selected));
        }

        private void paintContent(boolean focused) {
            label.setSelected(focused);
            count.setSelected(focused);
            star.setTone(focused ? TvLiveStyle.FOCUS_TEXT : TvLiveStyle.FAV);
        }
    }
}
