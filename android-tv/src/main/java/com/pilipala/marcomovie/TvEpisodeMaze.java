package com.pilipala.marcomovie;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.util.List;
import java.util.concurrent.TimeUnit;

/** TVmaze public API. Cache compact search/season documents, never fetch a page per card. */
final class TvEpisodeMaze {
    private static final String ORIGIN = "https://api.tvmaze.com";
    static final String IMAGE_ORIGIN = "https://static.tvmaze.com";
    private static volatile long pauseUntil;

    private TvEpisodeMaze() {}

    static TvEpisodeMetadata resolve(
            TvEpisodeMetadata original,
            Cms.Video video,
            List<String> names,
            int season,
            int number,
            TvPublicEpisodeCache disk)
            throws Exception {
        if (season == 0 || number <= 0) return original;
        String id = "", premiere = "";
        String year = TvEpisodeMetadata.yearOf(video.year);
        for (String name : names) {
            JSONObject results = document("/search/shows?q=" + URLEncoder.encode(name, "UTF-8"));
            String requiredYear = season > 1 ? "" : year;
            id = TvEpisodeMetadata.exactSeries(results, name, requiredYear);
            if (id.isEmpty())
                id =
                        exactAlias(
                                results.optJSONArray("results"),
                                name,
                                requiredYear,
                                candidate ->
                                        document("/shows/" + candidate + "/akas")
                                                .optJSONArray("rows"));
            if (!id.isEmpty()) {
                JSONArray rows = results.optJSONArray("results");
                for (int i = 0; rows != null && i < rows.length(); ++i) {
                    JSONObject show = rows.optJSONObject(i);
                    if (show != null && id.equals(show.optString("id")))
                        premiere = TvEpisodeMetadata.yearOf(show.optString("first_air_date"));
                }
                break;
            }
        }
        return season(original, id, season, number, premiere.equals(year) ? "" : year, disk);
    }

    interface Aliases {
        JSONArray of(String id) throws Exception;
    }

    /** Search includes localized titles even when the returned name is English. Verify the AKA. */
    static String exactAlias(JSONArray rows, String name, String year, Aliases aliases)
            throws Exception {
        if (rows == null || rows.length() > 3) return "";
        String result = "";
        for (int i = 0; i < rows.length(); i++) {
            JSONObject row = rows.optJSONObject(i);
            if (row == null
                    || !year.isEmpty()
                            && !year.equals(
                                    TvEpisodeMetadata.yearOf(row.optString("first_air_date"))))
                continue;
            String id = row.optString("id");
            if (!id.matches("[1-9][0-9]{0,9}")) continue;
            JSONArray items = aliases.of(id);
            for (int j = 0; items != null && j < items.length(); j++) {
                if (TvEpisodeMetadata.norm(name)
                        .equals(TvEpisodeMetadata.norm(items.optString(j)))) {
                    if (!result.isEmpty() && !result.equals(id)) return "";
                    result = id;
                    break;
                }
            }
        }
        return result;
    }

    static TvEpisodeMetadata resolveExternal(
            TvEpisodeMetadata original,
            JSONObject ids,
            String bound,
            int season,
            int number,
            TvPublicEpisodeCache disk)
            throws Exception {
        String query = externalQuery(ids, bound);
        if (query.isEmpty()) return original;
        return season(original, document(query).optString("showId"), season, number, "", disk);
    }

    static String externalQuery(JSONObject ids, String bound) {
        if (!bound.equals(ids.optString("id"))) return "";
        String imdb = TvEpisodeMetadata.text(ids, "imdb_id");
        String tvdb = ids.optString("tvdb_id");
        if (imdb.matches("tt[0-9]{5,12}")) return "/lookup/shows?imdb=" + imdb;
        if (tvdb.matches("[1-9][0-9]{0,9}")) return "/lookup/shows?thetvdb=" + tvdb;
        return "";
    }

    static TvEpisodeMetadata season(
            TvEpisodeMetadata original,
            String id,
            int season,
            int number,
            String year,
            TvPublicEpisodeCache disk)
            throws Exception {
        if (!id.matches("[1-9][0-9]{0,9}")) return original;
        JSONObject meta = document("/shows/" + id + "/seasons");
        JSONArray seasons = meta.optJSONArray("rows");
        String seasonId = seasonId(seasons, season, year);
        if (seasonId.isEmpty()) return original;
        TvEpisodeMetadata row =
                fromRows(
                        TvEpisodeMetadata.EMPTY,
                        document("/seasons/" + seasonId + "/episodes").optJSONArray("rows"),
                        id,
                        season < 0 ? 1 : season,
                        number);
        if (disk != null) disk.save("tvmaze", "en-US", id, season < 0 ? 1 : season, row);
        return original.withFallback(row);
    }

    static String seasonId(JSONArray rows, int requested, String year) {
        if (rows == null || rows.length() == 0 || requested == 0) return "";
        if (requested < 0 && rows.length() != 1) return "";
        String result = "";
        for (int i = 0; i < rows.length(); ++i) {
            JSONObject row = rows.optJSONObject(i);
            if (row == null || row.optInt("number", -1) != (requested < 0 ? 1 : requested))
                continue;
            if (requested > 1
                    && !year.isEmpty()
                    && !TvEpisodeMetadata.yearOf(TvEpisodeMetadata.text(row, "premiereDate"))
                            .equals(year)) return "";
            String id = row.optString("id");
            if (!result.isEmpty() || !id.matches("[1-9][0-9]{0,9}")) return "";
            result = id;
        }
        return result;
    }

    static TvEpisodeMetadata fromRows(
            TvEpisodeMetadata source, JSONArray rows, String showId, int season, int number) {
        if (rows == null) return source;
        JSONObject found = null;
        for (int i = 0; i < rows.length(); i++) {
            JSONObject row = rows.optJSONObject(i);
            if (row == null
                    || row.optInt("season", -1) != season
                    || row.optInt("number", -1) != number
                    || !("regular".equals(row.optString("type")))
                    || !showId.equals(row.optString("showId"))) continue;
            if (found != null) return source;
            found = row;
        }
        if (found == null) return source;
        String plot = TvEpisodeMetadata.text(found, "summary");
        String title = TvEpisodeMetadata.text(found, "name");
        if (title.matches("(?i)Episode\\s+[0-9]+")) title = "";
        return source.fill(
                        title,
                        plot.isEmpty() ? "" : "英文简介 · " + plot,
                        TvEpisodeMetadata.text(found, "still"))
                .withBroadcastFacts(found, "airdate", "runtime");
    }

    private static JSONObject document(String path) throws Exception {
        if (Thread.currentThread().isInterrupted()) throw new InterruptedException();
        JSONObject result = TvEpisodeMetadata.cached("tvmaze/" + path, () -> fetch(path));
        if (result == null) throw new IOException("TVmaze unavailable");
        return result;
    }

    private static JSONObject fetch(String path) throws Exception {
        long now = System.nanoTime();
        if (Thread.currentThread().isInterrupted() || (pauseUntil != 0 && now - pauseUntil < 0))
            return null;
        HttpURLConnection conn = (HttpURLConnection) new URL(ORIGIN + path).openConnection();
        conn.setConnectTimeout(2200);
        conn.setReadTimeout(2800);
        conn.setInstanceFollowRedirects(false);
        conn.setRequestProperty("User-Agent", "MarcoMovie-AndroidTV/1.0 (episode metadata)");
        conn.setRequestProperty("Accept", "application/json");
        try {
            int status = conn.getResponseCode();
            if (status == 404) return new JSONObject();
            if (path.startsWith("/lookup/") && (status == 301 || status == 302)) {
                String location = conn.getHeaderField("Location");
                if (location != null && location.startsWith(ORIGIN + "/")) {
                    location = location.substring(ORIGIN.length());
                }
                if (location != null && location.matches("/shows/[1-9][0-9]{0,9}"))
                    return new JSONObject()
                            .put("showId", location.substring(location.lastIndexOf('/') + 1));
                return new JSONObject();
            }
            if (status == 429) {
                pauseUntil = System.nanoTime() + TimeUnit.SECONDS.toNanos(45);
                return null;
            }
            if (status != 200 || conn.getContentLength() > 1024 * 1024) return null;
            try (InputStream input = conn.getInputStream();
                    ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[8192];
                int length;
                while ((length = input.read(buffer)) >= 0) {
                    if (out.size() + length > 1024 * 1024 || Thread.currentThread().isInterrupted())
                        return null;
                    out.write(buffer, 0, length);
                }
                String body = out.toString("UTF-8");
                if (path.startsWith("/lookup/"))
                    return new JSONObject().put("showId", new JSONObject(body).optString("id"));
                return compact(path, new JSONArray(body));
            }
        } catch (IOException unavailable) {
            return null;
        } finally {
            conn.disconnect();
        }
    }

    static JSONObject compact(String path, JSONArray raw) throws Exception {
        JSONArray rows = new JSONArray();
        boolean search = path.startsWith("/search/");
        for (int i = 0; i < raw.length(); i++) {
            JSONObject obj = raw.optJSONObject(i);
            if (obj == null) continue;
            if (search) {
                JSONObject show = obj.optJSONObject("show");
                if (show != null)
                    rows.put(
                            new JSONObject()
                                    .put("id", show.optString("id"))
                                    .put("name", TvEpisodeMetadata.text(show, "name"))
                                    .put(
                                            "first_air_date",
                                            TvEpisodeMetadata.text(show, "premiered")));
            } else if (path.endsWith("/akas")) {
                rows.put(TvEpisodeMetadata.text(obj, "name"));
            } else if (path.endsWith("/seasons")) {
                rows.put(new JSONObject(obj, new String[] {"id", "number", "premiereDate"}));
            } else {
                JSONObject links = obj.optJSONObject("_links");
                JSONObject show = links == null ? null : links.optJSONObject("show");
                String href = TvEpisodeMetadata.text(show, "href");
                if (!href.startsWith(ORIGIN + "/")
                        || !href.substring(ORIGIN.length()).matches("/shows/[1-9][0-9]{0,9}"))
                    continue;
                JSONObject image = obj.optJSONObject("image");
                String pic = TvEpisodeMetadata.text(image, "medium");
                if (pic.isEmpty()) pic = TvEpisodeMetadata.text(image, "original");
                if (!pic.startsWith(IMAGE_ORIGIN + "/uploads/images/")) pic = "";
                String summary = TvEpisodeMetadata.text(obj, "summary");
                JSONObject row =
                        new JSONObject(
                                        obj,
                                        new String[] {
                                            "season", "number", "type", "name", "airdate", "runtime"
                                        })
                                .put("showId", href.substring(href.lastIndexOf('/') + 1))
                                .put("still", pic)
                                .put(
                                        "summary",
                                        summary.length() > 1800
                                                ? summary.substring(0, 1800)
                                                : summary);
                rows.put(row);
            }
        }
        return new JSONObject().put(search ? "results" : "rows", rows);
    }
}
