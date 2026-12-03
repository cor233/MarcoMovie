// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Pure-Java API 14+ subtitle parser &amp; time-sync cue resolver (SRT, WebVTT, ASS/SSA).
 *
 * <p>Zero external dependencies; capped at 15,000 cues for low-RAM Android 4.x TV safety.
 */
public final class LiteSubtitleEngine {
    private static final int MAX_CUES = 15000;
    private static final Pattern SRT_TIME =
            Pattern.compile(
                    "(\\d{1,2}:)?(\\d{2}):(\\d{2})[.,](\\d{2,3})\\s*-->\\s*(\\d{1,2}:)?(\\d{2}):(\\d{2})[.,](\\d{2,3})");
    private static final Pattern HTML_TAG = Pattern.compile("<[^>]+>");
    private static final Pattern ASS_TAG = Pattern.compile("\\{[^}]*\\}");

    public static final class Cue {
        public final long startMs;
        public final long endMs;
        public final String text;

        public Cue(long startMs, long endMs, String text) {
            this.startMs = startMs;
            this.endMs = endMs;
            this.text = text == null ? "" : text;
        }
    }

    private final List<Cue> cues;

    public LiteSubtitleEngine(List<Cue> cues) {
        List<Cue> copy =
                cues == null ? new ArrayList<Cue>() : new ArrayList<Cue>(cues);
        Collections.sort(
                copy,
                new Comparator<Cue>() {
                    @Override
                    public int compare(Cue a, Cue b) {
                        return a.startMs < b.startMs ? -1 : (a.startMs > b.startMs ? 1 : 0);
                    }
                });
        this.cues = Collections.unmodifiableList(copy);
    }

    public int size() {
        return cues.size();
    }

    public boolean isEmpty() {
        return cues.isEmpty();
    }

    /** Returns active subtitle text at {@code positionMs}, or empty string if none. */
    public String textAt(long positionMs) {
        if (cues.isEmpty() || positionMs < 0L) return "";
        int lo = 0;
        int hi = cues.size() - 1;
        int idx = -1;
        while (lo <= hi) {
            int mid = (lo + hi) >>> 1;
            if (cues.get(mid).startMs <= positionMs) {
                idx = mid;
                lo = mid + 1;
            } else {
                hi = mid - 1;
            }
        }
        if (idx < 0) return "";
        StringBuilder active = new StringBuilder();
        int scanStart = Math.max(0, idx - 6);
        for (int i = scanStart; i <= idx; i++) {
            Cue c = cues.get(i);
            if (positionMs >= c.startMs && positionMs <= c.endMs && c.text.length() > 0) {
                if (active.length() > 0) active.append('\n');
                active.append(c.text);
            }
        }
        return active.toString();
    }

    public static LiteSubtitleEngine loadUrl(String url, Map<String, String> headers)
            throws Exception {
        String raw = LiteCatalog.fetchText(url, headers);
        return parse(raw);
    }

    public static LiteSubtitleEngine parse(String raw) {
        if (raw == null || raw.trim().length() == 0) {
            return new LiteSubtitleEngine(Collections.<Cue>emptyList());
        }
        String text = raw;
        if (text.startsWith("\ufeff")) text = text.substring(1);
        String trimmed = text.trim();
        if (trimmed.contains("[Events]") || trimmed.contains("Dialogue:")) {
            return new LiteSubtitleEngine(parseAss(text));
        }
        return new LiteSubtitleEngine(parseSrtOrVtt(text));
    }

    private static List<Cue> parseSrtOrVtt(String raw) {
        List<Cue> out = new ArrayList<Cue>();
        String[] lines = raw.split("\r?\n");
        int i = 0;
        while (i < lines.length && out.size() < MAX_CUES) {
            String line = lines[i].trim();
            Matcher m = SRT_TIME.matcher(line);
            if (m.find()) {
                long start = parseTimeParts(m.group(1), m.group(2), m.group(3), m.group(4));
                long end = parseTimeParts(m.group(5), m.group(6), m.group(7), m.group(8));
                i++;
                StringBuilder body = new StringBuilder();
                while (i < lines.length && lines[i].trim().length() > 0) {
                    if (body.length() > 0) body.append('\n');
                    body.append(lines[i].trim());
                    i++;
                }
                String cleaned = cleanSubtitleText(body.toString());
                if (cleaned.length() > 0 && end > start) {
                    out.add(new Cue(start, end, cleaned));
                }
            } else {
                i++;
            }
        }
        return out;
    }

    private static List<Cue> parseAss(String raw) {
        List<Cue> out = new ArrayList<Cue>();
        String[] lines = raw.split("\r?\n");
        int startCol = 1;
        int endCol = 2;
        int textCol = 9;
        for (int i = 0; i < lines.length && out.size() < MAX_CUES; i++) {
            String line = lines[i].trim();
            if (line.regionMatches(true, 0, "Format:", 0, 7)) {
                String[] cols = line.substring(7).split(",");
                for (int c = 0; c < cols.length; c++) {
                    String name = cols[c].trim().toLowerCase(Locale.ROOT);
                    if ("start".equals(name)) startCol = c;
                    else if ("end".equals(name)) endCol = c;
                    else if ("text".equals(name)) textCol = c;
                }
                continue;
            }
            if (!line.startsWith("Dialogue:")) continue;
            String rest = line.substring(9).trim();
            String[] parts = rest.split(",", textCol + 1);
            if (parts.length <= textCol) continue;
            long start = parseAssTime(parts[startCol].trim());
            long end = parseAssTime(parts[endCol].trim());
            String txt =
                    parts[textCol]
                            .replace("\\N", "\n")
                            .replace("\\n", "\n")
                            .replace("\\h", " ");
            txt = cleanSubtitleText(txt);
            if (txt.length() > 0 && end > start) {
                out.add(new Cue(start, end, txt));
            }
        }
        return out;
    }

    private static long parseTimeParts(String hGroup, String m, String s, String ms) {
        long hours = 0L;
        if (hGroup != null && hGroup.length() > 1) {
            hours = Long.parseLong(hGroup.substring(0, hGroup.length() - 1));
        }
        long mins = Long.parseLong(m);
        long secs = Long.parseLong(s);
        long millis = Long.parseLong(ms);
        if (ms.length() == 2) millis *= 10L;
        return ((hours * 3600L) + (mins * 60L) + secs) * 1000L + millis;
    }

    private static long parseAssTime(String t) {
        try {
            String[] parts = t.split("[:.]");
            if (parts.length < 4) return 0L;
            long h = Long.parseLong(parts[0].trim());
            long m = Long.parseLong(parts[1].trim());
            long s = Long.parseLong(parts[2].trim());
            String frac = parts[3].trim();
            long ms = Long.parseLong(frac);
            if (frac.length() == 2) ms *= 10L;
            else if (frac.length() == 1) ms *= 100L;
            return ((h * 3600L) + (m * 60L) + s) * 1000L + ms;
        } catch (Exception ignored) {
            return 0L;
        }
    }

    private static String cleanSubtitleText(String s) {
        if (s == null || s.length() == 0) return "";
        String noAss = ASS_TAG.matcher(s).replaceAll("");
        String noHtml = HTML_TAG.matcher(noAss).replaceAll("");
        return noHtml.trim();
    }
}
