// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Persistent per-series scraping overrides (stored in its own {@code series_scrape_overrides}
 * SharedPreferences file so {@link Prefs#KEYS} stays untouched). Applies across ALL sources:
 * subscription CMS/plugins, cloud drives, AList, Emby, and local USB hard drives.
 */
final class SeriesScrapeStore {
    private static final String PREF_FILE = "series_scrape_overrides";
    private static final String PREF_KEY = "records_v1";
    private static final int MAX_ENTRIES = 300;

    static final class OverrideRecord {
        String key = "";
        String matchedTitle = "";
        String metadataSource = "";
        String subjectId = "";
        String posterUrl = "";
        String backdropUrl = "";
        String logoUrl = "";
        // 0.7.6 checked the language, but did not check the public regional gallery.
        private String previousScreenedLogoUrl = "";
        private OverrideRecord loadedBinding;
        // Pre-0.7.6 bindings stored automatic picks without a language check.
        private String legacyLogoUrl = "";
        private String logoOwnerKey = "";
        String synopsis = "";
        String year = "";
        double doubanScore;
        int totalEpisodes;
        int episodeOffset;
        boolean sortByScrapedEpisode;
        boolean sortPreferenceExplicit;
        boolean hideSpecials;
        boolean preferRawEpisodeNames;
        String danmuTitleOverride = "";
        String danmuAnimeId = "";
        String danmuOrigin = "";
        long updatedAt;
        final Map<Integer, Integer> episodeNumberOverrides = new LinkedHashMap<>();
        final Map<Integer, String> officialEpisodeTitles = new LinkedHashMap<>();
        final Map<Integer, String> danmuEpisodeIdOverrides = new LinkedHashMap<>();

        boolean isEmpty() {
            return matchedTitle.isEmpty()
                    && posterUrl.isEmpty()
                    && backdropUrl.isEmpty()
                    && logoUrl.isEmpty()
                    && previousScreenedLogoUrl.isEmpty()
                    && legacyLogoUrl.isEmpty()
                    && synopsis.isEmpty()
                    && episodeOffset == 0
                    && !sortPreferenceExplicit
                    && !hideSpecials
                    && !preferRawEpisodeNames
                    && danmuTitleOverride.isEmpty()
                    && danmuAnimeId.isEmpty()
                    && episodeNumberOverrides.isEmpty()
                    && officialEpisodeTitles.isEmpty()
                    && danmuEpisodeIdOverrides.isEmpty();
        }

        OverrideRecord copy() {
            OverrideRecord c = new OverrideRecord();
            c.key = key;
            c.matchedTitle = matchedTitle;
            c.metadataSource = metadataSource;
            c.subjectId = subjectId;
            c.posterUrl = posterUrl;
            c.backdropUrl = backdropUrl;
            c.logoUrl = logoUrl;
            c.previousScreenedLogoUrl = previousScreenedLogoUrl;
            c.loadedBinding = loadedBinding;
            c.legacyLogoUrl = legacyLogoUrl;
            c.logoOwnerKey = logoOwnerKey;
            c.synopsis = synopsis;
            c.year = year;
            c.doubanScore = doubanScore;
            c.totalEpisodes = totalEpisodes;
            c.episodeOffset = episodeOffset;
            c.sortByScrapedEpisode = sortByScrapedEpisode;
            c.sortPreferenceExplicit = sortPreferenceExplicit;
            c.hideSpecials = hideSpecials;
            c.preferRawEpisodeNames = preferRawEpisodeNames;
            c.danmuTitleOverride = danmuTitleOverride;
            c.danmuAnimeId = danmuAnimeId;
            c.danmuOrigin = danmuOrigin;
            c.updatedAt = updatedAt;
            c.episodeNumberOverrides.putAll(episodeNumberOverrides);
            c.officialEpisodeTitles.putAll(officialEpisodeTitles);
            c.danmuEpisodeIdOverrides.putAll(danmuEpisodeIdOverrides);
            return c;
        }

        JSONObject toJson() throws JSONException {
            JSONObject obj = new JSONObject();
            obj.put("key", key);
            if (!matchedTitle.isEmpty()) obj.put("matchedTitle", matchedTitle);
            if (!metadataSource.isEmpty()) obj.put("metadataSource", metadataSource);
            if (!subjectId.isEmpty()) obj.put("subjectId", subjectId);
            if (!posterUrl.isEmpty()) obj.put("posterUrl", posterUrl);
            if (!backdropUrl.isEmpty()) obj.put("backdropUrl", backdropUrl);
            if (!logoUrl.isEmpty()) obj.put("catalogTitleLogoUrl", logoUrl);
            if (!previousScreenedLogoUrl.isEmpty())
                obj.put("screenedTitleLogoUrl", previousScreenedLogoUrl);
            if (!legacyLogoUrl.isEmpty()) obj.put("logoUrl", legacyLogoUrl);
            if (!logoOwnerKey.isEmpty()) obj.put("logoOwnerKey", logoOwnerKey);
            if (!synopsis.isEmpty()) obj.put("synopsis", synopsis);
            if (!year.isEmpty()) obj.put("year", year);
            if (doubanScore > 0) obj.put("doubanScore", doubanScore);
            if (totalEpisodes > 0) obj.put("totalEpisodes", totalEpisodes);
            if (episodeOffset != 0) obj.put("episodeOffset", episodeOffset);
            if (sortPreferenceExplicit) {
                obj.put("sortByScrapedEpisode", sortByScrapedEpisode);
                obj.put("sortPreferenceExplicit", true);
            }
            if (hideSpecials) obj.put("hideSpecials", true);
            if (preferRawEpisodeNames) obj.put("preferRawEpisodeNames", true);
            if (!danmuTitleOverride.isEmpty()) obj.put("danmuTitleOverride", danmuTitleOverride);
            if (!danmuAnimeId.isEmpty()) obj.put("danmuAnimeId", danmuAnimeId);
            if (!danmuOrigin.isEmpty()) obj.put("danmuOrigin", danmuOrigin);
            obj.put("updatedAt", updatedAt);
            if (!episodeNumberOverrides.isEmpty()) {
                JSONObject map = new JSONObject();
                for (Map.Entry<Integer, Integer> e : episodeNumberOverrides.entrySet()) {
                    map.put(String.valueOf(e.getKey()), e.getValue().intValue());
                }
                obj.put("episodeNumberOverrides", map);
            }
            if (!officialEpisodeTitles.isEmpty()) {
                JSONObject map = new JSONObject();
                for (Map.Entry<Integer, String> e : officialEpisodeTitles.entrySet()) {
                    map.put(String.valueOf(e.getKey()), e.getValue());
                }
                obj.put("officialEpisodeTitles", map);
            }
            if (!danmuEpisodeIdOverrides.isEmpty()) {
                JSONObject map = new JSONObject();
                for (Map.Entry<Integer, String> e : danmuEpisodeIdOverrides.entrySet()) {
                    map.put(String.valueOf(e.getKey()), e.getValue());
                }
                obj.put("danmuEpisodeIdOverrides", map);
            }
            return obj;
        }

        static OverrideRecord fromJson(String key, JSONObject obj) {
            if (obj == null) return null;
            OverrideRecord r = new OverrideRecord();
            r.key = safeStr(obj, "key", key);
            r.matchedTitle = safeStr(obj, "matchedTitle", "");
            r.metadataSource = safeStr(obj, "metadataSource", "");
            r.subjectId = safeStr(obj, "subjectId", "");
            r.posterUrl = safeStr(obj, "posterUrl", "");
            r.backdropUrl = safeStr(obj, "backdropUrl", "");
            r.logoUrl = safeStr(obj, "catalogTitleLogoUrl", "");
            r.previousScreenedLogoUrl =
                    r.logoUrl.isEmpty() ? safeStr(obj, "screenedTitleLogoUrl", "") : "";
            r.legacyLogoUrl = safeStr(obj, "logoUrl", "");
            r.logoOwnerKey = safeStr(obj, "logoOwnerKey", "");
            r.synopsis = safeStr(obj, "synopsis", "");
            r.year = safeStr(obj, "year", "");
            r.doubanScore = obj.optDouble("doubanScore", 0.0);
            if (Double.isNaN(r.doubanScore)) r.doubanScore = 0.0;
            r.totalEpisodes = Math.max(0, obj.optInt("totalEpisodes", 0));
            r.episodeOffset = Math.max(-500, Math.min(500, obj.optInt("episodeOffset", 0)));
            r.sortPreferenceExplicit = obj.optBoolean("sortPreferenceExplicit", false);
            r.sortByScrapedEpisode = obj.optBoolean("sortByScrapedEpisode", false);
            r.hideSpecials = obj.optBoolean("hideSpecials", false);
            r.preferRawEpisodeNames = obj.optBoolean("preferRawEpisodeNames", false);
            r.danmuTitleOverride = safeStr(obj, "danmuTitleOverride", "");
            r.danmuAnimeId = safeStr(obj, "danmuAnimeId", "");
            r.danmuOrigin = safeStr(obj, "danmuOrigin", "");
            r.updatedAt = obj.optLong("updatedAt", 0L);

            JSONObject epOv = obj.optJSONObject("episodeNumberOverrides");
            if (epOv != null) {
                Iterator<String> it = epOv.keys();
                while (it.hasNext()) {
                    String k = it.next();
                    try {
                        int idx = Integer.parseInt(k);
                        int val = epOv.optInt(k, -1);
                        if (idx >= 0 && val > 0) r.episodeNumberOverrides.put(idx, val);
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
            JSONObject titles = obj.optJSONObject("officialEpisodeTitles");
            if (titles != null) {
                Iterator<String> it = titles.keys();
                while (it.hasNext()) {
                    String k = it.next();
                    try {
                        int epNum = Integer.parseInt(k);
                        String title = safeStr(titles, k, "");
                        if (epNum > 0 && !title.isEmpty())
                            r.officialEpisodeTitles.put(epNum, title);
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
            JSONObject epDanmu = obj.optJSONObject("danmuEpisodeIdOverrides");
            if (epDanmu != null) {
                Iterator<String> it = epDanmu.keys();
                while (it.hasNext()) {
                    String k = it.next();
                    try {
                        int epIdx = Integer.parseInt(k);
                        String bound = safeStr(epDanmu, k, "");
                        if (epIdx >= 0 && !bound.isEmpty())
                            r.danmuEpisodeIdOverrides.put(epIdx, bound);
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
            return r;
        }
    }

    private static final Object LOCK = new Object();
    private static LinkedHashMap<String, OverrideRecord> cache;

    private SeriesScrapeStore() {}

    static String primaryKey(String siteKey, String videoId) {
        String s = siteKey == null ? "" : siteKey.trim();
        String v = videoId == null ? "" : videoId.trim();
        if (s.isEmpty() || v.isEmpty()) return "";
        return "item:" + s + "::" + v;
    }

    static String titleKey(String title) {
        String core = TvSeriesScraper.normalizeCoreKey(title);
        return core.isEmpty() ? "" : ("title:" + core);
    }

    static OverrideRecord load(Context context, String siteKey, String videoId, String title) {
        return load(context, siteKey, videoId, title, "");
    }

    static OverrideRecord load(
            Context context, String siteKey, String videoId, String title, String year) {
        if (context == null) return null;
        synchronized (LOCK) {
            ensureLoadedLocked(context);
            String pk = primaryKey(siteKey, videoId);
            OverrideRecord found = pk.isEmpty() ? null : cache.get(pk);
            if (found != null) {
                OverrideRecord copy = found.copy();
                copy.loadedBinding = found;
                return copy;
            }
            String cleanSite = siteKey == null ? "" : siteKey.trim();
            String cleanVid = videoId == null ? "" : videoId.trim();
            if (cleanSite.isEmpty() && !cleanVid.isEmpty()) {
                String suffix = "::" + cleanVid;
                OverrideRecord byId = null;
                boolean ambiguous = false;
                for (Map.Entry<String, OverrideRecord> e : cache.entrySet()) {
                    String k = e.getKey();
                    if (k != null
                            && k.startsWith("item:")
                            && k.endsWith(suffix)
                            && e.getValue() != null) {
                        if (byId != null) ambiguous = true;
                        byId = e.getValue();
                    }
                }
                if (byId != null) {
                    OverrideRecord copy = byId.copy();
                    copy.legacyLogoUrl = "";
                    copy.previousScreenedLogoUrl = "";
                    if (ambiguous) copy.logoUrl = "";
                    return copy;
                }
            }
            String tk = titleKey(title);
            found = tk.isEmpty() ? null : cache.get(tk);
            if (found == null) return null;
            OverrideRecord copy = found.copy();
            copy.legacyLogoUrl = "";
            copy.previousScreenedLogoUrl = "";
            OverrideRecord owner = cache.get(copy.logoOwnerKey);
            String requestedYear = DoubanScoreRepository.extractYear(year);
            if (owner == null
                    || requestedYear.isEmpty()
                    || !requestedYear.equals(DoubanScoreRepository.extractYear(owner.year))
                    || !owner.logoUrl.equals(copy.logoUrl)) {
                copy.logoUrl = "";
            }
            return copy;
        }
    }

    static String previousScreenedLogo(
            Context context, String siteKey, String videoId, String title, String year) {
        String pk = primaryKey(siteKey, videoId);
        if (context == null || pk.isEmpty()) return "";
        synchronized (LOCK) {
            ensureLoadedLocked(context);
            OverrideRecord record = cache.get(pk);
            if (record == null
                    || record.previousScreenedLogoUrl.isEmpty()
                    || !matchesLogoBindingLocked(record, title, year)) return "";
            return record.previousScreenedLogoUrl;
        }
    }

    private static boolean matchesLogoBindingLocked(
            OverrideRecord record, String title, String year) {
        String requested = titleKey(title);
        String requestedYear = DoubanScoreRepository.extractYear(year);
        String boundYear = DoubanScoreRepository.extractYear(record.year);
        if (requested.isEmpty()
                || (!requestedYear.isEmpty()
                        && !boundYear.isEmpty()
                        && !requestedYear.equals(boundYear))) return false;
        if (requested.equals(titleKey(record.matchedTitle))) return true;
        // 0.7.6 wrote a separate raw-title index for aliases and artwork-only bindings.
        OverrideRecord alias = cache.get(requested);
        return alias != null
                && !record.previousScreenedLogoUrl.isEmpty()
                && record.previousScreenedLogoUrl.equals(alias.previousScreenedLogoUrl)
                && (alias.matchedTitle.isEmpty() || record.matchedTitle.equals(alias.matchedTitle));
    }

    // Only the resolver supplies screenedUrl after selecting an image for the work. An
    // unlabelled pre-0.7.6 URL can graduate only if it is the exact independently selected URL.
    static void confirmResolvedLogo(
            Context context,
            String siteKey,
            String videoId,
            String title,
            String year,
            String screenedUrl) {
        String pk = primaryKey(siteKey, videoId);
        if (context == null || pk.isEmpty() || screenedUrl == null || screenedUrl.isEmpty()) return;
        synchronized (LOCK) {
            ensureLoadedLocked(context);
            OverrideRecord record = cache.get(pk);
            if (record == null || !record.logoUrl.isEmpty()) return;
            boolean legacyMatch = screenedUrl.equals(record.legacyLogoUrl);
            boolean previousMatch =
                    !record.previousScreenedLogoUrl.isEmpty()
                            && matchesLogoBindingLocked(record, title, year);
            if (!legacyMatch && !previousMatch) return;
            record.logoUrl = screenedUrl;
            record.legacyLogoUrl = "";
            record.previousScreenedLogoUrl = "";
            syncTitleArtworkLocked(titleKey(title), record);
            syncTitleArtworkLocked(titleKey(record.matchedTitle), record);
            persistLocked(context);
        }
    }

    static void save(
            Context context, String siteKey, String videoId, String title, OverrideRecord record) {
        if (context == null || record == null) return;
        String pk = primaryKey(siteKey, videoId);
        String tk = titleKey(title);
        if (pk.isEmpty()) pk = tk;
        if (pk.isEmpty()) return;
        boolean backdropChanged = false;
        String prevMatchedTitle = "";
        String prevYear = "";
        synchronized (LOCK) {
            ensureLoadedLocked(context);
            OverrideRecord prev = cache.get(pk);
            if (record.loadedBinding != null
                    && pk.equals(record.loadedBinding.key)
                    && !sameWork(prev, record.loadedBinding)) return;
            if (prev != null) {
                prevMatchedTitle = prev.matchedTitle;
                prevYear = prev.year;
            }
            if (record.isEmpty()) {
                backdropChanged = prev != null && !prev.backdropUrl.isEmpty();
                cache.remove(pk);
                if (!tk.isEmpty() && !tk.equals(pk)) cache.remove(tk);
                String prevMtk = titleKey(prevMatchedTitle);
                if (!prevMtk.isEmpty() && !prevMtk.equals(pk)) cache.remove(prevMtk);
            } else {
                OverrideRecord copy = record.copy();
                copy.loadedBinding = null;
                boolean sameBinding = pk.equals(record.key) && sameWork(prev, copy);
                if (!sameBinding
                        && prev != null
                        && copy.logoUrl.equals(prev.logoUrl)
                        && pk.equals(record.key)) copy.logoUrl = "";
                if (sameBinding
                        && !prev.logoUrl.isEmpty()
                        && (!copy.previousScreenedLogoUrl.isEmpty()
                                || copy.legacyLogoUrl.equals(prev.logoUrl))
                        && copy.logoUrl.isEmpty()) {
                    copy.logoUrl = prev.logoUrl;
                }
                if (!sameBinding || !copy.logoUrl.isEmpty()) {
                    copy.legacyLogoUrl = "";
                    copy.previousScreenedLogoUrl = "";
                }
                copy.key = pk;
                copy.updatedAt = System.currentTimeMillis();
                backdropChanged =
                        prev == null
                                ? !copy.backdropUrl.isEmpty()
                                : !prev.backdropUrl.equals(copy.backdropUrl);
                putLocked(pk, copy);
                if (!pk.startsWith("title:")) {
                    if (!copy.backdropUrl.isEmpty() || !copy.logoUrl.isEmpty()) {
                        syncTitleArtworkLocked(tk, copy);
                        syncTitleArtworkLocked(titleKey(copy.matchedTitle), copy);
                    } else if (prev != null
                            && (!prev.backdropUrl.isEmpty() || !prev.logoUrl.isEmpty())) {
                        clearTitleArtworkLocked(tk);
                        clearTitleArtworkLocked(titleKey(prevMatchedTitle));
                    }
                }
            }
            persistLocked(context);
        }
        ImmersivePoster.clearBundleCache();
        if (backdropChanged) {
            String effectiveYear = record.year.isEmpty() ? prevYear : record.year;
            String effectiveMatched =
                    record.matchedTitle.isEmpty() ? prevMatchedTitle : record.matchedTitle;
            ImmersivePoster.evictWideArtworkCache(context, title, effectiveYear, effectiveMatched);
        }
    }

    private static boolean sameWork(OverrideRecord left, OverrideRecord right) {
        return left != null
                && right != null
                && left.subjectId.equals(right.subjectId)
                && left.metadataSource.equals(right.metadataSource)
                && left.matchedTitle.equals(right.matchedTitle)
                && left.year.equals(right.year);
    }

    static void saveArtworkOverride(
            Context context,
            String siteKey,
            String videoId,
            String title,
            String backdropUrl,
            String logoUrl) {
        if (context == null) return;
        String cleanBackdrop = backdropUrl == null ? "" : backdropUrl.trim();
        String cleanLogo = logoUrl == null ? "" : logoUrl.trim();
        if (cleanBackdrop.isEmpty() && cleanLogo.isEmpty()) return;
        OverrideRecord existing = load(context, siteKey, videoId, title);
        OverrideRecord rec = existing != null ? existing : new OverrideRecord();
        boolean changed = false;
        if (!cleanBackdrop.isEmpty() && !cleanBackdrop.equals(rec.backdropUrl)) {
            rec.backdropUrl = cleanBackdrop;
            changed = true;
        }
        if (!cleanLogo.isEmpty() && !cleanLogo.equals(rec.logoUrl)) {
            rec.logoUrl = cleanLogo;
            changed = true;
        }
        boolean needsTitleIndex = false;
        String pk = primaryKey(siteKey, videoId);
        String tk = titleKey(title);
        if (!pk.isEmpty() && !tk.isEmpty()) {
            synchronized (LOCK) {
                ensureLoadedLocked(context);
                OverrideRecord titleEntry = cache.get(tk);
                if (titleEntry == null
                        || (!cleanBackdrop.isEmpty()
                                && !cleanBackdrop.equals(titleEntry.backdropUrl))
                        || (!cleanLogo.isEmpty() && !cleanLogo.equals(titleEntry.logoUrl))) {
                    needsTitleIndex = true;
                }
            }
        }
        if (changed || needsTitleIndex) {
            save(context, siteKey, videoId, title, rec);
        }
    }

    static void remove(Context context, String siteKey, String videoId, String title) {
        if (context == null) return;
        boolean changed = false;
        String prevMatchedTitle = "";
        String prevYear = "";
        synchronized (LOCK) {
            ensureLoadedLocked(context);
            String pk = primaryKey(siteKey, videoId);
            String tk = titleKey(title);
            if (!pk.isEmpty()) {
                OverrideRecord prev = cache.remove(pk);
                if (prev != null) {
                    changed = true;
                    prevMatchedTitle = prev.matchedTitle;
                    prevYear = prev.year;
                }
            }
            if (!tk.isEmpty()) {
                OverrideRecord prevTitle = cache.remove(tk);
                if (prevTitle != null) {
                    changed = true;
                    if (prevMatchedTitle.isEmpty()) prevMatchedTitle = prevTitle.matchedTitle;
                    if (prevYear.isEmpty()) prevYear = prevTitle.year;
                }
            }
            String mtk = titleKey(prevMatchedTitle);
            if (!mtk.isEmpty() && cache.remove(mtk) != null) changed = true;
            String cleanSite = siteKey == null ? "" : siteKey.trim();
            String cleanVid = videoId == null ? "" : videoId.trim();
            if (cleanSite.isEmpty() && !cleanVid.isEmpty()) {
                String suffix = "::" + cleanVid;
                Iterator<Map.Entry<String, OverrideRecord>> it = cache.entrySet().iterator();
                while (it.hasNext()) {
                    Map.Entry<String, OverrideRecord> e = it.next();
                    String k = e.getKey();
                    if (k != null && k.startsWith("item:") && k.endsWith(suffix)) {
                        OverrideRecord v = e.getValue();
                        if (v != null) {
                            if (prevMatchedTitle.isEmpty()) prevMatchedTitle = v.matchedTitle;
                            if (prevYear.isEmpty()) prevYear = v.year;
                        }
                        it.remove();
                        changed = true;
                    }
                }
            }
            if (changed) persistLocked(context);
        }
        if (changed) {
            ImmersivePoster.clearBundleCache();
            ImmersivePoster.evictWideArtworkCache(context, title, prevYear, prevMatchedTitle);
        }
    }

    private static void putLocked(String key, OverrideRecord copy) {
        cache.remove(key);
        cache.put(key, copy);
        while (cache.size() > MAX_ENTRIES) {
            Iterator<String> it = cache.keySet().iterator();
            if (!it.hasNext()) break;
            it.next();
            it.remove();
        }
    }

    private static void syncTitleArtworkLocked(String tk, OverrideRecord src) {
        if (tk == null || tk.isEmpty() || src == null) return;
        if (src.backdropUrl.isEmpty() && src.logoUrl.isEmpty()) return;
        OverrideRecord existing = cache.get(tk);
        OverrideRecord titleRec = existing != null ? existing.copy() : new OverrideRecord();
        titleRec.key = tk;
        if (!src.backdropUrl.isEmpty()) titleRec.backdropUrl = src.backdropUrl;
        if (!src.logoUrl.isEmpty() || src.key.equals(titleRec.logoOwnerKey)) {
            titleRec.logoUrl = src.logoUrl;
            titleRec.previousScreenedLogoUrl = "";
            titleRec.logoOwnerKey = src.logoUrl.isEmpty() ? "" : src.key;
        }
        if (titleRec.matchedTitle.isEmpty() && !src.matchedTitle.isEmpty()) {
            titleRec.matchedTitle = src.matchedTitle;
        }
        if (titleRec.year.isEmpty() && !src.year.isEmpty()) {
            titleRec.year = src.year;
        }
        titleRec.updatedAt = System.currentTimeMillis();
        putLocked(tk, titleRec);
    }

    private static void clearTitleArtworkLocked(String tk) {
        if (tk == null || tk.isEmpty()) return;
        OverrideRecord existing = cache.get(tk);
        if (existing == null) return;
        existing.backdropUrl = "";
        existing.logoUrl = "";
        existing.previousScreenedLogoUrl = "";
        existing.logoOwnerKey = "";
        existing.legacyLogoUrl = "";
        if (existing.isEmpty()) {
            cache.remove(tk);
        } else {
            putLocked(tk, existing);
        }
    }

    static Map<String, OverrideRecord> parseMapJson(String raw) {
        LinkedHashMap<String, OverrideRecord> map = new LinkedHashMap<>();
        if (raw == null || raw.trim().isEmpty()) return map;
        try {
            JSONObject root = new JSONObject(raw);
            Iterator<String> it = root.keys();
            while (it.hasNext()) {
                String k = it.next();
                OverrideRecord r = OverrideRecord.fromJson(k, root.optJSONObject(k));
                if (r != null && !r.isEmpty()) {
                    map.put(k, r);
                }
            }
        } catch (JSONException ignored) {
        }
        return map;
    }

    static String serializeMapJson(Map<String, OverrideRecord> map) {
        JSONObject root = new JSONObject();
        if (map != null) {
            for (Map.Entry<String, OverrideRecord> e : map.entrySet()) {
                if (e.getKey() == null || e.getValue() == null || e.getValue().isEmpty()) continue;
                try {
                    root.put(e.getKey(), e.getValue().toJson());
                } catch (JSONException ignored) {
                }
            }
        }
        return root.toString();
    }

    private static void ensureLoadedLocked(Context context) {
        if (cache != null) return;
        SharedPreferences sp = context.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE);
        cache = new LinkedHashMap<>(parseMapJson(sp.getString(PREF_KEY, "")));
    }

    private static void persistLocked(Context context) {
        SharedPreferences sp = context.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE);
        sp.edit().putString(PREF_KEY, serializeMapJson(cache)).apply();
    }

    private static String safeStr(JSONObject obj, String key, String fallback) {
        if (obj == null || !obj.has(key) || obj.isNull(key)) return fallback;
        String v = obj.optString(key, fallback);
        return (v == null || "null".equalsIgnoreCase(v.trim())) ? fallback : v.trim();
    }
}
