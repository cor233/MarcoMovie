package com.pilipala.marcomovie;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.system.Os;
import android.system.OsConstants;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.net.URI;
import java.util.Locale;

/**
 * Allow only regular local video files or existing grants from known local storage providers.
 */
final class TvLocalEpisodeSample {
    private TvLocalEpisodeSample() {}

    static String candidate(String value) {
        if (value == null) return "";
        String raw = value.trim();
        try {
            URI uri =
                    raw.startsWith("/") && !raw.startsWith("//")
                            ? new URI("file", null, raw, null)
                            : new URI(raw);
            String path = uri.getPath();
            if (path == null || !path.startsWith("/") || path.startsWith("//")) return "";
            if ("file".equalsIgnoreCase(uri.getScheme())) {
                if (uri.getAuthority() != null
                        || uri.getQuery() != null
                        || uri.getFragment() != null) return "";
                String ext = path.substring(path.lastIndexOf('.') + 1).toLowerCase(Locale.US);
                switch (ext) {
                    case "mp4":
                    case "m4v":
                    case "mkv":
                    case "webm":
                    case "mov":
                    case "avi":
                    case "ts":
                    case "m2ts":
                    case "mts":
                    case "mpeg":
                    case "mpg":
                    case "3gp":
                        return uri.toASCIIString();
                    default:
                        return "";
                }
            }
            if ("content".equalsIgnoreCase(uri.getScheme()) && uri.getAuthority() != null) {
                // An arbitrary document provider can fetch cloud media as soon as it is opened.
                switch (uri.getAuthority()) {
                    case "media":
                    case "com.android.externalstorage.documents":
                    case "com.android.providers.media.documents":
                    case "com.android.providers.downloads.documents":
                        return uri.toASCIIString();
                    default:
                        return "";
                }
            }
        } catch (Exception ignored) {
        }
        return "";
    }

    /** MediaMetadataRetriever duplicates the checked file descriptor during setDataSource. */
    static void setSource(Context context, String address, MediaMetadataRetriever probe)
            throws Exception {
        Uri uri = Uri.parse(address);
        if ("file".equalsIgnoreCase(uri.getScheme())) {
            File file = new File(uri.getPath());
            if (!file.isFile() || !file.canRead()) throw new IOException("Not a readable file");
            try (FileInputStream input = new FileInputStream(file)) {
                if (!OsConstants.S_ISREG(Os.fstat(input.getFD()).st_mode))
                    throw new IOException("Not a regular file");
                probe.setDataSource(input.getFD());
            }
            return;
        }
        try (AssetFileDescriptor afd =
                context.getContentResolver().openAssetFileDescriptor(uri, "r")) {
            if (afd == null || !OsConstants.S_ISREG(Os.fstat(afd.getFileDescriptor()).st_mode))
                throw new IOException("Not a regular local document");
            if (afd.getDeclaredLength() >= 0) {
                probe.setDataSource(
                        afd.getFileDescriptor(), afd.getStartOffset(), afd.getDeclaredLength());
            } else if (afd.getStartOffset() == 0) {
                probe.setDataSource(afd.getFileDescriptor());
            } else throw new IOException("Unbounded document segment");
        }
    }
}
