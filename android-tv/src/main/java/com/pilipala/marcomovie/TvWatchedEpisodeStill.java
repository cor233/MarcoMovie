package com.pilipala.marcomovie;

import android.graphics.Bitmap;
import android.view.WindowManager;

import org.json.JSONObject;

import java.lang.ref.WeakReference;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.LinkedHashMap;

/** A bounded in-memory album of frames the user actually watched in this subscription. */
final class TvWatchedEpisodeStill {
    private static WeakReference<Cms.Config> scope = new WeakReference<>(null);
    private static WeakReference<VideoOutput> scheduled = new WeakReference<>(null);
    private static final LinkedHashMap<String, Bitmap> images = new LinkedHashMap<>(16, .75f, true);

    private TvWatchedEpisodeStill() {}

    static String key(Cms.Site site, Cms.Video video, Cms.Line line, Cms.Episode episode) {
        if (site == null || video == null || line == null || episode == null) return "";
        String[] fields = {site.key, site.api, video.id, line.name, episode.name, episode.url};
        try {
            MessageDigest hash = MessageDigest.getInstance("SHA-256");
            for (String s : fields) {
                if (s == null || s.isEmpty()) return "";
                byte[] bytes = s.getBytes(StandardCharsets.UTF_8);
                hash.update((byte) (bytes.length >>> 24));
                hash.update((byte) (bytes.length >>> 16));
                hash.update((byte) (bytes.length >>> 8));
                hash.update((byte) bytes.length);
                hash.update(bytes);
            }
            return new java.math.BigInteger(1, hash.digest()).toString(16);
        } catch (java.security.NoSuchAlgorithmException unavailable) {
            return "";
        }
    }

    static boolean unique(Cms.Video video, Cms.Line line, Cms.Episode ep) {
        if (video == null
                || line == null
                || line.name == null
                || ep == null
                || ep.name == null
                || ep.url == null) return false;
        boolean exactLine = false, exactEpisode = false;
        for (Cms.Line next : video.lines) {
            if (!line.name.equals(next.name)) continue;
            if (next != line || exactLine) return false;
            exactLine = true;
        }
        if (!exactLine) return false;
        for (Cms.Episode next : line.episodes) {
            if (!ep.name.equals(next.name) || !ep.url.equals(next.url)) continue;
            if (next != ep || exactEpisode) return false;
            exactEpisode = true;
        }
        return exactEpisode;
    }

    private static boolean enabled(MainActivity a) {
        return a != null
                && a.config != null
                && a.isTvDevice()
                && !a.privateMode
                && !a.switchingPrivacy
                && !a.isFinishing()
                && a.prefs.getBoolean(Prefs.TV_EPISODE_CARDS, true)
                && (a.getWindow().getAttributes().flags & WindowManager.LayoutParams.FLAG_SECURE)
                        == 0;
    }

    static Bitmap get(
            MainActivity a, Cms.Site site, Cms.Video video, Cms.Line line, Cms.Episode ep) {
        if (images.isEmpty() || !enabled(a) || scope.get() != a.config) return null;
        Bitmap bitmap = images.get(key(site, video, line, ep));
        return bitmap == null || bitmap.isRecycled() ? null : bitmap;
    }

    static boolean restricted(JSONObject item) {
        if (item == null) return false;
        if (item.optBoolean("live")
                || item.optInt("live", 0) != 0
                || item.optBoolean("is_live")
                || item.optInt("is_live", 0) != 0
                || item.has("drm")
                || item.has("drmScheme")
                || item.has("drmLicenseUrl")
                || item.has("licenseUrl")
                || item.has("licenseUri")
                || item.has("clearKey")) return true;
        JSONObject media = item.optJSONObject("media");
        return media != null && restricted(media);
    }

    static void afterFirstFrame(
            MainActivity a,
            Cms.Site site,
            Cms.Video video,
            Cms.Episode resolved,
            VideoOutput surface,
            MoviePlayer player,
            int session) {
        Cms.Episode ep = a.activeEpisode;
        Cms.Line line = a.activeLine;
        if (scheduled.get() == surface || !enabled(a)) return;
        scheduled = new WeakReference<>(surface);
        if (!TvEpisodeMetadata.externalAllowed(false, false, true, site)
                || "live".equals(site.key)
                || resolved == null
                || ep == null
                || restricted(ep.details)
                || restricted(ep.media)
                || restricted(resolved.media)) return;
        if (!unique(video, line, ep)) {
            debug("skipped=identity");
            return;
        }
        Cms.Config owner = a.config;
        if (scope.get() != owner) {
            images.clear();
            scope = new WeakReference<>(owner);
        }
        String key = key(site, video, line, ep);
        if (key.isEmpty() || images.containsKey(key)) return;
        Runnable capture =
                new Runnable() {
                    int attempts;

                    boolean current() {
                        return enabled(a)
                                && a.config == owner
                                && scope.get() == owner
                                && a.player == player
                                && a.playbackSessionId == session
                                && a.activeEpisode == ep
                                && a.activeLine == line
                                && surface.isAttachedToWindow()
                                && surface.isShown()
                                && surface.hasWindowFocus();
                    }

                    @Override
                    public void run() {
                        if (!current()) return;
                        if (!player.canRememberVisibleFrame() || player.getDuration() <= 0) {
                            debug("skipped=track");
                            return;
                        }
                        attempts++;
                        surface.readEpisodePicture(
                                player.getVideoWidth(),
                                player.getVideoHeight(),
                                image -> {
                                    if (image != null
                                            && current()
                                            && player.canRememberVisibleFrame()
                                            && containsPicture(image)) {
                                        images.put(key, image);
                                        if (images.size() > 12)
                                            images.remove(images.keySet().iterator().next());
                                        debug("stored=watched");
                                        return;
                                    }
                                    if (image != null) image.recycle();
                                    if (attempts == 1 && current()) surface.postDelayed(this, 2400);
                                    else if (current()) debug("skipped=surface");
                                });
                    }
                };
        surface.postDelayed(capture, 1400);
    }

    private static void debug(String state) {
        if (android.util.Log.isLoggable("MarcoDetailPerf", android.util.Log.DEBUG))
            android.util.Log.d("MarcoDetailPerf", "episode_picture " + state);
    }

    private static boolean containsPicture(Bitmap image) {
        if (image.getWidth() < 9 || image.getHeight() < 5) return false;
        int min = 255, max = 0;
        for (int y = 1; y <= 5; y++) {
            for (int x = 1; x <= 9; x++) {
                int pixel = image.getPixel(image.getWidth() * x / 10, image.getHeight() * y / 6);
                if ((pixel >>> 24) < 128) continue;
                int luma =
                        (77 * ((pixel >> 16) & 255)
                                        + 150 * ((pixel >> 8) & 255)
                                        + 29 * (pixel & 255))
                                >> 8;
                min = Math.min(min, luma);
                max = Math.max(max, luma);
            }
        }
        return max - min >= 12;
    }
}
