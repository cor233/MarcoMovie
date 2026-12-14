package com.pilipala.marcomovie;

import java.text.Normalizer;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** Source result order, displayable records and stable identity for the TV search pages. */
final class TvSearchMatcher {
    private static final Pattern MULTI_SPACE = Pattern.compile("\\s+");

    private TvSearchMatcher() {}

    /**
     * Strict title/query normalization:
     * <ul>
     *   <li>Unicode NFKC (folds full-width Latin/digits/ideographic spaces cleanly)</li>
     *   <li>trim leading/trailing whitespace and collapse repeated whitespace to a single space</li>
     *   <li>{@code Locale.ROOT} lowercase folding</li>
     *   <li>PRESERVES meaningful punctuation (e.g. {@code C++} vs {@code C}), digits, season tags
     *       ({@code 第一季}/{@code 第二季}), sequel numerals, editions, and subtitles</li>
     * </ul>
     */
    static String normalizeStrict(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        String nfkc = Normalizer.normalize(raw, Normalizer.Form.NFKC);
        String trimmed = nfkc.trim();
        if (trimmed.isEmpty()) return "";
        return MULTI_SPACE.matcher(trimmed).replaceAll(" ").toLowerCase(Locale.ROOT);
    }

    /** Returns true when {@code raw} contains only ASCII or Unicode whitespace (e.g. U+3000, U+00A0). */
    static boolean isBlankQuery(String raw) {
        return normalizeStrict(raw).isEmpty();
    }

    /**
     * Escapes {@code %} and {@code :} so {@link #stableKey(String, String)} is bijective across
     * arbitrary {@code (siteKey, vodId)} pairs while leaving plain keys (without colons or percent
     * signs) unchanged.
     */
    static String encodeKeyPart(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        int len = raw.length();
        boolean needsEscape = false;
        for (int i = 0; i < len; i++) {
            char c = raw.charAt(i);
            if (c == '%' || c == ':') {
                needsEscape = true;
                break;
            }
        }
        if (!needsEscape) return raw;
        StringBuilder sb = new StringBuilder(len + 8);
        for (int i = 0; i < len; i++) {
            char c = raw.charAt(i);
            if (c == '%') sb.append("%25");
            else if (c == ':') sb.append("%3A");
            else sb.append(c);
        }
        return sb.toString();
    }

    /** Exact inverse of {@link #encodeKeyPart(String)}. */
    static String decodeKeyPart(String encoded) {
        if (encoded == null || encoded.isEmpty()) return "";
        if (encoded.indexOf('%') < 0) return encoded;
        int len = encoded.length();
        StringBuilder sb = new StringBuilder(len);
        for (int i = 0; i < len; i++) {
            char c = encoded.charAt(i);
            if (c == '%' && i + 2 < len) {
                char h1 = encoded.charAt(i + 1);
                char h2 = encoded.charAt(i + 2);
                if (h1 == '3' && (h2 == 'A' || h2 == 'a')) {
                    sb.append(':');
                    i += 2;
                    continue;
                }
                if (h1 == '2' && h2 == '5') {
                    sb.append('%');
                    i += 2;
                    continue;
                }
            }
            sb.append(c);
        }
        return sb.toString();
    }

    /** Bijective canonical string key for a {@code (siteKey, vodId)} pair. */
    static String stableKey(String siteKey, String vodId) {
        return encodeKeyPart(siteKey) + ":" + encodeKeyPart(vodId);
    }

    /** Unambiguous two-field identity for a search hit ({@code siteKey}, {@code vodId}). */
    static final class HitId {
        final String siteKey;
        final String vodId;

        HitId(String siteKey, String vodId) {
            this.siteKey = siteKey == null ? "" : siteKey;
            this.vodId = vodId == null ? "" : vodId;
        }

        String stableKey() {
            return TvSearchMatcher.stableKey(siteKey, vodId);
        }

        /**
         * Decodes a canonical {@link #stableKey()} containing exactly one unescaped {@code ':'}.
         * Returns {@code null} for malformed or legacy unencoded multi-colon strings.
         */
        static HitId parseKey(String rawKey) {
            if (rawKey == null || rawKey.isEmpty()) return null;
            int sep = rawKey.indexOf(':');
            if (sep <= 0 || rawKey.indexOf(':', sep + 1) >= 0) return null;
            String site = decodeKeyPart(rawKey.substring(0, sep));
            String vod = decodeKeyPart(rawKey.substring(sep + 1));
            if (site.isEmpty() || vod.isEmpty()) return null;
            return new HitId(site, vod);
        }

        @Override
        public boolean equals(Object obj) {
            if (this == obj) return true;
            if (!(obj instanceof HitId)) return false;
            HitId other = (HitId) obj;
            return siteKey.equals(other.siteKey) && vodId.equals(other.vodId);
        }

        @Override
        public int hashCode() {
            return 31 * siteKey.hashCode() + vodId.hashCode();
        }

        @Override
        public String toString() {
            return stableKey();
        }
    }

    static final class Hit {
        final Cms.Site site;
        final Cms.Video video;
        final HitId hitId;

        Hit(Cms.Site site, Cms.Video video) {
            this.site = site;
            this.video = video;
            this.hitId = new HitId(site.key, video.id);
        }

        HitId hitId() {
            return hitId;
        }

        String stableKey() {
            return hitId.stableKey();
        }
    }

    private static final class SourceVideoOrder
            implements SearchVariants.VideoMatch, SearchVariants.VideoRanker {
        public boolean test(Cms.Video video) {
            return isSourceVideo(video);
        }

        public void rank(List<Cms.Video> videos, String siteName) {
            // A plain predicate would trigger the shared pipeline's fallback genre ranking.
        }
    }

    static final SearchVariants.VideoMatch SOURCE_VIDEOS = new SourceVideoOrder();

    static boolean isSourceVideo(Cms.Video video) {
        return video != null
                && video.id != null
                && !video.id.isEmpty()
                && !video.id.startsWith("msearch:")
                && video.title != null
                && !video.title.trim().isEmpty();
    }

    /** Keep source arrival order and the order supplied by each site, including same-title editions. */
    static List<Hit> sourceHits(
            Iterable<GlobalSearchScreen.SourceResult> sources, String activeFilter) {
        List<Hit> hits = new ArrayList<>();
        LinkedHashSet<HitId> seen = new LinkedHashSet<>();
        for (GlobalSearchScreen.SourceResult group : sources) {
            if (group == null || group.site == null || group.videos == null) continue;
            if (activeFilter != null
                    && !activeFilter.isEmpty()
                    && !activeFilter.equals(group.site.key)) continue;
            for (Cms.Video video : group.videos) {
                if (!isSourceVideo(video)) continue;
                Hit hit = new Hit(group.site, video);
                if (seen.add(hit.hitId)) hits.add(hit);
            }
        }
        return hits;
    }
}
