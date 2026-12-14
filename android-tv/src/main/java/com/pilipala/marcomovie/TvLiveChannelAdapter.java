package com.pilipala.marcomovie;

import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.Future;

/** A recycled channel list with snapshots prepared off the UI thread. */
final class TvLiveChannelAdapter extends RecyclerView.Adapter<TvLiveChannelAdapter.Holder> {
    private static final Object NUMBER_PAYLOAD = new Object();

    interface Listener {
        void onFocus(ChannelVm row, int position);
        default void onBlur() {}
        default void onProgrammeChanged(ChannelVm row) {}
        void onPlay(ChannelVm row, int position);
        boolean onKey(View view, ChannelVm row, int position, int keyCode, KeyEvent event);
        void onMenu(ChannelVm row, int position);
    }

    private final MainActivity a;
    private final boolean compact;
    private final Listener listener;
    private final Runnable finishFocus = this::finishPendingFocus;
    private final Runnable saveOrder = this::flushOrder;
    private final Runnable refreshMinute = this::refreshVisibleProgrammes;
    private String dirtyGroup;
    private List<ChannelVm> rows = Collections.emptyList();
    private List<LiveCatalog.Channel> channels = Collections.emptyList();
    private List<LiveCatalog.Channel> tuneOrder = Collections.emptyList();
    private Set<String> favorites = Collections.emptySet();
    private LiveEpgService.Guide guide;
    private LiveCatalog.Channel playing;
    private boolean selectedGroup;
    private String reorderKey = "";
    private Set<LiveCatalog.Channel> fixedNumbers = Collections.emptySet();
    private Future<?> work;
    private int loadTicket;
    private int pendingFocus = RecyclerView.NO_POSITION;
    private boolean centerOnFirstLayout;
    private RecyclerView list;
    private LinearLayoutManager layout;

    TvLiveChannelAdapter(MainActivity a, boolean compact, Listener listener) {
        this.a = a;
        this.compact = compact;
        this.listener = listener;
        setHasStableIds(true);
    }

    RecyclerView createList() {
        list = new RecyclerView(a);
        list.setClipToPadding(false);
        list.setClipChildren(false);
        list.setClipToOutline(true);
        list.setItemAnimator(null);
        list.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        layout = new LinearLayoutManager(a) {
            @Override
            public void onLayoutChildren(RecyclerView.Recycler recycler, RecyclerView.State state) {
                if (centerOnFirstLayout && !state.isPreLayout()) {
                    centerOnFirstLayout = false;
                    scrollToPositionWithOffset(pendingFocus, centeredOffset(getHeight()));
                }
                super.onLayoutChildren(recycler, state);
            }

            @Override
            public void onLayoutCompleted(RecyclerView.State state) {
                super.onLayoutCompleted(state);
                if (pendingFocus != RecyclerView.NO_POSITION && list != null) {
                    finishPendingFocus();
                    list.removeCallbacks(finishFocus);
                    if (pendingFocus != RecyclerView.NO_POSITION) list.post(finishFocus);
                }
            }
        };
        list.setLayoutManager(layout);
        list.setAdapter(this);
        list.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewAttachedToWindow(View view) {
                scheduleMinute();
            }

            @Override public void onViewDetachedFromWindow(View view) {
                a.ui.removeCallbacks(refreshMinute);
            }
        });
        return list;
    }

    private void scheduleMinute() {
        a.ui.removeCallbacks(refreshMinute);
        if (list.isAttachedToWindow()) {
            a.ui.postDelayed(refreshMinute, ChannelVm.nextMinuteDelay(System.currentTimeMillis()));
        }
    }

    private ChannelVm currentProgrammeAt(int position, long now) {
        ChannelVm row = rows.get(position);
        ChannelVm refreshed = row.refreshProgrammes(guide, now);
        if (refreshed != row) rows.set(position, refreshed);
        return refreshed;
    }

    private void refreshVisibleProgrammes() {
        long now = System.currentTimeMillis();
        if (guide != null) for (int i = 0; i < list.getChildCount(); i++) {
            RecyclerView.ViewHolder child = list.getChildViewHolder(list.getChildAt(i));
            int position = child.getBindingAdapterPosition();
            if (!(child instanceof Holder) || rowAt(position) == null) continue;
            ChannelVm previous = rowAt(position);
            ChannelVm row = currentProgrammeAt(position, now);
            if (row != previous) {
                ((Holder) child).row.bindProgramme(row);
                listener.onProgrammeChanged(row);
            }
        }
        scheduleMinute();
    }

    void prepareCompactRows() {
        RecyclerView.RecycledViewPool pool = list.getRecycledViewPool();
        int visibleRows = 1 + a.getWindow().getDecorView().getHeight()
                / a.dp(TvLiveStyle.COMPACT_ROW_HEIGHT);
        int count = Math.min(visibleRows, 16);
        pool.setMaxRecycledViews(0, count);
        for (int i = 0; i < count; i++) pool.putRecycledView(createViewHolder(list, 0));
    }

    void submit(
            List<LiveCatalog.Channel> channels, List<LiveCatalog.Channel> tuneOrder,
            Set<String> favorites, LiveEpgService.Guide guide, LiveCatalog.Channel playing,
            boolean selectedGroup, Runnable onBound) {
        flushOrder();
        this.channels = new ArrayList<>(channels);
        this.tuneOrder = new ArrayList<>(tuneOrder);
        this.favorites = new HashSet<>(favorites);
        this.guide = guide;
        this.playing = playing;
        this.selectedGroup = selectedGroup;
        buildRows(onBound);
    }

    void updateGuide(LiveEpgService.Guide guide, Runnable onBound) {
        this.guide = guide;
        buildRows(onBound);
    }

    void submitPrepared(List<ChannelVm> rows, LiveCatalog.Channel playing, LiveEpgService.Guide guide,
            Runnable onBound) {
        cancelPending();
        this.playing = playing;
        this.guide = guide;
        this.rows = new ArrayList<>(rows);
        notifyDataSetChanged();
        onBound.run();
    }

    private void buildRows(Runnable onBound) {
        cancelPending();
        final int ticket = loadTicket;
        final List<LiveCatalog.Channel> group = channels;
        final List<LiveCatalog.Channel> order = tuneOrder;
        final Set<String> favoriteSnapshot = favorites;
        final LiveEpgService.Guide guideSnapshot = guide;
        work = a.pageWorker.submit(() -> {
            List<ChannelVm> next =
                    ChannelVm.build(group, order, favoriteSnapshot, guideSnapshot, System.currentTimeMillis());
            if (Thread.currentThread().isInterrupted()) return;
            a.ui.post(() -> {
                if (ticket != loadTicket || a.isFinishing()) return;
                rows = new ArrayList<>(next);
                work = null;
                notifyDataSetChanged();
                if (onBound != null) onBound.run();
            });
        });
    }

    void cancelPending() {
        loadTicket++;
        pendingFocus = RecyclerView.NO_POSITION;
        centerOnFirstLayout = false;
        if (list != null) list.removeCallbacks(finishFocus);
        if (work != null) {
            work.cancel(false);
            work = null;
        }
    }

    boolean hasListFocus() {
        return list != null && list.hasFocus();
    }

    boolean moveInGroup(LiveCatalog.Group group, int position, int direction) {
        if (rows.size() != group.channels.size() || rowAt(position) == null
                || rowAt(position).channel != group.channels.get(position)) return false;
        int target = LiveOrderPolicy.moveAdjacent(rows, position, direction);
        if (target < 0) return false;
        cancelPending();
        java.util.Collections.swap(group.channels, position, target);
        ChannelVm.renumberMovedRows(rows, position, target,
                LiveSession.FAVORITES_GROUP_NAME.equals(group.name) ? Collections.emptySet() : fixedNumbers);
        if (a.pendingLiveOrderSave != null && a.pendingLiveOrderSave != saveOrder) a.pendingLiveOrderSave.run();
        dirtyGroup = group.name;
        a.pendingLiveOrderSave = saveOrder;
        notifyItemMoved(position, target);
        notifyItemChanged(position, NUMBER_PAYLOAD);
        notifyItemChanged(target, NUMBER_PAYLOAD);
        pendingFocus = target;
        int first = layout.findFirstCompletelyVisibleItemPosition();
        int last = layout.findLastCompletelyVisibleItemPosition();
        if (first == RecyclerView.NO_POSITION || target < first || target > last) layout.scrollToPosition(target);
        a.ui.removeCallbacks(saveOrder);
        a.ui.postDelayed(saveOrder, LiveOrderPolicy.SAVE_DELAY_MS);
        return true;
    }

    void flushOrder() {
        if (dirtyGroup == null) return;
        a.ui.removeCallbacks(saveOrder);
        List<String> keys = new ArrayList<>(rows.size());
        for (ChannelVm row : rows) keys.add(row.channelOrderKey);
        LivePreferences.setGroupCustomOrderKeys(a, dirtyGroup, keys);
        dirtyGroup = null;
        if (a.pendingLiveOrderSave == saveOrder) a.pendingLiveOrderSave = null;
    }

    @Override
    public void onDetachedFromRecyclerView(RecyclerView recyclerView) {
        flushOrder();
        cancelPending();
        super.onDetachedFromRecyclerView(recyclerView);
    }

    ChannelVm rowAt(int index) {
        return index >= 0 && index < rows.size() ? rows.get(index) : null;
    }

    int indexForKey(String orderKey) {
        if (orderKey == null || orderKey.isEmpty()) return RecyclerView.NO_POSITION;
        for (int i = 0; i < rows.size(); i++) {
            if (orderKey.equals(rows.get(i).channelOrderKey)) return i;
        }
        return RecyclerView.NO_POSITION;
    }

    int indexForChannel(LiveCatalog.Channel channel) {
        if (channel == null) return RecyclerView.NO_POSITION;
        for (int i = 0; i < rows.size(); i++) {
            if (rows.get(i).channel == channel) return i;
        }
        return RecyclerView.NO_POSITION;
    }

    void focusChannel(int position, boolean center) {
        if (list == null || rowAt(position) == null) return;
        pendingFocus = position;
        if (!center && focusAttached(position)) {
            pendingFocus = RecyclerView.NO_POSITION;
            return;
        }
        centerOnFirstLayout = center && list.getHeight() == 0;
        int offset = center ? centeredOffset(list.getHeight()) : 0;
        layout.scrollToPositionWithOffset(position, offset);
    }

    private int centeredOffset(int viewportHeight) {
        int rowHeight = a.dp(compact ? TvLiveStyle.COMPACT_ROW_HEIGHT : TvLiveStyle.ROW_HEIGHT);
        return Math.max(0, (viewportHeight - rowHeight) / 2);
    }

    private void finishPendingFocus() {
        if (pendingFocus != RecyclerView.NO_POSITION && focusAttached(pendingFocus)) {
            pendingFocus = RecyclerView.NO_POSITION;
        }
    }

    private boolean focusAttached(int position) {
        RecyclerView.ViewHolder holder = list.findViewHolderForAdapterPosition(position);
        return holder != null && holder.itemView.requestFocus();
    }

    void setReorderKey(String key) {
        String previous = reorderKey;
        reorderKey = key == null ? "" : key;
        fixedNumbers = reorderKey.isEmpty() || a.liveSession == null ? Collections.emptySet()
                : a.liveSession.numbersAssignedInFavorites();
        updateReorderBorder(previous);
        updateReorderBorder(reorderKey);
    }

    private void updateReorderBorder(String key) {
        if (list == null) return;
        int position = indexForKey(key);
        if (position == RecyclerView.NO_POSITION) return;
        Holder holder = (Holder) list.findViewHolderForAdapterPosition(position);
        if (holder != null) holder.row.setReordering(key.equals(reorderKey));
    }

    @Override
    public int getItemCount() {
        return rows.size();
    }

    @Override
    public long getItemId(int position) {
        String key = rows.get(position).channelOrderKey;
        long hash = 0xcbf29ce484222325L;
        for (int i = 0; i < key.length(); i++) {
            hash = (hash ^ key.charAt(i)) * 0x100000001b3L;
        }
        return hash == RecyclerView.NO_ID ? Long.MIN_VALUE : hash;
    }

    @Override
    public Holder onCreateViewHolder(ViewGroup parent, int viewType) {
        TvLiveChannelRowView row = new TvLiveChannelRowView(a, compact);
        int height = a.dp(compact ? TvLiveStyle.COMPACT_ROW_HEIGHT : TvLiveStyle.ROW_HEIGHT);
        row.setLayoutParams(new RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, height));
        if (compact) row.setTag("drawer-channel");
        else row.setTag("v17-live-channel");
        return new Holder(row);
    }

    @Override
    public void onBindViewHolder(Holder holder, int position) {
        ChannelVm vm = currentProgrammeAt(position, System.currentTimeMillis());
        holder.row.bind(vm, vm.channel == playing, selectedGroup);
        holder.row.setReordering(!reorderKey.isEmpty() && reorderKey.equals(vm.channelOrderKey));
    }

    @Override
    public void onBindViewHolder(Holder holder, int position, List<Object> payloads) {
        if (!payloads.isEmpty()) {
            holder.row.bindNumber(rows.get(position));
            return;
        }
        onBindViewHolder(holder, position);
    }

    @Override
    public void onViewRecycled(Holder holder) {
        holder.row.recycle();
    }

    final class Holder extends RecyclerView.ViewHolder {
        final TvLiveChannelRowView row;

        Holder(TvLiveChannelRowView row) {
            super(row);
            this.row = row;
            row.setRowFocusListener((view, focused) -> {
                int position = getBindingAdapterPosition();
                ChannelVm vm = rowAt(position);
                if (!focused) listener.onBlur();
                else if (vm != null) listener.onFocus(vm, position);
            });
            row.setOnClickListener(view -> {
                int position = getBindingAdapterPosition();
                ChannelVm vm = rowAt(position);
                if (vm != null) listener.onPlay(vm, position);
            });
            row.setOnLongClickListener(view -> {
                int position = getBindingAdapterPosition();
                ChannelVm vm = rowAt(position);
                if (vm == null) return false;
                listener.onMenu(vm, position);
                return true;
            });
            row.setOnKeyListener((view, keyCode, event) -> {
                int position = getBindingAdapterPosition();
                ChannelVm vm = rowAt(position);
                return vm != null && listener.onKey(view, vm, position, keyCode, event);
            });
        }
    }
}
