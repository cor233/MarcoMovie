package com.pilipala.marcomovie;

import org.json.JSONObject;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.math.BigInteger;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.List;

/** Positive, per-episode public provider records. Source/media URLs never enter this store. */
final class TvPublicEpisodeCache {
    interface Access {
        boolean allowed();
    }

    static final long FRESH = 24L * 3600000, RETAIN = 14 * FRESH;
    private static final Object LOCK = new Object();
    private final File dir;
    private final Access access;
    private final int season, number;
    private final String tmdbId, mazeId, crossId, matchedTitle;

    TvPublicEpisodeCache(
            File cacheDir,
            Access access,
            Cms.Video video,
            List<String> names,
            int season,
            int number) {
        dir = new File(cacheDir, "public-episode-metadata-v1");
        this.access = access;
        this.season = season;
        this.number = number;
        tmdbId = id(video.tmdbSeriesId) ? video.tmdbSeriesId : "";
        mazeId = id(video.tvmazeSeriesId) ? video.tvmazeSeriesId : "";
        crossId =
                video.imdbSeriesId != null && video.imdbSeriesId.matches("tt[0-9]{5,12}")
                        ? video.imdbSeriesId
                        : id(video.tvdbSeriesId) ? "tvdb-" + video.tvdbSeriesId : "";
        String year = TvEpisodeMetadata.yearOf(video.year);
        StringBuilder title = new StringBuilder();
        if (!year.isEmpty() && !names.isEmpty()) {
            title.append(year);
            for (String name : names) {
                String normalized = TvEpisodeMetadata.norm(name);
                title.append('|').append(normalized.length()).append(':').append(normalized);
            }
        }
        matchedTitle = title.toString();
    }

    private static boolean id(String text) {
        return text != null && text.matches("[1-9][0-9]{0,9}");
    }

    private File file(String provider, String lang) {
        if (number <= 0 || season < -1 || !access.allowed()) return null;
        String binding;
        if ("tmdb".equals(provider) && ("zh-CN".equals(lang) || "en-US".equals(lang))) {
            binding = !tmdbId.isEmpty() ? "tmdb:" + tmdbId : matchedTitle;
        } else if ("tvmaze".equals(provider) && "en-US".equals(lang)) {
            binding =
                    !mazeId.isEmpty()
                            ? "maze:" + mazeId
                            : !crossId.isEmpty()
                                    ? "external:" + crossId
                                    : !tmdbId.isEmpty() ? "tmdb:" + tmdbId : matchedTitle;
        } else return null;
        if (binding.isEmpty()) return null;
        try {
            String key = provider + "|" + lang + "|" + season + "|" + number + "|" + binding;
            byte[] digest =
                    MessageDigest.getInstance("SHA-256")
                            .digest(key.getBytes(StandardCharsets.UTF_8));
            return new File(dir, new BigInteger(1, digest).toString(16) + ".json");
        } catch (Exception invalid) {
            return null;
        }
    }

    private boolean matches(String provider, String showId, int actualSeason) {
        if (!id(showId) || actualSeason != (season < 0 ? 1 : season)) return false;
        String fixed = "tmdb".equals(provider) ? tmdbId : mazeId;
        return fixed.isEmpty() || fixed.equals(showId);
    }

    private JSONObject load(File file, String provider, String lang, long age) {
        if (file == null) return null;
        if (!file.isFile()) file = backup(file);
        if (!file.isFile() || file.length() < 1 || file.length() > 16384) return null;
        try (DataInputStream in = new DataInputStream(new FileInputStream(file))) {
            byte[] bytes = new byte[(int) file.length()];
            in.readFully(bytes);
            JSONObject obj = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
            long elapsed = System.currentTimeMillis() - obj.optLong("saved");
            if (elapsed < 0
                    || elapsed > age
                    || !provider.equals(obj.optString("provider"))
                    || !lang.equals(obj.optString("lang"))
                    || obj.optInt("episode") != number
                    || !matches(provider, obj.optString("show"), obj.optInt("season", -1)))
                return null;
            return obj;
        } catch (Exception invalid) {
            return null;
        }
    }

    private static File backup(File target) {
        return new File(target.getParentFile(), target.getName() + ".previous");
    }

    private static boolean replace(File finished, File target) {
        if (finished.renameTo(target)) return true;
        // Also support environments whose rename refuses to overwrite. Keep the last readable row
        // during a failed replacement or an interruption between the two renames.
        File prior = backup(target);
        if (!target.isFile() || (prior.exists() && !prior.delete()) || !target.renameTo(prior))
            return false;
        if (finished.renameTo(target)) {
            prior.delete();
            return true;
        }
        prior.renameTo(target);
        return false;
    }

    TvEpisodeMetadata read(String provider, String lang, long age) {
        synchronized (LOCK) {
            JSONObject obj = load(file(provider, lang), provider, lang, age);
            if (obj == null) return TvEpisodeMetadata.EMPTY;
            return TvEpisodeMetadata.EMPTY
                    .fill(
                            obj.optString("title"),
                            obj.optString("overview"),
                            safeStill(provider, obj.optString("still")))
                    .withFacts(safeText(obj.optString("facts"), 48));
        }
    }

    TvEpisodeMetadata remembered(boolean tmdbAllowed, long age) {
        TvEpisodeMetadata best =
                tmdbAllowed
                        ? read("tmdb", "zh-CN", age).withFallback(read("tmdb", "en-US", age))
                        : TvEpisodeMetadata.EMPTY;
        return best.withFallback(read("tvmaze", "en-US", age));
    }

    private static String safeText(String text, int max) {
        if (text == null || text.length() > max || text.contains("://")) return "";
        return text;
    }

    static String safeStill(String provider, String address) {
        if (address == null || address.isEmpty()) return "";
        try {
            URI uri = URI.create(address);
            if (!"https".equals(uri.getScheme())
                    || uri.getHost() == null
                    || uri.getPort() != -1
                    || uri.getRawUserInfo() != null
                    || uri.getRawFragment() != null
                    || uri.getRawQuery() != null) return "";
            String origin = uri.getScheme() + "://" + uri.getRawAuthority();
            boolean accepted =
                    "tmdb".equals(provider)
                            ? TvTmdbArtworkClient.DEFAULT_IMAGE_BASE.equals(origin)
                                    && uri.getRawPath()
                                            .matches(
                                                    "/t/p/w300/[A-Za-z0-9_-]+[.](?i:jpe?g|png|webp)")
                            : "tvmaze".equals(provider)
                                    && TvEpisodeMaze.IMAGE_ORIGIN.equals(origin)
                                    && uri.getRawPath()
                                            .matches(
                                                    "/uploads/images/(?:medium_[a-z]+|original_untouched)/[0-9]+/[0-9]+[.](?i:jpe?g|png|webp)");
            return accepted ? address : "";
        } catch (IllegalArgumentException invalid) {
            return "";
        }
    }

    /** Called exclusively with a validated provider row built from EMPTY, before merging source data. */
    void save(
            String provider, String lang, String showId, int actualSeason, TvEpisodeMetadata row) {
        synchronized (LOCK) {
            File file = file(provider, lang);
            if (file == null || !matches(provider, showId, actualSeason)) return;
            String overview = safeText(row.overview, 1650),
                    still = safeStill(provider, row.stillUrl);
            if (overview.isEmpty() && still.isEmpty()) return;
            File temp = null;
            try {
                JSONObject old = load(file, provider, lang, RETAIN);
                boolean same = old != null && showId.equals(old.optString("show"));
                String title = safeText(row.title, 128);
                if (same) {
                    if (title.isEmpty()) title = old.optString("title");
                    if (overview.isEmpty()) overview = old.optString("overview");
                    if (still.isEmpty()) still = safeStill(provider, old.optString("still"));
                }
                JSONObject value =
                        new JSONObject()
                                .put("provider", provider)
                                .put("lang", lang)
                                .put("show", showId)
                                .put("season", actualSeason)
                                .put("episode", number)
                                .put("saved", System.currentTimeMillis())
                                .put("title", title)
                                .put("overview", overview)
                                .put("still", still);
                value.put(
                        "facts",
                        row.broadcastFacts.isEmpty() && same
                                ? old.optString("facts")
                                : safeText(row.broadcastFacts, 48));
                if (!dir.isDirectory() && !dir.mkdirs()) return;
                temp = File.createTempFile("episode-", ".tmp", dir);
                try (FileOutputStream out = new FileOutputStream(temp)) {
                    out.write(value.toString().getBytes(StandardCharsets.UTF_8));
                }
                // Android rename replaces the previous record atomically on the same volume.
                if (!access.allowed() || !replace(temp, file)) return;
                if (!same) {
                    File[] all = dir.listFiles((d, name) -> name.endsWith(".json"));
                    if (all != null && all.length > 256) {
                        Arrays.sort(
                                all, (a, b) -> Long.compare(a.lastModified(), b.lastModified()));
                        for (int i = 0; i < all.length - 256; i++) all[i].delete();
                    }
                }
            } catch (Exception unavailable) {
                // Optional cache; keep the provider's real result.
            } finally {
                if (temp != null) temp.delete();
            }
        }
    }
}
