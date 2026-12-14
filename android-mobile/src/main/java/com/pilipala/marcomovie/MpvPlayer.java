package com.pilipala.marcomovie;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Surface;
import androidx.media3.common.C;
import dev.jdtech.mpv.MPVLib;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Optional native libmpv playback engine for high-bitrate 4K/HDR, libplacebo tone-mapping,
 * libass styled subtitles, and Anime4K GLSL super-resolution shaders.
 */
public final class MpvPlayer extends MoviePlayer {
    static final String ANIME4K_ASSET = "shaders/Anime4K_Upscale_CNN_x2_S.glsl";
    static final String DOVI_P5_SHADER_ASSET = "shaders/DolbyVision_P5_IPT.glsl";
    private static final String DOVI_P5_SHADER_CACHE_NAME = "DolbyVision_P5_IPT_v2.glsl";

    private static volatile Boolean available;
    private static MpvPlayer activeInstance;

    public static boolean isAvailable() {
        Boolean cached = available;
        if (cached != null) return cached;
        synchronized (MpvPlayer.class) {
            if (available == null) {
                try {
                    Class.forName("dev.jdtech.mpv.MPVLib");
                    available = Boolean.TRUE;
                } catch (Throwable error) {
                    available = Boolean.FALSE;
                }
            }
            return available;
        }
    }

    static Set<String> loadUnsafeCodecs(String csv) {
        Set<String> out = new LinkedHashSet<>();
        if (csv == null || csv.trim().isEmpty()) return out;
        for (String part : csv.split(",")) {
            String clean = part.trim().toLowerCase(Locale.ROOT);
            if (!clean.isEmpty()) out.add(clean);
        }
        return out;
    }

    static String addUnsafeCodec(String csv, String codec) {
        Set<String> set = loadUnsafeCodecs(csv);
        if (codec != null && !codec.trim().isEmpty()) {
            set.add(codec.trim().toLowerCase(Locale.ROOT));
        }
        StringBuilder sb = new StringBuilder();
        for (String item : set) {
            if (sb.length() > 0) sb.append(',');
            sb.append(item);
        }
        return sb.toString();
    }

    static String resolveHdrComputePeak(boolean is64Bit) {
        return "no";
    }

    /**
     * Shipped Android {@code libmpv.so} uses {@code gpu-context=android} + {@code opengl-es=yes}
     * without {@code EGL_EXT_gl_colorspace_bt2020_pq}, so the EGL swapchain is always SDR sRGB.
     */
    static boolean supportsAndroidEglHdrPassthrough() {
        return false;
    }

    static String resolveLavfDemuxerOptions(Uri mediaUri) {
        return resolveLavfDemuxerOptions(mediaUri == null ? "" : mediaUri.toString());
    }

    static String resolveLavfDemuxerOptions(String rawUrl) {
        if (rawUrl == null || rawUrl.trim().isEmpty()) return "";
        String clean = rawUrl.trim();
        int q = clean.indexOf('?');
        if (q >= 0) clean = clean.substring(0, q);
        int hash = clean.indexOf('#');
        if (hash >= 0) clean = clean.substring(0, hash);
        if (clean.toLowerCase(Locale.ROOT).endsWith(".iso")) {
            // Defense-in-depth for raw .iso fallback (when BlurayIsoProxy cannot mount a
            // UDF/ISO9660
            // volume): prevent FFmpeg's mpegts demuxer from seeking to EOF and entering an infinite
            // max-resync backtrack loop over non-TS trailing metadata on cloud/local proxies.
            return "skip_estimate_duration_from_pts=1";
        }
        return "";
    }

    static String resolveTargetColorspaceHint(boolean eglHdrPassthrough) {
        return eglHdrPassthrough ? "yes" : "no";
    }

    static String resolveAndroidHwdecMode(
            int decoderMode,
            boolean anime4k,
            boolean hdrToneMapping,
            boolean eglHdrPassthrough,
            String unsafeCsv,
            String knownCodec) {
        return selectHwdecMode(
                decoderMode, anime4k, hdrToneMapping, eglHdrPassthrough, unsafeCsv, knownCodec);
    }

    static boolean isDolbyVisionColorMatrix(String colormatrix) {
        if (colormatrix == null || colormatrix.trim().isEmpty()) return false;
        String cm = colormatrix.trim().toLowerCase(Locale.ROOT);
        return cm.contains("dolbyvision") || cm.contains("dovi");
    }

    static boolean isMediaCodecHwdec(String hwdec) {
        if (hwdec == null || hwdec.trim().isEmpty()) return false;
        return hwdec.trim().toLowerCase(Locale.ROOT).startsWith("mediacodec");
    }

    static boolean isHdrTransferGamma(String videoGamma) {
        if (videoGamma == null || videoGamma.trim().isEmpty()) return false;
        String g = videoGamma.trim().toLowerCase(Locale.ROOT);
        return g.contains("pq")
                || g.contains("smpte2084")
                || g.contains("st2084")
                || g.contains("hlg")
                || g.contains("arib-std-b67");
    }

    /**
     * Android FFmpeg {@code hevc_mediacodec} ({@code mediacodec} / {@code mediacodec-copy})
     * truncates 10-bit HEVC to 8-bit {@code nv12} and strips Dolby Vision RPU side-data and
     * {@code colormatrix=dolbyvision}, turning Profile 5 IPT-PQ-C2 frames purple/blue/green under
     * {@code libplacebo}. Switching to software HEVC decode ({@code hwdec=no}) preserves 10-bit
     * {@code yuv420p10}, {@code dolbyvision/bt.2020/pq}, and per-frame DOVI RPUs so {@code
     * vo=gpu-next} reshapes and tone-maps colors accurately.
     */
    static boolean requiresSoftwareDecodeForDolbyVision(
            int dolbyVisionProfile,
            String videoColorMatrix,
            String videoPrimaries,
            String videoGamma,
            String videoColorLevels,
            String pixelFormat,
            String hwdecCurrent,
            boolean forcedDoviSw) {
        if (forcedDoviSw) return true;
        if (dolbyVisionProfile == 5) return true;
        boolean usingMediaCodec = isMediaCodecHwdec(hwdecCurrent);
        if (dolbyVisionProfile > 0 && usingMediaCodec) return true;
        if (isDolbyVisionColorMatrix(videoColorMatrix) && usingMediaCodec) return true;
        if (usingMediaCodec) {
            String prim =
                    videoPrimaries == null ? "" : videoPrimaries.trim().toLowerCase(Locale.ROOT);
            String levels =
                    videoColorLevels == null
                            ? ""
                            : videoColorLevels.trim().toLowerCase(Locale.ROOT);
            String pix = pixelFormat == null ? "" : pixelFormat.trim().toLowerCase(Locale.ROOT);
            // Live-verified Android hevc_mediacodec DV5 corruption signature when container omits
            // dvcC: 8-bit nv12 + bt.2020 primaries + non-HDR gamma (bt.1886) + full range.
            if (pix.equals("nv12")
                    && prim.contains("bt.2020")
                    && "full".equals(levels)
                    && !isHdrTransferGamma(videoGamma)) {
                return true;
            }
        }
        return false;
    }

    /**
     * Pure-JVM policy deciding whether the bundled Dolby Vision Profile 5 {@code IPT-PQ-C2 ->
     * BT.2390} GPU fallback shader should be armed on {@code vo=gpu-next}.
     *
     * <p>Armed strictly for Profile 5 ({@code dolbyVisionProfile == 5}) while software HEVC decode
     * ({@code hwdec=no}) is active on {@code vo=gpu-next}. Inside the shader itself, a
     * GPU-synchronous {@code linearize(vec4(1.0)).r > 2.0} guard passes PQ frames with parsed RPU
     * through untouched while instantaneously converting missing-RPU BT.1886 frames on frame 0
     * across startup resume, every seek, and B-frame reordering without any Java-to-VO race or
     * mid-stream shader reloading. Never activates for Profile 7/8/HDR10/HLG/SDR streams.
     */
    static boolean shouldEnableDolbyVisionP5FallbackShader(
            int dolbyVisionProfile,
            String videoColorMatrix,
            String hwdecActive,
            String configuredVo) {
        if (dolbyVisionProfile != 5) return false;
        if (isMediaCodecHwdec(hwdecActive)) return false;
        return "gpu-next".equalsIgnoreCase(configuredVo == null ? "" : configuredVo.trim());
    }

    static String buildGlslShaderList(String doviP5ShaderPath, String anime4kShaderPath) {
        String dovi = doviP5ShaderPath == null ? "" : doviP5ShaderPath.trim();
        String anime = anime4kShaderPath == null ? "" : anime4kShaderPath.trim();
        if (dovi.isEmpty()) return anime;
        if (anime.isEmpty()) return dovi;
        return dovi + File.pathSeparator + anime;
    }

    static String selectHwdecMode(
            int decoderMode,
            boolean anime4k,
            boolean hdrToneMapping,
            boolean displaySupportsHdr,
            String unsafeCsv,
            String knownCodec) {
        if (decoderMode == 2) return "no";
        if (anime4k) return "mediacodec-copy";
        if (hdrToneMapping && !displaySupportsHdr) return "mediacodec-copy";
        if (knownCodec != null
                && !knownCodec.trim().isEmpty()
                && loadUnsafeCodecs(unsafeCsv)
                        .contains(knownCodec.trim().toLowerCase(Locale.ROOT))) {
            return "mediacodec-copy";
        }
        return "mediacodec,mediacodec-copy";
    }

    static String selectVo(boolean hdrToneMapping, boolean anime4k) {
        return (hdrToneMapping || anime4k) ? "gpu-next" : "gpu";
    }

    static int mpvBufferBytes(long maxHeapBytes, boolean is64Bit) {
        int base = safeBufferBytes(maxHeapBytes);
        if (is64Bit) return base;
        int cap = maxHeapBytes <= 256L * 1024L * 1024L ? 32 * 1024 * 1024 : 48 * 1024 * 1024;
        return Math.min(base, cap);
    }

    private static boolean is64BitProcess() {
        try {
            if (android.os.Build.VERSION.SDK_INT >= 23) {
                return android.os.Process.is64Bit();
            }
        } catch (Throwable ignored) {
        }
        String arch = System.getProperty("os.arch", "");
        return arch != null && arch.contains("64");
    }

    static boolean isHdrGammaOrCodec(String videoGamma, String videoCodec) {
        return isHdrGammaOrCodec(videoGamma, videoCodec, "");
    }

    static boolean isHdrGammaOrCodec(
            String videoGamma, String videoCodec, String videoColorMatrix) {
        if (isDolbyVisionColorMatrix(videoColorMatrix)) {
            return true;
        }
        String g = videoGamma == null ? "" : videoGamma.trim().toLowerCase(Locale.ROOT);
        if (g.contains("pq")
                || g.contains("smpte2084")
                || g.contains("st2084")
                || g.contains("hlg")
                || g.contains("arib-std-b67")) {
            return true;
        }
        String vc = videoCodec == null ? "" : videoCodec.trim().toLowerCase(Locale.ROOT);
        return vc.contains("dolby")
                || vc.contains("dovi")
                || vc.contains("dvhe")
                || vc.contains("dvh1");
    }

    static String normalizeVideoMime(String videoCodec) {
        return normalizeVideoMime(videoCodec, "");
    }

    static String normalizeVideoMime(String videoCodec, String videoColorMatrix) {
        if (isDolbyVisionColorMatrix(videoColorMatrix)) {
            return "video/dolby-vision";
        }
        if (videoCodec == null || videoCodec.trim().isEmpty()) return "";
        String c = videoCodec.trim().toLowerCase(Locale.ROOT);
        if (c.contains("dolby") || c.contains("dovi") || c.contains("dvhe") || c.contains("dvh1")) {
            return "video/dolby-vision";
        }
        if (c.contains("hevc") || c.contains("h.265") || c.contains("h265")) return "video/hevc";
        if (c.contains("h.264") || c.contains("h264") || c.contains("avc")) return "video/avc";
        if (c.contains("av1") || c.contains("av01")) return "video/av01";
        if (c.contains("vp9")) return "video/x-vnd.on2.vp9";
        if (c.contains("mpeg4") || c.contains("mp4v")) return "video/mp4v-es";
        return "";
    }

    static List<String> buildMediaBadges(
            int width,
            int height,
            String videoCodec,
            String audioCodec,
            String videoGamma,
            String hwdecCurrent,
            boolean anime4kActive) {
        return buildMediaBadges(
                width, height, videoCodec, audioCodec, videoGamma, "", hwdecCurrent, anime4kActive);
    }

    static List<String> buildMediaBadges(
            int width,
            int height,
            String videoCodec,
            String audioCodec,
            String videoGamma,
            String videoColorMatrix,
            String hwdecCurrent,
            boolean anime4kActive) {
        List<String> out = new ArrayList<>(4);
        int longEdge = Math.max(width, height);
        String tier =
                longEdge >= 3800
                        ? "4K"
                        : longEdge >= 2500
                                ? "2K"
                                : longEdge >= 1900
                                        ? "1080P"
                                        : longEdge >= 1200
                                                ? "720P"
                                                : (width > 0 && height > 0 ? height + "P" : "");
        if (!tier.isEmpty()) out.add(tier);

        String vc = videoCodec == null ? "" : videoCodec.trim().toLowerCase(Locale.ROOT);
        String g = videoGamma == null ? "" : videoGamma.trim().toLowerCase(Locale.ROOT);
        if (isDolbyVisionColorMatrix(videoColorMatrix)
                || vc.contains("dolby")
                || vc.contains("dovi")
                || vc.contains("dvhe")
                || vc.contains("dvh1")) {
            out.add("DOLBY VISION");
        } else if (g.contains("hlg") || g.contains("arib-std-b67")) {
            out.add("HLG HDR");
        } else if (g.contains("pq") || g.contains("smpte2084") || g.contains("st2084")) {
            out.add("HDR10");
        } else if (vc.contains("hevc") || vc.contains("h.265") || vc.contains("h265")) {
            out.add("HEVC");
        } else if (vc.contains("h.264") || vc.contains("h264") || vc.contains("avc")) {
            out.add("H.264");
        } else if (vc.contains("av1") || vc.contains("av01")) {
            out.add("AV1");
        } else if (vc.contains("vp9")) {
            out.add("VP9");
        } else if (vc.contains("mpeg4") || vc.contains("mp4v")) {
            out.add("MPEG4");
        }

        String ac = audioCodec == null ? "" : audioCodec.trim().toLowerCase(Locale.ROOT);
        if (ac.contains("eac3") || ac.contains("ec-3")) out.add("DD+");
        else if (ac.contains("ac3") || ac.contains("ac-3")) out.add("DOLBY AUDIO");
        else if (ac.contains("truehd")) out.add("TRUEHD");
        else if (ac.contains("dts-hd") || ac.contains("dtshd")) out.add("DTS-HD");
        else if (ac.contains("dts")) out.add("DTS");
        else if (ac.contains("flac")) out.add("FLAC");
        else if (ac.contains("opus")) out.add("OPUS");
        else if (ac.contains("aac") || ac.contains("mp4a")) out.add("AAC");
        else if (ac.contains("mp3")) out.add("MP3");

        String hw = hwdecCurrent == null ? "" : hwdecCurrent.trim().toLowerCase(Locale.ROOT);
        if (anime4kActive) {
            out.add("MPV Anime4K");
        } else if ("no".equals(hw)) {
            out.add("MPV 软解");
        } else {
            out.add("MPV 播放");
        }
        return out;
    }

    private final Context context;
    private final SharedPreferences prefs;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final AudioManager audio;
    private boolean nativeCreated;
    private boolean initialized;
    private boolean surfaceAttached;
    private Surface attachedSurface;
    private int lastSurfaceWidth;
    private int lastSurfaceHeight;
    private boolean focusHeld;
    private boolean repeatOne;
    private boolean wantPlay;
    private float speed = 1.0f;
    private String configuredVo = "gpu";
    private String configuredHwdec = "mediacodec,mediacodec-copy";
    private boolean anime4kActive;
    private boolean hdrToneMappingActive;
    private String anime4kShaderPath = "";
    private String doviP5ShaderPath = "";
    private String appliedGlslShaders = "";
    private volatile boolean doviP5ShaderActive;
    private volatile boolean prepared;
    private volatile boolean released;
    private volatile boolean paused = true;
    private volatile boolean eofReached;
    private volatile int width;
    private volatile int height;
    private volatile double positionSec;
    private volatile double durationSec;
    private volatile String videoCodec = "";
    private volatile String audioCodec = "";
    private volatile String videoGamma = "";
    private volatile String videoColorMatrix = "";
    private volatile String videoPrimaries = "";
    private volatile String videoColorLevels = "";
    private volatile String videoPixelFormat = "";
    private volatile int dolbyVisionProfile = -1;
    private volatile String hwdecCurrent = "";
    private boolean doviSwSwitched;
    private volatile String lastError = "";
    private volatile long prepareStarted;
    private volatile long firstFrameMs = -1;
    private Uri mediaUri;
    private Map<String, String> headers = Collections.emptyMap();
    private JSONObject options = new JSONObject();
    private OnPreparedListener preparedListener;
    private OnCompletionListener completionListener;
    private OnVideoSizeChangedListener sizeListener;
    private OnErrorListener errorListener;
    private OnHdrChangedListener hdrChangedListener;
    private OnTextTracksChangedListener textTracksChangedListener;
    private OnAudioTracksChangedListener audioTracksChangedListener;
    private SubtitleListener subtitleListener;

    private final AudioManager.OnAudioFocusChangeListener focusChange =
            change -> {
                if (released || !initialized) return;
                if (change == AudioManager.AUDIOFOCUS_LOSS
                        || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    pause();
                } else if (change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) {
                    onMain(
                            () -> {
                                if (!released && initialized) MPVLib.setPropertyInt("volume", 25);
                                return null;
                            });
                } else if (change == AudioManager.AUDIOFOCUS_GAIN) {
                    onMain(
                            () -> {
                                if (!released && initialized) MPVLib.setPropertyInt("volume", 100);
                                return null;
                            });
                }
            };

    private final MPVLib.EventObserver observer =
            new MPVLib.EventObserver() {
                @Override
                public void eventProperty(String property) {}

                @Override
                public void eventProperty(String property, long value) {
                    if (released) return;
                    if ("dwidth".equals(property)) {
                        width = (int) Math.max(0L, value);
                        notifyVideoSize();
                    } else if ("dheight".equals(property)) {
                        height = (int) Math.max(0L, value);
                        notifyVideoSize();
                    } else if ("current-tracks/video/dolby-vision-profile".equals(property)) {
                        int nextProfile = (int) value;
                        boolean wasHdr = isHdrVideo();
                        dolbyVisionProfile = nextProfile;
                        main.postAtFrontOfQueue(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                        boolean nowHdr = isHdrVideo();
                        if (nowHdr != wasHdr) {
                            notifyHdrChanged(nowHdr);
                        }
                    }
                }

                @Override
                public void eventProperty(String property, double value) {
                    if (released) return;
                    if ("time-pos".equals(property) && value >= 0) {
                        positionSec = value;
                    } else if ("duration".equals(property) && value > 0) {
                        durationSec = value;
                    }
                }

                @Override
                public void eventProperty(String property, boolean value) {
                    if (released) return;
                    if ("pause".equals(property)) {
                        paused = value;
                    } else if ("eof-reached".equals(property)) {
                        eofReached = value;
                    }
                }

                @Override
                public void eventProperty(String property, String value) {
                    if (released) return;
                    String text = value == null ? "" : value;
                    if ("video-codec".equals(property)) {
                        videoCodec = text;
                    } else if ("audio-codec-name".equals(property)) {
                        audioCodec = text;
                    } else if ("video-params/gamma".equals(property)) {
                        boolean wasHdr = isHdrVideo();
                        videoGamma = text;
                        main.post(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                        boolean nowHdr = isHdrVideo();
                        if (nowHdr != wasHdr) {
                            notifyHdrChanged(nowHdr);
                        }
                    } else if ("video-params/colormatrix".equals(property)) {
                        boolean wasHdr = isHdrVideo();
                        videoColorMatrix = text;
                        main.postAtFrontOfQueue(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                        boolean nowHdr = isHdrVideo();
                        if (nowHdr != wasHdr) {
                            notifyHdrChanged(nowHdr);
                        }
                    } else if ("video-params/primaries".equals(property)) {
                        videoPrimaries = text;
                        main.post(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                    } else if ("video-params/colorlevels".equals(property)) {
                        videoColorLevels = text;
                        main.post(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                    } else if ("video-params/pixelformat".equals(property)) {
                        videoPixelFormat = text;
                        main.post(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                    } else if ("hwdec-current".equals(property)) {
                        hwdecCurrent = text;
                        main.postAtFrontOfQueue(MpvPlayer.this::evaluateDolbyVisionDecodePipeline);
                    } else if ("sub-text".equals(property)) {
                        final SubtitleListener listener = subtitleListener;
                        if (listener != null) {
                            main.post(
                                    () -> {
                                        if (!released) listener.text(text);
                                    });
                        }
                    }
                }

                @Override
                public void event(int eventId) {
                    if (released) return;
                    if (eventId == MPVLib.MPV_EVENT_FILE_LOADED) {
                        main.post(MpvPlayer.this::handleFileLoaded);
                    } else if (eventId == MPVLib.MPV_EVENT_VIDEO_RECONFIG) {
                        main.postAtFrontOfQueue(
                                () -> {
                                    syncVideoDimensions();
                                    evaluateDolbyVisionDecodePipeline();
                                });
                    } else if (eventId == MPVLib.MPV_EVENT_END_FILE) {
                        main.post(MpvPlayer.this::handleEndFile);
                    }
                }
            };

    public MpvPlayer(Context host) {
        super(host, false);
        this.context = host.getApplicationContext();
        this.prefs = this.context.getSharedPreferences(Prefs.FILE, 0);
        this.audio = (AudioManager) this.context.getSystemService(Context.AUDIO_SERVICE);
        if (!isAvailable()) {
            throw new IllegalStateException("libmpv native library unavailable");
        }
        onMain(
                () -> {
                    if (activeInstance != null && activeInstance != MpvPlayer.this) {
                        activeInstance.releaseInternal();
                    }
                    activeInstance = MpvPlayer.this;
                    initNativeMpv();
                    return null;
                });
    }

    private void initNativeMpv() {
        int decoderMode = prefs.getInt(Prefs.DECODER_MODE, 0);
        anime4kActive = prefs.getBoolean(Prefs.ANIME4K_ENABLED, false);
        hdrToneMappingActive = prefs.getBoolean(Prefs.HDR_TONE_MAPPING, true);
        boolean eglHdrPassthrough = supportsAndroidEglHdrPassthrough();
        boolean is64Bit = is64BitProcess();
        String unsafeCsv = prefs.getString(Prefs.MPV_UNSAFE_DIRECT_CODECS, "");
        configuredVo = selectVo(hdrToneMappingActive, anime4kActive);
        configuredHwdec =
                resolveAndroidHwdecMode(
                        decoderMode,
                        anime4kActive,
                        hdrToneMappingActive,
                        eglHdrPassthrough,
                        unsafeCsv,
                        "");
        int bufferSeconds = Math.max(15, Math.min(60, prefs.getInt(Prefs.BUFFER_SECONDS, 30)));
        int maxBytes = mpvBufferBytes(Runtime.getRuntime().maxMemory(), is64Bit);
        int backBytes = Math.min(16 * 1024 * 1024, maxBytes / 4);
        File shader = anime4kActive ? extractAnime4kShader(context) : null;
        anime4kShaderPath = shader != null && shader.isFile() ? shader.getAbsolutePath() : "";
        File doviShader = extractDolbyVisionP5Shader(context);
        doviP5ShaderPath =
                doviShader != null && doviShader.isFile() ? doviShader.getAbsolutePath() : "";
        appliedGlslShaders = "";
        doviP5ShaderActive = false;

        MPVLib.create(context);
        nativeCreated = true;
        try {
            // Start with vo=null until an Android Surface is attached; enabling gpu/gpu-next with
            // wid=0 before attachSurface() can trigger EGL/libplacebo aborts on Mali/Adreno
            // drivers.
            MPVLib.setOptionString("vo", "null");
            MPVLib.setOptionString("gpu-context", "android");
            MPVLib.setOptionString("opengl-es", "yes");
            MPVLib.setOptionString("ao", "audiotrack,opensles");
            MPVLib.setOptionString("hwdec", configuredHwdec);
            MPVLib.setOptionString("hwdec-codecs", "all");
            MPVLib.setOptionString("vd-lavc-threads", is64Bit ? "0" : "4");
            MPVLib.setOptionString("cache", "yes");
            MPVLib.setOptionString("cache-pause", "yes");
            MPVLib.setOptionString("cache-pause-wait", "1");
            MPVLib.setOptionString("demuxer-max-bytes", String.valueOf(maxBytes));
            MPVLib.setOptionString("demuxer-max-back-bytes", String.valueOf(backBytes));
            MPVLib.setOptionString("demuxer-readahead-secs", String.valueOf(bufferSeconds));
            MPVLib.setOptionString("network-timeout", "20");
            MPVLib.setOptionString("hls-bitrate", "max");
            MPVLib.setOptionString("deinterlace", "auto");
            MPVLib.setOptionString("hr-seek", "yes");
            MPVLib.setOptionString("hr-seek-framedrop", "yes");
            MPVLib.setOptionString("sub-auto", "no");
            MPVLib.setOptionString("sub-ass", "yes");
            MPVLib.setOptionString("sub-ass-override", "scale");
            MPVLib.setOptionString("embeddedfonts", "yes");
            MPVLib.setOptionString("sub-font-size", "44");
            MPVLib.setOptionString("keep-open", "no");
            MPVLib.setOptionString("idle", "yes");
            MPVLib.setOptionString("ytdl", "no");
            MPVLib.setOptionString("force-window", "no");
            MPVLib.setOptionString("save-position-on-quit", "no");
            MPVLib.setOptionString("volume-max", "200");
            MPVLib.setOptionString("pause", "yes");
            // Android gpu-context=android + opengl-es=yes renders into an sRGB EGL swapchain
            // (no EGL_EXT_gl_colorspace_bt2020_pq). Always disable target-colorspace-hint and
            // GLES compute-shader peak detection so libplacebo executes accurate Dolby Vision RPU
            // reshaping and HDR->SDR tone-mapping instead of outputting raw unmapped PQ/BT.2020.
            MPVLib.setOptionString(
                    "target-colorspace-hint", resolveTargetColorspaceHint(eglHdrPassthrough));
            MPVLib.setOptionString("hdr-compute-peak", resolveHdrComputePeak(is64Bit));
            if (hdrToneMappingActive) {
                MPVLib.setOptionString("tone-mapping", "auto");
                MPVLib.setOptionString("gamut-mapping-mode", "perceptual");
            }
            if (anime4kActive && !anime4kShaderPath.isEmpty()) {
                MPVLib.setOptionString("glsl-shaders", anime4kShaderPath);
                appliedGlslShaders = anime4kShaderPath;
                MPVLib.setOptionString("scale", "bilinear");
                MPVLib.setOptionString("cscale", "bilinear");
                MPVLib.setOptionString("dscale", "mitchell");
            }
            MPVLib.init();
            initialized = true;
            MPVLib.addObserver(observer);
            MPVLib.observeProperty("time-pos", MPVLib.MPV_FORMAT_DOUBLE);
            MPVLib.observeProperty("duration", MPVLib.MPV_FORMAT_DOUBLE);
            MPVLib.observeProperty("pause", MPVLib.MPV_FORMAT_FLAG);
            MPVLib.observeProperty("eof-reached", MPVLib.MPV_FORMAT_FLAG);
            MPVLib.observeProperty("dwidth", MPVLib.MPV_FORMAT_INT64);
            MPVLib.observeProperty("dheight", MPVLib.MPV_FORMAT_INT64);
            MPVLib.observeProperty("video-codec", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("audio-codec-name", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("video-params/gamma", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("video-params/colormatrix", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("video-params/primaries", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("video-params/colorlevels", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("video-params/pixelformat", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty(
                    "current-tracks/video/dolby-vision-profile", MPVLib.MPV_FORMAT_INT64);
            MPVLib.observeProperty("hwdec-current", MPVLib.MPV_FORMAT_STRING);
            MPVLib.observeProperty("sub-text", MPVLib.MPV_FORMAT_STRING);
        } catch (Throwable error) {
            releaseInternal();
            if (error instanceof RuntimeException) throw (RuntimeException) error;
            throw new IllegalStateException("MPV initialization failed", error);
        }
    }

    private static File extractAnime4kShader(Context context) {
        return extractShaderAsset(context, ANIME4K_ASSET, "Anime4K_Upscale_CNN_x2_S.glsl", 1024L);
    }

    private static File extractDolbyVisionP5Shader(Context context) {
        return extractShaderAsset(context, DOVI_P5_SHADER_ASSET, DOVI_P5_SHADER_CACHE_NAME, 256L);
    }

    private static File extractShaderAsset(
            Context context, String assetPath, String cacheFileName, long minBytes) {
        File dir = new File(context.getCacheDir(), "shaders");
        if (!dir.exists() && !dir.mkdirs()) return null;
        File out = new File(dir, cacheFileName);
        if (out.isFile() && out.length() >= minBytes) return out;
        try (InputStream in = context.getAssets().open(assetPath);
                FileOutputStream fos = new FileOutputStream(out)) {
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) >= 0) {
                if (n > 0) fos.write(buf, 0, n);
            }
            return out;
        } catch (Exception error) {
            AppLog.w("MpvPlayer", "failed to extract shader asset " + assetPath, error);
            return null;
        }
    }

    private void notifyVideoSize() {
        final int w = width;
        final int h = height;
        if (w <= 0 || h <= 0) return;
        main.post(
                () -> {
                    if (!released && sizeListener != null) {
                        sizeListener.onVideoSizeChanged(MpvPlayer.this, w, h);
                    }
                });
    }

    private void syncVideoDimensions() {
        if (released || !initialized) return;
        Integer w = MPVLib.getPropertyInt("dwidth");
        Integer h = MPVLib.getPropertyInt("dheight");
        if (w == null || w <= 0) w = MPVLib.getPropertyInt("width");
        if (h == null || h <= 0) h = MPVLib.getPropertyInt("height");
        if (w != null && w > 0 && h != null && h > 0) {
            width = w;
            height = h;
            if (sizeListener != null) sizeListener.onVideoSizeChanged(MpvPlayer.this, w, h);
        }
    }

    private void handleFileLoaded() {
        if (released || !initialized) return;
        prepared = true;
        if (prepareStarted > 0 && firstFrameMs < 0) {
            firstFrameMs = SystemClock.elapsedRealtime() - prepareStarted;
        }
        syncVideoDimensions();
        refreshColorPropsFromNative();
        evaluateDolbyVisionDecodePipeline();
        try {
            if (Math.abs(speed - 1.0f) > 0.01f) {
                MPVLib.setPropertyDouble("speed", (double) speed);
            }
            MPVLib.setPropertyString("loop-file", repeatOne ? "inf" : "no");
            JSONObject extra = options.optJSONObject("extra");
            String extraAudio = extra == null ? "" : extra.optString("audio");
            if (Cms.isHttp(extraAudio)) {
                MPVLib.command(new String[] {"audio-add", extraAudio, "select"});
            }
            JSONArray subtitles = options.optJSONArray("subtitles");
            if (subtitles != null) {
                for (int i = 0; i < subtitles.length(); i++) {
                    JSONObject sub = subtitles.optJSONObject(i);
                    if (sub == null) continue;
                    String subUrl = sub.optString("url", "").trim();
                    if (!subUrl.isEmpty()) {
                        MPVLib.command(
                                new String[] {"sub-add", subUrl, i == 0 ? "select" : "auto"});
                    }
                }
            }
            if (wantPlay) {
                MPVLib.setPropertyBoolean("pause", Boolean.FALSE);
            }
        } catch (Exception error) {
            AppLog.w("MpvPlayer", "post-load setup failed", error);
        }
        if (preparedListener != null) {
            preparedListener.onPrepared(MpvPlayer.this);
        }
        if (audioTracksChangedListener != null) {
            audioTracksChangedListener.onAudioTracksChanged();
        }
        if (textTracksChangedListener != null) {
            textTracksChangedListener.onTextTracksChanged();
        }
    }

    private void handleEndFile() {
        if (released) return;
        if (prepared) {
            if (eofReached) {
                if (completionListener != null) {
                    completionListener.onCompletion(MpvPlayer.this);
                }
            } else if (errorListener != null) {
                lastError = "MPV_STREAM_INTERRUPTED";
                errorListener.onError(MpvPlayer.this, -1, 0);
            }
            return;
        }
        if ("mediacodec".equalsIgnoreCase(hwdecCurrent) && !videoCodec.isEmpty()) {
            String updated =
                    addUnsafeCodec(prefs.getString(Prefs.MPV_UNSAFE_DIRECT_CODECS, ""), videoCodec);
            prefs.edit().putString(Prefs.MPV_UNSAFE_DIRECT_CODECS, updated).apply();
        }
        lastError = "MPV_LOAD_FAILED";
        if (errorListener != null) {
            errorListener.onError(MpvPlayer.this, -1, 0);
        }
    }

    @Override
    public void setAudioAttributes(AudioAttributes attributes) {
        // Audio routing and focus are handled through AudioManager in start()/release().
    }

    @Override
    public void bindSubtitles(final SubtitleOverlayView view, final SubtitleListener textCallback) {
        // libmpv renders styled ASS/SRT/PGS subtitles natively on its GPU output.
        if (view != null) {
            view.setCues(Collections.emptyList());
        }
        setSubtitleListener(textCallback);
    }

    @Override
    public void setDataSource(Context unused, Uri uri, Map<String, String> requestHeaders) {
        onMain(
                () -> {
                    checkState();
                    mediaUri = uri;
                    headers = Collections.unmodifiableMap(new LinkedHashMap<>(requestHeaders));
                    return null;
                });
    }

    @Override
    public void setSurface(Surface surface) {
        onMain(
                () -> {
                    if (released || !initialized) return null;
                    if (surface != null && surface.isValid()) {
                        if (surfaceAttached && attachedSurface == surface) {
                            return null;
                        }
                        if (surfaceAttached) {
                            MPVLib.setPropertyString("vo", "null");
                            MPVLib.detachSurface();
                            surfaceAttached = false;
                            attachedSurface = null;
                        }
                        MPVLib.attachSurface(surface);
                        attachedSurface = surface;
                        surfaceAttached = true;
                        if (lastSurfaceWidth > 0 && lastSurfaceHeight > 0) {
                            MPVLib.setPropertyString(
                                    "android-surface-size",
                                    lastSurfaceWidth + "x" + lastSurfaceHeight);
                        }
                        MPVLib.setPropertyString("vo", configuredVo);
                    } else if (surfaceAttached) {
                        MPVLib.setPropertyString("vo", "null");
                        MPVLib.detachSurface();
                        surfaceAttached = false;
                        attachedSurface = null;
                    }
                    return null;
                });
    }

    @Override
    public void setSurfaceSize(int width, int height) {
        if (width <= 0 || height <= 0) return;
        onMain(
                () -> {
                    if (lastSurfaceWidth == width && lastSurfaceHeight == height) {
                        return null;
                    }
                    lastSurfaceWidth = width;
                    lastSurfaceHeight = height;
                    if (!released && initialized) {
                        MPVLib.setPropertyString("android-surface-size", width + "x" + height);
                    }
                    return null;
                });
    }

    @Override
    public void setOnPreparedListener(OnPreparedListener listener) {
        onMain(
                () -> {
                    preparedListener = listener;
                    return null;
                });
    }

    @Override
    public void setOnCompletionListener(OnCompletionListener listener) {
        onMain(
                () -> {
                    completionListener = listener;
                    return null;
                });
    }

    @Override
    public void setOnVideoSizeChangedListener(OnVideoSizeChangedListener listener) {
        onMain(
                () -> {
                    sizeListener = listener;
                    return null;
                });
    }

    @Override
    public void setOnErrorListener(OnErrorListener listener) {
        onMain(
                () -> {
                    errorListener = listener;
                    return null;
                });
    }

    @Override
    public void setOnHdrChangedListener(OnHdrChangedListener listener) {
        onMain(
                () -> {
                    hdrChangedListener = listener;
                    if (listener != null && isHdrVideo()) {
                        listener.onHdrChanged(true);
                    }
                    return null;
                });
    }

    @Override
    public void setOnTextTracksChangedListener(OnTextTracksChangedListener listener) {
        onMain(
                () -> {
                    textTracksChangedListener = listener;
                    return null;
                });
    }

    @Override
    public void setOnAudioTracksChangedListener(OnAudioTracksChangedListener listener) {
        onMain(
                () -> {
                    audioTracksChangedListener = listener;
                    return null;
                });
    }

    private void notifyHdrChanged(boolean hdrFlag) {
        final OnHdrChangedListener listener = hdrChangedListener;
        if (listener != null) {
            main.post(
                    () -> {
                        if (!released) listener.onHdrChanged(hdrFlag);
                    });
        }
    }

    private void refreshColorPropsFromNative() {
        if (released || !initialized) return;
        try {
            Integer dvp = MPVLib.getPropertyInt("current-tracks/video/dolby-vision-profile");
            if (dvp != null && dvp > 0) dolbyVisionProfile = dvp;
            String cm = MPVLib.getPropertyString("video-params/colormatrix");
            if (cm != null && !cm.isEmpty()) videoColorMatrix = cm;
            String pr = MPVLib.getPropertyString("video-params/primaries");
            if (pr != null && !pr.isEmpty()) videoPrimaries = pr;
            String gm = MPVLib.getPropertyString("video-params/gamma");
            if (gm != null && !gm.isEmpty()) videoGamma = gm;
            String cl = MPVLib.getPropertyString("video-params/colorlevels");
            if (cl != null && !cl.isEmpty()) videoColorLevels = cl;
            String px = MPVLib.getPropertyString("video-params/pixelformat");
            if (px != null && !px.isEmpty()) videoPixelFormat = px;
            String hw = MPVLib.getPropertyString("hwdec-current");
            if (hw != null && !hw.isEmpty()) hwdecCurrent = hw;
        } catch (Throwable ignored) {
        }
    }

    private void evaluateDolbyVisionDecodePipeline() {
        if (released || !initialized) return;
        boolean forcedDoviSw =
                options != null
                        && options.optBoolean(PlaybackController.MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI);
        String activeHw =
                (hwdecCurrent != null && !hwdecCurrent.isEmpty()) ? hwdecCurrent : configuredHwdec;
        if (requiresSoftwareDecodeForDolbyVision(
                dolbyVisionProfile,
                videoColorMatrix,
                videoPrimaries,
                videoGamma,
                videoColorLevels,
                videoPixelFormat,
                activeHw,
                forcedDoviSw)) {
            ensureDolbyVisionPipeline();
        }
        syncDolbyVisionFallbackShader();
    }

    private void syncDolbyVisionFallbackShader() {
        if (released || !initialized) return;
        String activeHw =
                (hwdecCurrent != null && !hwdecCurrent.isEmpty()) ? hwdecCurrent : configuredHwdec;
        boolean wantDoviShader =
                !doviP5ShaderPath.isEmpty()
                        && shouldEnableDolbyVisionP5FallbackShader(
                                dolbyVisionProfile, videoColorMatrix, activeHw, configuredVo);
        String desired =
                buildGlslShaderList(
                        wantDoviShader ? doviP5ShaderPath : "",
                        anime4kActive ? anime4kShaderPath : "");
        if (desired.equals(appliedGlslShaders) && wantDoviShader == doviP5ShaderActive) {
            return;
        }
        try {
            MPVLib.setPropertyString("glsl-shaders", desired);
            appliedGlslShaders = desired;
            if (wantDoviShader != doviP5ShaderActive) {
                doviP5ShaderActive = wantDoviShader;
                AppLog.i(
                        "MpvPlayer",
                        wantDoviShader
                                ? "DV5 IPT-PQ-C2 GPU fallback shader engaged (profile=5, cm="
                                        + videoColorMatrix
                                        + ", hwdec="
                                        + activeHw
                                        + ")"
                                : "DV5 IPT-PQ-C2 GPU fallback shader disengaged (profile="
                                        + dolbyVisionProfile
                                        + ", cm="
                                        + videoColorMatrix
                                        + ")");
            }
        } catch (Throwable error) {
            AppLog.w("MpvPlayer", "failed to update glsl-shaders for DV5 fallback", error);
        }
    }

    private void ensureDolbyVisionPipeline() {
        if (released || !initialized) return;
        try {
            if (!doviSwSwitched || !"no".equalsIgnoreCase(configuredHwdec)) {
                doviSwSwitched = true;
                configuredHwdec = "no";
                MPVLib.setPropertyString("hwdec", "no");
                MPVLib.setPropertyString("target-colorspace-hint", "no");
                MPVLib.setPropertyString("hdr-compute-peak", "no");
                MPVLib.setPropertyString("tone-mapping", "auto");
                MPVLib.setPropertyString("gamut-mapping-mode", "perceptual");
                AppLog.i(
                        "MpvPlayer",
                        "Dolby Vision detected (profile="
                                + dolbyVisionProfile
                                + ", cm="
                                + videoColorMatrix
                                + ", prim="
                                + videoPrimaries
                                + ", levels="
                                + videoColorLevels
                                + "); using hwdec=no + vo=gpu-next for libplacebo RPU reshaping");
            }
            if (!"gpu-next".equalsIgnoreCase(configuredVo)) {
                configuredVo = "gpu-next";
                if (surfaceAttached) {
                    MPVLib.setPropertyString("vo", "gpu-next");
                }
            }
        } catch (Throwable ignored) {
        }
    }

    @Override
    public boolean isHdrVideo() {
        return !released
                && (dolbyVisionProfile > 0
                        || isHdrGammaOrCodec(videoGamma, videoCodec, videoColorMatrix));
    }

    @Override
    public boolean outputsHdrSurface() {
        return supportsAndroidEglHdrPassthrough();
    }

    @Override
    public String activeVideoMimeType() {
        if (released) return "";
        if (dolbyVisionProfile > 0) return "video/dolby-vision";
        return normalizeVideoMime(videoCodec, videoColorMatrix);
    }

    @Override
    public void setSubtitleListener(SubtitleListener listener) {
        onMain(
                () -> {
                    subtitleListener = listener;
                    return null;
                });
    }

    @Override
    public void setCuesListener(CueListener listener) {}

    @Override
    public void setOptions(JSONObject metadata) {
        onMain(
                () -> {
                    checkState();
                    options = new JSONObject(metadata.toString());
                    JSONObject drm = options.optJSONObject("drm");
                    String scheme =
                            drm == null
                                    ? options.optString("drmScheme")
                                    : drm.optString("scheme", drm.optString("type"));
                    if (!scheme.isEmpty()) {
                        throw new IllegalArgumentException("此 DRM 来源请使用 Media3 播放器");
                    }
                    if (options.optBoolean(PlaybackController.MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI)) {
                        ensureDolbyVisionPipeline();
                    }
                    return null;
                });
    }

    @Override
    public void prepareAsync() {
        onMain(
                () -> {
                    checkState();
                    if (mediaUri == null) throw new IllegalStateException("No media item");
                    prepared = false;
                    eofReached = false;
                    activeAppAiTrackSid = -1;
                    activeAppAiTrackUri = "";
                    positionSec = 0;
                    durationSec = 0;
                    firstFrameMs = -1;
                    dolbyVisionProfile = -1;
                    videoColorMatrix = "";
                    videoPrimaries = "";
                    videoColorLevels = "";
                    videoPixelFormat = "";
                    doviSwSwitched = false;
                    doviP5ShaderActive = false;
                    String baselineShaders =
                            buildGlslShaderList("", anime4kActive ? anime4kShaderPath : "");
                    if (!baselineShaders.equals(appliedGlslShaders)) {
                        MPVLib.setPropertyString("glsl-shaders", baselineShaders);
                        appliedGlslShaders = baselineShaders;
                    }
                    prepareStarted = SystemClock.elapsedRealtime();
                    if (options != null
                            && options.optBoolean(
                                    PlaybackController.MEDIA_KEY_FORCE_MPV_SOFTWARE_DOVI)) {
                        ensureDolbyVisionPipeline();
                    }

                    String userAgent = defaultUserAgent(context);
                    String referer = "";
                    MPVLib.setPropertyString("http-header-fields", "");
                    Map<String, String> effectiveHeaders =
                            ProxyAddress.sanitizeLoopbackHeaders(mediaUri.getHost(), headers);
                    for (Map.Entry<String, String> entry : effectiveHeaders.entrySet()) {
                        String key = entry.getKey();
                        String value = entry.getValue();
                        if (key == null || value == null || value.isEmpty()) continue;
                        if (key.equalsIgnoreCase("User-Agent")) {
                            userAgent = value;
                        } else if (key.equalsIgnoreCase("Referer")) {
                            referer = value;
                        } else if (!key.equalsIgnoreCase("Host")) {
                            MPVLib.command(
                                    new String[] {
                                        "change-list",
                                        "http-header-fields",
                                        "append",
                                        key + ": " + value
                                    });
                        }
                    }
                    MPVLib.setPropertyString("user-agent", userAgent);
                    MPVLib.setPropertyString("referrer", referer);
                    MPVLib.setPropertyString("demuxer-lavf-o", resolveLavfDemuxerOptions(mediaUri));
                    MPVLib.setPropertyBoolean("pause", Boolean.TRUE);
                    MPVLib.command(new String[] {"loadfile", mediaUri.toString(), "replace"});
                    return null;
                });
    }

    @Override
    public void start() {
        onMain(
                () -> {
                    checkState();
                    wantPlay = true;
                    if (audio != null && !focusHeld) {
                        focusHeld =
                                audio.requestAudioFocus(
                                                focusChange,
                                                AudioManager.STREAM_MUSIC,
                                                AudioManager.AUDIOFOCUS_GAIN)
                                        == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
                    }
                    MPVLib.setPropertyBoolean("pause", Boolean.FALSE);
                    paused = false;
                    return null;
                });
    }

    @Override
    public void pause() {
        onMain(
                () -> {
                    wantPlay = false;
                    if (!released && initialized) {
                        MPVLib.setPropertyBoolean("pause", Boolean.TRUE);
                        paused = true;
                    }
                    return null;
                });
    }

    @Override
    public void seekTo(int ms) {
        onMain(
                () -> {
                    checkState();
                    double seconds = Math.max(0, ms) / 1000.0;
                    MPVLib.command(
                            new String[] {
                                "seek", String.format(Locale.ROOT, "%.3f", seconds), "absolute"
                            });
                    // Do NOT optimistically overwrite positionSec before libmpv confirms time-pos,
                    // so failed or stalled seeks never leak an unreached target into WatchHistory.
                    return null;
                });
    }

    @Override
    public boolean isPlaying() {
        return !released && prepared && !paused;
    }

    @Override
    public int getCurrentPosition() {
        return released
                ? 0
                : (int) Math.min(Integer.MAX_VALUE, Math.max(0L, Math.round(positionSec * 1000.0)));
    }

    @Override
    public int getDuration() {
        return released
                ? 0
                : (int) Math.min(Integer.MAX_VALUE, Math.max(0L, Math.round(durationSec * 1000.0)));
    }

    @Override
    public int getVideoWidth() {
        return released ? 0 : width;
    }

    @Override
    public int getVideoHeight() {
        return released ? 0 : height;
    }

    @Override
    public int getAudioSessionId() {
        return 0;
    }

    public void applyLoudnessBoost(int boostDb) {
        onMain(
                () -> {
                    if (!released && initialized) {
                        int clamped = Math.max(0, Math.min(15, boostDb));
                        MPVLib.setPropertyInt("volume", Math.min(200, 100 + clamped * 6));
                    }
                    return null;
                });
    }

    @Override
    public long getFirstFrameMs() {
        return firstFrameMs > 0 ? firstFrameMs : -1L;
    }

    @Override
    public String getLastError() {
        return lastError;
    }

    @Override
    public String getFailureMessage(int code) {
        return "MPV 引擎未能播放当前流。可切换 Media3 或刷新线路重试。";
    }

    @Override
    public String videoResolution() {
        if (released || width <= 0 || height <= 0) return "分辨率未知";
        int longEdge = Math.max(width, height);
        String tier =
                longEdge >= 3800
                        ? "4K "
                        : longEdge >= 2500
                                ? "2K "
                                : longEdge >= 1900 ? "1080P " : longEdge >= 1200 ? "720P " : "";
        StringBuilder sb = new StringBuilder();
        sb.append(tier).append(width).append(" × ").append(height);
        if (!videoCodec.isEmpty()) sb.append(" · ").append(videoCodec.toUpperCase(Locale.ROOT));
        if (!audioCodec.isEmpty()) sb.append(" · ").append(audioCodec.toUpperCase(Locale.ROOT));
        sb.append(" · MPV");
        if (anime4kActive) sb.append(" Anime4K");
        return sb.toString();
    }

    @Override
    public String activeEngineShortLabel() {
        return "MPV";
    }

    @Override
    public List<String> mediaBadges() {
        if (released) return Collections.emptyList();
        String effectiveColorMatrix = dolbyVisionProfile > 0 ? "dolbyvision" : videoColorMatrix;
        return buildMediaBadges(
                width,
                height,
                videoCodec,
                audioCodec,
                videoGamma,
                effectiveColorMatrix,
                hwdecCurrent,
                anime4kActive);
    }

    @Override
    public JSONObject decoderDiagnostics() {
        JSONObject info = new JSONObject();
        try {
            info.put("engine", "mpv");
            info.put("vo", configuredVo);
            info.put("hwdec", hwdecCurrent.isEmpty() ? configuredHwdec : hwdecCurrent);
            info.put("video_decoder", hwdecCurrent.isEmpty() ? configuredHwdec : hwdecCurrent);
            info.put("audio_decoder", audioCodec);
            info.put("video_mime", videoCodec);
            info.put("video_colormatrix", videoColorMatrix);
            info.put("dolby_vision_profile", dolbyVisionProfile);
            info.put("dovi_p5_fallback_shader", doviP5ShaderActive);
            info.put(
                    "target_colorspace_hint",
                    resolveTargetColorspaceHint(supportsAndroidEglHdrPassthrough()));
            info.put("audio_mime", audioCodec);
            info.put("width", width);
            info.put("height", height);
            info.put("anime4k", anime4kActive);
            info.put("hdr_tone_mapping", hdrToneMappingActive);
            info.put("first_frame_ms", firstFrameMs);
        } catch (Exception ignored) {
        }
        return info;
    }

    @Override
    public String playbackInfo() {
        StringBuilder sb = new StringBuilder("MPV (");
        sb.append(configuredVo).append(")\n视频：");
        sb.append(videoCodec.isEmpty() ? "尚未识别" : videoCodec)
                .append(" · ")
                .append(hwdecCurrent.isEmpty() ? configuredHwdec : hwdecCurrent)
                .append("\n音频：")
                .append(audioCodec.isEmpty() ? "尚未识别" : audioCodec)
                .append("\n")
                .append(width)
                .append(" × ")
                .append(height);
        if (hdrToneMappingActive) sb.append("\nHDR 映射：libplacebo 自动峰值色调映射");
        if (anime4kActive) sb.append("\n超分滤镜：Anime4K CNN x2");
        if (!lastError.isEmpty()) sb.append("\n").append(lastError);
        return sb.toString();
    }

    private volatile int activeAppAiTrackSid = -1;
    private volatile String activeAppAiTrackUri = "";

    static boolean isAppGeneratedAiMpvTrack(JSONObject track, int activeAiSid, String activeAiUri) {
        if (track == null || !track.optBoolean("external", false)) return false;
        int id = track.optInt("id", -1);
        if (activeAiSid > 0 && id == activeAiSid) return true;
        String extFile = track.optString("external-filename", "").trim();
        return activeAiUri != null && !activeAiUri.isEmpty() && activeAiUri.equals(extFile);
    }

    @Override
    public boolean isAppGeneratedAiSubtitleTrack(int trackIndex) {
        if (trackIndex < 0) return false;
        final int sid = activeAppAiTrackSid;
        final String uriStr = activeAppAiTrackUri;
        if (sid <= 0 && (uriStr == null || uriStr.isEmpty())) return false;
        return onMain(
                () -> {
                    List<JSONObject> tracks = mpvTracks(C.TRACK_TYPE_TEXT);
                    if (trackIndex >= tracks.size()) return false;
                    return isAppGeneratedAiMpvTrack(tracks.get(trackIndex), sid, uriStr);
                });
    }

    /**
     * Pure-JVM deduplication planner for libmpv external subtitle upsert: emits {@code sub-remove}
     * ONLY for prior external matching/app-AI tracks (never removing embedded source tracks that
     * merely carry an "AI " title prefix) followed by a single {@code sub-add ... select} command
     * so progressive updates and cache hits never duplicate subtitle tracks or trigger reload.
     */
    static List<String[]> planExternalSubtitleUpsertCommands(
            List<JSONObject> existingSubTracks, String targetUri, String trackName) {
        return planExternalSubtitleUpsertCommands(
                existingSubTracks,
                targetUri,
                trackName,
                -1,
                "",
                AiSubtitleTranslator.AI_TRACK_NAME.equals(
                        trackName == null ? "" : trackName.trim()));
    }

    static List<String[]> planExternalSubtitleUpsertCommands(
            List<JSONObject> existingSubTracks,
            String targetUri,
            String trackName,
            int priorAiSid,
            String priorAiUri,
            boolean appGeneratedAi) {
        List<String[]> cmds = new ArrayList<>();
        if (targetUri == null || targetUri.trim().isEmpty()) return cmds;
        String safeUri = targetUri.trim();
        String safeName =
                trackName == null || trackName.trim().isEmpty() ? "外挂字幕" : trackName.trim();
        if (existingSubTracks != null) {
            for (JSONObject t : existingSubTracks) {
                if (t == null) continue;
                int id = t.optInt("id", -1);
                if (id <= 0) continue;
                boolean external = t.optBoolean("external", false);
                if (!external) continue;
                String extFile = t.optString("external-filename", "").trim();
                boolean sameFile = !extFile.isEmpty() && extFile.equals(safeUri);
                // Strictly replace ONLY the exact same file URI OR a track confirmed to be our
                // prior app-generated AI track (by recorded SID/URI). Never remove same-named
                // source external tracks or user-imported tracks.
                boolean priorAppAi =
                        appGeneratedAi && isAppGeneratedAiMpvTrack(t, priorAiSid, priorAiUri);
                if (sameFile || priorAppAi) {
                    cmds.add(new String[] {"sub-remove", Integer.toString(id)});
                }
            }
        }
        cmds.add(new String[] {"sub-add", safeUri, "select", safeName});
        return cmds;
    }

    @Override
    public void addExternalSubtitle(Uri subtitle, String name, String mime) {
        upsertExternalSubtitle(subtitle, name, mime, true, null);
    }

    @Override
    public boolean upsertAiGeneratedSubtitle(
            Uri subtitle, String name, String mime, boolean reloadMediaSource, Runnable onMounted) {
        return upsertExternalSubtitleInternal(subtitle, name, mime, onMounted, true);
    }

    @Override
    public boolean upsertExternalSubtitle(
            Uri subtitle, String name, String mime, boolean reloadMediaSource, Runnable onMounted) {
        AiSubtitleTranslator.cancelActiveTranslation();
        return upsertExternalSubtitleInternal(subtitle, name, mime, onMounted, false);
    }

    private boolean upsertExternalSubtitleInternal(
            Uri subtitle, String name, String mime, Runnable onMounted, boolean appGeneratedAi) {
        return onMain(
                () -> {
                    checkState();
                    if (subtitle == null) return false;
                    String uriStr = subtitle.toString();
                    List<String[]> cmds =
                            planExternalSubtitleUpsertCommands(
                                    mpvTracks(C.TRACK_TYPE_TEXT),
                                    uriStr,
                                    name,
                                    activeAppAiTrackSid,
                                    activeAppAiTrackUri,
                                    appGeneratedAi);
                    for (String[] cmd : cmds) {
                        MPVLib.command(cmd);
                    }
                    if (appGeneratedAi) {
                        activeAppAiTrackUri = uriStr;
                        activeAppAiTrackSid = -1;
                        List<JSONObject> after = mpvTracks(C.TRACK_TYPE_TEXT);
                        for (int i = after.size() - 1; i >= 0; i--) {
                            JSONObject t = after.get(i);
                            if (t != null
                                    && t.optBoolean("external", false)
                                    && uriStr.equals(t.optString("external-filename", "").trim())) {
                                activeAppAiTrackSid = t.optInt("id", -1);
                                break;
                            }
                        }
                    }
                    if (onMounted != null) onMounted.run();
                    return true;
                });
    }

    @Override
    public void setSpeed(float value) {
        onMain(
                () -> {
                    checkState();
                    speed = Math.max(0.25f, Math.min(4.0f, value));
                    MPVLib.setPropertyDouble("speed", (double) speed);
                    return null;
                });
    }

    @Override
    public float getSpeed() {
        return speed;
    }

    @Override
    public void setRepeatOne(boolean repeat) {
        onMain(
                () -> {
                    checkState();
                    repeatOne = repeat;
                    MPVLib.setPropertyString("loop-file", repeat ? "inf" : "no");
                    return null;
                });
    }

    private String mpvTrackType(int type) {
        if (type == C.TRACK_TYPE_VIDEO) return "video";
        if (type == C.TRACK_TYPE_AUDIO) return "audio";
        if (type == C.TRACK_TYPE_TEXT) return "sub";
        return "";
    }

    private List<JSONObject> mpvTracks(int type) {
        List<JSONObject> out = new ArrayList<>();
        String target = mpvTrackType(type);
        if (target.isEmpty() || released || !initialized) return out;
        Integer count = MPVLib.getPropertyInt("track-list/count");
        if (count == null) return out;
        for (int n = 0; n < count; n++) {
            String path = "track-list/" + n + "/";
            if (!target.equals(MPVLib.getPropertyString(path + "type"))) continue;
            if (type == C.TRACK_TYPE_VIDEO
                    && Boolean.TRUE.equals(MPVLib.getPropertyBoolean(path + "albumart"))) continue;
            Integer id = MPVLib.getPropertyInt(path + "id");
            if (id == null) continue;
            JSONObject item = new JSONObject();
            try {
                item.put("id", id);
                item.put("type", target);
                for (String key : new String[] {"title", "codec", "lang", "external-filename"})
                    item.put(key, MPVLib.getPropertyString(path + key));
                for (String key : new String[] {"selected", "external"})
                    item.put(key, MPVLib.getPropertyBoolean(path + key));
                for (String key :
                        new String[] {
                            "demux-w",
                            "demux-h",
                            "demux-bitrate",
                            "hls-bitrate",
                            "demux-channel-count"
                        }) item.put(key, MPVLib.getPropertyInt(path + key));
                item.put("demux-fps", MPVLib.getPropertyDouble(path + "demux-fps"));
                out.add(item);
            } catch (org.json.JSONException ignored) {
            }
        }
        return out;
    }

    @Override
    public List<VideoTrackOption> listVideoTracks() {
        return onMain(
                () -> {
                    List<VideoTrackOption> out = new ArrayList<>();
                    List<JSONObject> tracks = mpvTracks(C.TRACK_TYPE_VIDEO);
                    for (int i = 0; i < tracks.size(); i++) {
                        JSONObject t = tracks.get(i);
                        int w = t.optInt("demux-w", 0);
                        int h = t.optInt("demux-h", 0);
                        int bitrate = t.optInt("demux-bitrate", t.optInt("hls-bitrate", 0));
                        float fps = (float) t.optDouble("demux-fps", 0.0);
                        String codec = t.optString("codec", "").trim().toUpperCase(Locale.ROOT);
                        boolean selected = t.optBoolean("selected", false);
                        String title = t.optString("title", "").trim();
                        out.add(
                                new VideoTrackOption(
                                        i, w, h, bitrate, fps, codec, false, selected, title));
                    }
                    return out;
                });
    }

    private volatile int manualVideoTrackIndex = -1;

    @Override
    public int selectedVideoTrackIndex() {
        List<VideoTrackOption> tracks = listVideoTracks();
        for (int i = 0; i < tracks.size(); i++) {
            if (tracks.get(i).selected) return tracks.get(i).index;
        }
        return -1;
    }

    @Override
    public boolean isAutoVideoTrackPolicy() {
        return manualVideoTrackIndex < 0;
    }

    @Override
    public int manualVideoTrackIndex() {
        return manualVideoTrackIndex;
    }

    @Override
    public String activeDecodedResolution() {
        return !released && width > 0 && height > 0 ? (width + "×" + height) : "";
    }

    @Override
    public List<String> trackLabels(int type) {
        if (type == C.TRACK_TYPE_VIDEO) {
            List<VideoTrackOption> tracks = listVideoTracks();
            List<String> labels = new ArrayList<>(tracks.size());
            for (int i = 0; i < tracks.size(); i++) {
                VideoTrackOption opt = tracks.get(i);
                labels.add((opt.selected ? "✓ " : "") + opt.formatLabel());
            }
            return labels;
        }
        return onMain(
                () -> {
                    List<String> labels = new ArrayList<>();
                    List<JSONObject> tracks = mpvTracks(type);
                    for (int i = 0; i < tracks.size(); i++) {
                        JSONObject t = tracks.get(i);
                        boolean selected = t.optBoolean("selected", false);
                        String title = t.optString("title", "").trim();
                        String lang = t.optString("lang", "").trim();
                        String codec = t.optString("codec", "").trim();
                        String label =
                                !title.isEmpty()
                                        ? title
                                        : (!lang.isEmpty() ? lang : "轨道 " + (i + 1));
                        int ch = t.optInt("demux-channel-count", 0);
                        if (ch > 0) label += " · " + ch + " 声道";
                        if (!codec.isEmpty()) label += " · " + codec.toUpperCase(Locale.ROOT);
                        labels.add((selected ? "✓ " : "") + label);
                    }
                    return labels;
                });
    }

    @Override
    public void selectTrack(int type, int index) {
        onMain(
                () -> {
                    checkState();
                    String prop =
                            type == C.TRACK_TYPE_VIDEO
                                    ? "vid"
                                    : type == C.TRACK_TYPE_AUDIO
                                            ? "aid"
                                            : type == C.TRACK_TYPE_TEXT ? "sid" : "";
                    if (prop.isEmpty()) return null;
                    if (index < 0 && type == C.TRACK_TYPE_VIDEO) manualVideoTrackIndex = -1;
                    if (index == -2) {
                        MPVLib.setPropertyString(prop, "no");
                    } else if (index < 0) {
                        MPVLib.setPropertyString(prop, "auto");
                    } else {
                        List<JSONObject> tracks = mpvTracks(type);
                        if (index < tracks.size()) {
                            int id = tracks.get(index).optInt("id", index + 1);
                            MPVLib.setPropertyInt(prop, id);
                            if (type == C.TRACK_TYPE_VIDEO) manualVideoTrackIndex = index;
                        }
                    }
                    return null;
                });
    }

    @Override
    public void release() {
        onMain(
                () -> {
                    releaseInternal();
                    return null;
                });
    }

    private void releaseInternal() {
        if (released) return;
        released = true;
        prepared = false;
        main.removeCallbacksAndMessages(null);
        if (audio != null && focusHeld) {
            audio.abandonAudioFocus(focusChange);
            focusHeld = false;
        }
        boolean shouldDestroyNative = false;
        if (initialized) {
            initialized = false;
            shouldDestroyNative = true;
            try {
                MPVLib.removeObserver(observer);
            } catch (Throwable ignored) {
            }
            try {
                MPVLib.setPropertyBoolean("pause", Boolean.TRUE);
            } catch (Throwable ignored) {
            }
            try {
                MPVLib.command(new String[] {"stop"});
            } catch (Throwable ignored) {
            }
            if (surfaceAttached) {
                surfaceAttached = false;
                attachedSurface = null;
                try {
                    MPVLib.setPropertyString("vo", "null");
                } catch (Throwable ignored) {
                }
                try {
                    MPVLib.detachSurface();
                } catch (Throwable ignored) {
                }
            }
        }
        // Only invoke MPVLib.destroy() if MPVLib.init() actually started the native event thread;
        // calling destroy() before init() passes an uninitialized pthread_t to pthread_join() in
        // libplayer.so, which aborts the process with SIGABRT (signal 6) on Bionic.
        if (nativeCreated) {
            nativeCreated = false;
            if (shouldDestroyNative) {
                try {
                    MPVLib.destroy();
                } catch (Throwable ignored) {
                }
            }
        }
        if (activeInstance == this) {
            activeInstance = null;
        }
    }

    private void checkState() {
        if (released || !initialized) throw new IllegalStateException("MPV player released");
    }

    private <T> T onMain(Callable<T> work) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            try {
                return work.call();
            } catch (RuntimeException e) {
                throw e;
            } catch (Exception e) {
                throw new IllegalStateException(e);
            }
        }
        FutureTask<T> task = new FutureTask<>(work);
        if (!main.post(task)) throw new IllegalStateException("Main looper unavailable");
        try {
            return task.get(15, TimeUnit.SECONDS);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException("MPV call interrupted", e);
        } catch (ExecutionException e) {
            Throwable cause = e.getCause();
            if (cause instanceof RuntimeException) throw (RuntimeException) cause;
            throw new IllegalStateException(cause);
        } catch (java.util.concurrent.TimeoutException e) {
            task.cancel(false);
            throw new IllegalStateException("MPV UI thread timed out", e);
        }
    }
}
