// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.util.Xml;
import java.io.StringReader;
import java.net.URLEncoder;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import java.util.concurrent.ConcurrentHashMap;
import org.json.JSONArray;
import org.json.JSONObject;
import org.xmlpull.v1.XmlPullParser;

/**
 * Low-RAM API 14+ Live TV EPG (Electronic Program Guide) loader for Marco Movie Lite.
 *
 * <p>Supports XMLTV ({@code .xml} / {@code .xml.gz}) and DIYP JSON EPG endpoints while capping
 * total in-memory program slots to protect 512MB RAM Android 4.x TVs.
 */
public final class LiteLiveEpg {
    private static final int MAX_EPG_BYTES = 6 * 1024 * 1024;
    private static final int MAX_CACHED_SLOTS = 15000;
    private static final long WINDOW_MS = 24L * 3600L * 1000L;

    public static final class ProgramSlot {
        public final String title;
        public final long startMs;
        public final long endMs;
        public final String startText;
        public final String endText;

        public ProgramSlot(String title, long startMs, long endMs, String startText, String endText) {
            this.title = title == null ? "" : title.trim();
            this.startMs = startMs;
            this.endMs = endMs;
            this.startText = startText == null ? "" : startText;
            this.endText = endText == null ? "" : endText;
        }
    }

    private final Map<String, List<ProgramSlot>> byChannel =
            new ConcurrentHashMap<String, List<ProgramSlot>>();
    private final Map<String, String> displayNameToId = new ConcurrentHashMap<String, String>();
    private volatile String loadedEpgUrl = "";
    private volatile long loadedAtMs = 0L;

    public boolean isLoadedFor(String epgUrl) {
        if (epgUrl == null || epgUrl.trim().length() == 0) return false;
        return epgUrl.trim().equals(loadedEpgUrl)
                && (System.currentTimeMillis() - loadedAtMs) < 30L * 60L * 1000L
                && !byChannel.isEmpty();
    }

    public void clear() {
        byChannel.clear();
        displayNameToId.clear();
        loadedEpgUrl = "";
        loadedAtMs = 0L;
    }

    public int loadXmltvUrl(String epgUrl, Map<String, String> headers) throws Exception {
        if (epgUrl == null || epgUrl.trim().length() == 0) return 0;
        String url = epgUrl.trim();
        if (isDiypTemplate(url)) {
            loadedEpgUrl = url;
            loadedAtMs = System.currentTimeMillis();
            return 0;
        }
        LiteCatalog.FetchResult res =
                LiteCatalog.fetchWithFinalUrl(url, headers, MAX_EPG_BYTES);
        int count = parseXmltv(res.body, System.currentTimeMillis());
        loadedEpgUrl = url;
        loadedAtMs = System.currentTimeMillis();
        return count;
    }

    public static boolean isDiypTemplate(String epgUrl) {
        if (epgUrl == null) return false;
        String lower = epgUrl.toLowerCase(Locale.ROOT);
        return lower.contains("{name}")
                || lower.contains("{date}")
                || lower.contains("ch=")
                || lower.contains("/api/diyp");
    }

    /** Loads single-channel DIYP JSON EPG on demand if the configured EPG URL is a DIYP API. */
    public boolean fetchDiypForChannel(String epgUrl, String channelName) {
        if (epgUrl == null || channelName == null || channelName.trim().length() == 0) return false;
        String key = normalizeChannelKey(channelName);
        if (byChannel.containsKey(key)) return true;
        try {
            String date =
                    new SimpleDateFormat("yyyy-MM-dd", Locale.US).format(new Date());
            String encName = URLEncoder.encode(channelName.trim(), "UTF-8");
            String url = epgUrl.trim();
            if (url.contains("{name}") || url.contains("{date}")) {
                url = url.replace("{name}", encName).replace("{date}", date);
            } else {
                url = url + (url.indexOf('?') >= 0 ? "&" : "?") + "ch=" + encName + "&date=" + date;
            }
            String body = LiteCatalog.fetch(url, null);
            List<ProgramSlot> slots = parseDiypJson(body, date);
            if (!slots.isEmpty()) {
                byChannel.put(key, slots);
                return true;
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    public int parseXmltv(String xml, long nowMs) throws Exception {
        byChannel.clear();
        displayNameToId.clear();
        if (xml == null || xml.trim().length() == 0) return 0;

        long minStart = nowMs - WINDOW_MS;
        long maxStart = nowMs + WINDOW_MS;
        int totalSlots = 0;

        XmlPullParser parser = Xml.newPullParser();
        parser.setInput(new StringReader(xml));
        int event = parser.getEventType();
        String currentChannelId = null;
        String progChannel = null;
        long progStart = 0L;
        long progStop = 0L;
        String progStartTxt = "";
        String progStopTxt = "";
        String progTitle = "";
        Map<String, List<ProgramSlot>> temp = new HashMap<String, List<ProgramSlot>>();

        while (event != XmlPullParser.END_DOCUMENT) {
            if (event == XmlPullParser.START_TAG) {
                String tag = parser.getName();
                if ("channel".equalsIgnoreCase(tag)) {
                    currentChannelId = parser.getAttributeValue(null, "id");
                } else if ("display-name".equalsIgnoreCase(tag) && currentChannelId != null) {
                    String dn = safeText(parser).trim();
                    if (dn.length() > 0) {
                        displayNameToId.put(
                                normalizeChannelKey(dn), normalizeChannelKey(currentChannelId));
                    }
                } else if ("programme".equalsIgnoreCase(tag) && totalSlots < MAX_CACHED_SLOTS) {
                    progChannel = parser.getAttributeValue(null, "channel");
                    String startStr = parser.getAttributeValue(null, "start");
                    String stopStr = parser.getAttributeValue(null, "stop");
                    progStart = parseXmltvTime(startStr);
                    progStop = parseXmltvTime(stopStr);
                    progStartTxt = formatClock(progStart);
                    progStopTxt = formatClock(progStop);
                    progTitle = "";
                } else if ("title".equalsIgnoreCase(tag) && progChannel != null) {
                    String t = safeText(parser).trim();
                    if (t.length() > 0 && progTitle.length() == 0) {
                        progTitle = t;
                    }
                }
            } else if (event == XmlPullParser.END_TAG) {
                String tag = parser.getName();
                if ("channel".equalsIgnoreCase(tag)) {
                    currentChannelId = null;
                } else if ("programme".equalsIgnoreCase(tag)) {
                    if (progChannel != null
                            && progTitle.length() > 0
                            && progStart > 0L
                            && progStart >= minStart
                            && progStart <= maxStart
                            && totalSlots < MAX_CACHED_SLOTS) {
                        if (progStop <= progStart) progStop = progStart + 30L * 60L * 1000L;
                        String chKey = normalizeChannelKey(progChannel);
                        List<ProgramSlot> list = temp.get(chKey);
                        if (list == null) {
                            list = new ArrayList<ProgramSlot>();
                            temp.put(chKey, list);
                        }
                        list.add(
                                new ProgramSlot(
                                        progTitle, progStart, progStop, progStartTxt, progStopTxt));
                        totalSlots++;
                    }
                    progChannel = null;
                }
            }
            event = parser.next();
        }

        Comparator<ProgramSlot> byStart =
                new Comparator<ProgramSlot>() {
                    @Override
                    public int compare(ProgramSlot a, ProgramSlot b) {
                        return a.startMs < b.startMs ? -1 : (a.startMs > b.startMs ? 1 : 0);
                    }
                };
        for (Map.Entry<String, List<ProgramSlot>> e : temp.entrySet()) {
            Collections.sort(e.getValue(), byStart);
            byChannel.put(e.getKey(), e.getValue());
        }
        return totalSlots;
    }

    public static List<ProgramSlot> parseDiypJson(String raw, String dateYmd) {
        List<ProgramSlot> out = new ArrayList<ProgramSlot>();
        if (raw == null || !raw.trim().startsWith("{")) return out;
        try {
            JSONObject root = new JSONObject(raw.trim());
            JSONArray arr = root.optJSONArray("epg_data");
            if (arr == null) arr = root.optJSONArray("data");
            if (arr == null) return out;
            SimpleDateFormat sdf = new SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US);
            for (int i = 0; i < arr.length(); i++) {
                JSONObject item = arr.optJSONObject(i);
                if (item == null) continue;
                String title = item.optString("title", "").trim();
                String start = item.optString("start", "").trim();
                String end = item.optString("end", "").trim();
                if (title.length() == 0 || start.length() == 0) continue;
                long sMs = 0L;
                long eMs = 0L;
                try {
                    Date sd = sdf.parse(dateYmd + " " + start);
                    if (sd != null) sMs = sd.getTime();
                    if (end.length() > 0) {
                        Date ed = sdf.parse(dateYmd + " " + end);
                        if (ed != null) eMs = ed.getTime();
                    }
                } catch (Exception ignored) {
                }
                if (eMs <= sMs && sMs > 0L) eMs = sMs + 30L * 60L * 1000L;
                out.add(new ProgramSlot(title, sMs, eMs, start, end));
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public ProgramSlot currentProgram(String channelName, String tvgId, long nowMs) {
        List<ProgramSlot> list = lookupSlots(channelName, tvgId);
        if (list == null || list.isEmpty()) return null;
        for (int i = 0; i < list.size(); i++) {
            ProgramSlot s = list.get(i);
            if (nowMs >= s.startMs && nowMs < s.endMs) {
                return s;
            }
        }
        return null;
    }

    public ProgramSlot nextProgram(String channelName, String tvgId, long nowMs) {
        List<ProgramSlot> list = lookupSlots(channelName, tvgId);
        if (list == null || list.isEmpty()) return null;
        for (int i = 0; i < list.size(); i++) {
            ProgramSlot s = list.get(i);
            if (s.startMs > nowMs) {
                return s;
            }
        }
        return null;
    }

    public String formatBrief(String channelName, String tvgId, long nowMs) {
        ProgramSlot cur = currentProgram(channelName, tvgId, nowMs);
        if (cur == null) return "";
        StringBuilder sb = new StringBuilder();
        if (cur.startText.length() > 0) {
            sb.append(cur.startText);
            if (cur.endText.length() > 0) sb.append('-').append(cur.endText);
            sb.append(' ');
        }
        sb.append(cur.title);
        return sb.toString();
    }

    public String formatCurrentAndNext(String channelName, String tvgId, long nowMs) {
        ProgramSlot cur = currentProgram(channelName, tvgId, nowMs);
        ProgramSlot nxt = nextProgram(channelName, tvgId, nowMs);
        if (cur == null && nxt == null) return "";
        StringBuilder sb = new StringBuilder();
        if (cur != null) {
            sb.append("正在播出: ");
            if (cur.startText.length() > 0) sb.append(cur.startText).append(' ');
            sb.append(cur.title);
        }
        if (nxt != null) {
            if (sb.length() > 0) sb.append("  ·  ");
            sb.append("下档: ");
            if (nxt.startText.length() > 0) sb.append(nxt.startText).append(' ');
            sb.append(nxt.title);
        }
        return sb.toString();
    }

    private List<ProgramSlot> lookupSlots(String channelName, String tvgId) {
        if (tvgId != null && tvgId.trim().length() > 0) {
            String k = normalizeChannelKey(tvgId);
            List<ProgramSlot> exact = byChannel.get(k);
            if (exact != null) return exact;
            String mapped = displayNameToId.get(k);
            if (mapped != null) {
                List<ProgramSlot> viaId = byChannel.get(mapped);
                if (viaId != null) return viaId;
            }
        }
        if (channelName != null && channelName.trim().length() > 0) {
            String k = normalizeChannelKey(channelName);
            List<ProgramSlot> exact = byChannel.get(k);
            if (exact != null) return exact;
            String mapped = displayNameToId.get(k);
            if (mapped != null) {
                List<ProgramSlot> viaId = byChannel.get(mapped);
                if (viaId != null) return viaId;
            }
        }
        return null;
    }

    public static String normalizeChannelKey(String raw) {
        if (raw == null) return "";
        String s = raw.trim().toUpperCase(Locale.ROOT);
        s = s.replace("中央电视台", "CCTV");
        s = s.replace("央视", "CCTV");
        s = s.replace("中央", "CCTV");
        s = s.replace("高清", "");
        s = s.replace("超清", "");
        s = s.replace("蓝光", "");
        s = s.replace("标清", "");
        s = s.replace("4K", "");
        s = s.replace("8K", "");
        s = s.replace("FHD", "");
        s = s.replace("UHD", "");
        s = s.replace("HD", "");
        s = s.replace("综合", "");
        s = s.replace("频道", "");
        s = s.replace("台", "");
        StringBuilder clean = new StringBuilder(s.length());
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '-' || c == '_' || c == ' ' || c == '·' || c == '(' || c == ')'
                    || c == '[' || c == ']' || c == '【' || c == '】') {
                continue;
            }
            clean.append(c);
        }
        return clean.toString();
    }

    public static long parseXmltvTime(String raw) {
        if (raw == null || raw.trim().length() < 14) return 0L;
        String s = raw.trim();
        try {
            String digits = s.substring(0, 14);
            SimpleDateFormat sdf = new SimpleDateFormat("yyyyMMddHHmmss", Locale.US);
            int space = s.indexOf(' ');
            if (space > 0 && space + 5 <= s.length()) {
                String tz = s.substring(space + 1).trim();
                if (tz.length() >= 5 && (tz.charAt(0) == '+' || tz.charAt(0) == '-')) {
                    sdf.setTimeZone(TimeZone.getTimeZone("GMT" + tz.substring(0, 5)));
                }
            }
            Date d = sdf.parse(digits);
            return d != null ? d.getTime() : 0L;
        } catch (Exception ignored) {
            return 0L;
        }
    }

    private static String formatClock(long ms) {
        if (ms <= 0L) return "";
        return new SimpleDateFormat("HH:mm", Locale.US).format(new Date(ms));
    }

    private static String safeText(XmlPullParser parser) {
        try {
            String t = parser.nextText();
            return t == null ? "" : t;
        } catch (Exception ignored) {
            return "";
        }
    }
}
