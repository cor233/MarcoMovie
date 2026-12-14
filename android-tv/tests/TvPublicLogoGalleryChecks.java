package com.pilipala.marcomovie;

import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.URI;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import okhttp3.HttpUrl;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Protocol;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;

public final class TvPublicLogoGalleryChecks {
    private static final String CDN = "https://image.tmdb.org/t/p/";
    private static final String EN = "Everytime";
    private static final String ZH = "每时每刻";
    private static final String ZH_TITLE = film("movie", 111, ZH, EN, "2026");

    private static String film(String type, int id, String local, String original, String year) {
        return "<div><a data-media-type='"
                + type
                + "' href='/"
                + type
                + "/"
                + id
                + "-test?language=zh-CN'><h2><span>"
                + local
                + "</span><span> ("
                + original
                + ")</span></h2></a><span class=release_date>"
                + year
                + " 年</span></div>";
    }

    private static String card(String language, String region, String path, String alt) {
        return "<li><div class=image_content><a class=image href='"
                + path
                + "'><img alt='"
                + alt
                + "'></a></div><input data-kind=title_logo data-language='"
                + language
                + "' data-region='"
                + region
                + "'></li>";
    }

    private static String gallery(String cards) {
        return "<section class=user_images><div class=results><ul class='images logos'>"
                + cards
                + "</ul></div></section>";
    }

    private static void expect(String expected, String actual) {
        if (!Objects.equals(expected, actual))
            throw new AssertionError("Expected " + expected + ", got " + actual);
    }

    private static class Site {
        String hits = ZH_TITLE;
        String chinese = gallery("");
        String english = gallery("");
        String mainland = gallery("");
        String redirect = "";
        int status = 200;
        List<HttpUrl> requests = new ArrayList<>();
        final OkHttpClient client =
                new OkHttpClient.Builder()
                        .addInterceptor(
                                chain -> {
                                    Request req = chain.request();
                                    requests.add(req.url());
                                    String p = req.url().encodedPath();
                                    String body = chinese;
                                    if (p.startsWith("/search/")) {
                                        body =
                                                "<div id='"
                                                        + p.substring(8)
                                                        + "_results'>"
                                                        + hits
                                                        + "</div>";
                                    } else if ("en"
                                            .equals(req.url().queryParameter("image_language"))) {
                                        body = english;
                                    } else if ("CN"
                                            .equals(req.url().queryParameter("image_region"))) {
                                        body = mainland;
                                    }
                                    Response.Builder response =
                                            new Response.Builder()
                                                    .request(req)
                                                    .protocol(Protocol.HTTP_1_1)
                                                    .code(status)
                                                    .message("Fixture")
                                                    .body(
                                                            ResponseBody.create(
                                                                    MediaType.parse("text/html"),
                                                                    body));
                                    if (!redirect.isEmpty())
                                        response.addHeader("Location", redirect);
                                    return response.build();
                                })
                        .build();

        String lookup(String title, boolean tv) {
            return TvPublicLogoGallery.find(title, "2026", tv, client);
        }
    }

    static void offline() {
        Site s = new Site();
        String cn = card("zh", "CN", CDN + "original/simplified.png", ZH);
        String tw = card("zh", "TW", CDN + "original/traditional.png", ZH);
        String zh = card("zh", "", CDN + "original/chinese.png", ZH);
        String en = card("en", "US", CDN + "original/english.png", EN);
        s.chinese = gallery(tw + zh + en + cn);
        expect(CDN + "w500/simplified.png", s.lookup(ZH, false));
        s.chinese = gallery(tw + zh);
        expect(CDN + "w500/chinese.png", s.lookup(ZH, false));
        s.chinese = gallery(tw);
        expect(CDN + "w500/traditional.png", s.lookup(ZH, false));
        s.chinese +=
                "<a href='/movie/111/images/logos?language=zh-CN&amp;image_language=zh&amp;image_region=CN'>中国</a>";
        s.mainland = gallery(cn);
        expect(CDN + "w500/simplified.png", s.lookup(ZH, false));
        s.chinese =
                gallery(
                        en
                                + card("ja", "JP", CDN + "original/jp.png", ZH)
                                + card("zh", "CN", "https://fixture.invalid/fake.png", ZH)
                                + card(
                                        "zh",
                                        "CN",
                                        "https://image.tmdb.org.fixture.invalid/t/p/original/fake.png",
                                        ZH)
                                + card("zh", "CN", CDN + "original/poster.jpg", ZH)
                                + cn.replace("title_logo", "poster"));
        s.english = gallery(en);
        expect("", s.lookup(ZH, false));
        expect("", s.lookup(EN, false)); // Mainland catalogue uses a translated title.
        s.hits = film("movie", 112, EN, EN, "2026");
        expect(CDN + "w500/english.png", s.lookup(EN, false));
        s.english = gallery(en.replace("Everytime", "A Different Film"));
        expect("", s.lookup(EN, false));
        s.chinese = gallery(cn);
        s.hits = film("movie", 111, ZH, EN, "1996") + ZH_TITLE;
        expect(CDN + "w500/simplified.png", s.lookup(ZH, false));
        s.hits += film("movie", 112, ZH, EN, "2026");
        expect("", s.lookup(ZH, false));
        s.hits = film("movie", 111, ZH + "2", EN, "2026");
        expect("", s.lookup(ZH, false));
        s.hits = ZH_TITLE;
        expect("", s.lookup(ZH, true));
        s.hits = film("tv", 113, ZH, EN, "2026");
        expect(CDN + "w500/simplified.png", s.lookup(ZH, true));
        s.hits = ZH_TITLE;
        s.status = 429;
        expect(null, s.lookup(ZH, false));
        s.status = 200;
        expect(CDN + "w500/simplified.png", s.lookup(ZH, false));
        s.chinese = "<html>Retry later</html>";
        expect(null, s.lookup(ZH, false));
        s.status = 302;
        s.redirect = "https://fixture.invalid/logos";
        int before = s.requests.size();
        expect(null, s.lookup(ZH, false));
        if (s.requests.size() != before + 1)
            throw new AssertionError("Cross-host redirect followed");
        System.out.println(
                "Public title-logo matching, languages, CDN restrictions and retry checks passed.");
    }

    static void live() throws Exception {
        OkHttpClient.Builder client = new OkHttpClient.Builder();
        String proxy = System.getenv("HTTPS_PROXY");
        if (proxy != null && !proxy.isEmpty()) {
            URI uri = new URI(proxy);
            client.proxy(
                    new Proxy(
                            Proxy.Type.HTTP,
                            new InetSocketAddress(
                                    uri.getHost(), uri.getPort() > 0 ? uri.getPort() : 80)));
        }
        OkHttpClient http = client.build();
        try {
            for (String title : new String[] {"可能的爱", ZH, "VIVANT"}) {
                boolean series = "VIVANT".equals(title);
                String url =
                        TvPublicLogoGallery.find(title, series ? "2023" : "2026", series, http);
                if (url == null || url.isEmpty())
                    throw new AssertionError("No public logo for " + title);
                try (Response img =
                        http.newCall(new Request.Builder().url(url).build()).execute()) {
                    if (!img.isSuccessful() || img.body() == null)
                        throw new AssertionError("Image unavailable");
                    java.awt.image.BufferedImage decoded =
                            javax.imageio.ImageIO.read(img.body().byteStream());
                    if (decoded == null
                            || !decoded.getColorModel().hasAlpha()
                            || decoded.getWidth() <= decoded.getHeight())
                        throw new AssertionError("Invalid logo bitmap");
                    System.out.println(
                            title
                                    + " "
                                    + decoded.getWidth()
                                    + "x"
                                    + decoded.getHeight()
                                    + " "
                                    + url);
                }
            }
        } finally {
            http.connectionPool().evictAll();
            http.dispatcher().executorService().shutdown();
        }
    }

    public static void main(String[] args) throws Exception {
        offline();
        if (args.length == 1 && "--live".equals(args[0])) live();
    }
}
