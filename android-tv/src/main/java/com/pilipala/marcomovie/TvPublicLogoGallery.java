package com.pilipala.marcomovie;

import java.io.IOException;
import java.text.Normalizer;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import okhttp3.Call;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Document;
import org.jsoup.nodes.Element;

/** Read the language and region attached to each title logo in TMDB's public gallery. */
final class TvPublicLogoGallery {
    private static final String HOST = "www.themoviedb.org";
    private static final String CDN = "https://image.tmdb.org/t/p/";
    private static final Pattern ORIGINAL =
            Pattern.compile(Pattern.quote(CDN + "original/") + "([A-Za-z0-9_-]{1,100}\\.png)");
    private static final Pattern TITLE_PATH =
            Pattern.compile("/(movie|tv)/([1-9][0-9]{0,9})(?:-[^/?#]+)?(?:\\?[^#]*)?");
    private static final Pattern YEAR = Pattern.compile("(?<![0-9])(?:18|19|20)[0-9]{2}(?![0-9])");
    private static final int MAX_HTML = 768 * 1024;

    private TvPublicLogoGallery() {}

    /** null means retryable, empty means a completed lookup without an eligible logo. */
    static String find(String title, String year, boolean likelyTvSeries) {
        return find(title, year, likelyTvSeries, TvTmdbArtworkClient.getTmdbOkHttpClient());
    }

    static String find(String title, String year, boolean tv, OkHttpClient client) {
        Candidate candidate = findCandidate(title, year, tv, client);
        return candidate == null ? null : candidate.url;
    }

    static Candidate findCandidate(String title, String year, boolean tv) {
        return findCandidate(title, year, tv, TvTmdbArtworkClient.getTmdbOkHttpClient());
    }

    private static Candidate findCandidate(
            String title, String year, boolean tv, OkHttpClient client) {
        String target = titleKey(title);
        if (target.isEmpty() || target.length() > 200) return Candidate.EMPTY;
        String type = tv ? "tv" : "movie";
        try {
            Session web = new Session(client);
            Document search =
                    web.get(
                            page("search/" + type, "zh-CN")
                                    .addQueryParameter("query", title)
                                    .build());
            Match work = matchSearch(search, type, target, year);
            if (work == null) return Candidate.EMPTY;
            Candidate chinese = chinese(web, type, work.id);
            if (!chinese.url.isEmpty()) return chinese;
            if (!englishName(target) || !target.equals(titleKey(work.localized)))
                return Candidate.EMPTY;
            // The English edition supplies an independent release title; its logo's alt text
            // belongs to this work even when the production's spoken language is not English.
            Document en = web.get(gallery(type, work.id, "en-US", "en").build());
            return select(en, true, target);
        } catch (IOException unavailable) {
            return null;
        }
    }

    static String findSimplifiedLogoById(String mediaType, String tmdbId) {
        if (!("tv".equals(mediaType) || "movie".equals(mediaType))
                || tmdbId == null
                || !tmdbId.matches("[1-9][0-9]{0,9}")) return "";
        try {
            Candidate result =
                    chinese(
                            new Session(TvTmdbArtworkClient.getTmdbOkHttpClient()),
                            mediaType,
                            tmdbId);
            return result.simplified ? result.url : "";
        } catch (IOException unavailable) {
            return null;
        }
    }

    private static Candidate chinese(Session web, String type, String id) throws IOException {
        Document doc = web.get(gallery(type, id, "zh-CN", "zh").build());
        Candidate best = select(doc, false, "");
        if (best.simplified) return best;
        // A busy gallery may paginate the Chinese group before its first mainland entry.
        for (String region : new String[] {"CN", "SG"}) {
            if (doc.selectFirst("a[href*=image_region=" + region + "]") == null) continue;
            Candidate regional =
                    select(
                            web.get(
                                    gallery(type, id, "zh-CN", "zh")
                                            .addQueryParameter("image_region", region)
                                            .build()),
                            false,
                            "");
            if (regional.simplified) return regional;
        }
        return best;
    }

    private static HttpUrl.Builder page(String path, String locale) {
        return new HttpUrl.Builder()
                .scheme("https")
                .host(HOST)
                .addPathSegments(path)
                .addQueryParameter("language", locale);
    }

    private static HttpUrl.Builder gallery(String type, String id, String locale, String lang) {
        return page(type + "/" + id + "/images/logos", locale)
                .addQueryParameter("image_language", lang);
    }

    private static final class Match {
        final String id;
        final String localized;

        Match(String id, String localized) {
            this.id = id;
            this.localized = localized;
        }
    }

    private static Match matchSearch(Document doc, String type, String title, String year)
            throws IOException {
        Element results = doc.getElementById(type + "_results");
        if (results == null) throw new IOException("Unrecognized TMDB search page");
        String wantedYear = yearIn(year);
        Match match = null;
        for (Element heading : results.select("a[data-media-type] > h2")) {
            Element link = heading.parent();
            Matcher path = TITLE_PATH.matcher(link.attr("href"));
            if (!type.equals(link.attr("data-media-type"))
                    || !path.matches()
                    || !type.equals(path.group(1))) continue;
            Element localizedSpan = heading.selectFirst("span");
            String localized = localizedSpan == null ? heading.text() : localizedSpan.text();
            Element originalSpan = heading.selectFirst("span + span");
            String original =
                    originalSpan == null ? "" : originalSpan.text().replaceAll("^\\(|\\)$", "");
            if (!title.equals(titleKey(localized)) && !title.equals(titleKey(original))) continue;
            Element date = link.nextElementSibling();
            if (!wantedYear.isEmpty()
                    && (date == null
                            || !date.hasClass("release_date")
                            || !wantedYear.equals(yearIn(date.text())))) continue;
            if (match != null && !match.id.equals(path.group(2))) return null;
            match = new Match(path.group(2), localized);
        }
        // The next page could contain another identically named work.
        if (match != null
                && wantedYear.isEmpty()
                && results.selectFirst(".pagination a, a[rel=next], [data-next-page]") != null)
            return null;
        return match;
    }

    private static String titleKey(String raw) {
        if (raw == null) return "";
        return Normalizer.normalize(raw, Normalizer.Form.NFKC)
                .toLowerCase(Locale.ROOT)
                .trim()
                .replaceAll("\\s+", " ");
    }

    private static String yearIn(String raw) {
        Matcher m = YEAR.matcher(raw == null ? "" : raw);
        return m.find() ? m.group() : "";
    }

    private static boolean englishName(String key) {
        if (key.matches("[0-9][0-9 :./-]*")) return true;
        boolean latin = false;
        for (int offset = 0; offset < key.length(); ) {
            int c = key.codePointAt(offset);
            offset += Character.charCount(c);
            if (!Character.isLetter(c)) continue;
            if (c < 'a' || c > 'z') return false;
            latin = true;
        }
        return latin;
    }

    static final class Candidate {
        private static final Candidate EMPTY = new Candidate(0, "");
        private final int rank;
        final boolean simplified;
        final String url;

        Candidate(int rank, String url) {
            this.rank = rank;
            this.simplified = rank == 3;
            this.url = url;
        }
    }

    private static Candidate select(Document doc, boolean english, String name) throws IOException {
        Element panel = doc.selectFirst("section.user_images .results");
        if (panel == null) throw new IOException("Unrecognized TMDB gallery");
        Candidate best = Candidate.EMPTY;
        for (Element card : panel.select("ul.images.logos > li")) {
            Element tag = card.selectFirst("input[data-kind=title_logo][data-language]");
            Element source = card.selectFirst(".image_content > a.image[href]");
            if (tag == null || source == null) continue;
            Matcher path = ORIGINAL.matcher(source.attr("href"));
            Element image = source.selectFirst("img[alt]");
            if (image == null || !path.matches()) continue;
            String language = tag.attr("data-language").toLowerCase(Locale.ROOT);
            String region = tag.attr("data-region").toUpperCase(Locale.ROOT);
            int rank;
            if (english) {
                if (!"en".equals(language) || !name.equals(titleKey(image.attr("alt")))) continue;
                rank = 1;
            } else {
                if (!"zh".equals(language)) continue;
                if ("CN".equals(region) || "SG".equals(region)) rank = 3;
                else if ("TW".equals(region) || "HK".equals(region) || "MO".equals(region))
                    rank = 1;
                else rank = 2;
            }
            if (rank > best.rank) {
                // TMDB's 500px rendition retains PNG transparency and avoids decoding a 4K
                // original.
                best = new Candidate(rank, CDN + "w500/" + path.group(1));
            }
        }
        return best;
    }

    private static final class Session {
        final OkHttpClient client;
        final long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);

        Session(OkHttpClient configured) {
            client =
                    configured
                            .newBuilder()
                            .followRedirects(false)
                            .followSslRedirects(false)
                            .build();
        }

        Document get(HttpUrl url) throws IOException {
            for (int hop = 0; hop < 3; hop++) {
                RequestScope.checkCurrent();
                if (!url.isHttps()
                        || !HOST.equals(url.host())
                        || url.port() != 443
                        || !url.username().isEmpty()
                        || !url.password().isEmpty()
                        || deadline - System.nanoTime() <= 0)
                    throw new IOException("TMDB lookup unavailable");
                Call call =
                        client.newCall(
                                new Request.Builder()
                                        .url(url)
                                        .header("Accept", "text/html")
                                        .header("Accept-Language", "zh-CN,en;q=0.5")
                                        .build());
                call.timeout().deadlineNanoTime(deadline);
                Runnable cancel = call::cancel;
                RequestScope.onCancel(cancel);
                try (Response response = call.execute()) {
                    if (response.isRedirect()) {
                        String location = response.header("Location");
                        HttpUrl next = location == null ? null : url.resolve(location);
                        if (next == null) throw new IOException("Invalid TMDB redirect");
                        url = next;
                        continue;
                    }
                    if (!response.isSuccessful())
                        throw new IOException("TMDB HTTP " + response.code());
                    ResponseBody body = response.body();
                    if (body == null
                            || body.contentLength() > MAX_HTML
                            || body.source().request(MAX_HTML + 1L))
                        throw new IOException("Invalid TMDB response size");
                    RequestScope.checkCurrent();
                    return Jsoup.parse(body.string());
                } finally {
                    RequestScope.offCancel(cancel);
                }
            }
            throw new IOException("Too many TMDB redirects");
        }
    }
}
