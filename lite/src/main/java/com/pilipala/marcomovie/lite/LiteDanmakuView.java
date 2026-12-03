// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.util.Xml;
import android.view.View;
import java.io.StringReader;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;
import org.xmlpull.v1.XmlPullParser;

/**
 * Lightweight API 14+ Canvas danmaku renderer for Marco Movie Lite.
 *
 * <p>Supports Bilibili XML ({@code <d p="time,mode,size,color,...">text</d>}) and Dandanplay JSON
 * ({@code {"comments":[{"p":"...","m":"..."}]}}). Caps simultaneous on-screen bullets to 20 across
 * the upper half of the screen so Android 4.x low-RAM boxes stay fluid.
 */
public final class LiteDanmakuView extends View {
    private static final int MAX_STORED_ITEMS = 12000;
    private static final int MAX_LANES = 6;
    private static final int MAX_ACTIVE_ITEMS = 20;
    private static final long SCROLL_DURATION_MS = 7500L;

    public static final class DanmakuItem {
        public final long timeMs;
        public final int color;
        public final String text;

        public DanmakuItem(long timeMs, int color, String text) {
            this.timeMs = Math.max(0L, timeMs);
            this.color = color;
            this.text = text == null ? "" : text;
        }
    }

    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final List<DanmakuItem> items = new ArrayList<DanmakuItem>();
    private float density = 1f;
    private long currentPosMs = 0L;
    private boolean enabled = true;
    private int alpha = 215;

    public LiteDanmakuView(Context context) {
        super(context);
        if (context != null && context.getResources() != null) {
            density = context.getResources().getDisplayMetrics().density;
        }
        float sz = 16.5f * density;
        paint.setTextSize(sz);
        paint.setTypeface(Typeface.DEFAULT_BOLD);
        strokePaint.setTextSize(sz);
        strokePaint.setTypeface(Typeface.DEFAULT_BOLD);
        strokePaint.setStyle(Paint.Style.STROKE);
        strokePaint.setStrokeWidth(2.4f * density);
        strokePaint.setColor(0xBB000000);
        setWillNotDraw(false);
    }

    public void setDanmakuEnabled(boolean enabled) {
        this.enabled = enabled;
        setVisibility(enabled ? VISIBLE : GONE);
        invalidate();
    }

    public boolean isDanmakuEnabled() {
        return enabled;
    }

    public void clearItems() {
        items.clear();
        invalidate();
    }

    public int count() {
        return items.size();
    }

    public void setItems(List<DanmakuItem> list) {
        items.clear();
        if (list != null) {
            items.addAll(list);
            Collections.sort(
                    items,
                    new Comparator<DanmakuItem>() {
                        @Override
                        public int compare(DanmakuItem a, DanmakuItem b) {
                            return a.timeMs < b.timeMs ? -1 : (a.timeMs > b.timeMs ? 1 : 0);
                        }
                    });
        }
        invalidate();
    }

    public void updatePosition(long posMs) {
        this.currentPosMs = Math.max(0L, posMs);
        if (enabled && !items.isEmpty() && getVisibility() == VISIBLE) {
            invalidate();
        }
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        if (!enabled || items.isEmpty()) return;
        int w = getWidth();
        int h = getHeight();
        if (w <= 0 || h <= 0) return;

        long windowStart = Math.max(0L, currentPosMs - SCROLL_DURATION_MS);
        long windowEnd = currentPosMs;
        int startIdx = lowerBound(windowStart);
        float laneHeight = 25f * density;
        float topMargin = 34f * density;
        int drawn = 0;

        for (int i = startIdx; i < items.size() && drawn < MAX_ACTIVE_ITEMS; i++) {
            DanmakuItem item = items.get(i);
            if (item.timeMs > windowEnd) break;
            long age = currentPosMs - item.timeMs;
            if (age < 0L || age > SCROLL_DURATION_MS) continue;
            float progress = (float) age / (float) SCROLL_DURATION_MS;
            float tw = paint.measureText(item.text);
            float x = w - progress * (w + tw + 40f * density);
            int lane = i % MAX_LANES;
            float y = topMargin + lane * laneHeight;
            if (y > h * 0.55f) continue;

            strokePaint.setAlpha(Math.min(180, alpha));
            paint.setColor(item.color);
            paint.setAlpha(alpha);
            canvas.drawText(item.text, x, y, strokePaint);
            canvas.drawText(item.text, x, y, paint);
            drawn++;
        }
    }

    private int lowerBound(long targetMs) {
        int lo = 0;
        int hi = items.size();
        while (lo < hi) {
            int mid = (lo + hi) >>> 1;
            if (items.get(mid).timeMs < targetMs) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }

    public static List<DanmakuItem> loadFromUrl(String url, Map<String, String> headers)
            throws Exception {
        String raw = LiteCatalog.fetchText(url, headers);
        return parse(raw);
    }

    public static List<DanmakuItem> parse(String raw) {
        if (raw == null || raw.trim().length() == 0) {
            return Collections.emptyList();
        }
        String t = raw.trim();
        if (t.startsWith("\ufeff")) t = t.substring(1).trim();
        if (t.startsWith("{")) {
            return parseDandanJson(t);
        }
        if (t.startsWith("<")) {
            return parseBiliXml(t);
        }
        return Collections.emptyList();
    }

    public static List<DanmakuItem> parseBiliXml(String xml) {
        List<DanmakuItem> out = new ArrayList<DanmakuItem>();
        try {
            XmlPullParser parser = Xml.newPullParser();
            parser.setInput(new StringReader(xml));
            int ev = parser.getEventType();
            while (ev != XmlPullParser.END_DOCUMENT && out.size() < MAX_STORED_ITEMS) {
                if (ev == XmlPullParser.START_TAG && "d".equalsIgnoreCase(parser.getName())) {
                    String p = parser.getAttributeValue(null, "p");
                    String txt = "";
                    try {
                        txt = parser.nextText();
                    } catch (Exception ignored) {
                    }
                    if (p != null && txt != null && txt.trim().length() > 0) {
                        String[] cols = p.split(",");
                        if (cols.length >= 1) {
                            long ms = (long) (Double.parseDouble(cols[0].trim()) * 1000.0);
                            int color = Color.WHITE;
                            if (cols.length >= 4) {
                                try {
                                    color = 0xFF000000 | (Integer.parseInt(cols[3].trim()) & 0xFFFFFF);
                                } catch (Exception ignored) {
                                }
                            }
                            out.add(new DanmakuItem(ms, color, txt.trim()));
                        }
                    }
                }
                ev = parser.next();
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public static List<DanmakuItem> parseDandanJson(String json) {
        List<DanmakuItem> out = new ArrayList<DanmakuItem>();
        try {
            JSONObject root = new JSONObject(json);
            JSONArray arr = root.optJSONArray("comments");
            if (arr == null) arr = root.optJSONArray("danmuku");
            if (arr == null) return out;
            for (int i = 0; i < arr.length() && out.size() < MAX_STORED_ITEMS; i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) {
                    String p = o.optString("p", "");
                    String m = o.optString("m", o.optString("text", "")).trim();
                    if (p.length() > 0 && m.length() > 0) {
                        String[] cols = p.split(",");
                        long ms = (long) (Double.parseDouble(cols[0].trim()) * 1000.0);
                        int color = Color.WHITE;
                        if (cols.length >= 3) {
                            try {
                                color = 0xFF000000 | (Integer.parseInt(cols[2].trim()) & 0xFFFFFF);
                            } catch (Exception ignored) {
                            }
                        }
                        out.add(new DanmakuItem(ms, color, m));
                    }
                } else {
                    // Format: [timeSec, mode, colorHex, author, text]
                    JSONArray row = arr.optJSONArray(i);
                    if (row != null && row.length() >= 5) {
                        long ms = (long) (row.optDouble(0, 0.0) * 1000.0);
                        String txt = row.optString(4, "").trim();
                        if (txt.length() > 0) {
                            out.add(new DanmakuItem(ms, Color.WHITE, txt));
                        }
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return out;
    }
}
