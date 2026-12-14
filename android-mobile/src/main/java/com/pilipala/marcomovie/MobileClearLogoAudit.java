package com.pilipala.marcomovie;

import java.util.List;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Pure-JVM ClearLogo pixel QA, tight transparent-margin trimming, optical luma/chroma analysis,
 * Chinese-origin work classification, and TMDB candidate/identity scoring.
 *
 * <p>Contains zero Android framework runtime calls so every pixel and ranking rule is verified
 * deterministically on standard JVM.
 */
final class MobileClearLogoAudit {
    static final int TREATMENT_STANDARD = 0;
    static final int TREATMENT_MONOCHROME_DARK_INVERT = 1;
    static final int TREATMENT_DARK_COLOR_BOOST_GLOW = 2;

    static final int MIN_SOURCE_WIDTH = 40;
    static final int MIN_SOURCE_HEIGHT = 16;
    static final int ALPHA_VISIBLE_THRESHOLD = 24;
    static final int ALPHA_STROKE_THRESHOLD = 40;
    static final int ALPHA_OPTICAL_THRESHOLD = 64;
    static final int TRIM_PADDING_PX = 2;

    static final int MIN_WORK_MATCH_SCORE = 45;

    private static final Pattern YEAR_PATTERN = Pattern.compile("((?:19|20)\\d{2})");
    private static final Pattern CN_SEASON_QUALIFIER =
            Pattern.compile("[\\s·:：\\-—]*第\\s*[一二三四五六七八九十百零〇\\d]+\\s*[季部]");
    private static final Pattern EN_SEASON_QUALIFIER =
            Pattern.compile("(?i)[\\s·:：\\-—]*(?:\\bSeason\\s*\\d+\\b|\\bS0?\\d{1,2}\\b)");
    private static final Pattern CN_SEQUEL_SEASON_GT1 =
            Pattern.compile("第\\s*(?:[二三四五六七八九十]|[2-9]|\\d{2,})\\s*[季部]");
    private static final Pattern EN_SEQUEL_SEASON_GT1 =
            Pattern.compile("(?i)\\b(?:Season\\s*(?:[2-9]|\\d{2,})|S0?(?:[2-9]|\\d{2,}))\\b");
    private static final Pattern TRAILING_SEQUEL_NUM =
            Pattern.compile(
                    "^([\\u4e00-\\u9fa5A-Za-z][\\u4e00-\\u9fa5A-Za-z\\s·:：\\-—]{0,28}?[\\u4e00-\\u9fa5A-Za-z])\\s*(?:([2-9])|(VIII|VII|III|IX|IV|VI|II|V))\\s*$");
    private static final Pattern SEQUEL_PREFIX_SUBTITLE =
            Pattern.compile(
                    "^([\\u4e00-\\u9fa5A-Za-z]{2,14}\\s*(?:[2-9]|VIII|VII|III|IX|IV|VI|II|V|第\\s*[二三四五六七八九2-9]\\s*[季部]))\\s*(?:[：:·\\-—]\\s*|\\s+)[\\u4e00-\\u9fa5A-Za-z0-9]{2,}.*$");

    private static final Pattern CHINESE_AREA_HINT =
            Pattern.compile("(?i)(中国|大陆|内地|国产|香港|台湾|港台|华语|粤语|陆剧|港剧|台剧|\\bCN\\b|\\bHK\\b|\\bTW\\b)");
    private static final Pattern FOREIGN_AREA_HINT =
            Pattern.compile(
                    "(?i)(美国|日本|韩国|英国|欧美|泰国|法国|德国|印度|西班牙|意大利|加拿大|澳大利亚|俄罗斯|巴西|日剧|韩剧|美剧|英剧|泰剧|日漫|番剧|\\bUS\\b|\\bJP\\b|\\bKR\\b|\\bGB\\b|\\bUK\\b|\\bFR\\b|\\bDE\\b|\\bTH\\b|\\bIN\\b)");

    static final class AuditResult {
        final boolean accepted;
        final String reason;
        final int trimLeft;
        final int trimTop;
        final int trimRight;
        final int trimBottom;
        final int trimmedWidth;
        final int trimmedHeight;
        final float trimmedAspect;
        final float borderTransparentRatio;
        final float visibleStrokeRatio;
        final float avgLuma;
        final float p90Luma;
        final float avgChroma;
        final int opticalTreatment;

        AuditResult(
                boolean accepted,
                String reason,
                int trimLeft,
                int trimTop,
                int trimRight,
                int trimBottom,
                int trimmedWidth,
                int trimmedHeight,
                float trimmedAspect,
                float borderTransparentRatio,
                float visibleStrokeRatio,
                float avgLuma,
                float p90Luma,
                float avgChroma,
                int opticalTreatment) {
            this.accepted = accepted;
            this.reason = reason == null ? "" : reason;
            this.trimLeft = trimLeft;
            this.trimTop = trimTop;
            this.trimRight = trimRight;
            this.trimBottom = trimBottom;
            this.trimmedWidth = trimmedWidth;
            this.trimmedHeight = trimmedHeight;
            this.trimmedAspect = trimmedAspect;
            this.borderTransparentRatio = borderTransparentRatio;
            this.visibleStrokeRatio = visibleStrokeRatio;
            this.avgLuma = avgLuma;
            this.p90Luma = p90Luma;
            this.avgChroma = avgChroma;
            this.opticalTreatment = opticalTreatment;
        }

        static AuditResult rejected(String reason, float borderTransparentRatio) {
            return new AuditResult(
                    false,
                    reason,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0f,
                    borderTransparentRatio,
                    0f,
                    1f,
                    1f,
                    0f,
                    TREATMENT_STANDARD);
        }
    }

    private MobileClearLogoAudit() {}

    /**
     * Audits raw ARGB_8888 pixel data of a ClearLogo candidate, verifies genuine alpha margins,
     * rejects fake-PNG checkerboards and opaque boxes, computes tight trim bounds with a 2px safety
     * margin clamped to {@code [0, w/h]}, validates trimmed aspect ratio and visible stroke ratio,
     * and classifies optical treatment for dark cinema backdrops.
     */
    static AuditResult inspectPixels(int[] pixels, int w, int h, boolean strict) {
        if (pixels == null
                || w < MIN_SOURCE_WIDTH
                || h < MIN_SOURCE_HEIGHT
                || pixels.length < (long) w * (long) h) {
            return AuditResult.rejected("too_small", 0f);
        }

        final int borderBand = Math.min(4, Math.max(1, Math.min(w, h) / 8));
        final int cornerW = Math.min(8, Math.max(1, w / 10));
        final int cornerH = Math.min(8, Math.max(1, h / 10));

        int borderTotal = 0;
        int borderTransparent = 0;
        for (int y = 0; y < h; y++) {
            boolean outerY = (y < borderBand || y >= h - borderBand);
            boolean cornerY = (y < cornerH || y >= h - cornerH);
            int row = y * w;
            if (!outerY && !cornerY) {
                for (int x = 0; x < borderBand; x++) {
                    borderTotal++;
                    if (((pixels[row + x] >>> 24) & 0xff) <= ALPHA_VISIBLE_THRESHOLD) {
                        borderTransparent++;
                    }
                }
                for (int x = w - borderBand; x < w; x++) {
                    borderTotal++;
                    if (((pixels[row + x] >>> 24) & 0xff) <= ALPHA_VISIBLE_THRESHOLD) {
                        borderTransparent++;
                    }
                }
            } else {
                for (int x = 0; x < w; x++) {
                    boolean inOuter = outerY || x < borderBand || x >= w - borderBand;
                    boolean inCorner = cornerY && (x < cornerW || x >= w - cornerW);
                    if (inOuter || inCorner) {
                        borderTotal++;
                        if (((pixels[row + x] >>> 24) & 0xff) <= ALPHA_VISIBLE_THRESHOLD) {
                            borderTransparent++;
                        }
                    }
                }
            }
        }
        float borderTransparentRatio =
                borderTotal > 0 ? (borderTransparent / (float) borderTotal) : 0f;

        // Detect fake-PNG alternating gray/white checkerboards before border alpha rejection so
        // callers get the specific "checkerboard" diagnostic reason.
        if (detectCheckerboardPixels(pixels, w, h)) {
            return AuditResult.rejected("checkerboard", borderTransparentRatio);
        }

        int transparentCorners = countTransparentCorners(pixels, w, h);
        if (transparentCorners == 0) {
            return AuditResult.rejected("all_corners_opaque", borderTransparentRatio);
        }

        float minBorderRatio = strict ? 0.85f : 0.55f;
        if (borderTransparentRatio < minBorderRatio) {
            return AuditResult.rejected("opaque_border", borderTransparentRatio);
        }
        if (transparentCorners < 3) {
            return AuditResult.rejected("opaque_corners", borderTransparentRatio);
        }

        // Tight bounding box of visible pixels (alpha > 24).
        int minX = w;
        int minY = h;
        int maxX = -1;
        int maxY = -1;
        for (int y = 0; y < h; y++) {
            int row = y * w;
            for (int x = 0; x < w; x++) {
                if (((pixels[row + x] >>> 24) & 0xff) > ALPHA_VISIBLE_THRESHOLD) {
                    if (x < minX) minX = x;
                    if (x > maxX) maxX = x;
                    if (y < minY) minY = y;
                    if (y > maxY) maxY = y;
                }
            }
        }
        if (maxX < minX || maxY < minY) {
            return AuditResult.rejected("empty", borderTransparentRatio);
        }

        int rawW = maxX - minX + 1;
        int rawH = maxY - minY + 1;
        int trimLeft = Math.max(0, minX - TRIM_PADDING_PX);
        int trimTop = Math.max(0, minY - TRIM_PADDING_PX);
        int trimRight = Math.min(w, maxX + 1 + TRIM_PADDING_PX);
        int trimBottom = Math.min(h, maxY + 1 + TRIM_PADDING_PX);
        int trimmedW = Math.max(1, trimRight - trimLeft);
        int trimmedH = Math.max(1, trimBottom - trimTop);
        float trimmedAspect = trimmedW / (float) trimmedH;

        int minTrimW = strict ? 100 : 48;
        int minTrimH = strict ? 24 : 16;
        if (rawW < minTrimW || rawH < minTrimH) {
            return new AuditResult(
                    false,
                    "trimmed_too_small",
                    trimLeft,
                    trimTop,
                    trimRight,
                    trimBottom,
                    trimmedW,
                    trimmedH,
                    trimmedAspect,
                    borderTransparentRatio,
                    0f,
                    1f,
                    1f,
                    0f,
                    TREATMENT_STANDARD);
        }

        float minAspect = strict ? 1.35f : 0.65f;
        float maxAspect = strict ? 7.5f : 10.0f;
        if (trimmedAspect < minAspect || trimmedAspect > maxAspect) {
            return new AuditResult(
                    false,
                    "bad_aspect_ratio",
                    trimLeft,
                    trimTop,
                    trimRight,
                    trimBottom,
                    trimmedW,
                    trimmedH,
                    trimmedAspect,
                    borderTransparentRatio,
                    0f,
                    1f,
                    1f,
                    0f,
                    TREATMENT_STANDARD);
        }

        int strokePixels = 0;
        int opticalPixels = 0;
        double lumaSum = 0.0d;
        double chromaSum = 0.0d;
        int[] lumaHist = new int[256];

        for (int y = minY; y <= maxY; y++) {
            int row = y * w;
            for (int x = minX; x <= maxX; x++) {
                int argb = pixels[row + x];
                int alpha = (argb >>> 24) & 0xff;
                if (alpha > ALPHA_STROKE_THRESHOLD) {
                    strokePixels++;
                }
                if (alpha >= ALPHA_OPTICAL_THRESHOLD) {
                    int r = (argb >>> 16) & 0xff;
                    int g = (argb >>> 8) & 0xff;
                    int b = argb & 0xff;
                    float luma = (0.2126f * r + 0.7152f * g + 0.0722f * b) / 255.0f;
                    int maxC = Math.max(r, Math.max(g, b));
                    int minC = Math.min(r, Math.min(g, b));
                    float chroma = (maxC - minC) / 255.0f;
                    lumaSum += luma;
                    chromaSum += chroma;
                    int bin = Math.max(0, Math.min(255, Math.round(luma * 255.0f)));
                    lumaHist[bin]++;
                    opticalPixels++;
                }
            }
        }

        float visibleStrokeRatio = strokePixels / (float) Math.max(1, rawW * rawH);
        float avgLuma = opticalPixels > 0 ? (float) (lumaSum / opticalPixels) : 1.0f;
        float avgChroma = opticalPixels > 0 ? (float) (chromaSum / opticalPixels) : 0.0f;
        float p90Luma = computePercentileLuma(lumaHist, opticalPixels, 0.90f);

        int treatment = TREATMENT_STANDARD;
        if (opticalPixels > 0) {
            if (p90Luma < 0.30f && avgChroma < 0.16f) {
                treatment = TREATMENT_MONOCHROME_DARK_INVERT;
            } else if (avgLuma < 0.28f && avgChroma >= 0.16f) {
                treatment = TREATMENT_DARK_COLOR_BOOST_GLOW;
            }
        }

        if (visibleStrokeRatio < 0.04f || visibleStrokeRatio > 0.85f) {
            return new AuditResult(
                    false,
                    "bad_stroke_density",
                    trimLeft,
                    trimTop,
                    trimRight,
                    trimBottom,
                    trimmedW,
                    trimmedH,
                    trimmedAspect,
                    borderTransparentRatio,
                    visibleStrokeRatio,
                    avgLuma,
                    p90Luma,
                    avgChroma,
                    treatment);
        }

        return new AuditResult(
                true,
                "",
                trimLeft,
                trimTop,
                trimRight,
                trimBottom,
                trimmedW,
                trimmedH,
                trimmedAspect,
                borderTransparentRatio,
                visibleStrokeRatio,
                avgLuma,
                p90Luma,
                avgChroma,
                treatment);
    }

    private static int countTransparentCorners(int[] pixels, int w, int h) {
        int patchW = Math.min(4, Math.max(1, w / 20));
        int patchH = Math.min(4, Math.max(1, h / 20));
        int count = 0;
        if (isCornerPatchTransparent(pixels, w, 0, 0, patchW, patchH)) count++;
        if (isCornerPatchTransparent(pixels, w, w - patchW, 0, patchW, patchH)) count++;
        if (isCornerPatchTransparent(pixels, w, 0, h - patchH, patchW, patchH)) count++;
        if (isCornerPatchTransparent(pixels, w, w - patchW, h - patchH, patchW, patchH)) count++;
        return count;
    }

    private static boolean isCornerPatchTransparent(
            int[] pixels, int stride, int startX, int startY, int pw, int ph) {
        int total = pw * ph;
        int transparent = 0;
        for (int y = startY; y < startY + ph; y++) {
            int row = y * stride;
            for (int x = startX; x < startX + pw; x++) {
                if (((pixels[row + x] >>> 24) & 0xff) <= ALPHA_VISIBLE_THRESHOLD) {
                    transparent++;
                }
            }
        }
        return transparent * 4 >= total * 3;
    }

    private static float computePercentileLuma(int[] hist, int total, float percentile) {
        if (total <= 0) return 1.0f;
        int target = Math.max(1, (int) Math.ceil(total * percentile));
        int acc = 0;
        for (int i = 0; i < 256; i++) {
            acc += hist[i];
            if (acc >= target) {
                return i / 255.0f;
            }
        }
        return 1.0f;
    }

    /**
     * Classifies an ARGB pixel for fake-transparent checkerboard detection: {@code 1} = neutral
     * light gray ([180..220]), {@code 2} = neutral near-white ([235..255]), {@code 0} = other or
     * transparent.
     */
    private static int classifyCheckerTone(int argb) {
        int a = (argb >>> 24) & 0xff;
        if (a <= ALPHA_VISIBLE_THRESHOLD) return 0;
        int r = (argb >>> 16) & 0xff;
        int g = (argb >>> 8) & 0xff;
        int b = argb & 0xff;
        int maxC = Math.max(r, Math.max(g, b));
        int minC = Math.min(r, Math.min(g, b));
        if ((maxC - minC) > 18) return 0;
        int avg = (r + g + b) / 3;
        if (avg >= 235) return 2;
        if (avg >= 180 && avg <= 220) return 1;
        return 0;
    }

    static boolean detectCheckerboardPixels(int[] pixels, int w, int h) {
        if (pixels == null || w < 16 || h < 16 || pixels.length < (long) w * (long) h) {
            return false;
        }
        int rowStep = Math.max(1, h / 32);
        int colStep = Math.max(1, w / 48);

        int totalGray = 0;
        int totalWhite = 0;
        int totalOpaque = 0;
        int alternatingRows = 0;
        int borderAlternatingLines = 0;

        for (int y = 0; y < h; y += rowStep) {
            int row = y * w;
            int prevTone = 0;
            int prevRunLen = 0;
            int curTone = 0;
            int curRunLen = 0;
            int transitions = 0;

            for (int x = 0; x < w; x++) {
                int argb = pixels[row + x];
                if (((argb >>> 24) & 0xff) > ALPHA_VISIBLE_THRESHOLD) totalOpaque++;
                int tone = classifyCheckerTone(argb);
                if (tone == 1) totalGray++;
                else if (tone == 2) totalWhite++;

                if (tone == curTone) {
                    curRunLen++;
                } else {
                    if (curTone != 0
                            && prevTone != 0
                            && curTone != prevTone
                            && curRunLen >= 2
                            && curRunLen <= 48
                            && prevRunLen >= 2
                            && prevRunLen <= 48) {
                        transitions++;
                    }
                    if (curTone != 0) {
                        prevTone = curTone;
                        prevRunLen = curRunLen;
                    } else if (tone == 0) {
                        prevTone = 0;
                        prevRunLen = 0;
                    }
                    curTone = tone;
                    curRunLen = 1;
                }
            }
            if (curTone != 0
                    && prevTone != 0
                    && curTone != prevTone
                    && curRunLen >= 2
                    && curRunLen <= 48
                    && prevRunLen >= 2
                    && prevRunLen <= 48) {
                transitions++;
            }
            if (transitions >= 3) {
                alternatingRows++;
                if (y < 4 || y >= h - 4) borderAlternatingLines++;
            }
        }

        int alternatingCols = 0;
        int singleFlipCols = 0;
        for (int x = 0; x < w; x += colStep) {
            int prevTone = 0;
            int prevRunLen = 0;
            int curTone = 0;
            int curRunLen = 0;
            int transitions = 0;

            for (int y = 0; y < h; y++) {
                int tone = classifyCheckerTone(pixels[y * w + x]);
                if (tone == curTone) {
                    curRunLen++;
                } else {
                    if (curTone != 0
                            && prevTone != 0
                            && curTone != prevTone
                            && curRunLen >= 2
                            && curRunLen <= 48
                            && prevRunLen >= 2
                            && prevRunLen <= 48) {
                        transitions++;
                    }
                    if (curTone != 0) {
                        prevTone = curTone;
                        prevRunLen = curRunLen;
                    } else if (tone == 0) {
                        prevTone = 0;
                        prevRunLen = 0;
                    }
                    curTone = tone;
                    curRunLen = 1;
                }
            }
            if (curTone != 0
                    && prevTone != 0
                    && curTone != prevTone
                    && curRunLen >= 2
                    && curRunLen <= 48
                    && prevRunLen >= 2
                    && prevRunLen <= 48) {
                transitions++;
            }
            if (transitions >= 2) {
                alternatingCols++;
                if (x < 4 || x >= w - 4) borderAlternatingLines++;
            } else if (transitions >= 1) {
                singleFlipCols++;
            }
        }

        if (borderAlternatingLines >= 2 && totalGray >= 16 && totalWhite >= 16) {
            return true;
        }
        if (totalGray < 24 || totalWhite < 24 || totalOpaque <= 0) {
            return false;
        }
        float balance = Math.min(totalGray, totalWhite) / (float) Math.max(totalGray, totalWhite);
        float checkerShare = (totalGray + totalWhite) / (float) totalOpaque;
        if (alternatingRows >= 3
                && alternatingCols >= 3
                && balance >= 0.20f
                && checkerShare >= 0.20f) {
            return true;
        }
        return alternatingRows >= 6
                && (alternatingCols + singleFlipCols) >= 6
                && balance >= 0.30f
                && checkerShare >= 0.45f;
    }

    /**
     * Converts dark monochrome ARGB logo pixels to alpha-preserving warm ivory ({@code #FAFBFD})
     * for crisp legibility over dark cinema backdrops while retaining subtle tonal shading.
     */
    static int[] createWarmIvoryInvertedPixels(int[] src) {
        if (src == null) return null;
        int[] out = new int[src.length];
        for (int i = 0; i < src.length; i++) {
            int argb = src[i];
            int a = (argb >>> 24) & 0xff;
            if (a == 0) {
                out[i] = 0;
                continue;
            }
            int r = (argb >>> 16) & 0xff;
            int g = (argb >>> 8) & 0xff;
            int b = argb & 0xff;
            float luma = (0.2126f * r + 0.7152f * g + 0.0722f * b) / 255.0f;
            float tone = Math.max(0.76f, Math.min(1.0f, 1.0f - luma * 0.32f));
            int nr = Math.min(255, Math.round(0xFA * tone));
            int ng = Math.min(255, Math.round(0xFB * tone));
            int nb = Math.min(255, Math.round(0xFD * tone));
            out[i] = (a << 24) | (nr << 16) | (ng << 8) | nb;
        }
        return out;
    }

    /**
     * Applies a {@code pow(c, 0.56)} gamma lift to dark colored ARGB logos while preserving the
     * exact alpha channel so rich dark colors stay vibrant over dark backdrops.
     */
    static int[] createGammaBoostedPixels(int[] src) {
        if (src == null) return null;
        int[] out = new int[src.length];
        for (int i = 0; i < src.length; i++) {
            int argb = src[i];
            int a = (argb >>> 24) & 0xff;
            if (a == 0) {
                out[i] = 0;
                continue;
            }
            int r = (argb >>> 16) & 0xff;
            int g = (argb >>> 8) & 0xff;
            int b = argb & 0xff;
            int nr = Math.min(255, (int) Math.round(Math.pow(r / 255.0d, 0.56d) * 255.0d));
            int ng = Math.min(255, (int) Math.round(Math.pow(g / 255.0d, 0.56d) * 255.0d));
            int nb = Math.min(255, (int) Math.round(Math.pow(b / 255.0d, 0.56d) * 255.0d));
            out[i] = (a << 24) | (nr << 16) | (ng << 8) | nb;
        }
        return out;
    }

    /**
     * Detects Chinese-origin works (mainland China / Hong Kong / Taiwan) so domestic works never
     * receive wrong-language English/Japanese ClearLogos.
     */
    static boolean isChineseOriginWork(
            String title,
            String originalTitle,
            String originalLang,
            List<String> originCountries,
            String areaTag) {
        String lang = safeIso(originalLang);
        if (!lang.isEmpty()) {
            if ("zh".equals(lang)
                    || "cn".equals(lang)
                    || "zho".equals(lang)
                    || "chi".equals(lang)
                    || lang.startsWith("zh-")) {
                return true;
            }
            // Explicit non-Chinese original language (en, ja, ko, fr, etc.)
            return false;
        }
        if (originCountries != null && !originCountries.isEmpty()) {
            boolean anyValid = false;
            for (String raw : originCountries) {
                if (raw == null || raw.trim().isEmpty()) continue;
                anyValid = true;
                String c = raw.trim().toUpperCase(Locale.ROOT);
                if ("CN".equals(c) || "HK".equals(c) || "TW".equals(c)) {
                    return true;
                }
            }
            if (anyValid) {
                return false;
            }
        }
        if (areaTag != null && !areaTag.trim().isEmpty()) {
            String trimmedArea = areaTag.trim();
            if (CHINESE_AREA_HINT.matcher(trimmedArea).find()) {
                return true;
            }
            if (FOREIGN_AREA_HINT.matcher(trimmedArea).find()) {
                return false;
            }
        }
        if (originalTitle != null && !originalTitle.trim().isEmpty()) {
            return containsCjk(originalTitle) && !containsKanaOrHangul(originalTitle);
        }
        return false;
    }

    /**
     * Scores a TMDB logo candidate ({@code -1} = rejected).
     *
     * <p>Accepts {@code .png} and {@code .svg} (which the resolver rewrites to {@code .png} via
     * TMDB's image CDN); rejects {@code .jpg}/{@code .jpeg} (opaque). When {@code expectsChinese}
     * is {@code true}, rejects any non-empty non-Chinese language ({@code en}, {@code ja}, {@code
     * ko}, {@code fr}, ...).
     */
    static int scoreTmdbLogoCandidate(
            String iso639,
            String iso3166,
            String filePath,
            int width,
            int height,
            double voteAvg,
            boolean expectsChinese,
            String preferredLang) {
        if (filePath == null || filePath.trim().isEmpty()) return -1;
        String cleanPath = filePath.trim().toLowerCase(Locale.ROOT);
        int qIdx = cleanPath.indexOf('?');
        if (qIdx >= 0) cleanPath = cleanPath.substring(0, qIdx);
        boolean isPng = cleanPath.endsWith(".png");
        boolean isSvg = cleanPath.endsWith(".svg");
        if (!isPng && !isSvg) {
            return -1;
        }

        String lang = safeIso(iso639);
        String region = safeRegion(iso3166);
        boolean isZh =
                "zh".equals(lang)
                        || "cn".equals(lang)
                        || lang.startsWith("zh-")
                        || lang.startsWith("zh_");

        if (expectsChinese && !lang.isEmpty() && !isZh) {
            return -1;
        }

        if (width > 0 && height > 0) {
            float ar = width / (float) height;
            float minAr = isZh ? 0.35f : 0.65f;
            if (ar < minAr || ar > 10.0f) {
                return -1;
            }
        }

        String langTag = (!lang.isEmpty() && !region.isEmpty()) ? (lang + "-" + region) : lang;

        int score;
        if (isZh) {
            if ("CN".equals(region)
                    || "SG".equals(region)
                    || "zh-cn".equals(lang)
                    || "zh-sg".equals(lang)) {
                score = 6000;
            } else if ("TW".equals(region)
                    || "HK".equals(region)
                    || "zh-tw".equals(lang)
                    || "zh-hk".equals(lang)) {
                score = 5000;
            } else {
                score = 4000;
            }
        } else if ("en".equals(lang) || lang.startsWith("en-")) {
            score = 3000;
        } else if ("ja".equals(lang) || lang.startsWith("ja-")) {
            score = 2000;
        } else if (lang.isEmpty()) {
            score = 1000;
        } else {
            score = 200;
        }

        if (preferredLang != null && !preferredLang.trim().isEmpty()) {
            String pref = preferredLang.trim().toLowerCase(Locale.ROOT).replace('_', '-');
            if (!langTag.isEmpty() && pref.equals(langTag.toLowerCase(Locale.ROOT))) {
                score += 1500;
            }
        }

        // Format, width, aspect, and community-vote tie-breakers (bounded well below tier gaps).
        score += isPng ? 120 : 40;
        if (width >= 500 && width <= 1600) {
            score += 80;
        } else if (width >= 300) {
            score += 50;
        } else if (width >= 160) {
            score += 20;
        }

        if (width > 0 && height > 0) {
            float ar = width / (float) height;
            if (ar >= 1.6f && ar <= 5.5f) score += 60;
            else if (ar >= 1.2f && ar < 1.6f) score += 35;
            else if (ar >= 0.7f && ar < 1.2f) score += 15;
        }

        if (!Double.isNaN(voteAvg) && !Double.isInfinite(voteAvg) && voteAvg > 0.0d) {
            score += Math.max(0, Math.min(100, (int) Math.round(voteAvg * 10.0d)));
        }
        return score;
    }

    /**
     * Strictly scores a TMDB search candidate against a wanted work identity (title, year, media
     * type). Callers must require {@code score >= MIN_WORK_MATCH_SCORE (45)}.
     */
    static int scoreTmdbWorkMatch(
            String wantTitle,
            String wantYear,
            String wantMediaType,
            String candTitle,
            String candOrigTitle,
            String candYear,
            String candMediaType) {
        if (wantTitle == null || wantTitle.trim().isEmpty()) return -1000;
        String normWant = normalizeForStrictCompare(wantTitle);
        String normCand = normalizeForStrictCompare(candTitle);
        String normOrig = normalizeForStrictCompare(candOrigTitle);
        if (normWant.isEmpty() || (normCand.isEmpty() && normOrig.isEmpty())) {
            return -1000;
        }

        String wType = normalizeMediaType(wantMediaType);
        String cType = normalizeMediaType(candMediaType);
        if (!wType.isEmpty() && !cType.isEmpty() && !wType.equals(cType)) {
            return -200;
        }

        String normWantAlt =
                normalizeForStrictCompare(extractSequelPrefixBeforeSubtitle(wantTitle));
        String normWantBase = normalizeForStrictCompare(stripSeasonQualifier(wantTitle));
        String normCandBase = normalizeForStrictCompare(stripSeasonQualifier(candTitle));
        String normOrigBase = normalizeForStrictCompare(stripSeasonQualifier(candOrigTitle));
        boolean wantIsSequel = hasSequelOrSeasonQualifier(wantTitle);

        int score = 0;
        boolean matchedViaBase = false;
        if (normWant.equals(normCand) || (!normOrig.isEmpty() && normWant.equals(normOrig))) {
            score += 90;
        } else if (!normWantAlt.isEmpty()
                && (normWantAlt.equals(normCand)
                        || (!normOrig.isEmpty() && normWantAlt.equals(normOrig)))) {
            score += 85;
        } else if (!normWantBase.isEmpty()
                && !normWantBase.equals(normWant)
                && (normWantBase.equals(normCand)
                        || (!normOrig.isEmpty() && normWantBase.equals(normOrig))
                        || normWantBase.equals(normCandBase)
                        || (!normOrigBase.isEmpty() && normWantBase.equals(normOrigBase)))) {
            score += 80;
            matchedViaBase = true;
        } else if ((normCandBase.length() >= 2 && normWant.equals(normCandBase))
                || (normOrigBase.length() >= 2 && normWant.equals(normOrigBase))) {
            score += 78;
            matchedViaBase = true;
        } else {
            boolean subCand = matchesQualifiedSubstring(normWant, normCand);
            boolean subOrig = !normOrig.isEmpty() && matchesQualifiedSubstring(normWant, normOrig);
            if (!subCand && !subOrig) {
                return -1000;
            }
            score += 50;
            if (!normWantBase.isEmpty()
                    && !normWantBase.equals(normWant)
                    && (normWantBase.equals(normCand) || normWantBase.equals(normOrig))) {
                matchedViaBase = true;
            }
        }

        if (!wType.isEmpty() && wType.equals(cType)) {
            score += 10;
        }

        int wYear = parseYearInt(wantYear);
        int cYear = parseYearInt(candYear);
        if (wYear > 0 && cYear > 0) {
            int diff = Math.abs(wYear - cYear);
            if (diff == 0) {
                score += 45;
            } else if (diff == 1) {
                score += 20;
            } else if ("tv".equals(cType)
                    && (wantIsSequel || matchedViaBase)
                    && wYear > cYear
                    && (wYear - cYear) <= 12) {
                score += 15;
            } else if (cYear > wYear + 2) {
                score -= 110;
            } else if (diff >= 3) {
                score -= 60;
            } else {
                score -= 20;
            }
        }
        return score;
    }

    private static boolean matchesQualifiedSubstring(String a, String b) {
        if (a == null || b == null || a.isEmpty() || b.isEmpty()) return false;
        if (!a.contains(b) && !b.contains(a)) return false;
        int minLen = Math.min(a.length(), b.length());
        int maxLen = Math.max(a.length(), b.length());
        return minLen >= 4 && (minLen * 100 >= maxLen * 65);
    }

    static String normalizeMediaType(String raw) {
        if (raw == null) return "";
        String s = raw.trim().toLowerCase(Locale.ROOT);
        if ("tv".equals(s) || "series".equals(s) || "show".equals(s) || "drama".equals(s)) {
            return "tv";
        }
        if ("movie".equals(s) || "film".equals(s)) {
            return "movie";
        }
        return "";
    }

    static String normalizeForStrictCompare(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        String noHtml = raw.replaceAll("<[^>]*>", " ");
        String formatTag = extractMediaFormatQualifier(noHtml);
        String cleaned =
                noHtml.replaceAll(
                                "(?i)\\b(2160p|1080p|720p|4k|hdr10\\+?|hdr|dv|hq|hd|bd|remux|bluray|web-?dl|webrip|mp4|mkv|x264|x265|hevc|h264|h265)\\b",
                                " ")
                        .replaceAll(
                                "【(?![^】]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^】]*】|\\[(?![^\\]]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^\\]]*\\]|\\((?![^)]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^)]*\\)|（(?![^）]*(?:第\\s*[一二三四五六七八九十2-9]+\\s*[季部]|(?i)season\\s*\\d))[^）]*）",
                                " ")
                        .replaceAll("(?:动态漫|短漫|漫剧|漫画|真人版|真人剧)", "")
                        .replaceAll("(全集|高清|超清|未删减|国语|粤语|双语|中字|特效字幕|完结|更新至.*)", "")
                        .replaceAll("(?<=[\\u4e00-\\u9fa5A-Za-z])\\s*(?:19|20)\\d{2}\\s*$", "");
        String canonical = SearchVariants.canonicalSearchKey(cleaned);
        return (canonical + formatTag).trim();
    }

    static String stripSeasonQualifier(String title) {
        if (title == null) return "";
        String trimmed = title.trim();
        if (trimmed.isEmpty()) return "";
        String working = SearchVariants.normalizeUnicodeRoman(trimmed);
        working = CN_SEASON_QUALIFIER.matcher(working).replaceAll(" ");
        working = EN_SEASON_QUALIFIER.matcher(working).replaceAll(" ");
        working = working.replaceAll("[\\s·:：\\-—]+$", "").replaceAll("\\s{2,}", " ").trim();
        Matcher trail = TRAILING_SEQUEL_NUM.matcher(working);
        if (trail.matches()) {
            String candidateBase = trail.group(1).replaceAll("[\\s·:：\\-—]+$", "").trim();
            if (candidateBase.length() >= 2
                    && !candidateBase.matches("(?i).*(?:1080|720|2160|4k)$")) {
                working = candidateBase;
            }
        }
        return working.length() >= 2 ? working : trimmed;
    }

    static boolean hasSequelOrSeasonQualifier(String title) {
        if (title == null || title.trim().isEmpty()) return false;
        String norm = SearchVariants.normalizeUnicodeRoman(title.trim());
        if (CN_SEQUEL_SEASON_GT1.matcher(norm).find()
                || EN_SEQUEL_SEASON_GT1.matcher(norm).find()) {
            return true;
        }
        String withoutFirstSeason =
                norm.replaceAll("[\\s·:：\\-—]*第\\s*[一1]\\s*[季部]", "")
                        .replaceAll("(?i)[\\s·:：\\-—]*(?:\\bSeason\\s*0*1\\b|\\bS0*1\\b)", "")
                        .trim();
        String stripped = stripSeasonQualifier(withoutFirstSeason);
        return !stripped.isEmpty() && !stripped.equalsIgnoreCase(withoutFirstSeason);
    }

    private static String extractSequelPrefixBeforeSubtitle(String s) {
        if (s == null) return "";
        String noHtml = s.replaceAll("<[^>]*>", "").trim();
        String formatTag = extractMediaFormatQualifier(noHtml);
        String normalized = SearchVariants.normalizeUnicodeRoman(noHtml);
        Matcher m = SEQUEL_PREFIX_SUBTITLE.matcher(normalized);
        if (m.matches()) {
            return m.group(1).trim() + formatTag;
        }
        return s;
    }

    private static String extractMediaFormatQualifier(String text) {
        if (text == null || text.isEmpty()) return "";
        StringBuilder sb = new StringBuilder();
        if (text.contains("动态漫")) sb.append("#dongtaiman");
        else if (text.contains("短漫") || text.contains("漫剧")) sb.append("#manju");
        else if (text.contains("漫画")) sb.append("#manhua");
        if (text.contains("真人")) sb.append("#liveaction");
        return sb.toString();
    }

    static String extractFourDigitYear(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        Matcher m = YEAR_PATTERN.matcher(raw);
        return m.find() ? m.group(1) : "";
    }

    static int parseYearInt(String raw) {
        String y = extractFourDigitYear(raw);
        if (y.isEmpty()) return 0;
        try {
            return Integer.parseInt(y);
        } catch (NumberFormatException ignored) {
            return 0;
        }
    }

    static boolean containsCjk(String text) {
        if (text == null || text.isEmpty()) return false;
        for (int i = 0; i < text.length(); i++) {
            char ch = text.charAt(i);
            if (ch >= '\u4e00' && ch <= '\u9fff') return true;
        }
        return false;
    }

    private static boolean containsKanaOrHangul(String text) {
        if (text == null || text.isEmpty()) return false;
        for (int i = 0; i < text.length(); i++) {
            char ch = text.charAt(i);
            if ((ch >= '\u3040' && ch <= '\u30ff') || (ch >= '\uac00' && ch <= '\ud7af')) {
                return true;
            }
        }
        return false;
    }

    static String safeIso(String raw) {
        if (raw == null) return "";
        String s = raw.trim().toLowerCase(Locale.ROOT);
        return ("null".equals(s) || "und".equals(s) || "xx".equals(s)) ? "" : s;
    }

    private static String safeRegion(String raw) {
        if (raw == null) return "";
        String s = raw.trim().toUpperCase(Locale.ROOT);
        return ("NULL".equals(s) || "XX".equals(s) || "UND".equals(s)) ? "" : s;
    }
}
