// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.webkit.CookieManager;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.ByteArrayInputStream;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * API 14+ offscreen WebView video URL sniffer for {@code type=0} web parsers and HTML playback
 * pages ({@code parse=1}/{@code jx=1}).
 *
 * <p>Intercepts network sub-requests via API-11+ {@code shouldInterceptRequest(WebView, String)},
 * blocks obvious ad/tracking hosts, and returns the first playable media stream URL alongside
 * captured Referer/UA/Cookie headers.
 */
public final class LiteWebSniffer {
    public static final class SniffResult {
        public final String url;
        public final Map<String, String> headers;

        public SniffResult(String url, Map<String, String> headers) {
            this.url = url == null ? "" : url;
            this.headers =
                    headers == null
                            ? new LinkedHashMap<String, String>()
                            : new LinkedHashMap<String, String>(headers);
        }
    }

    private static final String[] AD_KEYWORDS = {
        "doubleclick", "googlesyndication", "google-analytics", "cnzz.com", "51.la", "hm.baidu.com",
        "umeng.com", "pos.baidu.com", "adservice"
    };

    private LiteWebSniffer() {}

    public static boolean isLikelyPlayableMediaUrl(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return false;
        String u = rawUrl.trim();
        String lower = u.toLowerCase(Locale.ROOT);
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) return false;
        if (isBlockedAdUrl(lower)) return false;
        // Ignore obvious non-media assets & nested parser URLs
        if (lower.endsWith(".js")
                || lower.endsWith(".css")
                || lower.endsWith(".png")
                || lower.endsWith(".jpg")
                || lower.endsWith(".jpeg")
                || lower.endsWith(".gif")
                || lower.endsWith(".webp")
                || lower.endsWith(".ico")
                || lower.endsWith(".svg")
                || lower.endsWith(".woff")
                || lower.endsWith(".woff2")) {
            return false;
        }
        int q = lower.indexOf('?');
        String path = q >= 0 ? lower.substring(0, q) : lower;
        if (path.endsWith(".m3u8")
                || path.endsWith(".mp4")
                || path.endsWith(".flv")
                || path.endsWith(".mkv")
                || path.endsWith(".mpd")
                || path.endsWith(".m4v")
                || path.endsWith(".webm")) {
            return true;
        }
        // Common extensionless stream endpoints (avoiding parser query strings like ?url=http...)
        if (lower.contains("url=http") || lower.contains("v=http")) return false;
        return path.contains(".m3u8")
                || path.contains("/hls/")
                || lower.contains("type=m3u8")
                || lower.contains("format=m3u8")
                || lower.contains("mime=video");
    }

    public static boolean isBlockedAdUrl(String lowerUrl) {
        if (lowerUrl == null) return false;
        for (int i = 0; i < AD_KEYWORDS.length; i++) {
            if (lowerUrl.contains(AD_KEYWORDS[i])) return true;
        }
        return false;
    }

    /**
     * Loads {@code pageUrl} in a temporary offscreen WebView on the main thread and waits up to
     * {@code timeoutMs} for a direct media URL to be requested.
     */
    public static SniffResult sniffSync(
            final Context context,
            final String pageUrl,
            final Map<String, String> requestHeaders,
            final long timeoutMs) {
        if (context == null || pageUrl == null || pageUrl.trim().isEmpty()) return null;
        if (Looper.myLooper() == Looper.getMainLooper()) {
            // Must never block the UI thread
            return null;
        }
        final long effectiveTimeout = Math.max(3000L, Math.min(20000L, timeoutMs));
        final CountDownLatch latch = new CountDownLatch(1);
        final AtomicReference<SniffResult> found = new AtomicReference<SniffResult>(null);
        final AtomicReference<WebView> webRef = new AtomicReference<WebView>(null);
        final Handler mainHandler = new Handler(Looper.getMainLooper());
        final String ua =
                requestHeaders != null && requestHeaders.get("User-Agent") != null
                        ? requestHeaders.get("User-Agent")
                        : LiteCatalog.SAFARI_USER_AGENT;

        mainHandler.post(
                new Runnable() {
                    @Override
                    public void run() {
                        try {
                            final WebView wv = new WebView(context.getApplicationContext());
                            webRef.set(wv);
                            WebSettings settings = wv.getSettings();
                            settings.setJavaScriptEnabled(true);
                            settings.setDomStorageEnabled(true);
                            settings.setLoadsImagesAutomatically(false);
                            settings.setBlockNetworkImage(true);
                            settings.setUserAgentString(ua);
                            try {
                                settings.getClass()
                                        .getMethod("setMediaPlaybackRequiresUserGesture", boolean.class)
                                        .invoke(settings, Boolean.FALSE);
                            } catch (Throwable ignored) {
                            }
                            try {
                                settings.getClass()
                                        .getMethod("setMixedContentMode", int.class)
                                        .invoke(settings, Integer.valueOf(0));
                            } catch (Throwable ignored) {
                            }
                            wv.setWebViewClient(
                                    new WebViewClient() {
                                        @Override
                                        @SuppressWarnings("deprecation")
                                        public WebResourceResponse shouldInterceptRequest(
                                                WebView view, String url) {
                                            if (url == null) return null;
                                            String lower = url.toLowerCase(Locale.ROOT);
                                            if (isBlockedAdUrl(lower)) {
                                                return new WebResourceResponse(
                                                        "text/plain",
                                                        "UTF-8",
                                                        new ByteArrayInputStream(new byte[0]));
                                            }
                                            if (found.get() == null && isLikelyPlayableMediaUrl(url)) {
                                                Map<String, String> hdr =
                                                        new LinkedHashMap<String, String>();
                                                hdr.put("User-Agent", ua);
                                                hdr.put("Referer", pageUrl);
                                                try {
                                                    String ck =
                                                            CookieManager.getInstance()
                                                                    .getCookie(url);
                                                    if (ck != null && ck.trim().length() > 0) {
                                                        hdr.put("Cookie", ck.trim());
                                                    }
                                                } catch (Throwable ignored) {
                                                }
                                                if (found.compareAndSet(
                                                        null, new SniffResult(url, hdr))) {
                                                    latch.countDown();
                                                }
                                            }
                                            return null;
                                        }

                                        @Override
                                        public void onPageFinished(WebView view, String url) {
                                            if (found.get() != null) return;
                                            // Trigger lazy video players if present
                                            try {
                                                view.loadUrl(
                                                        "javascript:(function(){var v=document.querySelector('video');if(v){if(v.src&&v.src.indexOf('http')===0){var x=new XMLHttpRequest();x.open('HEAD',v.src,true);x.send();}try{v.play();}catch(e){}}})()");
                                            } catch (Throwable ignored) {
                                            }
                                        }
                                    });
                            if (requestHeaders != null && !requestHeaders.isEmpty()) {
                                wv.loadUrl(pageUrl, requestHeaders);
                            } else {
                                wv.loadUrl(pageUrl);
                            }
                        } catch (Throwable err) {
                            latch.countDown();
                        }
                    }
                });

        try {
            latch.await(effectiveTimeout, TimeUnit.MILLISECONDS);
        } catch (InterruptedException ie) {
            Thread.currentThread().interrupt();
        } finally {
            mainHandler.post(
                    new Runnable() {
                        @Override
                        public void run() {
                            WebView wv = webRef.getAndSet(null);
                            if (wv != null) {
                                try {
                                    wv.stopLoading();
                                    wv.loadUrl("about:blank");
                                    wv.destroy();
                                } catch (Throwable ignored) {
                                }
                            }
                        }
                    });
        }
        return found.get();
    }
}
